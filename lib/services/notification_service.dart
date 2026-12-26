import 'dart:convert';
import 'dart:io';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'chat_service.dart';
import 'call_service.dart';
import 'firestore_service.dart';
import '../models/user_model.dart';
import '../models/message_model.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/navigation.dart';
import '../screens/home/chat_detail_screen.dart';
import 'call_manager.dart';
import '../utils/logger.dart';
import 'call_debug_service.dart';

@pragma('pragma:vm:entry-point')
@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Firebase.apps.isEmpty) {
    await Firebase.initializeApp();
  }

  CallDebugService.log(
    'FCM_BACKGROUND_MESSAGE',
    data: {'messageId': message.messageId, 'type': message.data['type']},
  );
  AppLogger.debug(
    "[NotificationService] Handling a background message: ${message.messageId}",
  );

  final data = message.data;
  final String type = data['type'] ?? '';

  if (type == 'delivery_receipt' || type == 'seen_receipt') {
    AppLogger.debug("[NotificationService] Silent background receipt: $type");
    return;
  }

  if (type == 'chat') {
    final currentUser = FirebaseAuth.instance.currentUser;
    final chatId = data['chatId'] ?? '';
    final messageId = data['messageId'] ?? '';
    if (currentUser != null && chatId.isNotEmpty && messageId.isNotEmpty) {
      await ChatService().markMessageAsDelivered(
        chatId,
        messageId,
        currentUser.uid,
      );
    }

    await NotificationService.showChatNotificationStatic(data);
  } else if (type == 'call') {
    AppLogger.debug(
      "[NotificationService] Background/Killed FCM incoming call notification received: $data",
    );
    await NotificationService.showIncomingCallNotificationStatic(data);
  } else if (type == 'call_cancel') {
    await NotificationService.cancelIncomingCallNotification(
      data['callId']?.toString(),
    );
  }
}

int _stableNotificationId(String value, {int offset = 0}) {
  var hash = 17;
  for (final unit in value.codeUnits) {
    hash = (hash * 31 + unit) & 0x3fffffff;
  }
  return hash + offset;
}

/// Claims an event locally for a bounded amount of time.  A boolean that never
/// expires is unsafe here: a restored backup (or a reused call/message id) can
/// otherwise suppress a perfectly valid notification forever.
Future<bool> _claimClientEvent(
  String key, {
  Duration ttl = const Duration(days: 2),
}) async {
  final preferences = await SharedPreferences.getInstance();
  final now = DateTime.now().millisecondsSinceEpoch;
  final claimedAt = preferences.getInt(key);
  if (claimedAt != null && now - claimedAt < ttl.inMilliseconds) return false;
  await preferences.setInt(key, now);
  return true;
}

Future<void> _ensureAndroidChannels(
  FlutterLocalNotificationsPlugin notifications,
) async {
  const messageChannel = AndroidNotificationChannel(
    'messages_channel',
    'Chats',
    description: 'Incoming chat message notifications',
    importance: Importance.max,
    playSound: true,
    enableVibration: true,
  );
  const callChannel = AndroidNotificationChannel(
    'calls_channel',
    'Calls',
    description: 'Incoming call notifications',
    importance: Importance.max,
    playSound: true,
    enableVibration: true,
  );

  final android = notifications
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();
  await android?.createNotificationChannel(messageChannel);
  await android?.createNotificationChannel(callChannel);
}

Future<void> _storePendingReply(
  Map<String, dynamic> payload,
  String input,
) async {
  final preferences = await SharedPreferences.getInstance();
  final pending = List<Map<String, dynamic>>.from(
    (jsonDecode(preferences.getString('pending_notification_replies') ?? '[]')
            as List)
        .whereType<Map>()
        .map((value) => Map<String, dynamic>.from(value)),
  );
  pending.add({'payload': payload, 'input': input});
  // Keep this queue deliberately small. Firestore's own offline queue is the
  // primary delivery mechanism; this only covers an action isolate failure.
  await preferences.setString(
    'pending_notification_replies',
    jsonEncode(pending.take(20).toList()),
  );
}

Future<void> _cancelChatNotifications(String chatId) async {
  final localNotifications = FlutterLocalNotificationsPlugin();
  await localNotifications.cancel(_stableNotificationId(chatId));
  await localNotifications.cancel(_stableNotificationId(chatId, offset: 1));
  final preferences = await SharedPreferences.getInstance();
  await preferences.remove('notification_count_$chatId');
  await preferences.remove('notification_previews_$chatId');
}

Future<void> _handleChatNotificationAction(
  Map<String, dynamic> payload,
  String? actionId,
  String? input,
) async {
  final chatId = payload['chatId']?.toString() ?? '';
  final currentUser = FirebaseAuth.instance.currentUser;
  if (currentUser == null || chatId.isEmpty) return;

  if (actionId == 'action_reply' && input != null && input.trim().isNotEmpty) {
    final eventId =
        payload['eventId']?.toString() ??
        payload['messageId']?.toString() ??
        chatId;
    final actionKey = 'reply_sent_${eventId}_${input.trim().hashCode}';
    if (!await _claimClientEvent(actionKey, ttl: const Duration(days: 7))) {
      return;
    }
    try {
      final message = MessageModel(
        id: '',
        senderId: currentUser.uid,
        senderName: currentUser.displayName ?? 'User',
        type: 'text',
        body: input.trim(),
        createdAt: DateTime.now(),
        // A repeated RemoteInput delivery writes the same message document.
        clientCreatedAt: _stableNotificationId(actionKey),
      );
      await ChatService().sendMessage(chatId, message);
      await _cancelChatNotifications(chatId);
    } catch (error) {
      final preferences = await SharedPreferences.getInstance();
      await preferences.remove(actionKey);
      await _storePendingReply(payload, input.trim());
      AppLogger.error('[NotificationService] Quick reply failed: $error');
    }
  } else if (actionId == 'action_mark_read') {
    await ChatService().markMessagesAsRead(chatId, currentUser.uid);
    await _cancelChatNotifications(chatId);
  }
}

@pragma('pragma:vm:entry-point')
@pragma('vm:entry-point')
void _onDidReceiveBackgroundNotificationResponse(
  NotificationResponse response,
) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Firebase.apps.isEmpty) {
    await Firebase.initializeApp();
  }

  final payloadStr = response.payload;
  if (payloadStr == null) return;

  Map<String, dynamic> payload;
  try {
    payload = jsonDecode(payloadStr);
  } catch (e) {
    AppLogger.error(
      "[NotificationService] Failed to parse payload in background callback: $e",
    );
    return;
  }

  final String type = payload['type'] ?? '';

  CallDebugService.log(
    'LOCAL_NOTIF_BACKGROUND_RESPONSE',
    data: {'actionId': response.actionId, 'type': type},
  );

  if (type == 'chat') {
    await _handleChatNotificationAction(
      payload,
      response.actionId,
      response.input,
    );
  } else if (type == 'call') {
    final String callId = payload['callId'] ?? '';

    if (response.actionId == 'action_call_reject') {
      final currentUser = FirebaseAuth.instance.currentUser;
      if (callId.isNotEmpty && currentUser != null) {
        final callService = CallService();
        await callService.rejectCall(callId, currentUser.uid);

        final localNotif = FlutterLocalNotificationsPlugin();
        await localNotif.cancel(_stableNotificationId(callId));
      }
    } else if (response.actionId == 'action_call_accept') {
      // The action callback can run before a Flutter UI and navigator exist.
      // Persist the intent; initialize() consumes it after application launch.
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString('pending_call_accept', jsonEncode(payload));
    }
  }
}

void _onDidReceiveNotificationResponse(NotificationResponse response) {
  final payloadStr = response.payload;
  if (payloadStr == null) return;

  Map<String, dynamic> payload;
  try {
    payload = jsonDecode(payloadStr);
  } catch (e) {
    AppLogger.error(
      "[NotificationService] Failed to parse payload in foreground callback: $e",
    );
    return;
  }

  final String type = payload['type'] ?? '';

  CallDebugService.log(
    'LOCAL_NOTIF_FOREGROUND_RESPONSE',
    data: {'actionId': response.actionId, 'type': type, 'payload': payload},
  );
  if (type == 'chat') {
    _handleChatNotificationAction(payload, response.actionId, response.input);
    if (response.actionId == null) {
      _handleFcmNotificationTap(payload);
    }
  } else if (type == 'call') {
    if (response.actionId == 'action_call_reject') {
      final String callId = payload['callId'] ?? '';
      final callService = CallService();
      final currentUser = FirebaseAuth.instance.currentUser;
      if (currentUser != null) {
        callService.rejectCall(callId, currentUser.uid);
      }
      final localNotif = FlutterLocalNotificationsPlugin();
      localNotif.cancel(_stableNotificationId(callId));
    } else if (response.actionId == 'action_call_accept') {
      _openIncomingCall(payload);
    } else {
      _handleFcmNotificationTap(payload);
    }
  }
}

void _safeNavigateToChat(String chatId, AppUser otherUser, {int retries = 10}) {
  final state = navigatorKey.currentState;
  if (state == null) {
    if (retries > 0) {
      AppLogger.debug(
        "[NotificationService] NavigatorState null, retrying in 500ms... ($retries left)",
      );
      Future.delayed(const Duration(milliseconds: 500), () {
        _safeNavigateToChat(chatId, otherUser, retries: retries - 1);
      });
    } else {
      AppLogger.error(
        "[NotificationService] Failed to navigate to chat: NavigatorState is null",
      );
    }
    return;
  }

  // Wrap navigation triggers in post frame callbacks to prevent lock crashes
  WidgetsBinding.instance.addPostFrameCallback((_) {
    final callManager = CallManager.instance;
    if (callManager.isCallActive && !callManager.isMinimized) {
      AppLogger.debug(
        "[NotificationService] Minimizing active call before navigating to chat",
      );
      callManager.minimize();
      // Wait for the route removal in minimize() to complete before pushing the new chat route
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _performChatNavigation(chatId, otherUser);
      });
    } else {
      _performChatNavigation(chatId, otherUser);
    }
  });
}

void _performChatNavigation(String chatId, AppUser otherUser) {
  final String routeName = 'chat_detail_$chatId';
  bool isAlreadyOnThisChat = false;

  SafeNavigator.popUntil((route) {
    if (route.settings.name == routeName) {
      isAlreadyOnThisChat = true;
      return true;
    }
    // Never pop the call screen dummy route setting
    if (route.settings.name == 'call_screen_route') {
      return true;
    }
    return route.isFirst;
  });

  if (!isAlreadyOnThisChat) {
    final canonicalChatId = ChatService.resolveChatId(chatId);
    SafeNavigator.push(
      MaterialPageRoute(
        settings: RouteSettings(name: routeName),
        builder: (_) => ChatDetailScreen(
          key: ValueKey('chat_${canonicalChatId}_${otherUser.uid}'),
          chatId: canonicalChatId,
          otherParticipant: otherUser,
        ),
      ),
    );
  }
}

void _handleFcmNotificationTap(Map<String, dynamic> data) {
  if (FirebaseAuth.instance.currentUser == null) {
    AppLogger.warn(
      "[NotificationService] Ignored notification tap: User is not authenticated.",
    );
    return;
  }

  AppLogger.debug(
    "[NotificationService] _handleFcmNotificationTap payload: $data",
  );
  final String type = data['type'] ?? '';

  CallDebugService.log('FCM_TAP', data: {'type': type, 'data': data});
  if (type == 'chat') {
    final String chatId = data['chatId'] ?? '';
    final String senderId = data['senderId'] ?? '';
    final String senderName = data['senderName'] ?? 'User';
    final String senderPhotoUrl = data['senderPhotoUrl'] ?? '';

    // Mark as seen on tap
    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser != null && chatId.isNotEmpty) {
      final chatService = ChatService();
      chatService.markMessagesAsDelivered(chatId, currentUser.uid);
      chatService.markMessagesAsSeen(chatId, currentUser.uid);
    }

    final otherUser = AppUser(
      uid: senderId,
      email: '',
      displayName: senderName,
      photoUrl: senderPhotoUrl,
    );

    _safeNavigateToChat(chatId, otherUser);
  } else if (type == 'call') {
    _openIncomingCall(data);
  }
}

/// Never trust call data carried by a notification.  It is a delivery hint;
/// the RTDB call record is the source of truth for recipient, caller and state.
Future<void> _openIncomingCall(
  Map<String, dynamic> notificationData, {
  int retries = 10,
}) async {
  final currentUser = FirebaseAuth.instance.currentUser;
  final callId = notificationData['callId']?.toString() ?? '';
  if (currentUser == null || callId.isEmpty) return;
  if (CallManager.instance.isCallActive ||
      CallManager.instance.pendingCallId != null) {
    return;
  }
  if (navigatorKey.currentState == null) {
    if (retries > 0) {
      Future.delayed(
        const Duration(milliseconds: 500),
        () => _openIncomingCall(notificationData, retries: retries - 1),
      );
    }
    return;
  }

  try {
    final snapshot = await CallService().getCallData(callId);
    if (!snapshot.exists || snapshot.value is! Map) return;
    final call = Map<String, dynamic>.from(snapshot.value as Map);
    final callerId = call['from']?.toString() ?? '';
    if (call['status'] != 'ringing' ||
        call['receiverId']?.toString() != currentUser.uid ||
        callerId.isEmpty) {
      return;
    }

    // If the push included a caller id, it must agree with signalling.
    final hintedCaller = notificationData['callerId']?.toString();
    if (hintedCaller != null &&
        hintedCaller.isNotEmpty &&
        hintedCaller != callerId) {
      return;
    }

    final caller =
        await FirestoreService().getUserData(callerId) ??
        AppUser(
          uid: callerId,
          email: '',
          displayName: call['callerName']?.toString() ?? 'AquaChat User',
        );
    CallManager.instance.setPendingCallId(callId);
    CallManager.instance.startCall(
      otherParticipant: caller,
      isVideo: call['callType'] == 'video' || call['type'] == 'video',
      isIncoming: true,
      initialOffer: call['offer'] is Map
          ? Map<String, dynamic>.from(call['offer'] as Map)
          : null,
      callId: callId,
    );
  } catch (error) {
    AppLogger.error(
      '[NotificationService] Could not open incoming call: $error',
    );
    if (CallManager.instance.pendingCallId == callId) {
      CallManager.instance.setPendingCallId(null);
    }
  }
}

class NotificationService {
  final FirebaseMessaging _fcm = FirebaseMessaging.instance;
  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  static String? activeChatId;

  Future<void> initialize() async {
    // Initialization Settings
    AndroidInitializationSettings androidSettings;
    bool initialized = false;

    // Try initializing with the configured launcher_icon name
    try {
      androidSettings = const AndroidInitializationSettings('launcher_icon');
      final initSettings = InitializationSettings(
        android: androidSettings,
        iOS: const DarwinInitializationSettings(),
      );
      await _localNotifications.initialize(
        initSettings,
        onDidReceiveNotificationResponse: _onDidReceiveNotificationResponse,
        onDidReceiveBackgroundNotificationResponse:
            _onDidReceiveBackgroundNotificationResponse,
      );
      initialized = true;
      AppLogger.debug(
        "[NotificationService] Successfully initialized notifications with 'launcher_icon'",
      );
    } catch (e) {
      AppLogger.error(
        "[NotificationService] Failed to initialize with 'launcher_icon': $e. Trying fallback 'ic_launcher'...",
      );
    }

    // Fallback try with ic_launcher if launcher_icon fails
    if (!initialized) {
      try {
        androidSettings = const AndroidInitializationSettings('ic_launcher');
        final initSettings = InitializationSettings(
          android: androidSettings,
          iOS: const DarwinInitializationSettings(),
        );
        await _localNotifications.initialize(
          initSettings,
          onDidReceiveNotificationResponse: _onDidReceiveNotificationResponse,
          onDidReceiveBackgroundNotificationResponse:
              _onDidReceiveBackgroundNotificationResponse,
        );
        initialized = true;
        AppLogger.debug(
          "[NotificationService] Successfully initialized notifications with fallback 'ic_launcher'",
        );
      } catch (e) {
        AppLogger.error(
          "[NotificationService] Failed to initialize notifications with fallback 'ic_launcher': $e",
        );
      }
    }

    // Safe fallback try with @mipmap/launcher_icon as string if others fail
    if (!initialized) {
      try {
        androidSettings = const AndroidInitializationSettings(
          '@mipmap/launcher_icon',
        );
        final initSettings = InitializationSettings(
          android: androidSettings,
          iOS: const DarwinInitializationSettings(),
        );
        await _localNotifications.initialize(
          initSettings,
          onDidReceiveNotificationResponse: _onDidReceiveNotificationResponse,
          onDidReceiveBackgroundNotificationResponse:
              _onDidReceiveBackgroundNotificationResponse,
          // Let it handle empty or missing fallback silently to avoid startup crashes
        );
        initialized = true;
        AppLogger.debug(
          "[NotificationService] Successfully initialized notifications with '@mipmap/launcher_icon'",
        );
      } catch (e) {
        AppLogger.error(
          "[NotificationService] Final fallback attempt failed: $e. Notifications may not show launcher icon, but startup did not crash.",
        );
      }

      if (initialized) {
        await _ensureAndroidChannels(_localNotifications);
      }
    }

    // This is the sole runtime prompt for Android 13+ and iOS. Asking through
    // two plugins can result in a confusing duplicate permission flow.
    NotificationSettings settings = await _fcm.requestPermission(
      alert: true,
      badge: true,
      sound: true,
      provisional: false,
    );

    if (settings.authorizationStatus == AuthorizationStatus.authorized) {
      AppLogger.debug('User granted notification permissions');
    }

    // FCM token generation
    String? token = await _fcm.getToken();
    AppLogger.debug(
      "FCM token obtained: ${token != null ? 'present' : 'unavailable'}",
    );
    if (token != null) {
      await _updateTokenInDatabase(token);
    }

    // FCM token refresh listener
    _fcm.onTokenRefresh.listen((newToken) async {
      AppLogger.debug("FCM token refreshed");
      await _updateTokenInDatabase(newToken);
    });

    // Listen to Auth State changes to automatically upload/refresh tokens
    FirebaseAuth.instance.authStateChanges().listen((user) async {
      if (user != null) {
        try {
          String? currentToken = await _fcm.getToken();
          if (currentToken != null) {
            await FirestoreService().updateFCMToken(user.uid, currentToken);
          }
        } catch (e) {
          AppLogger.error(
            "[NotificationService] Auth state token update failed: $e",
          );
        }
        await _retryPendingReplies();
      }
    });

    // Handle background messages
    FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);

    // Handle background click responses (when app is in background but not killed)
    FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
      AppLogger.debug(
        "[NotificationService] App opened via FCM notification tap: ${message.messageId}",
      );
      _handleFcmNotificationTap(message.data);
    });

    // Handle background click responses (when app was terminated and opened)
    _fcm.getInitialMessage().then((RemoteMessage? message) {
      if (message != null) {
        AppLogger.debug(
          "[NotificationService] App launched from terminated state via FCM notification tap: ${message.messageId}",
        );
        Future.delayed(const Duration(milliseconds: 1000), () {
          _handleFcmNotificationTap(message.data);
        });
      }
    });

    // Flutter Local Notifications has a separate terminated-state launch path.
    // Without this, tapping Reply/Accept after Android has killed the process
    // opens the app but loses the action payload.
    final launchDetails = await _localNotifications
        .getNotificationAppLaunchDetails();
    final launchResponse = launchDetails?.notificationResponse;
    if (launchDetails?.didNotificationLaunchApp == true &&
        launchResponse != null) {
      Future.delayed(const Duration(seconds: 1), () {
        _onDidReceiveNotificationResponse(launchResponse);
      });
    }

    final preferences = await SharedPreferences.getInstance();
    final pendingCall = preferences.getString('pending_call_accept');
    if (pendingCall != null) {
      await preferences.remove('pending_call_accept');
      try {
        final payload = Map<String, dynamic>.from(
          jsonDecode(pendingCall) as Map,
        );
        Future.delayed(
          const Duration(seconds: 1),
          () => _openIncomingCall(payload),
        );
      } catch (_) {
        // A malformed local preference must not prevent startup.
      }
    }
    await _retryPendingReplies();

    // Handle foreground messages
    FirebaseMessaging.onMessage.listen((RemoteMessage message) {
      AppLogger.debug("Handling foreground message: ${message.messageId}");
      final data = message.data;
      final String type = data['type'] ?? '';

      CallDebugService.log(
        'FCM_FOREGROUND_MESSAGE',
        data: {'messageId': message.messageId, 'type': type},
      );

      if (type == 'chat') {
        final String chatId = data['chatId'] ?? '';
        final String messageId = data['messageId'] ?? '';
        final currentUser = FirebaseAuth.instance.currentUser;
        if (currentUser != null && chatId.isNotEmpty && messageId.isNotEmpty) {
          ChatService().markMessageAsDelivered(
            chatId,
            messageId,
            currentUser.uid,
          );
        }
        if (chatId != activeChatId) {
          showChatNotification(data);
        } else {
          AppLogger.debug(
            "Suppressed notification for currently active chat: $chatId",
          );
        }
      } else if (type == 'call') {
        // The RTDB listener is the authoritative call source. Opening directly
        // here avoids a foreground notification racing that listener and
        // producing a second incoming-call surface.
        _openIncomingCall(data);
      } else if (type == 'call_cancel') {
        NotificationService.cancelIncomingCallNotification(
          data['callId']?.toString(),
        );
      }
    });
  }

  Future<void> _retryPendingReplies() async {
    if (FirebaseAuth.instance.currentUser == null) return;
    final preferences = await SharedPreferences.getInstance();
    final encoded = preferences.getString('pending_notification_replies');
    if (encoded == null) return;
    try {
      final entries = (jsonDecode(encoded) as List)
          .whereType<Map>()
          .map((value) => Map<String, dynamic>.from(value))
          .toList();
      await preferences.remove('pending_notification_replies');
      for (final entry in entries) {
        await _handleChatNotificationAction(
          Map<String, dynamic>.from(entry['payload'] as Map),
          'action_reply',
          entry['input']?.toString(),
        );
      }
    } catch (error) {
      AppLogger.error(
        '[NotificationService] Pending reply recovery failed: $error',
      );
    }
  }

  Future<void> _updateTokenInDatabase(String token) async {
    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser != null) {
      await FirestoreService().updateFCMToken(currentUser.uid, token);
    }
  }

  Future<String?> getToken() async => await _fcm.getToken();

  Future<void> showChatNotification(Map<String, dynamic> data) async {
    await showChatNotificationStatic(data);
  }

  Future<void> showIncomingCallNotification(Map<String, dynamic> data) async {
    await showIncomingCallNotificationStatic(data);
  }

  static Future<ByteArrayAndroidBitmap?> _getAvatarBitmap(
    String? photoUrl,
  ) async {
    if (photoUrl == null || photoUrl.isEmpty) return null;
    try {
      final response = await HttpClient()
          .getUrl(Uri.parse(photoUrl))
          .then((req) => req.close());
      final bytes = await consolidateHttpClientResponseBytes(response);
      return ByteArrayAndroidBitmap(bytes);
    } catch (e) {
      AppLogger.debug('[NotificationService] Avatar download failed: $e');
      return null;
    }
  }

  static Future<void> showChatNotificationStatic(
    Map<String, dynamic> data,
  ) async {
    final localNotifications = FlutterLocalNotificationsPlugin();

    final String chatId = data['chatId'] ?? '';
    if (chatId.isEmpty) return;
    final String eventId =
        data['eventId']?.toString() ?? data['messageId']?.toString() ?? '';
    if (eventId.isNotEmpty &&
        !await _claimClientEvent('notification_displayed_$eventId')) {
      return;
    }
    final String senderId = data['senderId'] ?? '';
    final String senderName = data['senderName'] ?? 'User';
    final String senderPhotoUrl = data['senderPhotoUrl'] ?? '';
    final String title = data['title'] ?? 'New Message';
    final String body = data['body'] ?? 'New message';
    final isMuted = data['silent'] == 'true';
    final showPreview = data['preview'] != 'false';

    final payload = jsonEncode({
      'type': 'chat',
      'chatId': chatId,
      'senderId': senderId,
      'senderName': senderName,
      'senderPhotoUrl': senderPhotoUrl,
      'messageId': data['messageId'],
      'eventId': eventId,
    });

    await _ensureAndroidChannels(localNotifications);
    final avatarBitmap = await _getAvatarBitmap(
      senderPhotoUrl,
    ).timeout(const Duration(seconds: 2), onTimeout: () => null);
    final preferences = await SharedPreferences.getInstance();
    final notificationCount =
        (preferences.getInt('notification_count_$chatId') ?? 0) + 1;
    await preferences.setInt('notification_count_$chatId', notificationCount);
    final previewKey = 'notification_previews_$chatId';
    final previews = List<String>.from(
      jsonDecode(preferences.getString(previewKey) ?? '[]') as List,
    );
    previews.add(body);
    final recentPreviews = previews.length > 5
        ? previews.sublist(previews.length - 5)
        : previews;
    await preferences.setString(previewKey, jsonEncode(recentPreviews));

    final AndroidNotificationDetails androidDetails =
        AndroidNotificationDetails(
          'messages_channel',
          'Chats',
          channelDescription: 'Incoming chat message notifications',
          importance: isMuted ? Importance.low : Importance.max,
          priority: isMuted ? Priority.low : Priority.high,
          playSound: !isMuted,
          enableVibration: !isMuted,
          largeIcon: avatarBitmap,
          groupKey: 'chat_$chatId',
          groupAlertBehavior: GroupAlertBehavior.summary,
          styleInformation: InboxStyleInformation(recentPreviews),
          category: AndroidNotificationCategory.message,
          visibility: showPreview
              ? NotificationVisibility.public
              : NotificationVisibility.private,
          actions: <AndroidNotificationAction>[
            const AndroidNotificationAction(
              'action_reply',
              'Reply',
              inputs: <AndroidNotificationActionInput>[
                AndroidNotificationActionInput(label: 'Type a reply...'),
              ],
              showsUserInterface: false,
            ),
            const AndroidNotificationAction(
              'action_mark_read',
              'Mark as Read',
              showsUserInterface: false,
            ),
          ],
        );

    final AndroidNotificationDetails summaryDetails =
        AndroidNotificationDetails(
          'messages_channel',
          'Chats',
          channelDescription: 'Incoming chat message notifications',
          importance: isMuted ? Importance.low : Importance.max,
          priority: isMuted ? Priority.low : Priority.high,
          groupKey: 'chat_$chatId',
          setAsGroupSummary: true,
          groupAlertBehavior: GroupAlertBehavior.summary,
          styleInformation: InboxStyleInformation(
            recentPreviews,
            contentTitle: '$notificationCount new messages',
          ),
        );

    await localNotifications.show(
      _stableNotificationId(chatId),
      title,
      body,
      NotificationDetails(android: androidDetails),
      payload: payload,
    );

    await localNotifications.show(
      _stableNotificationId(chatId, offset: 1),
      title,
      notificationCount == 1 ? body : '$notificationCount new messages',
      NotificationDetails(android: summaryDetails),
      payload: payload,
    );
  }

  static Future<void> showIncomingCallNotificationStatic(
    Map<String, dynamic> data,
  ) async {
    AppLogger.debug(
      "[NotificationService] Incoming call notification received: $data",
    );
    final localNotifications = FlutterLocalNotificationsPlugin();

    final String callId = data['callId'] ?? '';
    if (callId.isEmpty) return;
    final String eventId = data['eventId']?.toString() ?? callId;
    if (!await _claimClientEvent(
      'call_notification_displayed_$eventId',
      ttl: const Duration(minutes: 2),
    )) {
      return;
    }
    final String callerId = data['callerId'] ?? '';
    final String callerName = data['callerName'] ?? 'AquaChat User';
    final String callerPhotoUrl = data['callerPhotoUrl'] ?? '';
    final bool isVideo = data['isVideo'] == 'true' || data['isVideo'] == true;
    final String sdp = data['sdp'] ?? '';

    CallDebugService.log(
      'SHOW_INCOMING_CALL_NOTIFICATION',
      data: {'callId': callId, 'callerId': callerId, 'isVideo': isVideo},
    );

    final payload = jsonEncode({
      'type': 'call',
      'callId': callId,
      'callerId': callerId,
      'callerName': callerName,
      'callerPhotoUrl': callerPhotoUrl,
      'isVideo': isVideo,
      'sdp': sdp,
    });

    await _ensureAndroidChannels(localNotifications);

    final AndroidNotificationDetails androidDetails =
        AndroidNotificationDetails(
          'calls_channel',
          'Calls',
          channelDescription: 'Incoming call notifications',
          importance: Importance.max,
          priority: Priority.high,
          playSound: true,
          enableVibration: true,
          ongoing: true,
          category: AndroidNotificationCategory.call,
          fullScreenIntent: true,
          timeoutAfter: 30000,
          visibility: NotificationVisibility.public,
          actions: <AndroidNotificationAction>[
            const AndroidNotificationAction(
              'action_call_accept',
              'Accept',
              showsUserInterface: true,
            ),
            const AndroidNotificationAction(
              'action_call_reject',
              'Reject',
              showsUserInterface: false,
            ),
          ],
        );

    await localNotifications.show(
      _stableNotificationId(callId),
      isVideo ? 'Incoming Video Call' : 'Incoming Voice Call',
      'from $callerName',
      NotificationDetails(android: androidDetails),
      payload: payload,
    );
  }

  static Future<void> cancelIncomingCallNotification(String? callId) async {
    if (callId == null || callId.isEmpty) return;
    await FlutterLocalNotificationsPlugin().cancel(
      _stableNotificationId(callId),
    );
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove('call_notification_displayed_call_$callId');
  }
}
