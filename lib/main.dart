import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'firebase_options.dart';
import 'utils/theme.dart';
import 'utils/navigation.dart';
import 'providers/auth_provider.dart';
import 'screens/auth/login_screen.dart';
import 'screens/main_navigation.dart';

import 'services/firestore_service.dart';
import 'services/chat_service.dart';
import 'services/status_service.dart';
import 'services/notification_service.dart';
import 'services/cloudinary_service.dart';
import 'services/call_service.dart';
import 'services/presence_service.dart';
import 'services/typing_service.dart';
import 'services/version_service.dart';
import 'services/call_manager.dart';
import 'services/connection_service.dart';
import 'screens/settings/force_update_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize .env
  try {
    await dotenv.load(fileName: ".env");
  } catch (e) {
    debugPrint(
      "Warning: .env file not found. Ensure it exists in the root directory.",
    );
  }

  final platform = kIsWeb ? 'WEB' : 'NATIVE';
  print("[STARTUP_TRACE_1] [$platform] Firebase.initializeApp() STARTING | projectId=${DefaultFirebaseOptions.currentPlatform.projectId} | databaseURL=${DefaultFirebaseOptions.currentPlatform.databaseURL}");
  // Initialize Firebase
  debugPrint("[PERF_PROFILE] START: Firebase initialization");
  final firebaseSw = Stopwatch()..start();
  try {
    await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
    print("[STARTUP_TRACE_1] [$platform] Firebase.initializeApp() SUCCESS");
  } catch (e) {
    print("[STARTUP_TRACE_1] [$platform] Firebase.initializeApp() FAILED: $e");
  }
  firebaseSw.stop();
  debugPrint("[PERF_PROFILE] END: Firebase initialization");
  debugPrint("[PERF_PROFILE] Duration: ${firebaseSw.elapsedMilliseconds} ms");

  // RUN PRODUCTION SCHEMA AUDIT
  // SchemaVerifier.runFullAudit();

  print("[STARTUP_TRACE_10] [$platform] NotificationService.initialize() STARTING");
  // Initialize Notifications
  final notificationService = NotificationService();
  try {
    await notificationService.initialize();
    print("[STARTUP_TRACE_10] [$platform] NotificationService.initialize() SUCCESS");
  } catch (e) {
    print("[STARTUP_TRACE_10] [$platform] NotificationService.initialize() FAILED: $e");
  }

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AuthProvider()),
        ChangeNotifierProvider(create: (_) => VersionService()..initialize()),
        ChangeNotifierProvider.value(value: CallManager.instance),
        Provider(create: (_) => FirestoreService()),
        Provider(create: (_) => ConnectionService()),
        Provider(create: (_) => ChatService()),
        Provider(create: (_) => StatusService()),
        Provider(create: (_) => CloudinaryService()),
        Provider(create: (_) => CallService()),
        Provider(create: (_) => PresenceService()),
        Provider(create: (_) => TypingService()),
        Provider.value(value: notificationService),
      ],
      child: const MyApp(),
    ),
  );
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    // Only rebuild MaterialApp when theme mode changes, not on every AuthProvider notification
    final themeModeStr = context.select<AuthProvider, String>(
      (auth) => auth.appUser?.themeMode ?? 'light',
    );
    final isDark = themeModeStr == 'dark';

    // Defer system UI style update to avoid platform channel call in build()
    WidgetsBinding.instance.addPostFrameCallback((_) {
      SystemChrome.setSystemUIOverlayStyle(
        SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
          statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
          systemNavigationBarColor: isDark ? const Color(0xFF0D1117) : const Color(0xFFF8FEFF),
          systemNavigationBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
        ),
      );
    });

    return MaterialApp(
      title: 'Aqua chat',
      navigatorKey: navigatorKey,
      navigatorObservers: [CallNavigatorObserver()],
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: isDark ? ThemeMode.dark : ThemeMode.light,
      home: const AuthWrapper(),
    );
  }
}

class AuthWrapper extends StatelessWidget {
  const AuthWrapper({super.key});

  @override
  Widget build(BuildContext context) {
    final versionService = Provider.of<VersionService>(context);
    if (versionService.isForceUpdateRequired) {
      return const ForceUpdateScreen();
    }

    final authProvider = Provider.of<AuthProvider>(context);

    if (authProvider.isAuthenticated) {
      return const MainNavigation();
    } else {
      return const LoginScreen();
    }
  }
}
