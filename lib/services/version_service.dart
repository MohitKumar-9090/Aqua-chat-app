import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

class VersionService with ChangeNotifier {
  static const currentVersion = '1.2.0';
  static const _repo = 'MohitKumar-9090/Aqua-chat-app';
  static const _releases = 'https://github.com/$_repo/releases';
  String latestVersion = '';
  String apkSize = '';
  List<String> releaseNotes = [];
  bool isForceUpdateRequired = false;
  bool isLoading = true;
  bool _disposed = false;
  bool get isUpdateAvailable =>
      latestVersion.isNotEmpty && newer(latestVersion, currentVersion);

  static bool newer(String candidate, String installed) {
    final pattern = RegExp(r'^\d+\.\d+\.\d+$');
    if (!pattern.hasMatch(candidate) || !pattern.hasMatch(installed))
      return false;
    final a = candidate.split('.').map(int.tryParse).toList();
    final b = installed.split('.').map(int.tryParse).toList();
    if (a.contains(null) || b.contains(null)) return false;
    for (var i = 0; i < 3; i++) {
      if (a[i] != b[i]) return a[i]! > b[i]!;
    }
    return false;
  }

  Future<void> initialize() async {
    final client = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 6),
        receiveTimeout: const Duration(seconds: 8),
      ),
    );
    try {
      final response = await client.get<Map<String, dynamic>>(
        'https://api.github.com/repos/$_repo/releases/latest',
      );
      final data = response.data!;
      final tag = data['tag_name'].toString();
      if (data['draft'] != false ||
          data['prerelease'] != false ||
          !RegExp(r'^v\d+\.\d+\.\d+$').hasMatch(tag))
        return;
      final asset = (data['assets'] as List).firstWhere(
        (a) =>
            a['name'] == 'AquaChat.apk' &&
            a['state'] == 'uploaded' &&
            a['browser_download_url'] ==
                '$_releases/download/$tag/AquaChat.apk' &&
            a['size'] is int &&
            a['size'] > 0,
      );
      apkSize = '${(asset['size'] / 1048576).toStringAsFixed(1)} MiB';
      latestVersion = tag.substring(1);
      releaseNotes = (data['body'] ?? '')
          .toString()
          .split('\n')
          .where((s) => s.trim().isNotEmpty)
          .take(12)
          .toList();
      if (isUpdateAvailable) {
        final doc = await FirebaseFirestore.instance
            .doc('appConfig/version')
            .get()
            .timeout(const Duration(seconds: 4));
        final minimum = doc.data()?['minimumVersion']?.toString() ?? '';
        isForceUpdateRequired =
            newer(minimum, currentVersion) && !newer(minimum, latestVersion);
      }
    } catch (_) {
      // Missing metadata must never lock out a user.
    } finally {
      client.close();
      isLoading = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<bool> launchUpdateUrl() async {
    final url = isUpdateAvailable
        ? '$_releases/latest/download/AquaChat.apk'
        : _releases;
    try {
      return await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      return false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
