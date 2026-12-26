import 'package:cloud_firestore/cloud_firestore.dart';

class ChatModel {
  final String id;
  final String title;
  final String type; // 'direct' or 'group'
  final String? lastMessage;
  final DateTime? lastMessageAt;
  final List<String> participants;
  final List<String> participantIds;
  final Map<String, int> unreadCounts;

  // Group specific fields
  final String? description;
  final String? groupIcon;
  final List<String> admins;
  final String? creatorId;
  final bool settingsLocked;
  final bool messagesRestricted;
  final bool joinApprovalRequired;
  final int? disappearingDuration; // In seconds
  final bool newMemberHistoryVisible;

  ChatModel({
    required this.id,
    required this.title,
    required this.type,
    this.lastMessage,
    this.lastMessageAt,
    required this.participants,
    required this.participantIds,
    this.unreadCounts = const {},
    this.description,
    this.groupIcon,
    this.admins = const [],
    this.creatorId,
    this.settingsLocked = false,
    this.messagesRestricted = false,
    this.joinApprovalRequired = false,
    this.disappearingDuration,
    this.newMemberHistoryVisible = true,
  });

  factory ChatModel.fromMap(Map<String, dynamic> data, String id) {
    // FIX: handle lastMessage being a Map (production schema)
    String? msg;
    if (data['lastMessage'] is Map) {
      msg = data['lastMessage']['body'] ?? data['lastMessage']['text'];
    } else if (data['lastMessage'] is String) {
      msg = data['lastMessage'];
    }

    return ChatModel(
      id: id,
      title: data['name'] ?? data['title'] ?? '',
      type: data['type'] ?? 'direct',
      lastMessage: msg,
      lastMessageAt: data['lastMessageAt'] != null
          ? (data['lastMessageAt'] is Timestamp
                ? (data['lastMessageAt'] as Timestamp).toDate()
                : DateTime.tryParse(data['lastMessageAt'].toString()))
          : (data['updatedAt'] is Timestamp
                ? (data['updatedAt'] as Timestamp).toDate()
                : null),
      participants: List<String>.from(
        data['participantIds'] ?? data['participants'] ?? [],
      ),
      participantIds: List<String>.from(data['participantIds'] ?? []),
      unreadCounts: Map<String, int>.from(data['unreadCounts'] ?? {}),
      description: data['description'],
      groupIcon: data['avatarUrl'] ?? data['groupIcon'],
      admins: List<String>.from(data['adminIds'] ?? data['admins'] ?? []),
      creatorId: data['createdBy'] ?? data['creatorId'],
      settingsLocked: data['settingsLocked'] ?? false,
      messagesRestricted: data['messagesRestricted'] ?? false,
      joinApprovalRequired: data['joinApprovalRequired'] ?? false,
      disappearingDuration: data['disappearingDuration'],
      newMemberHistoryVisible: data['newMemberHistoryVisible'] ?? true,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'title': title,
      'type': type,
      'lastMessage': lastMessage,
      'lastMessageAt': lastMessageAt != null
          ? Timestamp.fromDate(lastMessageAt!)
          : null,
      'participants': participants,
      'participantIds': participantIds,
      'unreadCounts': unreadCounts,
      'description': description,
      'groupIcon': groupIcon,
      'admins': admins,
      'creatorId': creatorId,
      'settingsLocked': settingsLocked,
      'messagesRestricted': messagesRestricted,
      'joinApprovalRequired': joinApprovalRequired,
      'disappearingDuration': disappearingDuration,
      'newMemberHistoryVisible': newMemberHistoryVisible,
    };
  }

  bool isValid() {
    if (id.isEmpty) return false;
    if (type != 'direct' && type != 'group' && type != 'announcement')
      return false;
    if (participantIds.isEmpty) return false;
    if (type == 'direct' && participantIds.length < 2) return false;
    return true;
  }
}
