import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import '../utils/logger.dart';

class CloudinaryService {
  final Dio _dio = Dio();

  // Cloudinary credentials from .env
  String get _uploadPreset =>
      dotenv.get('CLOUDINARY_UPLOAD_PRESET', fallback: 'aquachat_upload');
  String get _cloudName =>
      dotenv.get('CLOUDINARY_CLOUD_NAME', fallback: 'dz4e9leo4');

  Future<String?> uploadFile(File file, {String resourceType = 'auto'}) async {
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
