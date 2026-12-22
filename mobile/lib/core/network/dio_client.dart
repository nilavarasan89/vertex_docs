import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../constants/api_endpoints.dart';
import '../storage/preference_storage.dart';
import '../storage/token_storage.dart';
import 'api_client.dart';
import 'api_exceptions.dart';

/// Production-grade Dio API client for Vertex Docs Mobile.
///
/// Provides:
/// - Dynamic Base URL resolution (LAN IP, 10.0.2.2 emulator, HTTPS production)
/// - Automatic JWT Bearer token injection
/// - Automatic 401 token refresh interceptor with single-flight coordination
/// - Offline connectivity checking via `connectivity_plus`
/// - Multipart file uploads with send progress
/// - File downloads with receive progress
/// - Request cancellation via [CancelToken]
/// - Standardized error translation to [ApiException] and [NetworkException]
class DioClient {
  static Dio? _dio;
  static final Connectivity _connectivity = Connectivity();

  @visibleForTesting
  static void setDioForTesting(Dio dio) {
    _dio = dio;
  }

  @visibleForTesting
  static void resetForTesting() {
    _dio = null;
  }

  /// Returns the singleton [Dio] instance configured with interceptors.
  static Future<Dio> getInstance() async {
    if (_dio != null) return _dio!;

    final baseUrl = await PreferenceStorage.getBaseUrl();
    final cleanBase = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;

    final options = BaseOptions(
      baseUrl: cleanBase,
      connectTimeout: const Duration(seconds: 45),
      receiveTimeout: const Duration(seconds: 120),
      sendTimeout: const Duration(seconds: 120),
      headers: {
        'Accept': 'application/json',
      },
      responseType: ResponseType.json,
      validateStatus: (status) => status != null && status < 500,
    );

    _dio = Dio(options);

    // Interceptor: Auth Token & Device Metadata
    _dio!.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          // Check network connectivity first
          final isConnected = await hasInternetConnection();
          if (!isConnected) {
            return handler.reject(
              DioException(
                requestOptions: options,
                error: NetworkException(
                  'No internet connection available. Please check your network or Wi-Fi settings.',
                ),
                type: DioExceptionType.connectionError,
              ),
            );
          }

          // Keep baseUrl synced with PreferenceStorage in case it changed outside DioClient
          final currentBaseUrl = await PreferenceStorage.getBaseUrl();
          final cleanCurrentBase = currentBaseUrl.endsWith('/')
              ? currentBaseUrl.substring(0, currentBaseUrl.length - 1)
              : currentBaseUrl;
          if (_dio != null && _dio!.options.baseUrl != cleanCurrentBase) {
            _dio!.options.baseUrl = cleanCurrentBase;
          }
          if (options.baseUrl != cleanCurrentBase &&
              !options.path.startsWith('http://') &&
              !options.path.startsWith('https://')) {
            options.baseUrl = cleanCurrentBase;
          }

          // Attach JWT Access Token if not explicitly disabled
          final requiresAuth = options.extra['requiresAuth'] ?? true;
          if (requiresAuth) {
            final token = await TokenStorage.getAccessToken();
            if (token != null && token.isNotEmpty) {
              options.headers['Authorization'] = 'Bearer $token';
            }
          }

          // Attach App Metadata
          try {
            final pkg = await PackageInfo.fromPlatform();
            options.headers['X-App-Version'] = pkg.version;
            options.headers['X-Build-Number'] = pkg.buildNumber;
          } catch (_) {}

          if (kDebugMode) {
            debugPrint('[DioClient] ${options.method} ${options.baseUrl}${options.path}');
          }

          return handler.next(options);
        },
        onResponse: (response, handler) async {
          // Check for 401 Unauthorized in response
          if (response.statusCode == 401) {
            final reqOptions = response.requestOptions;
            final requiresAuth = reqOptions.extra['requiresAuth'] ?? true;
            final alreadyRetried = reqOptions.extra['_retriedAfterRefresh'] == true;
            final isAuthEndpoint = reqOptions.path.contains(ApiEndpoints.login) ||
                reqOptions.path.contains(ApiEndpoints.register) ||
                reqOptions.path.contains(ApiEndpoints.googleAuth) ||
                reqOptions.path.contains(ApiEndpoints.refresh);

            if (requiresAuth && !alreadyRetried && !isAuthEndpoint) {
              final newAccessToken = await _handleTokenRefresh();
              if (newAccessToken != null) {
                // Replay original request once with refreshed token
                reqOptions.extra['_retriedAfterRefresh'] = true;
                reqOptions.headers['Authorization'] = 'Bearer $newAccessToken';
                try {
                  final retryResponse = await _dio!.fetch(reqOptions);
                  return handler.resolve(retryResponse);
                } catch (e) {
                  return handler.next(response);
                }
              }
            }
          }
          return handler.next(response);
        },
        onError: (DioException err, handler) {
          if (kDebugMode) {
            debugPrint('[DioClient Error] ${err.type} on ${err.requestOptions.uri}: ${err.message}');
          }
          return handler.next(err);
        },
      ),
    );

    return _dio!;
  }

  /// Refreshes base URL when user changes server settings
  static Future<void> updateBaseUrl(String newUrl) async {
    final clean = newUrl.endsWith('/') ? newUrl.substring(0, newUrl.length - 1) : newUrl;
    if (_dio != null) {
      _dio!.options.baseUrl = clean;
    }
  }

  /// Fast connectivity check
  static Future<bool> hasInternetConnection() async {
    try {
      final results = await _connectivity.checkConnectivity();
      if (results.contains(ConnectivityResult.none)) {
        return false;
      }
      return true;
    } catch (_) {
      return true; // Default to true if connectivity check fails
    }
  }

  /// Thread-safe token refresh coordinator shared with [ApiClient] to prevent
  /// concurrent refresh token rotation races.
  static Future<String?> _handleTokenRefresh() async {
    final refreshed = await ApiClient.refreshAccessToken();
    if (!refreshed) return null;
    final token = await TokenStorage.getAccessToken();
    return (token != null && token.isNotEmpty) ? token : null;
  }

  // --------------------------------------------------------------------------
  // Core HTTP Methods
  // --------------------------------------------------------------------------

  /// GET request
  static Future<dynamic> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    bool requiresAuth = true,
    Options? options,
    CancelToken? cancelToken,
    ProgressCallback? onReceiveProgress,
  }) async {
    try {
      final client = await getInstance();
      final opt = options ?? Options();
      opt.extra = {...?opt.extra, 'requiresAuth': requiresAuth};

      final response = await client.get(
        path,
        queryParameters: queryParameters,
        options: opt,
        cancelToken: cancelToken,
        onReceiveProgress: onReceiveProgress,
      );

      return _processResponse(response);
    } catch (e) {
      throw _transformError(e, path);
    }
  }

  /// POST request
  static Future<dynamic> post(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    bool requiresAuth = true,
    Options? options,
    CancelToken? cancelToken,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) async {
    try {
      final client = await getInstance();
      final opt = options ?? Options();
      opt.extra = {...?opt.extra, 'requiresAuth': requiresAuth};

      final response = await client.post(
        path,
        data: data,
        queryParameters: queryParameters,
        options: opt,
        cancelToken: cancelToken,
        onSendProgress: onSendProgress,
        onReceiveProgress: onReceiveProgress,
      );

      return _processResponse(response);
    } catch (e) {
      throw _transformError(e, path);
    }
  }

  /// PUT request
  static Future<dynamic> put(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    bool requiresAuth = true,
    Options? options,
    CancelToken? cancelToken,
  }) async {
    try {
      final client = await getInstance();
      final opt = options ?? Options();
      opt.extra = {...?opt.extra, 'requiresAuth': requiresAuth};

      final response = await client.put(
        path,
        data: data,
        queryParameters: queryParameters,
        options: opt,
        cancelToken: cancelToken,
      );

      return _processResponse(response);
    } catch (e) {
      throw _transformError(e, path);
    }
  }

  /// PATCH request
  static Future<dynamic> patch(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    bool requiresAuth = true,
    Options? options,
    CancelToken? cancelToken,
  }) async {
    try {
      final client = await getInstance();
      final opt = options ?? Options();
      opt.extra = {...?opt.extra, 'requiresAuth': requiresAuth};

      final response = await client.patch(
        path,
        data: data,
        queryParameters: queryParameters,
        options: opt,
        cancelToken: cancelToken,
      );

      return _processResponse(response);
    } catch (e) {
      throw _transformError(e, path);
    }
  }

  /// DELETE request
  static Future<dynamic> delete(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    bool requiresAuth = true,
    Options? options,
    CancelToken? cancelToken,
  }) async {
    try {
      final client = await getInstance();
      final opt = options ?? Options();
      opt.extra = {...?opt.extra, 'requiresAuth': requiresAuth};

      final response = await client.delete(
        path,
        data: data,
        queryParameters: queryParameters,
        options: opt,
        cancelToken: cancelToken,
      );

      return _processResponse(response);
    } catch (e) {
      throw _transformError(e, path);
    }
  }

  /// High-performance file download with progress
  static Future<void> download(
    String urlPath,
    String savePath, {
    ProgressCallback? onReceiveProgress,
    CancelToken? cancelToken,
    bool requiresAuth = true,
  }) async {
    try {
      final client = await getInstance();
      final options = Options(
        responseType: ResponseType.bytes,
        extra: {'requiresAuth': requiresAuth},
      );

      await client.download(
        urlPath,
        savePath,
        onReceiveProgress: onReceiveProgress,
        cancelToken: cancelToken,
        options: options,
      );
    } catch (e) {
      throw _transformError(e, urlPath);
    }
  }

  /// Multipart document upload with upload progress
  static Future<dynamic> uploadMultipart(
    String path, {
    required File file,
    String fileFieldName = 'file',
    Map<String, String>? additionalFields,
    ProgressCallback? onSendProgress,
    CancelToken? cancelToken,
    bool requiresAuth = true,
  }) async {
    try {
      final fileName = file.path.split(Platform.pathSeparator).last;
      final formData = FormData.fromMap({
        fileFieldName: await MultipartFile.fromFile(
          file.path,
          filename: fileName,
        ),
        ...?additionalFields,
      });

      return await post(
        path,
        data: formData,
        requiresAuth: requiresAuth,
        onSendProgress: onSendProgress,
        cancelToken: cancelToken,
      );
    } catch (e) {
      throw _transformError(e, path);
    }
  }

  /// Multipart multi-file document upload with progress
  static Future<dynamic> uploadMultipleFiles(
    String path, {
    required List<File> files,
    String filesFieldName = 'files',
    Map<String, String>? additionalFields,
    ProgressCallback? onSendProgress,
    CancelToken? cancelToken,
    bool requiresAuth = true,
  }) async {
    try {
      final multipartList = <MultipartFile>[];
      for (final f in files) {
        final name = f.path.split(Platform.pathSeparator).last;
        multipartList.add(await MultipartFile.fromFile(f.path, filename: name));
      }

      final formData = FormData.fromMap({
        filesFieldName: multipartList,
        ...?additionalFields,
      });

      return await post(
        path,
        data: formData,
        requiresAuth: requiresAuth,
        onSendProgress: onSendProgress,
        cancelToken: cancelToken,
      );
    } catch (e) {
      throw _transformError(e, path);
    }
  }

  // --------------------------------------------------------------------------
  // Response & Error Processing
  // --------------------------------------------------------------------------

  static dynamic _processResponse(Response response) {
    final status = response.statusCode ?? 200;
    final data = response.data;

    if (status >= 200 && status < 300) {
      return data;
    }

    String message = 'Request failed with status $status';
    String errorType = 'Error';
    List<dynamic>? errors;

    if (data is Map) {
      if (data.containsKey('error')) errorType = data['error'].toString();
      if (data.containsKey('message')) message = data['message'].toString();
      if (data.containsKey('errors') && data['errors'] is List) {
        errors = data['errors'] as List<dynamic>;
        if (errors.isNotEmpty && errors.first is Map && errors.first['message'] != null) {
          message = errors.first['message'].toString();
        }
      }
    }

    if (status == 401) {
      throw UnauthorizedException(message);
    }

    throw ApiException(
      statusCode: status,
      errorType: errorType,
      message: message,
      errors: errors,
    );
  }

  static Exception _transformError(dynamic error, String path) {
    if (error is ApiException || error is NetworkException) {
      return error;
    }

    if (error is DioException) {
      if (error.error is NetworkException) {
        return error.error as NetworkException;
      }

      switch (error.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
          return NetworkException(
            'Connection timed out reaching server ($path). Ensure server is running and reachable.',
          );
        case DioExceptionType.badResponse:
          final resp = error.response;
          if (resp != null) {
            try {
              return _processResponse(resp);
            } catch (e) {
              if (e is Exception) return e;
            }
          }
          return ApiException(
            statusCode: resp?.statusCode ?? 500,
            errorType: 'ServerError',
            message: 'Server returned error ${resp?.statusCode}',
          );
        case DioExceptionType.cancel:
          return ApiException(
            statusCode: 499,
            errorType: 'ClientCancelled',
            message: 'Request was cancelled by user.',
          );
        case DioExceptionType.connectionError:
          return NetworkException(
            'Unable to connect to backend server ($path). Check server IP, Wi-Fi, or USB reverse forwarding.',
          );
        default:
          return NetworkException(
            error.message ?? 'Network communication error on $path',
          );
      }
    }

    return NetworkException(error.toString());
  }
}
