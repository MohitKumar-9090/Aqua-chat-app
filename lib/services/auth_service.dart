import 'package:aquachat_flutter/utils/logger.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:dio/dio.dart';

class AuthService {
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final GoogleSignIn _googleSignIn = GoogleSignIn();
  final Dio _dio = Dio();

  // Auth change user stream
  Stream<User?> get user {
    return _auth.authStateChanges();
  }

  // Sign in with email and password
  Future<UserCredential?> signInWithEmail(String email, String password) async {
    try {
      return await _auth.signInWithEmailAndPassword(
        email: email,
        password: password,
      );
    } catch (e) {
      rethrow;
    }
  }

  // Sign in with Google
  Future<UserCredential?> signInWithGoogle() async {
    try {
      final GoogleSignInAccount? googleUser = await _googleSignIn.signIn();
      if (googleUser == null) return null;

      final GoogleSignInAuthentication googleAuth =
          await googleUser.authentication;
      final AuthCredential credential = GoogleAuthProvider.credential(
        accessToken: googleAuth.accessToken,
        idToken: googleAuth.idToken,
      );

      return await _auth.signInWithCredential(credential);
    } catch (e) {
      rethrow;
    }
  }

  // Register with email and password
  Future<UserCredential?> registerWithEmail(
    String email,
    String password,
  ) async {
    try {
      return await _auth.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );
    } catch (e) {
      rethrow;
    }
  }

  // Sign out
  Future<void> signOut() async {
    AppLogger.debug(
      "[DIAG] [${DateTime.now().toIso8601String()}] SIGN_OUT_CALLED | caller=AuthService.signOut",
    );
    try {
      await _googleSignIn.signOut();
    } finally {
      await _auth.signOut();
    }
  }

  // Reset password
  Future<void> sendPasswordResetEmail(String email) async {
    try {
      final apiUrl = const String.fromEnvironment(
        'API_URL',
        defaultValue: 'https://aqua-chat-ll38.onrender.com',
      );
      final response = await _dio.post(
        '$apiUrl/api/auth/send-password-reset',
        data: {'email': email.trim()},
      );
      if (response.statusCode != 200) {
        throw Exception('Failed to send password reset email');
      }
    } on DioException catch (e) {
      String message = 'Failed to send password reset email';
      if (e.response?.data is Map) {
        message = e.response?.data['error'] ?? message;
      } else if (e.response?.data is String && e.response!.data.isNotEmpty) {
        message = e.response!.data;
      } else if (e.message != null) {
        message = e.message!;
      }
      throw Exception(message);
    } catch (e) {
      rethrow;
    }
  }
}
