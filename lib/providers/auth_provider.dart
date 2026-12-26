import 'package:aquachat_flutter/utils/logger.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/auth_service.dart';
import '../services/firestore_service.dart';
import '../services/presence_service.dart';
import '../services/notification_service.dart';
import '../models/user_model.dart';

class AuthProvider with ChangeNotifier, WidgetsBindingObserver {
  final AuthService _authService = AuthService();
  final FirestoreService _firestoreService = FirestoreService();

  User? _firebaseUser;
  AppUser? _appUser;
  bool _isLoading = false;
  bool _isInitialized = false;
  bool _isRestoring = true;
  bool _isExplicitSignOut = false;
  StreamSubscription<AppUser?>? _userSubscription;
  StreamSubscription<User?>? _authStreamSubscription;

  User? get firebaseUser => _firebaseUser;
  AppUser? get appUser => _appUser;
  bool get isLoading => _isLoading;
  bool get isInitialized => _isInitialized;
  bool get isRestoring => _isRestoring;
  bool get isAuthenticated => _firebaseUser != null;

  AuthProvider({bool autoInitialize = true}) {
    final platform = kIsWeb ? 'WEB' : 'NATIVE';
    WidgetsBinding.instance.addObserver(this);
    AppLogger.debug("[STARTUP_TRACE_3] [$platform] AuthProvider created | autoInitialize=$autoInitialize");
    if (autoInitialize) {
      initialize();
    }
  }

  Future<void> initialize() async {
    if (_isInitialized) return;
    final platform = kIsWeb ? 'WEB' : 'NATIVE';
    AppLogger.debug("[STARTUP_TRACE_3] [$platform] AuthProvider initialize() starting session restoration");
    AppLogger.debug("[DIAG] [${DateTime.now().toIso8601String()}] AUTH_INITIALIZATION_STARTED | app=${Firebase.app().name} | projectId=${Firebase.app().options.projectId}");

    // 1. Check synchronous currentUser immediately
    User? initialUser = FirebaseAuth.instance.currentUser;
    AppLogger.debug("[DIAG] [${DateTime.now().toIso8601String()}] CURRENT_USER_CHECK | at=AuthProvider.initialize_entry | uid=${initialUser?.uid} | app=${Firebase.app().name} | projectId=${Firebase.app().options.projectId} | providers=${initialUser?.providerData.map((p) => p.providerId).toList()} | authenticated=${initialUser != null}");

    // Immediately start listening to continuous auth changes
    _startAuthListener();

    if (initialUser != null) {
      _firebaseUser = initialUser;
      _isRestoring = false;
      _isInitialized = true;
      _isExplicitSignOut = false;
      await _persistSessionUid(initialUser.uid);
      await _loadCachedUser(initialUser.uid);
      _subscribeToUserStream(initialUser.uid);
      AppLogger.debug("[DIAG] [${DateTime.now().toIso8601String()}] AUTH_RESTORATION_COMPLETED | restored=true | uid=${initialUser.uid} | app=${Firebase.app().name} | projectId=${Firebase.app().options.projectId} | providers=${initialUser.providerData.map((p) => p.providerId).toList()} | state=authenticated");
      AppLogger.debug("[STARTUP_TRACE_3] [$platform] AuthProvider session restored immediately | uid=${initialUser.uid}");
      notifyListeners();
      return;
    }

    // 2. If initialUser is null, allow the native token restoration stream to emit within grace window
    try {
      initialUser = await _authService.user
          .where((u) => u != null)
          .first
          .timeout(const Duration(milliseconds: 1500));
    } catch (_) {
      // Timeout: double check current user instance
      initialUser = FirebaseAuth.instance.currentUser;
    }

    if (initialUser != null) {
      _firebaseUser = initialUser;
      _isRestoring = false;
      _isInitialized = true;
      _isExplicitSignOut = false;
      await _persistSessionUid(initialUser.uid);
      await _loadCachedUser(initialUser.uid);
      _subscribeToUserStream(initialUser.uid);
      AppLogger.debug("[DIAG] [${DateTime.now().toIso8601String()}] AUTH_RESTORATION_COMPLETED | restored=true | uid=${initialUser.uid} | app=${Firebase.app().name} | projectId=${Firebase.app().options.projectId} | providers=${initialUser.providerData.map((p) => p.providerId).toList()} | state=authenticated");
      AppLogger.debug("[STARTUP_TRACE_3] [$platform] AuthProvider session restored via stream | uid=${initialUser.uid}");
    } else {
      _firebaseUser = null;
      _appUser = null;
      _isRestoring = false;
      _isInitialized = true;
      AppLogger.debug("[DIAG] [${DateTime.now().toIso8601String()}] AUTH_RESTORATION_COMPLETED | restored=false | uid=null | app=${Firebase.app().name} | projectId=${Firebase.app().options.projectId} | providers=[] | state=unauthenticated");
      AppLogger.debug("[STARTUP_TRACE_3] [$platform] AuthProvider initialized with unauthenticated state");
    }
    notifyListeners();
  }

  void _startAuthListener() {
    _authStreamSubscription?.cancel();
    _authStreamSubscription = _authService.user.listen(
      (user) {
        _onAuthStateChanged(user);
      },
      onError: (err) {
        AppLogger.debug("[STARTUP_TRACE_3] [AUTH_STREAM_ERROR] AuthProvider authStateChanges ERROR: $err");
      },
    );
  }

  Future<void> _persistSessionUid(String uid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('current_session_uid', uid);
    } catch (e) {
      AppLogger.debug("Error persisting session uid: $e");
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    AppLogger.debug("[DIAG] [${DateTime.now().toIso8601String()}] APP_LIFECYCLE_CHANGED | state=$state | currentUser=${FirebaseAuth.instance.currentUser?.uid}");
    if (state == AppLifecycleState.resumed) {
      final currentUser = FirebaseAuth.instance.currentUser;
      if (currentUser != null) {
        if (_firebaseUser == null || _firebaseUser!.uid != currentUser.uid) {
          _firebaseUser = currentUser;
          _subscribeToUserStream(currentUser.uid);
          notifyListeners();
        } else if (_userSubscription == null) {
          _subscribeToUserStream(currentUser.uid);
        }
      }
    }
  }

  void _subscribeToUserStream(String uid) {
    final platform = kIsWeb ? 'WEB' : 'NATIVE';
    _userSubscription?.cancel();
    AppLogger.debug("[STARTUP_TRACE_4] [$platform] Subscribing to getUserStream for uid=$uid");
    _userSubscription = _firestoreService.getUserStream(uid).listen(
      (updatedUser) {
        if (updatedUser != null) {
          _appUser = updatedUser;
          _isLoading = false;
          notifyListeners();
          _cacheUser(updatedUser);
        } else {
          _isLoading = false;
          notifyListeners();
        }
      },
      onError: (err) {
        AppLogger.debug("[STARTUP_TRACE_4] [$platform] getUserStream ERROR: $err");
        _isLoading = false;
        notifyListeners();
      },
    );
  }

  Future<void> _loadCachedUser(String uid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final userJson = prefs.getString('cached_user_$uid');
      if (userJson != null) {
        final Map<String, dynamic> userMap = jsonDecode(userJson);
        if (_appUser == null || _appUser!.uid != uid || _appUser!.displayName == 'User') {
          _appUser = AppUser.fromMap(userMap, uid);
          _isLoading = false;
          notifyListeners();
        }
      }
    } catch (e) {
      AppLogger.debug("Error loading cached user: $e");
    }
  }

  Future<void> _cacheUser(AppUser user) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final map = <String, dynamic>{};
      user.toMap().forEach((key, value) {
        if (value is Timestamp) {
          map[key] = value.millisecondsSinceEpoch;
        } else if (value is DateTime) {
          map[key] = value.millisecondsSinceEpoch;
        } else if (value is FieldValue || (value != null && value.toString().contains('FieldValue'))) {
          map[key] = DateTime.now().millisecondsSinceEpoch;
        } else if (value != null && value.runtimeType.toString().contains('Timestamp')) {
          try {
            map[key] = (value as dynamic).millisecondsSinceEpoch;
          } catch (_) {
            map[key] = DateTime.now().millisecondsSinceEpoch;
          }
        } else {
          map[key] = value;
        }
      });
      await prefs.setString('cached_user_${user.uid}', jsonEncode(map));
    } catch (e) {
      AppLogger.debug("Error caching user: $e");
    }
  }

  void _onAuthStateChanged(User? user) {
    final platform = kIsWeb ? 'WEB' : 'NATIVE';
    AppLogger.debug("[DIAG] [${DateTime.now().toIso8601String()}] AUTH_STATE_CHANGED | user=${user?.uid} | app=${Firebase.app().name} | projectId=${Firebase.app().options.projectId} | providers=${user?.providerData.map((p) => p.providerId).toList()} | authenticated=${user != null}");
    AppLogger.debug("[STARTUP_TRACE_3] [$platform] AuthProvider authStateChanges event | authenticated=${user != null} | uid=${user?.uid}");

    if (user != null) {
      _firebaseUser = user;
      _isRestoring = false;
      _isInitialized = true;
      _isExplicitSignOut = false;
      _persistSessionUid(user.uid);

      if (_appUser == null || _appUser!.uid != user.uid) {
        _appUser = AppUser(
          uid: user.uid,
          email: user.email ?? '',
          displayName: user.displayName ?? 'User',
          photoUrl: user.photoURL,
          isOnline: true,
          presenceStatus: 'online',
        );
        notifyListeners();
        _loadCachedUser(user.uid);
      }

      _subscribeToUserStream(user.uid);
      notifyListeners();
    } else {
      // If we haven't finished the startup initialization window, ignore initial null
      if (!_isInitialized) {
        AppLogger.debug("[STARTUP_TRACE_2] [$platform] AuthProvider deferring initial null event during startup restoration");
        return;
      }

      if (_isExplicitSignOut) {
        AppLogger.debug("[STARTUP_TRACE_2] [$platform] AuthProvider explicit sign-out confirmed");
        _firebaseUser = null;
        _appUser = null;
        _isRestoring = false;
        _isInitialized = true;
        _userSubscription?.cancel();
        _userSubscription = null;
        notifyListeners();
        return;
      }

      // If not explicit sign-out, verify synchronous currentUser to prevent transient dropouts
      final currentAuthUser = FirebaseAuth.instance.currentUser;
      if (currentAuthUser != null) {
        AppLogger.debug("[STARTUP_TRACE_2] [$platform] AuthProvider ignoring transient null authState - currentUser is active: ${currentAuthUser.uid}");
        _firebaseUser = currentAuthUser;
        _isRestoring = false;
        _isInitialized = true;
        _subscribeToUserStream(currentAuthUser.uid);
        notifyListeners();
      } else {
        AppLogger.debug("[STARTUP_TRACE_2] [$platform] AuthProvider user confirmed null (unauthenticated)");
        _firebaseUser = null;
        _appUser = null;
        _isRestoring = false;
        _isInitialized = true;
        _userSubscription?.cancel();
        _userSubscription = null;
        notifyListeners();
      }
    }
  }

  Future<String?> login(String email, String password) async {
    try {
      _setLoading(true);
      final cred = await _authService.signInWithEmail(email, password);
      _setLoading(false);
      if (cred != null && cred.user != null) {
        final user = cred.user!;
        AppLogger.debug("[DIAG] [${DateTime.now().toIso8601String()}] CURRENT_USER_CHECK | at=login_success | uid=${user.uid} | app=${Firebase.app().name} | projectId=${Firebase.app().options.projectId} | providers=${user.providerData.map((p) => p.providerId).toList()} | state=authenticated");
        await _persistSessionUid(user.uid);
        _firebaseUser = user;
        _isRestoring = false;
        _isInitialized = true;
        _isExplicitSignOut = false;
        if (_appUser == null || _appUser!.uid != user.uid) {
          _appUser = AppUser(
            uid: user.uid,
            email: user.email ?? '',
            displayName: user.displayName ?? 'User',
            photoUrl: user.photoURL,
            isOnline: true,
            presenceStatus: 'online',
          );
          await _loadCachedUser(user.uid);
        }
        _subscribeToUserStream(user.uid);
        notifyListeners();
      }
      return null;
    } on FirebaseAuthException catch (e) {
      _setLoading(false);
      return e.message;
    } catch (e) {
      _setLoading(false);
      return e.toString();
    }
  }

  Future<String?> loginWithGoogle() async {
    try {
      _setLoading(true);
      UserCredential? result = await _authService.signInWithGoogle();
      _setLoading(false);
      if (result != null && result.user != null) {
        final user = result.user!;
        AppLogger.debug("[DIAG] [${DateTime.now().toIso8601String()}] CURRENT_USER_CHECK | at=google_login_success | uid=${user.uid} | app=${Firebase.app().name} | projectId=${Firebase.app().options.projectId} | providers=${user.providerData.map((p) => p.providerId).toList()} | state=authenticated");
        await _persistSessionUid(user.uid);
        _firebaseUser = user;
        _isRestoring = false;
        _isInitialized = true;
        _isExplicitSignOut = false;
        if (_appUser == null || _appUser!.uid != user.uid) {
          _appUser = AppUser(
            uid: user.uid,
            email: user.email ?? '',
            displayName: user.displayName ?? 'User',
            photoUrl: user.photoURL,
            isOnline: true,
            presenceStatus: 'online',
          );
          await _loadCachedUser(user.uid);
        }
        _subscribeToUserStream(user.uid);
        notifyListeners();

        unawaited(() async {
          try {
            AppUser? existing = await _firestoreService.getUserData(user.uid);
            if (existing == null) {
              AppUser newUser = AppUser(
                uid: user.uid,
                email: user.email ?? '',
                displayName: user.displayName ?? 'User',
                photoUrl: user.photoURL,
              );
              await _firestoreService.saveUserData(newUser);
            }
          } catch (e) {
            AppLogger.debug("Error checking/saving user in background: $e");
          }
        }());
      }
      return null;
    } on FirebaseAuthException catch (e) {
      _setLoading(false);
      return e.message;
    } catch (e) {
      _setLoading(false);
      return e.toString();
    }
  }

  Future<String?> sendPasswordReset(String email) async {
    try {
      await _authService.sendPasswordResetEmail(email);
      return null;
    } on FirebaseAuthException catch (e) {
      return e.message;
    } catch (e) {
      return e.toString();
    }
  }

  Future<String?> signup({
    required String email,
    required String password,
    required String fullName,
    required String username,
  }) async {
    try {
      _setLoading(true);
      UserCredential? result = await _authService.registerWithEmail(
        email,
        password,
      );
      if (result != null && result.user != null) {
        final user = result.user!;
        AppLogger.debug("[DIAG] [${DateTime.now().toIso8601String()}] CURRENT_USER_CHECK | at=signup_success | uid=${user.uid} | app=${Firebase.app().name} | projectId=${Firebase.app().options.projectId} | providers=${user.providerData.map((p) => p.providerId).toList()} | state=authenticated");
        await _persistSessionUid(user.uid);
        _firebaseUser = user;
        _isRestoring = false;
        _isInitialized = true;
        _isExplicitSignOut = false;
        AppUser newUser = AppUser(
          uid: user.uid,
          email: email,
          displayName: fullName,
          username: username,
        );
        await _firestoreService.saveUserData(newUser);
        _appUser = newUser;
        _subscribeToUserStream(user.uid);
        notifyListeners();
      }
      _setLoading(false);
      return null;
    } on FirebaseAuthException catch (e) {
      _setLoading(false);
      return e.message;
    } catch (e) {
      _setLoading(false);
      return e.toString();
    }
  }

  Future<void> logout() async {
    final uid = _firebaseUser?.uid;
    AppLogger.debug("[DIAG] [${DateTime.now().toIso8601String()}] SIGN_OUT_CALLED | caller=AuthProvider.logout | uid=$uid | app=${Firebase.app().name} | projectId=${Firebase.app().options.projectId} | providers=${_firebaseUser?.providerData.map((p) => p.providerId).toList()} | state=unauthenticated");
    _isExplicitSignOut = true;
    _firebaseUser = null;
    _appUser = null;
    _userSubscription?.cancel();
    _userSubscription = null;
    _isInitialized = true;
    _isRestoring = false;
    notifyListeners();

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('current_session_uid');
      if (uid != null) {
        await prefs.remove('cached_user_$uid');
      }
    } catch (_) {}

    if (uid != null) {
      try {
        final token = await NotificationService().getToken();
        if (token != null) {
          await _firestoreService.removeFCMToken(uid, token);
        }
      } catch (e) {
        AppLogger.debug("Error removing FCM token on logout: $e");
      }
      try {
        final presenceService = PresenceService();
        await presenceService.setOffline(uid);
        await presenceService.cancelOnDisconnect(uid);
      } catch (e) {
        AppLogger.debug("Error updating presence on logout: $e");
      }
    }

    try {
      await _authService.signOut();
    } catch (e) {
      AppLogger.debug("Error during signOut: $e");
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _userSubscription?.cancel();
    _authStreamSubscription?.cancel();
    super.dispose();
  }

  void _setLoading(bool value) {
    _isLoading = value;
    notifyListeners();
  }
}
