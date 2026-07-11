import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:url_launcher/url_launcher.dart';
import '../utils/logger.dart';

class VersionService with ChangeNotifier {
  static const String currentVersion = '1.2.0';

  bool _isUpdateAvailable = false;
  bool _isForceUpdateRequired = false;
  String _latestVersion = '1.2.0';
  String _minimumVersion = '1.0.0';
  String _apkSize = '18 MB';
  String _apkUrl = '';
  List<String> _releaseNotes = [];
  bool _isLoading = true;

  bool get isUpdateAvailable => _isUpdateAvailable;
  bool get isForceUpdateRequired => _isForceUpdateRequired;
  String get latestVersion => _latestVersion;
  String get minimumVersion => _minimumVersion;
  String get apkSize => _apkSize;
  String get apkUrl => _apkUrl;
  List<String> get releaseNotes => _releaseNotes;
  bool get isLoading => _isLoading;

  void initialize() {
    AppLogger.debug("[VersionService] Initializing realtime update check...");

    FirebaseFirestore.instance
        .collection('appConfig')
        .doc('version')
        .snapshots()
        .listen(
          (doc) async {
            try {
              if (!doc.exists) {
                AppLogger.debug(
                  "[VersionService] appConfig/version document NOT FOUND. Creating defaults...",
                );
                await FirebaseFirestore.instance
                    .collection('appConfig')
                    .doc('version')
                    .set({
                      'latestVersion': '1.3.0',
                      'minimumVersion': '1.0.0',
                      'apkSize': '18 MB',
                      'apkUrl':
                          'https://github.com/your-username/aquachat-apk/releases/download/v1.3.0/aquachat.apk',
                      'releaseNotes': [
                        'Bug fixes',
                        'Performance improvements',
                        'Improved messaging reliability',
                      ],
                    });
                return;
              }

              final data = doc.data() ?? {};
              _latestVersion = data['latestVersion']?.toString() ?? '1.2.0';
              _minimumVersion = data['minimumVersion']?.toString() ?? '1.0.0';
              _apkSize = data['apkSize']?.toString() ?? '18 MB';
              _apkUrl = data['apkUrl']?.toString() ?? '';
              _releaseNotes = List<String>.from(data['releaseNotes'] ?? []);

              // Compare local version vs database constraints
              _isForceUpdateRequired =
                  _compare(currentVersion, _minimumVersion) < 0;
              _isUpdateAvailable = _compare(currentVersion, _latestVersion) < 0;
              _isLoading = false;

              AppLogger.debug(
                "[VersionService] Hydrated: current='$currentVersion', latest='$_latestVersion', "
                "minimum='$_minimumVersion', force='$_isForceUpdateRequired', available='$_isUpdateAvailable'",
              );

              notifyListeners();
            } catch (e) {
              AppLogger.error("[VersionService] Snapshot process error: $e");
              _isLoading = false;
              notifyListeners();
            }
          },
          onError: (e) {
            AppLogger.error("[VersionService] Realtime listener error: $e");
            _isLoading = false;
            notifyListeners();
          },
        );
  }

  Future<void> launchUpdateUrl() async {
    if (_apkUrl.isEmpty) {
      AppLogger.error("[VersionService] launchUpdateUrl: URL is empty!");
      return;
    }
    final Uri uri = Uri.parse(_apkUrl);
    AppLogger.debug("[VersionService] Launching URL: $_apkUrl");
    try {
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      } else {
        AppLogger.error("[VersionService] Could not launch URL: $_apkUrl");
      }
    } catch (e) {
      AppLogger.error("[VersionService] launchUrl exception: $e");
    }
  }

  int _compare(String v1, String v2) {
    try {
      final parts1 = v1.split('.').map((e) => int.tryParse(e) ?? 0).toList();
      final parts2 = v2.split('.').map((e) => int.tryParse(e) ?? 0).toList();

      for (var i = 0; i < 3; i++) {
        final p1 = parts1.length > i ? parts1[i] : 0;
        final p2 = parts2.length > i ? parts2[i] : 0;
        if (p1 < p2) return -1;
        if (p1 > p2) return 1;
      }
    } catch (e) {
      AppLogger.error("[VersionService] Version comparison error: $e");
    }
    return 0;
  }
}
