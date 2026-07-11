import 'package:cloud_firestore/cloud_firestore.dart';

class StatusModel {
  final String id;
  final String userId;
  final String userName;
  final String? userPhoto;
  final String mediaUrl;
  final String type; // 'text', 'image', 'video'
  final String? caption;
  final DateTime createdAt;
  final DateTime expiresAt;
  final List<String> seenBy;

  StatusModel({
    required this.id,
    required this.userId,
    required this.userName,
    this.userPhoto,
    required this.mediaUrl,
    required this.type,
    this.caption,
    required this.createdAt,
    required this.expiresAt,
    this.seenBy = const [],
  });

  factory StatusModel.fromMap(Map<String, dynamic> data, String id) {
    return StatusModel(
      id: id,
      userId: data['userId'] ?? '',
      userName: data['userName'] ?? '',
      userPhoto: data['userPhoto'],
      mediaUrl: data['mediaUrl'] ?? '',
      type: data['type'] ?? 'text',
      caption: data['caption'],
      createdAt: (data['createdAt'] as Timestamp).toDate(),
      expiresAt: (data['expiresAt'] as Timestamp).toDate(),
      seenBy: List<String>.from(data['seenBy'] ?? []),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'userId': userId,
      'ownerId': userId, // Fallback for strict ownership rules validation
      'uid': userId, // Fallback for strict ownership rules validation
      'userName': userName,
      'userPhoto': userPhoto,
      'mediaUrl': mediaUrl,
      'type': type,
      'caption': caption,
      'createdAt': Timestamp.fromDate(createdAt),
      'expiresAt': Timestamp.fromDate(expiresAt),
      'seenBy': seenBy,
    };
  }
}
