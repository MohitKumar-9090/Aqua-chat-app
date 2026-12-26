import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:firebase_core/firebase_core.dart';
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
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
  } catch (_) {
    runApp(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: Text('Unable to start Aqua Chat. Please restart the app.'),
          ),
        ),
      ),
    );
    return;
  }
  final notificationService = NotificationService();
  final authProvider = AuthProvider(autoInitialize: false);
  await authProvider.initialize();
  notificationService.initialize().catchError((Object _) {});

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: authProvider),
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
    final isDark = themeModeStr == 'system'
        ? MediaQuery.platformBrightnessOf(context) == Brightness.dark
        : themeModeStr == 'dark';

    // Defer system UI style update to avoid platform channel call in build()
    WidgetsBinding.instance.addPostFrameCallback((_) {
      SystemChrome.setSystemUIOverlayStyle(
        SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
          statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
          systemNavigationBarColor: isDark
              ? const Color(0xFF0D1117)
              : const Color(0xFFF8FEFF),
          systemNavigationBarIconBrightness: isDark
              ? Brightness.light
              : Brightness.dark,
        ),
      );
    });

    return MaterialApp(
      title: 'Aqua Chat',
      navigatorKey: navigatorKey,
      navigatorObservers: [CallNavigatorObserver()],
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: themeModeStr == 'system'
          ? ThemeMode.system
          : isDark
          ? ThemeMode.dark
          : ThemeMode.light,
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

    // Wait for initial Firebase auth session restoration check to avoid premature login navigation
    if (!authProvider.isInitialized || authProvider.isRestoring) {
      return Scaffold(
        backgroundColor: const Color(0xFF0F1E26),
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Image.asset('assets/icon/app_icon.png', width: 80, height: 80),
              const SizedBox(height: 24),
              const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: Color(0xFF00A884),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (authProvider.isAuthenticated) {
      return const MainNavigation();
    } else {
      return const LoginScreen();
    }
  }
}
