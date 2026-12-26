import 'package:cloud_firestore/cloud_firestore.dart';
import '../utils/logger.dart';

DateTime? _parseDateTime(dynamic val) {
  if (val == null) return null;
  if (val is Timestamp) return val.toDate();
  if (val is int) return DateTime.fromMillisecondsSinceEpoch(val);
  if (val is String) return DateTime.tryParse(val);
  if (val is Map) {
    final seconds = val['_seconds'] ?? val['seconds'];
    if (seconds != null) {
      return DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
    }
  }
  return null;
}

List<String> _parseStringList(dynamic val) {
  if (val == null) return const [];
  if (val is List) {
    return val.map((e) => e.toString()).toList();
  }
  return const [];
}

class AppUser {
  final String uid;
  final String email;
  final String? displayName;
  final String? username;
  final String? bio;
  final String? photoUrl;
  final bool isOnline;
  final String presenceStatus;
  final DateTime? lastSeen;
  final DateTime? createdAt;
  final List<String> friendIds;
  final String themeMode; // 'light' or 'dark'
  final List<String> blockedUsers;
  final List<String> blockedBy;
  final String statusPrivacy; // 'everyone', 'contacts', 'selected'
  final List<String> statusPrivacyAllowedUids;

  AppUser({
    required this.uid,
    required this.email,
    this.displayName,
    this.username,
    this.bio,
    this.photoUrl,
    this.isOnline = false,
    this.presenceStatus = 'offline',
    this.lastSeen,
    this.createdAt,
    this.friendIds = const [],
    this.themeMode = 'light',
    this.blockedUsers = const [],
    this.blockedBy = const [],
    this.statusPrivacy = 'everyone',
    this.statusPrivacyAllowedUids = const [],
  });

  factory AppUser.fromMap(Map<String, dynamic> data, String uid) {
    // UPDATED: Production fallback order for avatars
    String? photo =
        data['profilePicture'] ??
        data['profilePic'] ??
        data['photoURL'] ??
        data['photoUrl'] ??
        data['avatarUrl'] ??
        data['profileImage'] ??
        data['imageUrl'];

    // Source of truth for connections: union of connections and legacy fields
    final Set<String> friendsSet = {};
    for (final key in ['connections', 'friendIds', 'contacts', 'connectedUsers']) {
      final val = data[key];
      if (val is List) {
        for (final item in val) {
          if (item != null && item.toString().trim().isNotEmpty) {
            friendsSet.add(item.toString().trim());
          }
        }
      }
    }
    List<String> friends = friendsSet.toList();

    // UPDATED: Production source of truth for presence
    final lastSeenData =
        data['lastSeen'] ?? data['lastActive'] ?? data['presence']?['lastSeen'];
    DateTime? lastSeen = _parseDateTime(lastSeenData);

    bool isOnline =
        data['isOnline'] ??
        data['online'] ??
        data['presence']?['isOnline'] ??
        false;
    final presenceStatus =
        data['presenceStatus']?.toString() ??
        data['activity']?.toString() ??
        data['presence']?['status']?.toString() ??
        (isOnline ? 'online' : 'offline');

    AppLogger.debug(
      "[AppUser] Mapping user: $uid, isOnline: $isOnline, presenceStatus: $presenceStatus, lastSeen: $lastSeen",
    );

    return AppUser(
      uid: uid,
      email: data['email'] ?? '',
      displayName: data['displayName'] ?? data['name'] ?? 'User',
      username: data['username'] ?? data['handle'],
      bio: data['bio'] ?? data['about'] ?? 'Hey there! I am using AquaChat.',
      photoUrl: photo,
      isOnline: isOnline,
      presenceStatus: presenceStatus,
      lastSeen: lastSeen,
      createdAt: _parseDateTime(data['createdAt']),
      friendIds: friends,
      themeMode: data['themeMode'] ?? data['settings']?['theme'] ?? 'light',
      blockedUsers: _parseStringList(data['blocked'] ?? data['blockedUsers']),
      blockedBy: _parseStringList(data['blockedBy']),
      statusPrivacy: data['statusPrivacy'] ?? 'everyone',
      statusPrivacyAllowedUids: _parseStringList(
        data['statusPrivacyAllowedUids'],
      ),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'email': email,
      'displayName': displayName,
      'name': displayName,
      'username': username,
      'handle': username,
      'bio': bio,
      'about': bio,
      'photoUrl': photoUrl,
      'photoURL': photoUrl,
      'profilePic': photoUrl,
      'profilePicture': photoUrl,
      'avatarUrl': photoUrl,
      'isOnline': isOnline,
      'presenceStatus': presenceStatus,
      'activity': presenceStatus,
      'lastSeen': lastSeen != null ? Timestamp.fromDate(lastSeen!) : null,
      'createdAt': createdAt != null
          ? Timestamp.fromDate(createdAt!)
          : FieldValue.serverTimestamp(),
      'connections': friendIds,
      'themeMode': themeMode,
      'blocked': blockedUsers,
      'blockedUsers': blockedUsers,
      'statusPrivacy': statusPrivacy,
      'statusPrivacyAllowedUids': statusPrivacyAllowedUids,
    };
  }

  bool get isOnCall => presenceStatus == 'onCall';
  bool get isRecordingAudio => presenceStatus == 'recordingAudio';
  List<String> get connections => friendIds;
  bool hasContact(String otherUid) => friendIds.contains(otherUid);
}
