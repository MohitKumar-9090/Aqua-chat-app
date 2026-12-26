import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';

const _api = String.fromEnvironment(
  'API_URL',
  defaultValue: 'https://aqua-chat-ll38.onrender.com',
);

Future<List<dynamic>> iceServers() async {
  const fallback = [
    {'urls': 'stun:stun.l.google.com:19302'},
    {'urls': 'stun:stun1.l.google.com:19302'},
  ];
  final client = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 4),
      receiveTimeout: const Duration(seconds: 5),
    ),
  );
  try {
    final token = await FirebaseAuth.instance.currentUser?.getIdToken();
    if (token == null || Uri.parse(_api).scheme != 'https') return fallback;
    final response = await client.get(
      '$_api/api/calls/ice',
      options: Options(headers: {'Authorization': 'Bearer $token'}),
    );
    final servers = response.data['iceServers'];
    if (servers is List && servers.isNotEmpty) return [...fallback, ...servers];
  } catch (_) {
    // Direct paths may still work when TURN is unavailable.
  } finally {
    client.close();
  }
  return fallback;
}
