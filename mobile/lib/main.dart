import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app.dart';
import 'core/constants/app_colors.dart';
import 'core/services/external_pdf_intent_service.dart';
import 'core/storage/preference_storage.dart';
import 'features/notifications/services/notification_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize external PDF intent bridge (Open With / Share Sheet)
  try {
    await ExternalPdfIntentService.instance.initialize();
  } catch (_) {}

  // Initialize background notification handling
  try {
    await NotificationService.initialize();
  } catch (_) {}

  // Enforce permanent Light Mode styling across the application
  const Locale defaultFallbackLocale = Locale('en');
  Locale initialLocale = defaultFallbackLocale;
  try {
    final langCode = await PreferenceStorage.getLanguageCode();
    initialLocale = Locale(langCode);
  } catch (_) {}

  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
      systemNavigationBarColor: AppColors.surfaceWhite,
      systemNavigationBarIconBrightness: Brightness.dark,
    ),
  );

  runApp(
    VertexDocsApp(
      initialLocale: initialLocale,
    ),
  );
}
