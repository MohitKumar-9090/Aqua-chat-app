import 'package:cloud_firestore/cloud_firestore.dart';

class ConnectionRequestModel {
  final String id;
  final String senderId;
  final String receiverId;
  final String status; // 'pending', 'accepted', 'rejected'
  final DateTime createdAt;
  final String? senderName;
  final String? senderUsername;
  final String? senderPhotoUrl;
  final String? senderBio;

  ConnectionRequestModel({
    required this.id,
    required this.senderId,
    required this.receiverId,
    required this.status,
    required this.createdAt,
    this.senderName,
    this.senderUsername,
    this.senderPhotoUrl,
    this.senderBio,
  });

  factory ConnectionRequestModel.fromMap(Map<String, dynamic> data, String id) {
    return ConnectionRequestModel(
      id: id,
      senderId: data['senderId']?.toString() ?? '',
      receiverId: data['receiverId']?.toString() ?? '',
      status: data['status']?.toString() ?? 'pending',
      createdAt: (data['createdAt'] is Timestamp)
          ? (data['createdAt'] as Timestamp).toDate()
          : (data['createdAt'] is String
              ? DateTime.tryParse(data['createdAt']) ?? DateTime.now()
              : DateTime.now()),
      senderName: data['senderName']?.toString() ?? data['senderDisplayName']?.toString(),
      senderUsername: data['senderUsername']?.toString() ?? data['senderHandle']?.toString(),
      senderPhotoUrl: data['senderPhotoUrl']?.toString() ?? data['senderProfilePic']?.toString(),
      senderBio: data['senderBio']?.toString(),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'senderId': senderId,
      'receiverId': receiverId,
      'status': status,
      'createdAt': FieldValue.serverTimestamp(),
      if (senderName != null) 'senderName': senderName,
      if (senderUsername != null) 'senderUsername': senderUsername,
      if (senderPhotoUrl != null) 'senderPhotoUrl': senderPhotoUrl,
      if (senderBio != null) 'senderBio': senderBio,
    };
  }
}
