import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/auth_service.dart';
import '../services/firestore_service.dart';
import '../services/presence_service.dart';
import '../services/notification_service.dart';
import '../models/user_model.dart';

class AuthProvider with ChangeNotifier {
  final AuthService _authService = AuthService();
  final FirestoreService _firestoreService = FirestoreService();

  User? _firebaseUser;
  AppUser? _appUser;
  bool _isLoading = false;
  StreamSubscription? _userSubscription;

  User? get firebaseUser => _firebaseUser;
  AppUser? get appUser => _appUser;
  bool get isLoading => _isLoading;
  bool get isAuthenticated => _firebaseUser != null;

  AuthProvider() {
    final platform = kIsWeb ? 'WEB' : 'NATIVE';
    print("[STARTUP_TRACE_3] [$platform] AuthProvider listening to authStateChanges()");
    _authService.user.listen(
      (user) {
        print("[STARTUP_TRACE_3] [$platform] AuthProvider authStateChanges event | authenticated=${user != null} | uid=${user?.uid}");
        _onAuthStateChanged(user);
      },
      onError: (err) {
        print("[STARTUP_TRACE_3] [$platform] AuthProvider authStateChanges ERROR: $err");
      }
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
      debugPrint("Error loading cached user: $e");
    }
  }

  Future<void> _cacheUser(AppUser user) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('cached_user_${user.uid}', jsonEncode(user.toMap()));
    } catch (e) {
      debugPrint("Error caching user: $e");
    }
  }

  Future<void> _onAuthStateChanged(User? user) async {
    final platform = kIsWeb ? 'WEB' : 'NATIVE';
    _firebaseUser = user;
    if (user != null) {
      print("[STARTUP_TRACE_2] [$platform] AuthProvider authenticating user restore | uid=${user.uid}");
      debugPrint("[PERF_PROFILE] START: Authentication restore");
      final authSw = Stopwatch()..start();

      // Immediately set placeholder user using firebase properties to avoid blank/loading UI
      if (_appUser == null || _appUser!.uid != user.uid) {
        _appUser = AppUser(
          uid: user.uid,
          email: user.email ?? '',
          displayName: user.displayName ?? 'User',
          photoUrl: user.photoURL,
          isOnline: true,
          presenceStatus: 'online',
        );
        _isLoading = false;
        notifyListeners();

        // Load fully-populated profile from SharedPreferences cache in background
        _loadCachedUser(user.uid);
      }

      // Subscribe to real-time updates for current user profile.
      _userSubscription?.cancel();
      print("[STARTUP_TRACE_4] [$platform] Subscribing to getUserStream for uid=${user.uid}");
      _userSubscription = _firestoreService.getUserStream(user.uid).listen(
        (updatedUser) {
          print("[STARTUP_TRACE_4] [$platform] getUserStream event received | updatedUserExists=${updatedUser != null} | displayName=${updatedUser?.displayName} | isOnline=${updatedUser?.isOnline}");
          if (updatedUser != null) {
            _appUser = updatedUser;
            _isLoading = false;
            notifyListeners();
            // Cache the latest user profile
            _cacheUser(updatedUser);
          } else {
            _isLoading = false;
            notifyListeners();
          }
        },
        onError: (err) {
          print("[STARTUP_TRACE_4] [$platform] getUserStream ERROR: $err");
          _isLoading = false;
          notifyListeners();
        }
      );
      authSw.stop();
      debugPrint("[PERF_PROFILE] END: Authentication restore");
      debugPrint("[PERF_PROFILE] Duration: ${authSw.elapsedMilliseconds} ms");
    } else {
      print("[STARTUP_TRACE_2] [$platform] AuthProvider user is null (unauthenticated)");
      _appUser = null;
      print("[STARTUP_TRACE_4] [$platform] Cancelling getUserStream subscription");
      _userSubscription?.cancel();
    }
    notifyListeners();
  }

  Future<String?> login(String email, String password) async {
    try {
      _setLoading(true);
      await _authService.signInWithEmail(email, password);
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

  Future<String?> loginWithGoogle() async {
    try {
      _setLoading(true);
      UserCredential? result = await _authService.signInWithGoogle();
      _setLoading(false);
      if (result != null && result.user != null) {
        final user = result.user!;
        // Run check and save operations in parallel/background without blocking Google login completion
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
            debugPrint("Error checking/saving user in background: $e");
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
        AppUser newUser = AppUser(
          uid: result.user!.uid,
          email: email,
          displayName: fullName,
          username: username,
        );
        await _firestoreService.saveUserData(newUser);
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
    if (_firebaseUser != null) {
      final uid = _firebaseUser!.uid;
      try {
        final token = await NotificationService().getToken();
        if (token != null) {
          await _firestoreService.removeFCMToken(uid, token);
        }
      } catch (e) {
        debugPrint("Error removing FCM token on logout: $e");
      }
      final presenceService = PresenceService();
      await presenceService.setOffline(uid);
      await presenceService.cancelOnDisconnect(uid);
      await _authService.signOut();
    }
  }

  void _setLoading(bool value) {
    _isLoading = value;
    notifyListeners();
  }
}
