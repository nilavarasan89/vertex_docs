import 'package:flutter/foundation.dart';
import '../../../core/constants/api_endpoints.dart';
import '../../../core/network/api_client.dart';

class AdminDashboardStats {
  final int totalUsers;
  final int activeUsers;
  final int suspendedUsers;
  final int totalAdmins;
  final int newRegistrations;
  final int freeUsers;
  final int premiumUsers;
  final int proUsers;
  final int enterpriseUsers;
  final int verifiedRevenuePaise;
  final int successfulPayments;
  final int failedPayments;
  final int totalDocuments;
  final int totalStorageBytes;
  final int completedDocumentOps;
  final int failedDocumentOps;
  final int pdfConversions;
  final int pdfCompressions;
  final int pdfMerges;
  final int aiRequests;
  final String databaseStatus;
  final String aiStatus;
  final String storageStatus;
  final int uptimeSeconds;
  final String nodeVersion;
  final String? generatedAt;
  final List<Map<String, dynamic>> timeSeries;
  final List<AdminUserItem> recentUsers;
  final List<Map<String, dynamic>> recentActivity;

  AdminDashboardStats({
    required this.totalUsers,
    required this.activeUsers,
    required this.suspendedUsers,
    this.totalAdmins = 0,
    required this.newRegistrations,
    required this.freeUsers,
    required this.premiumUsers,
    this.proUsers = 0,
    this.enterpriseUsers = 0,
    required this.verifiedRevenuePaise,
    required this.successfulPayments,
    required this.failedPayments,
    required this.totalDocuments,
    required this.totalStorageBytes,
    required this.completedDocumentOps,
    required this.failedDocumentOps,
    this.pdfConversions = 0,
    this.pdfCompressions = 0,
    this.pdfMerges = 0,
    required this.aiRequests,
    required this.databaseStatus,
    required this.aiStatus,
    required this.storageStatus,
    required this.uptimeSeconds,
    required this.nodeVersion,
    this.generatedAt,
    this.timeSeries = const [],
    this.recentUsers = const [],
    required this.recentActivity,
  });

  factory AdminDashboardStats.fromJson(Map<String, dynamic> json) {
    final kpis = json['kpis'] as Map<String, dynamic>? ?? json;
    final plan = json['planBreakdown'] as Map<String, dynamic>? ?? {};
    final sys = json['system'] as Map<String, dynamic>? ?? {};
    final charts = json['charts'] as Map<String, dynamic>? ?? {};
    final series = (charts['timeSeries'] as List<dynamic>? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final recentUsersList = (json['recentUsers'] as List<dynamic>? ?? [])
        .map((u) => AdminUserItem.fromJson(Map<String, dynamic>.from(u as Map)))
        .toList();
    final recent = (json['recentActivity'] as List<dynamic>? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    final premium = (kpis['premiumSubscriptions'] as num?)?.toInt() ?? 0;
    final pro = (plan['pro'] as num?)?.toInt() ?? premium;

    return AdminDashboardStats(
      totalUsers: (kpis['totalUsers'] as num?)?.toInt() ?? 0,
      activeUsers: (kpis['activeUsers'] as num?)?.toInt() ?? 0,
      suspendedUsers: (kpis['suspendedUsers'] as num?)?.toInt() ?? 0,
      totalAdmins: (kpis['totalAdmins'] as num?)?.toInt() ?? 0,
      newRegistrations: (kpis['newRegistrations'] as num?)?.toInt() ?? 0,
      freeUsers: (kpis['freeSubscriptions'] as num?)?.toInt() ??
          (plan['free'] as num?)?.toInt() ??
          0,
      premiumUsers: premium,
      proUsers: pro,
      enterpriseUsers: (plan['enterprise'] as num?)?.toInt() ?? 0,
      verifiedRevenuePaise: (kpis['verifiedRevenuePaise'] as num?)?.toInt() ?? 0,
      successfulPayments: (kpis['successfulPayments'] as num?)?.toInt() ?? 0,
      failedPayments: (kpis['failedPayments'] as num?)?.toInt() ?? 0,
      totalDocuments: (kpis['totalDocuments'] as num?)?.toInt() ?? 0,
      totalStorageBytes:
          int.tryParse((kpis['totalStorageBytes'] ?? '0').toString()) ?? 0,
      completedDocumentOps: (kpis['completedDocumentOps'] as num?)?.toInt() ?? 0,
      failedDocumentOps: (kpis['failedDocumentOps'] as num?)?.toInt() ?? 0,
      pdfConversions: (kpis['pdfConversions'] as num?)?.toInt() ?? 0,
      pdfCompressions: (kpis['pdfCompressions'] as num?)?.toInt() ?? 0,
      pdfMerges: (kpis['pdfMerges'] as num?)?.toInt() ?? 0,
      aiRequests: (kpis['aiRequests'] as num?)?.toInt() ?? 0,
      databaseStatus: sys['databaseStatus']?.toString() ?? 'UNKNOWN',
      aiStatus: sys['aiStatus']?.toString() ?? 'UNKNOWN',
      storageStatus: sys['storageStatus']?.toString() ?? 'UNKNOWN',
      uptimeSeconds: (sys['uptimeSeconds'] as num?)?.toInt() ?? 0,
      nodeVersion: sys['nodeVersion']?.toString() ?? 'N/A',
      generatedAt: json['generatedAt']?.toString(),
      timeSeries: series,
      recentUsers: recentUsersList,
      recentActivity: recent,
    );
  }
}

class AdminUserItem {
  final String id;
  final String email;
  final String? fullName;
  final String role;
  final bool isActive;
  final String storagePlan;
  final String subscriptionStatus;
  final String storageUsedBytes;
  final int documentsCount;
  final DateTime? createdAt;
  final bool useCustomPermissions;
  final List<String> customPermissions;

  AdminUserItem({
    required this.id,
    required this.email,
    this.fullName,
    required this.role,
    required this.isActive,
    required this.storagePlan,
    required this.subscriptionStatus,
    required this.storageUsedBytes,
    this.documentsCount = 0,
    this.createdAt,
    this.useCustomPermissions = false,
    this.customPermissions = const [],
  });

  factory AdminUserItem.fromJson(Map<String, dynamic> json) {
    return AdminUserItem(
      id: json['id']?.toString() ?? '',
      email: json['email']?.toString() ?? '',
      fullName: json['fullName']?.toString() ?? json['full_name']?.toString(),
      role: json['role']?.toString() ?? 'USER',
      isActive: json['isActive'] ?? json['is_active'] ?? true,
      storagePlan: json['storagePlan']?.toString() ?? 'FREE',
      subscriptionStatus: json['subscriptionStatus']?.toString() ?? 'FREE',
      storageUsedBytes: json['storageUsedBytes']?.toString() ?? '0',
      documentsCount: (json['documentsCount'] as num?)?.toInt() ?? 0,
      createdAt: json['createdAt'] != null
          ? DateTime.tryParse(json['createdAt'].toString())
          : null,
      useCustomPermissions: json['useCustomPermissions'] == true,
      customPermissions: (json['customPermissions'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
    );
  }
}

class AdminAuditLogItem {
  final String id;
  final String action;
  final String actorEmail;
  final String actorRole;
  final String result;
  final String? targetType;
  final String? targetId;
  final DateTime? createdAt;

  AdminAuditLogItem({
    required this.id,
    required this.action,
    required this.actorEmail,
    required this.actorRole,
    required this.result,
    this.targetType,
    this.targetId,
    this.createdAt,
  });

  factory AdminAuditLogItem.fromJson(Map<String, dynamic> json) {
    return AdminAuditLogItem(
      id: json['id']?.toString() ?? '',
      action: json['action']?.toString() ?? '',
      actorEmail: json['actorEmail']?.toString() ?? '',
      actorRole: json['actorRole']?.toString() ?? '',
      result: json['result']?.toString() ?? 'SUCCESS',
      targetType: json['targetType']?.toString(),
      targetId: json['targetId']?.toString(),
      createdAt: json['createdAt'] != null
          ? DateTime.tryParse(json['createdAt'].toString())
          : null,
    );
  }
}

class AdminLoginHistoryItem {
  final String id;
  final String email;
  final String? role;
  final bool success;
  final String? failureReason;
  final String? ipAddress;
  final DateTime? createdAt;

  AdminLoginHistoryItem({
    required this.id,
    required this.email,
    this.role,
    required this.success,
    this.failureReason,
    this.ipAddress,
    this.createdAt,
  });

  String get eventLabel {
    if (failureReason == 'LOGOUT') return 'LOGOUT';
    return success ? 'LOGIN' : 'LOGIN_FAILED';
  }

  factory AdminLoginHistoryItem.fromJson(Map<String, dynamic> json) {
    return AdminLoginHistoryItem(
      id: json['id']?.toString() ?? '',
      email: json['email']?.toString() ?? '',
      role: json['role']?.toString(),
      success: json['success'] == true,
      failureReason: json['failureReason']?.toString(),
      ipAddress: json['ipAddress']?.toString(),
      createdAt: json['createdAt'] != null
          ? DateTime.tryParse(json['createdAt'].toString())
          : null,
    );
  }
}

class AdminApiService {
  static final AdminApiService _instance = AdminApiService._internal();
  factory AdminApiService() => _instance;
  AdminApiService._internal();

  Future<Map<String, dynamic>> _getDataMap(String endpoint) async {
    try {
      final res = await ApiClient.get(endpoint);
      if (res is Map && res['data'] is Map) {
        return Map<String, dynamic>.from(res['data']);
      }
      throw Exception('Unexpected response format');
    } catch (e) {
      debugPrint('[AdminApiService] GET $endpoint error: $e');
      rethrow;
    }
  }

  Future<AdminDashboardStats> getDashboardStats({int days = 30}) async {
    final data = await _getDataMap('${ApiEndpoints.adminDashboard}?days=$days');
    return AdminDashboardStats.fromJson(data);
  }

  Future<Map<String, dynamic>> getPresence() =>
      _getDataMap(ApiEndpoints.adminPresence);

  Future<List<AdminUserItem>> listUsers({
    int page = 1,
    int limit = 20,
    String? search,
    String? role,
    String? status,
  }) async {
    var query = 'page=$page&limit=$limit';
    if (search != null && search.trim().isNotEmpty) {
      query += '&search=${Uri.encodeComponent(search.trim())}';
    }
    if (role != null && role.trim().isNotEmpty && role != 'ALL') {
      query += '&role=${Uri.encodeComponent(role.trim())}';
    }
    if (status != null && status.trim().isNotEmpty && status != 'ALL') {
      query += '&status=${Uri.encodeComponent(status.trim())}';
    }
    final data = await _getDataMap('${ApiEndpoints.adminUsers}?$query');
    final items = data['items'] as List<dynamic>? ?? [];
    return items
        .map((u) => AdminUserItem.fromJson(Map<String, dynamic>.from(u as Map)))
        .toList();
  }

  Future<void> updateUserStatus(String userId, bool isActive, {String? reason}) async {
    await ApiClient.patch(
      ApiEndpoints.adminUserStatus(userId),
      body: {'isActive': isActive, 'reason': ?reason},
    );
  }

  Future<Map<String, dynamic>> getUserDetail(String userId) =>
      _getDataMap(ApiEndpoints.adminUserDetail(userId));

  Future<void> handleUserDeletionRequest(String userId, String action) async {
    await ApiClient.post(
      ApiEndpoints.adminUserDeletionRequest(userId),
      body: {'action': action},
    );
  }

  Future<void> updateUserRole(String userId, String role) async {
    await ApiClient.patch(
      ApiEndpoints.adminUserRole(userId),
      body: {'role': role},
    );
  }

  Future<Map<String, dynamic>> getSubscriptions() =>
      _getDataMap(ApiEndpoints.adminSubscriptions);

  Future<void> updateUserSubscription(
    String userId, {
    required String storagePlan,
    required String subscriptionStatus,
    int? durationDays,
    required String reason,
  }) async {
    await ApiClient.patch(
      ApiEndpoints.adminSubscriptionUser(userId),
      body: {
        'storagePlan': storagePlan,
        'subscriptionStatus': subscriptionStatus,
        if (durationDays != null) 'durationDays': durationDays,
        'reason': reason,
      },
    );
  }

  Future<Map<String, dynamic>> getPayments({String status = 'ALL'}) =>
      _getDataMap('${ApiEndpoints.adminPayments}?status=$status');

  Future<void> refundPayment(
    String paymentId,
    String reason, {
    int? amountPaise,
  }) async {
    await ApiClient.post(
      ApiEndpoints.adminPaymentRefund(paymentId),
      body: {
        'reason': reason,
        if (amountPaise != null) 'amountPaise': amountPaise,
      },
    );
  }

  Future<Map<String, dynamic>> getAiManagement() =>
      _getDataMap(ApiEndpoints.adminAi);

  Future<void> updateAiUserControl(
    String userId, {
    bool? resetTodayQuota,
    bool? revokeCloudAiConsent,
  }) async {
    await ApiClient.patch(
      ApiEndpoints.adminAiUser(userId),
      body: {
        if (resetTodayQuota != null) 'resetTodayQuota': resetTodayQuota,
        if (revokeCloudAiConsent != null)
          'revokeCloudAiConsent': revokeCloudAiConsent,
      },
    );
  }

  Future<Map<String, dynamic>> getDocumentAnalytics({int days = 30}) =>
      _getDataMap('${ApiEndpoints.adminDocumentsAnalytics}?days=$days');

  Future<Map<String, dynamic>> getAnalytics({int days = 30}) =>
      _getDataMap('${ApiEndpoints.adminAnalytics}?days=$days');

  Future<Map<String, dynamic>> getStorageOverview() =>
      _getDataMap(ApiEndpoints.adminStorage);

  Future<List<Map<String, dynamic>>> getNotifications() async {
    final data = await _getDataMap(ApiEndpoints.adminNotifications);
    return (data['items'] as List<dynamic>? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  Future<void> createAnnouncement({
    required String title,
    required String message,
    String category = 'GENERAL',
    String severity = 'INFO',
    String status = 'DRAFT',
  }) async {
    await ApiClient.post(
      ApiEndpoints.adminNotifications,
      body: {
        'title': title,
        'message': message,
        'category': category,
        'severity': severity,
        'status': status,
      },
    );
  }

  Future<void> publishAnnouncement(String id) async {
    await ApiClient.post(ApiEndpoints.adminNotificationPublish(id), body: {});
  }

  Future<void> deleteAnnouncement(String id) async {
    await ApiClient.delete(ApiEndpoints.adminNotificationDetail(id));
  }

  Future<List<Map<String, dynamic>>> getSupportTickets({
    String? status,
  }) async {
    final query = (status != null && status.isNotEmpty && status != 'ALL')
        ? '?status=${Uri.encodeComponent(status)}'
        : '';
    final data = await _getDataMap('${ApiEndpoints.adminSupport}$query');
    return (data['items'] as List<dynamic>? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  Future<Map<String, dynamic>> getSupportTicketDetail(String id) =>
      _getDataMap(ApiEndpoints.adminSupportDetail(id));

  Future<void> updateSupportTicket(
    String id, {
    String? status,
    String? priority,
  }) async {
    await ApiClient.patch(
      ApiEndpoints.adminSupportDetail(id),
      body: {
        if (status != null) 'status': status,
        if (priority != null) 'priority': priority,
      },
    );
  }

  Future<void> replySupportTicket(
    String id,
    String message, {
    bool isInternalNote = false,
  }) async {
    await ApiClient.post(
      ApiEndpoints.adminSupportReply(id),
      body: {'message': message, 'isInternalNote': isInternalNote},
    );
  }

  Future<Map<String, dynamic>> getSystemHealth() =>
      _getDataMap(ApiEndpoints.adminSystemHealth);

  Future<List<AdminUserItem>> listAdmins() async {
    final data = await _getDataMap(ApiEndpoints.adminAdmins);
    final items = data['items'] as List<dynamic>? ?? [];
    return items
        .map((u) => AdminUserItem.fromJson(Map<String, dynamic>.from(u as Map)))
        .toList();
  }

  Future<void> updateAdminDetails(
    String adminId, {
    String? fullName,
    bool? isActive,
  }) async {
    await ApiClient.patch(
      ApiEndpoints.adminDetail(adminId),
      body: {
        if (fullName != null) 'fullName': fullName.trim(),
        if (isActive != null) 'isActive': isActive,
      },
    );
  }

  Future<Map<String, dynamic>> getSystemSettings() =>
      _getDataMap(ApiEndpoints.adminSystemSettings);

  Future<Map<String, dynamic>> updateSystemSettings({
    bool? maintenanceBannerEnabled,
    String? maintenanceMessage,
  }) async {
    final res = await ApiClient.patch(
      ApiEndpoints.adminSystemSettings,
      body: {
        if (maintenanceBannerEnabled != null)
          'maintenanceBannerEnabled': maintenanceBannerEnabled,
        if (maintenanceMessage != null)
          'maintenanceMessage': maintenanceMessage.trim(),
      },
    );
    if (res is Map && res['data'] is Map) {
      return Map<String, dynamic>.from(res['data']);
    }
    return {};
  }

  Future<List<AdminAuditLogItem>> getAuditLogs({int limit = 50}) async {
    final data = await _getDataMap('${ApiEndpoints.adminAuditLogs}?limit=$limit');
    final items = data['items'] as List<dynamic>? ?? [];
    return items
        .map((item) => AdminAuditLogItem.fromJson(Map<String, dynamic>.from(item as Map)))
        .toList();
  }

  Future<List<AdminLoginHistoryItem>> getLoginHistory({
    int limit = 50,
    String? success,
  }) async {
    var query = 'limit=$limit';
    if (success != null && success.isNotEmpty) {
      query += '&success=${Uri.encodeComponent(success)}';
    }
    final data = await _getDataMap('${ApiEndpoints.adminLoginHistory}?$query');
    final items = data['items'] as List<dynamic>? ?? [];
    return items
        .map(
          (item) => AdminLoginHistoryItem.fromJson(
            Map<String, dynamic>.from(item as Map),
          ),
        )
        .toList();
  }

  Future<Map<String, dynamic>> getRolesMatrix() =>
      _getDataMap(ApiEndpoints.adminRoles);

  Future<Map<String, dynamic>> createAdmin({
    required String fullName,
    required String email,
    required String password,
    required String role,
    List<String>? permissions,
  }) async {
    final res = await ApiClient.post(
      ApiEndpoints.adminAdmins,
      body: {
        'fullName': fullName.trim(),
        'email': email.trim(),
        'password': password,
        'role': role,
        if (permissions != null) 'permissions': permissions,
      },
    );
    if (res is Map && res['data'] is Map) {
      return Map<String, dynamic>.from(res['data']);
    }
    return {};
  }

  Future<Map<String, dynamic>> updateAdminPermissions(
    String userId, {
    required List<String> permissions,
    bool useCustomPermissions = true,
  }) async {
    final res = await ApiClient.patch(
      ApiEndpoints.adminPermissions(userId),
      body: {
        'permissions': permissions,
        'useCustomPermissions': useCustomPermissions,
      },
    );
    if (res is Map && res['data'] is Map) {
      return Map<String, dynamic>.from(res['data']);
    }
    return {};
  }

  Future<void> updateOwnEmail(String newEmail, String currentPassword) async {
    await ApiClient.patch(
      ApiEndpoints.adminSettingsEmail,
      body: {'newEmail': newEmail, 'currentPassword': currentPassword},
    );
  }

  Future<void> updateOwnPassword(String currentPassword, String newPassword) async {
    await ApiClient.patch(
      ApiEndpoints.adminSettingsPassword,
      body: {'currentPassword': currentPassword, 'newPassword': newPassword},
    );
  }

  String _analyticsRangeQuery({
    required String preset,
    String? startDate,
    String? endDate,
    Map<String, String?> extra = const {},
  }) {
    final params = <String, String>{'preset': preset};
    if (startDate != null && startDate.isNotEmpty) {
      params['startDate'] = startDate;
    }
    if (endDate != null && endDate.isNotEmpty) {
      params['endDate'] = endDate;
    }
    extra.forEach((k, v) {
      if (v != null && v.isNotEmpty) {
        params[k] = v;
      }
    });
    return params.entries
        .map(
          (e) =>
              '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}',
        )
        .join('&');
  }

  Future<ToolAnalyticsOverview> getToolAnalyticsOverview({
    String preset = '30d',
    String? startDate,
    String? endDate,
  }) async {
    final q = _analyticsRangeQuery(
      preset: preset,
      startDate: startDate,
      endDate: endDate,
    );
    final data = await _getDataMap('${ApiEndpoints.adminAnalyticsOverview}?$q');
    return ToolAnalyticsOverview.fromJson(data);
  }

  Future<ToolUsageDistributionData> getToolUsageDistribution({
    String preset = '30d',
    String? startDate,
    String? endDate,
  }) async {
    final q = _analyticsRangeQuery(
      preset: preset,
      startDate: startDate,
      endDate: endDate,
    );
    final data =
        await _getDataMap('${ApiEndpoints.adminAnalyticsToolUsage}?$q');
    return ToolUsageDistributionData.fromJson(data);
  }

  Future<ToolTimeSpentData> getToolTimeSpent({
    String preset = '30d',
    String? startDate,
    String? endDate,
  }) async {
    final q = _analyticsRangeQuery(
      preset: preset,
      startDate: startDate,
      endDate: endDate,
    );
    final data =
        await _getDataMap('${ApiEndpoints.adminAnalyticsTimeSpent}?$q');
    return ToolTimeSpentData.fromJson(data);
  }

  Future<MostUsedToolsData> getMostUsedTools({
    String preset = '30d',
    String? startDate,
    String? endDate,
  }) async {
    final q = _analyticsRangeQuery(
      preset: preset,
      startDate: startDate,
      endDate: endDate,
    );
    final data =
        await _getDataMap('${ApiEndpoints.adminAnalyticsMostUsedTools}?$q');
    return MostUsedToolsData.fromJson(data);
  }

  Future<UsersActivityPageData> getToolAnalyticsUsers({
    String preset = '30d',
    String? startDate,
    String? endDate,
    String? search,
    String? role,
    String? tool,
    String sortBy = 'usage',
    String sortOrder = 'desc',
    int page = 1,
    int limit = 20,
  }) async {
    final q = _analyticsRangeQuery(
      preset: preset,
      startDate: startDate,
      endDate: endDate,
      extra: {
        'search': search?.trim(),
        'role': role,
        'tool': tool,
        'sortBy': sortBy,
        'sortOrder': sortOrder,
        'page': page.toString(),
        'limit': limit.toString(),
      },
    );
    final data = await _getDataMap('${ApiEndpoints.adminAnalyticsUsers}?$q');
    return UsersActivityPageData.fromJson(data);
  }

  Future<ToolAnalyticsBundleData> getToolAnalyticsBundle({
    String preset = '30d',
    String? startDate,
    String? endDate,
    String? search,
    String? role,
    String? tool,
    String sortBy = 'usage',
    String sortOrder = 'desc',
    int page = 1,
    int limit = 15,
  }) async {
    final q = _analyticsRangeQuery(
      preset: preset,
      startDate: startDate,
      endDate: endDate,
      extra: {
        'search': search?.trim(),
        'role': role,
        'tool': tool,
        'sortBy': sortBy,
        'sortOrder': sortOrder,
        'page': page.toString(),
        'limit': limit.toString(),
      },
    );
    final data = await _getDataMap('${ApiEndpoints.adminAnalyticsBundle}?$q');
    return ToolAnalyticsBundleData.fromJson(data);
  }

  Future<UserActivityDetailData> getUserActivityDetail(
    String userId, {
    String preset = '30d',
    String? startDate,
    String? endDate,
    int page = 1,
    int limit = 50,
  }) async {
    final q = _analyticsRangeQuery(
      preset: preset,
      startDate: startDate,
      endDate: endDate,
      extra: {
        'page': page.toString(),
        'limit': limit.toString(),
      },
    );
    final data = await _getDataMap(
      '${ApiEndpoints.adminAnalyticsUserDetail(userId)}?$q',
    );
    return UserActivityDetailData.fromJson(data);
  }
}

class ToolAnalyticsBundleData {
  final ToolAnalyticsOverview overview;
  final ToolUsageDistributionData distribution;
  final ToolTimeSpentData timeSpent;
  final MostUsedToolsData mostUsed;
  final UsersActivityPageData usersPage;

  const ToolAnalyticsBundleData({
    required this.overview,
    required this.distribution,
    required this.timeSpent,
    required this.mostUsed,
    required this.usersPage,
  });

  factory ToolAnalyticsBundleData.fromJson(Map<String, dynamic> json) {
    return ToolAnalyticsBundleData(
      overview: ToolAnalyticsOverview.fromJson(
        Map<String, dynamic>.from((json['overview'] as Map?) ?? const {}),
      ),
      distribution: ToolUsageDistributionData.fromJson(
        Map<String, dynamic>.from((json['distribution'] as Map?) ?? const {}),
      ),
      timeSpent: ToolTimeSpentData.fromJson(
        Map<String, dynamic>.from((json['timeSpent'] as Map?) ?? const {}),
      ),
      mostUsed: MostUsedToolsData.fromJson(
        Map<String, dynamic>.from((json['mostUsed'] as Map?) ?? const {}),
      ),
      usersPage: UsersActivityPageData.fromJson(
        Map<String, dynamic>.from((json['usersPage'] as Map?) ?? const {}),
      ),
    );
  }
}

class ToolAnalyticsRange {
  final String preset;
  final DateTime? start;
  final DateTime? end;

  const ToolAnalyticsRange({
    required this.preset,
    this.start,
    this.end,
  });

  factory ToolAnalyticsRange.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const ToolAnalyticsRange(preset: '30d');
    return ToolAnalyticsRange(
      preset: json['preset']?.toString() ?? '30d',
      start: json['start'] != null
          ? DateTime.tryParse(json['start'].toString())
          : null,
      end: json['end'] != null
          ? DateTime.tryParse(json['end'].toString())
          : null,
    );
  }
}

class ToolUsageMetric {
  final String toolId;
  final String toolName;
  final int usageCount;
  final int uniqueUsersCount;
  final int completedCount;
  final int failedCount;
  final int totalDurationSeconds;
  final DateTime? lastUsedAt;
  final double sharePercent;
  final int previousCount;
  final double? changePercent;
  final int avgDurationSeconds;

  const ToolUsageMetric({
    required this.toolId,
    required this.toolName,
    required this.usageCount,
    this.uniqueUsersCount = 0,
    this.completedCount = 0,
    this.failedCount = 0,
    required this.totalDurationSeconds,
    this.lastUsedAt,
    required this.sharePercent,
    this.previousCount = 0,
    this.changePercent,
    this.avgDurationSeconds = 0,
  });

  factory ToolUsageMetric.fromJson(Map<String, dynamic> json) {
    return ToolUsageMetric(
      toolId: json['toolId']?.toString() ?? '',
      toolName: json['toolName']?.toString() ?? 'Unknown Tool',
      usageCount: (json['usageCount'] as num?)?.toInt() ?? 0,
      uniqueUsersCount: (json['uniqueUsersCount'] as num?)?.toInt() ?? 0,
      completedCount: (json['completedCount'] as num?)?.toInt() ?? 0,
      failedCount: (json['failedCount'] as num?)?.toInt() ?? 0,
      totalDurationSeconds:
          (json['totalDurationSeconds'] as num?)?.toInt() ?? 0,
      lastUsedAt: json['lastUsedAt'] != null
          ? DateTime.tryParse(json['lastUsedAt'].toString())
          : null,
      sharePercent: (json['sharePercent'] as num?)?.toDouble() ?? 0.0,
      previousCount: (json['previousCount'] as num?)?.toInt() ?? 0,
      changePercent: (json['changePercent'] as num?)?.toDouble(),
      avgDurationSeconds: (json['avgDurationSeconds'] as num?)?.toInt() ?? 0,
    );
  }
}

class ToolTimeSeriesPoint {
  final String label;
  final int sessions;
  final int durationSeconds;

  const ToolTimeSeriesPoint({
    required this.label,
    required this.sessions,
    required this.durationSeconds,
  });

  factory ToolTimeSeriesPoint.fromJson(Map<String, dynamic> json) {
    return ToolTimeSeriesPoint(
      label: (json['date'] ?? json['month'] ?? '').toString(),
      sessions: (json['sessions'] as num?)?.toInt() ?? 0,
      durationSeconds: (json['durationSeconds'] as num?)?.toInt() ?? 0,
    );
  }
}

class ToolAnalyticsOverview {
  final ToolAnalyticsRange range;
  final DateTime? trackingStartedAt;
  final int totalRegisteredUsers;
  final int totalActiveUsers;
  final int totalToolSessions;
  final int totalTimeSpentSeconds;
  final int totalSuccessfulOperations;
  final ToolUsageMetric? mostUsedTool;
  final int totalDocumentsProcessed;
  final int totalDocumentsInVault;

  const ToolAnalyticsOverview({
    required this.range,
    this.trackingStartedAt,
    required this.totalRegisteredUsers,
    required this.totalActiveUsers,
    required this.totalToolSessions,
    required this.totalTimeSpentSeconds,
    this.totalSuccessfulOperations = 0,
    this.mostUsedTool,
    required this.totalDocumentsProcessed,
    required this.totalDocumentsInVault,
  });

  factory ToolAnalyticsOverview.fromJson(Map<String, dynamic> json) {
    final kpis = (json['kpis'] as Map<String, dynamic>?) ?? const {};
    final topRaw = kpis['mostUsedTool'] as Map<String, dynamic>?;
    final processed = (kpis['totalDocumentsProcessed'] as num?)?.toInt() ?? 0;
    return ToolAnalyticsOverview(
      range: ToolAnalyticsRange.fromJson(
        json['range'] as Map<String, dynamic>?,
      ),
      trackingStartedAt: json['trackingStartedAt'] != null
          ? DateTime.tryParse(json['trackingStartedAt'].toString())
          : null,
      totalRegisteredUsers:
          (kpis['totalRegisteredUsers'] as num?)?.toInt() ?? 0,
      totalActiveUsers: (kpis['totalActiveUsers'] as num?)?.toInt() ?? 0,
      totalToolSessions: (kpis['totalToolSessions'] as num?)?.toInt() ?? 0,
      totalTimeSpentSeconds:
          (kpis['totalTimeSpentSeconds'] as num?)?.toInt() ?? 0,
      totalSuccessfulOperations:
          (kpis['totalSuccessfulOperations'] as num?)?.toInt() ?? processed,
      mostUsedTool:
          topRaw != null ? ToolUsageMetric.fromJson(topRaw) : null,
      totalDocumentsProcessed: processed,
      totalDocumentsInVault:
          (kpis['totalDocumentsInVault'] as num?)?.toInt() ?? 0,
    );
  }
}

class ToolUsageDistributionData {
  final ToolAnalyticsRange range;
  final DateTime? trackingStartedAt;
  final int totalSessions;
  final int previousTotalSessions;
  final List<ToolUsageMetric> tools;

  const ToolUsageDistributionData({
    required this.range,
    this.trackingStartedAt,
    required this.totalSessions,
    required this.previousTotalSessions,
    required this.tools,
  });

  factory ToolUsageDistributionData.fromJson(Map<String, dynamic> json) {
    final list = (json['tools'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((e) => ToolUsageMetric.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    return ToolUsageDistributionData(
      range: ToolAnalyticsRange.fromJson(
        json['range'] as Map<String, dynamic>?,
      ),
      trackingStartedAt: json['trackingStartedAt'] != null
          ? DateTime.tryParse(json['trackingStartedAt'].toString())
          : null,
      totalSessions: (json['totalSessions'] as num?)?.toInt() ?? 0,
      previousTotalSessions:
          (json['previousTotalSessions'] as num?)?.toInt() ?? 0,
      tools: list,
    );
  }
}

class ToolTimeSpentData {
  final ToolAnalyticsRange range;
  final int totalTimeSpentSeconds;
  final int totalSessions;
  final List<ToolUsageMetric> tools;
  final List<ToolTimeSeriesPoint> dailyTrends;
  final List<ToolTimeSeriesPoint> monthlyTrends;

  const ToolTimeSpentData({
    required this.range,
    required this.totalTimeSpentSeconds,
    required this.totalSessions,
    required this.tools,
    required this.dailyTrends,
    required this.monthlyTrends,
  });

  factory ToolTimeSpentData.fromJson(Map<String, dynamic> json) {
    return ToolTimeSpentData(
      range: ToolAnalyticsRange.fromJson(
        json['range'] as Map<String, dynamic>?,
      ),
      totalTimeSpentSeconds:
          (json['totalTimeSpentSeconds'] as num?)?.toInt() ?? 0,
      totalSessions: (json['totalSessions'] as num?)?.toInt() ?? 0,
      tools: (json['tools'] as List<dynamic>? ?? [])
          .whereType<Map>()
          .map((e) => ToolUsageMetric.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      dailyTrends: (json['dailyTrends'] as List<dynamic>? ?? [])
          .whereType<Map>()
          .map(
            (e) => ToolTimeSeriesPoint.fromJson(Map<String, dynamic>.from(e)),
          )
          .toList(),
      monthlyTrends: (json['monthlyTrends'] as List<dynamic>? ?? [])
          .whereType<Map>()
          .map(
            (e) => ToolTimeSeriesPoint.fromJson(Map<String, dynamic>.from(e)),
          )
          .toList(),
    );
  }
}

class MostUsedToolsData {
  final ToolAnalyticsRange range;
  final int totalSessions;
  final int totalTimeSpentSeconds;
  final ToolUsageMetric? mostUsed;
  final ToolUsageMetric? secondMostUsed;
  final ToolUsageMetric? thirdMostUsed;
  final ToolUsageMetric? leastUsed;
  final List<ToolUsageMetric> top5Tools;
  final List<ToolUsageMetric> tools;

  const MostUsedToolsData({
    required this.range,
    required this.totalSessions,
    required this.totalTimeSpentSeconds,
    this.mostUsed,
    this.secondMostUsed,
    this.thirdMostUsed,
    this.leastUsed,
    this.top5Tools = const [],
    required this.tools,
  });

  factory MostUsedToolsData.fromJson(Map<String, dynamic> json) {
    ToolUsageMetric? parseOpt(dynamic raw) => raw is Map
        ? ToolUsageMetric.fromJson(Map<String, dynamic>.from(raw))
        : null;
    final parsedTools = (json['tools'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((e) => ToolUsageMetric.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    final parsedTop5 = (json['top5Tools'] as List<dynamic>?)
            ?.whereType<Map>()
            .map((e) => ToolUsageMetric.fromJson(Map<String, dynamic>.from(e)))
            .toList() ??
        parsedTools.take(5).toList();
    return MostUsedToolsData(
      range: ToolAnalyticsRange.fromJson(
        json['range'] as Map<String, dynamic>?,
      ),
      totalSessions: (json['totalSessions'] as num?)?.toInt() ?? 0,
      totalTimeSpentSeconds:
          (json['totalTimeSpentSeconds'] as num?)?.toInt() ?? 0,
      mostUsed: parseOpt(json['mostUsed']),
      secondMostUsed: parseOpt(json['secondMostUsed']),
      thirdMostUsed: parseOpt(json['thirdMostUsed']),
      leastUsed: parseOpt(json['leastUsed']),
      top5Tools: parsedTop5,
      tools: parsedTools,
    );
  }
}

class UserActivityRow {
  final String userId;
  final String fullName;
  final String email;
  final String role;
  final bool isActive;
  final String? mostUsedTool;
  final int totalSessions;
  final int totalTimeSpentSeconds;
  final DateTime? lastActiveAt;
  final DateTime? createdAt;

  const UserActivityRow({
    required this.userId,
    required this.fullName,
    required this.email,
    required this.role,
    required this.isActive,
    this.mostUsedTool,
    required this.totalSessions,
    required this.totalTimeSpentSeconds,
    this.lastActiveAt,
    this.createdAt,
  });

  factory UserActivityRow.fromJson(Map<String, dynamic> json) {
    return UserActivityRow(
      userId: json['userId']?.toString() ?? '',
      fullName: json['fullName']?.toString() ?? 'Unknown User',
      email: json['email']?.toString() ?? '',
      role: json['role']?.toString() ?? 'USER',
      isActive: json['isActive'] as bool? ?? true,
      mostUsedTool: json['mostUsedTool']?.toString(),
      totalSessions: (json['totalSessions'] as num?)?.toInt() ?? 0,
      totalTimeSpentSeconds:
          (json['totalTimeSpentSeconds'] as num?)?.toInt() ?? 0,
      lastActiveAt: json['lastActiveAt'] != null
          ? DateTime.tryParse(json['lastActiveAt'].toString())
          : null,
      createdAt: json['createdAt'] != null
          ? DateTime.tryParse(json['createdAt'].toString())
          : null,
    );
  }
}

class UsersActivityPageData {
  final List<String> availableTools;
  final List<UserActivityRow> items;
  final int page;
  final int limit;
  final int total;
  final int totalPages;

  const UsersActivityPageData({
    required this.availableTools,
    required this.items,
    required this.page,
    required this.limit,
    required this.total,
    required this.totalPages,
  });

  factory UsersActivityPageData.fromJson(Map<String, dynamic> json) {
    final p = (json['pagination'] as Map<String, dynamic>?) ?? const {};
    return UsersActivityPageData(
      availableTools: (json['availableTools'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .toList(),
      items: (json['items'] as List<dynamic>? ?? [])
          .whereType<Map>()
          .map((e) => UserActivityRow.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      page: (p['page'] as num?)?.toInt() ?? 1,
      limit: (p['limit'] as num?)?.toInt() ?? 20,
      total: (p['total'] as num?)?.toInt() ?? 0,
      totalPages: (p['totalPages'] as num?)?.toInt() ?? 1,
    );
  }
}

class UserToolBreakdownItem {
  final String toolId;
  final String toolName;
  final int sessions;
  final int totalTimeSpentSeconds;
  final int avgDurationSeconds;
  final DateTime? lastUsedAt;
  final int completedCount;
  final int failedCount;

  const UserToolBreakdownItem({
    required this.toolId,
    required this.toolName,
    required this.sessions,
    required this.totalTimeSpentSeconds,
    required this.avgDurationSeconds,
    this.lastUsedAt,
    required this.completedCount,
    required this.failedCount,
  });

  factory UserToolBreakdownItem.fromJson(Map<String, dynamic> json) {
    return UserToolBreakdownItem(
      toolId: json['toolId']?.toString() ?? '',
      toolName: json['toolName']?.toString() ?? '',
      sessions: (json['sessions'] as num?)?.toInt() ?? 0,
      totalTimeSpentSeconds:
          (json['totalTimeSpentSeconds'] as num?)?.toInt() ?? 0,
      avgDurationSeconds: (json['avgDurationSeconds'] as num?)?.toInt() ?? 0,
      lastUsedAt: json['lastUsedAt'] != null
          ? DateTime.tryParse(json['lastUsedAt'].toString())
          : null,
      completedCount: (json['completedCount'] as num?)?.toInt() ?? 0,
      failedCount: (json['failedCount'] as num?)?.toInt() ?? 0,
    );
  }
}

class UserActivitySessionItem {
  final String id;
  final String sessionId;
  final String toolId;
  final String toolName;
  final DateTime startedAt;
  final DateTime? endedAt;
  final int durationSeconds;
  final String status;
  final String? operationResult;

  const UserActivitySessionItem({
    required this.id,
    required this.sessionId,
    required this.toolId,
    required this.toolName,
    required this.startedAt,
    this.endedAt,
    required this.durationSeconds,
    required this.status,
    this.operationResult,
  });

  factory UserActivitySessionItem.fromJson(Map<String, dynamic> json) {
    return UserActivitySessionItem(
      id: json['id']?.toString() ?? '',
      sessionId: json['sessionId']?.toString() ?? '',
      toolId: json['toolId']?.toString() ?? '',
      toolName: json['toolName']?.toString() ?? '',
      startedAt: DateTime.tryParse(json['startedAt']?.toString() ?? '') ??
          DateTime.now(),
      endedAt: json['endedAt'] != null
          ? DateTime.tryParse(json['endedAt'].toString())
          : null,
      durationSeconds: (json['durationSeconds'] as num?)?.toInt() ?? 0,
      status: json['status']?.toString() ?? 'COMPLETED',
      operationResult: json['operationResult']?.toString(),
    );
  }
}

class UserActivityDetailData {
  final ToolAnalyticsRange range;
  final String userId;
  final String fullName;
  final String email;
  final String role;
  final bool isActive;
  final DateTime? registrationDate;
  final int totalToolsUsed;
  final int totalSessions;
  final int totalTimeSpentSeconds;
  final String? mostUsedTool;
  final DateTime? lastActiveAt;
  final List<UserToolBreakdownItem> toolBreakdown;
  final List<UserActivitySessionItem> recentActivity;
  final int page;
  final int limit;
  final int total;
  final int totalPages;

  const UserActivityDetailData({
    required this.range,
    required this.userId,
    required this.fullName,
    required this.email,
    required this.role,
    required this.isActive,
    this.registrationDate,
    required this.totalToolsUsed,
    required this.totalSessions,
    required this.totalTimeSpentSeconds,
    this.mostUsedTool,
    this.lastActiveAt,
    required this.toolBreakdown,
    required this.recentActivity,
    required this.page,
    required this.limit,
    required this.total,
    required this.totalPages,
  });

  factory UserActivityDetailData.fromJson(Map<String, dynamic> json) {
    final user = (json['user'] as Map<String, dynamic>?) ?? const {};
    final summary = (json['summary'] as Map<String, dynamic>?) ?? const {};
    final p = (json['pagination'] as Map<String, dynamic>?) ?? const {};
    return UserActivityDetailData(
      range: ToolAnalyticsRange.fromJson(
        json['range'] as Map<String, dynamic>?,
      ),
      userId: user['id']?.toString() ?? '',
      fullName: user['fullName']?.toString() ?? 'Unknown User',
      email: user['email']?.toString() ?? '',
      role: user['role']?.toString() ?? 'USER',
      isActive: user['isActive'] as bool? ?? true,
      registrationDate: user['registrationDate'] != null
          ? DateTime.tryParse(user['registrationDate'].toString())
          : null,
      totalToolsUsed: (summary['totalToolsUsed'] as num?)?.toInt() ?? 0,
      totalSessions: (summary['totalSessions'] as num?)?.toInt() ?? 0,
      totalTimeSpentSeconds:
          (summary['totalTimeSpentSeconds'] as num?)?.toInt() ?? 0,
      mostUsedTool: summary['mostUsedTool']?.toString(),
      lastActiveAt: summary['lastActiveAt'] != null
          ? DateTime.tryParse(summary['lastActiveAt'].toString())
          : null,
      toolBreakdown: (json['toolBreakdown'] as List<dynamic>? ?? [])
          .whereType<Map>()
          .map(
            (e) =>
                UserToolBreakdownItem.fromJson(Map<String, dynamic>.from(e)),
          )
          .toList(),
      recentActivity: (json['recentActivity'] as List<dynamic>? ?? [])
          .whereType<Map>()
          .map(
            (e) =>
                UserActivitySessionItem.fromJson(Map<String, dynamic>.from(e)),
          )
          .toList(),
      page: (p['page'] as num?)?.toInt() ?? 1,
      limit: (p['limit'] as num?)?.toInt() ?? 50,
      total: (p['total'] as num?)?.toInt() ?? 0,
      totalPages: (p['totalPages'] as num?)?.toInt() ?? 1,
    );
  }
}
