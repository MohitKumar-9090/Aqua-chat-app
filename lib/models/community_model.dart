import 'package:cloud_firestore/cloud_firestore.dart';

class CommunityModel {
  final String id;
  final String name;
  final String description;
  final String? iconUrl;
  final String creatorId;
  final List<String> admins;
  final List<String> memberIds;
  final List<String> groupIds; // Linked groups
  final String announcementChatId; // Announcements chat ID
  final DateTime createdAt;

  CommunityModel({
    required this.id,
    required this.name,
    required this.description,
    this.iconUrl,
    required this.creatorId,
    required this.admins,
    required this.memberIds,
    required this.groupIds,
    required this.announcementChatId,
    required this.createdAt,
  });

  factory CommunityModel.fromMap(Map<String, dynamic> data, String id) {
    return CommunityModel(
      id: id,
      name: data['name'] ?? '',
      description: data['description'] ?? '',
      iconUrl: data['iconUrl'],
      creatorId: data['creatorId'] ?? '',
      admins: List<String>.from(data['admins'] ?? []),
      memberIds: List<String>.from(data['memberIds'] ?? []),
      groupIds: List<String>.from(data['groupIds'] ?? []),
      announcementChatId: data['announcementChatId'] ?? '',
      createdAt: data['createdAt'] != null
          ? (data['createdAt'] is Timestamp
              ? (data['createdAt'] as Timestamp).toDate()
              : DateTime.tryParse(data['createdAt'].toString()) ?? DateTime.now())
          : DateTime.now(),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'name': name,
      'description': description,
      'iconUrl': iconUrl,
      'creatorId': creatorId,
      'admins': admins,
      'memberIds': memberIds,
      'groupIds': groupIds,
      'announcementChatId': announcementChatId,
      'createdAt': FieldValue.serverTimestamp(),
    };
  }
}
