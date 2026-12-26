import 'dart:io';
import 'package:dio/dio.dart';
import '../utils/logger.dart';

class CloudinaryService {
  final Dio _dio = Dio();

  // Public unsigned upload settings
  String get _uploadPreset =>
      const String.fromEnvironment('CLOUDINARY_UPLOAD_PRESET', defaultValue: 'aquachat_upload');
  String get _cloudName =>
      const String.fromEnvironment('CLOUDINARY_CLOUD_NAME', defaultValue: 'dz4e9leo4');

  Future<String?> uploadFile(File file, {String resourceType = 'auto'}) async {
    final size = await file.length();
    if (size <= 0 || size > 25 * 1024 * 1024) throw ArgumentError('Select a file up to 25 MiB.');
    final extension = file.path.split('.').last.toLowerCase();
    if (!const {'jpg','jpeg','png','gif','webp','heic','mp4','mov','mkv','webm','mp3','aac','m4a','ogg','opus','wav','pdf','doc','docx','xls','xlsx','ppt','pptx','txt','csv'}.contains(extension)) throw ArgumentError('Unsupported file format.');
    String url =
        "https://api.cloudinary.com/v1_1/$_cloudName/$resourceType/upload";

    AppLogger.debug("[CloudinaryService] uploadFile() starting...");
    AppLogger.debug("[CloudinaryService] URL: $url");
    AppLogger.debug("[CloudinaryService] File: ${file.path}");
    AppLogger.debug("[CloudinaryService] File exists: ${file.existsSync()}");
    AppLogger.debug(
      "[CloudinaryService] File size: ${file.existsSync() ? file.lengthSync() : 'N/A'} bytes",
    );
    AppLogger.debug("[CloudinaryService] Cloud name: $_cloudName");
    AppLogger.debug("[CloudinaryService] Upload preset: $_uploadPreset");
    AppLogger.debug("[CloudinaryService] Resource type: $resourceType");

    try {
      FormData formData = FormData.fromMap({
        "file": await MultipartFile.fromFile(file.path),
        "upload_preset": _uploadPreset,
      });

      Response response = await _dio.post(
        url,
        data: formData,
        onSendProgress: (sent, total) {
          if (total != -1) {
            final progress = (sent / total * 100).toStringAsFixed(0);
            AppLogger.debug(
              "[CloudinaryService] Upload progress: $progress% ($sent/$total bytes)",
            );
          }
        },
      );

      AppLogger.debug(
        "[CloudinaryService] Response status: ${response.statusCode}",
      );
      AppLogger.debug("[CloudinaryService] Response data: ${response.data}");

      if (response.statusCode == 200) {
        final secureUrl = response.data['secure_url'];
        AppLogger.debug("[CloudinaryService] Upload SUCCESS: $secureUrl");
        return secureUrl;
      }

      AppLogger.error(
        "[CloudinaryService] Upload FAILED — non-200 status: ${response.statusCode}",
      );
      return null;
    } on DioException catch (e) {
      AppLogger.error("[CloudinaryService] DioException: ${e.type}");
      AppLogger.error("[CloudinaryService] Message: ${e.message}");
      if (e.response != null) {
        AppLogger.error(
          "[CloudinaryService] Response status: ${e.response?.statusCode}",
        );
        AppLogger.error(
          "[CloudinaryService] Response data: ${e.response?.data}",
        );
      }
      return null;
    } catch (e) {
      AppLogger.error("[CloudinaryService] Upload Error: $e");
      return null;
    }
  }
}
