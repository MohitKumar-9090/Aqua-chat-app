import 'dart:convert';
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
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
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

  CallDebugService.log('FCM_BACKGROUND_MESSAGE', data: {
    'messageId': message.messageId,
    'type': message.data['type'],
  });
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

    if (message.notification != null) {
      AppLogger.debug(
        "[NotificationService] Background chat notification already displayed by system tray. Skipping duplicate local notification.",
      );
      return;
    }
    await NotificationService.showChatNotificationStatic(data);
  } else if (type == 'call') {
    AppLogger.debug(
      "[NotificationService] Background/Killed FCM incoming call notification received: $data",
    );
    await NotificationService.showIncomingCallNotificationStatic(data);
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

  CallDebugService.log('LOCAL_NOTIF_BACKGROUND_RESPONSE', data: {
    'actionId': response.actionId,
    'type': type,
    'payload': payload,
  });

  if (type == 'chat') {
    final String chatId = payload['chatId'] ?? '';

    if (response.actionId == 'action_reply' && response.input != null) {
      final String replyText = response.input!;
      final currentUser = FirebaseAuth.instance.currentUser;
      if (currentUser != null && chatId.isNotEmpty) {
        final chatService = ChatService();
        final message = MessageModel(
          id: '',
          senderId: currentUser.uid,
          senderName: currentUser.displayName ?? 'User',
          type: 'text',
          body: replyText,
          createdAt: DateTime.now(),
        );
        await chatService.sendMessage(chatId, message);

        final localNotif = FlutterLocalNotificationsPlugin();
        await localNotif.cancel(chatId.hashCode);
      }
    } else if (response.actionId == 'action_mark_read') {
      final currentUser = FirebaseAuth.instance.currentUser;
      if (currentUser != null && chatId.isNotEmpty) {
        final chatService = ChatService();
        await chatService.markMessagesAsDelivered(chatId, currentUser.uid);
        await chatService.markMessagesAsSeen(chatId, currentUser.uid);

        final localNotif = FlutterLocalNotificationsPlugin();
        await localNotif.cancel(chatId.hashCode);
      }
    }
  } else if (type == 'call') {
    final String callId = payload['callId'] ?? '';
    final String callerId = payload['callerId'] ?? '';

    if (response.actionId == 'action_call_reject') {
      if (callId.isNotEmpty && callerId.isNotEmpty) {
        final callService = CallService();
        await callService.rejectCall(callId, callerId);

        final localNotif = FlutterLocalNotificationsPlugin();
        await localNotif.cancel(callId.hashCode);
      }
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

  CallDebugService.log('LOCAL_NOTIF_FOREGROUND_RESPONSE', data: {
    'actionId': response.actionId,
    'type': type,
    'payload': payload,
  });
  if (type == 'chat' || type == 'call') {
    if (response.actionId == 'action_call_reject') {
      final String callId = payload['callId'] ?? '';
      final String callerId = payload['callerId'] ?? '';
      final callService = CallService();
      callService.rejectCall(callId, callerId);
      final localNotif = FlutterLocalNotificationsPlugin();
      localNotif.cancel(callId.hashCode);
    } else {
      _handleFcmNotificationTap(payload);
    }
  }
}

void _safeNavigateToChat(String chatId, AppUser otherUser, {int retries = 10}) {
  final state = navigatorKey.currentState;
  if (state == null) {
    if (retries > 0) {
      AppLogger.debug("[NotificationService] NavigatorState null, retrying in 500ms... ($retries left)");
      Future.delayed(const Duration(milliseconds: 500), () {
        _safeNavigateToChat(chatId, otherUser, retries: retries - 1);
      });
    } else {
      AppLogger.error("[NotificationService] Failed to navigate to chat: NavigatorState is null");
    }
    return;
  }

  // Wrap navigation triggers in post frame callbacks to prevent lock crashes
  WidgetsBinding.instance.addPostFrameCallback((_) {
    final callManager = CallManager.instance;
    if (callManager.isCallActive && !callManager.isMinimized) {
      AppLogger.debug("[NotificationService] Minimizing active call before navigating to chat");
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
    SafeNavigator.push(
      MaterialPageRoute(
        settings: RouteSettings(name: routeName),
        builder: (_) => ChatDetailScreen(
          chatId: chatId,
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

  CallDebugService.log('FCM_TAP', data: {
    'type': type,
    'data': data,
  });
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
    final String callId = data['callId'] ?? '';
    final String callerId = data['callerId'] ?? '';
    final String callerName = data['callerName'] ?? 'User';
    final String callerPhotoUrl = data['callerPhotoUrl'] ?? '';
    final bool isVideo = data['isVideo'] == true || data['isVideo'] == 'true';
    final String sdpStr = data['sdp'] ?? '';

    final otherParticipant = AppUser(
      uid: callerId,
      email: '',
      displayName: callerName,
      photoUrl: callerPhotoUrl,
    );

    Map<String, dynamic>? initialOffer;
    if (sdpStr.isNotEmpty) {
      initialOffer = {'type': 'offer', 'sdp': sdpStr};
    }

    CallManager.instance.startCall(
      otherParticipant: otherParticipant,
      isVideo: isVideo,
      isIncoming: true,
      callId: callId,
      initialOffer: initialOffer,
    );
  }
}

class NotificationService {
  final FirebaseMessaging _fcm = FirebaseMessaging.instance;
  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  static String? activeChatId;

  Future<void> initialize() async {
    // Android Channels setup with HIGH importance
    const AndroidNotificationChannel msgChannel = AndroidNotificationChannel(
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

    await _localNotifications
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(msgChannel);

    await _localNotifications
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(callChannel);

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
      AppLogger.debug("[NotificationService] Successfully initialized notifications with 'launcher_icon'");
    } catch (e) {
      AppLogger.error("[NotificationService] Failed to initialize with 'launcher_icon': $e. Trying fallback 'ic_launcher'...");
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
        AppLogger.debug("[NotificationService] Successfully initialized notifications with fallback 'ic_launcher'");
      } catch (e) {
        AppLogger.error("[NotificationService] Failed to initialize notifications with fallback 'ic_launcher': $e");
      }
    }

    // Safe fallback try with @mipmap/launcher_icon as string if others fail
    if (!initialized) {
      try {
        androidSettings = const AndroidInitializationSettings('@mipmap/launcher_icon');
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
        AppLogger.debug("[NotificationService] Successfully initialized notifications with '@mipmap/launcher_icon'");
      } catch (e) {
        AppLogger.error("[NotificationService] Final fallback attempt failed: $e. Notifications may not show launcher icon, but startup did not crash.");
      }
    }

    // Request permission explicitly for Android 13+ using permission_handler
    if (Platform.isAndroid) {
      try {
        final status = await Permission.notification.status;
        if (status.isDenied) {
          await Permission.notification.request();
        }
      } catch (e) {
        AppLogger.error("[NotificationService] Permission request failed: $e");
      }
    }

    // Request permissions for Android 13+ and iOS
    NotificationSettings settings = await _fcm.requestPermission(
      alert: true,
      badge: true,
      sound: true,
      provisional: false,
    );

    if (settings.authorizationStatus == AuthorizationStatus.authorized) {
      debugPrint('User granted notification permissions');
    }

    // FCM token generation
    String? token = await _fcm.getToken();
    AppLogger.debug("FCM Token Generated: $token");
    if (token != null) {
      await _updateTokenInDatabase(token);
    }

    // FCM token refresh listener
    _fcm.onTokenRefresh.listen((newToken) async {
      AppLogger.debug("FCM Token Refreshed: $newToken");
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
          AppLogger.error("[NotificationService] Auth state token update failed: $e");
        }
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

    // Handle foreground messages
    FirebaseMessaging.onMessage.listen((RemoteMessage message) {
      debugPrint("Handling foreground message: ${message.messageId}");
      final data = message.data;
      final String type = data['type'] ?? '';

      CallDebugService.log('FCM_FOREGROUND_MESSAGE', data: {
        'messageId': message.messageId,
        'type': type,
      });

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
          debugPrint(
            "Suppressed notification for currently active chat: $chatId",
          );
        }
      } else if (type == 'call') {
        showIncomingCallNotification(data);
      }
    });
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
    final String senderId = data['senderId'] ?? '';
    final String senderName = data['senderName'] ?? 'User';
    final String senderPhotoUrl = data['senderPhotoUrl'] ?? '';
    final String title = data['title'] ?? 'New Message';
    final String body = data['body'] ?? '';
    final isMuted = data['silent'] == 'true';

    final payload = jsonEncode({
      'type': 'chat',
      'chatId': chatId,
      'senderId': senderId,
      'senderName': senderName,
      'senderPhotoUrl': senderPhotoUrl,
    });

    final avatarBitmap = await _getAvatarBitmap(senderPhotoUrl);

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
          category: AndroidNotificationCategory.message,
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
        );

    await localNotifications.show(
      chatId.hashCode,
      title,
      body,
      NotificationDetails(android: androidDetails),
      payload: payload,
    );

    await localNotifications.show(
      chatId.hashCode + 999,
      title,
      'Group Summary',
      NotificationDetails(android: summaryDetails),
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
    final String callerId = data['callerId'] ?? '';
    final String callerName = data['callerName'] ?? 'AquaChat User';
    final String callerPhotoUrl = data['callerPhotoUrl'] ?? '';
    final bool isVideo = data['isVideo'] == 'true' || data['isVideo'] == true;
    final String sdp = data['sdp'] ?? '';

    CallDebugService.log('SHOW_INCOMING_CALL_NOTIFICATION', data: {
      'callId': callId,
      'callerId': callerId,
      'isVideo': isVideo,
    });

    final payload = jsonEncode({
      'type': 'call',
      'callId': callId,
      'callerId': callerId,
      'callerName': callerName,
      'callerPhotoUrl': callerPhotoUrl,
      'isVideo': isVideo,
      'sdp': sdp,
    });

    final AndroidNotificationDetails androidDetails =
        AndroidNotificationDetails(
          'calls_channel',
          'Calls',
          channelDescription: 'Incoming call notifications',
          importance: Importance.max,
          priority: Priority.high,
          playSound: true,
          ongoing: true,
          category: AndroidNotificationCategory.call,
          fullScreenIntent: true,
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
      callId.hashCode,
      isVideo ? 'Incoming Video Call' : 'Incoming Voice Call',
      'from $callerName',
      NotificationDetails(android: androidDetails),
      payload: payload,
    );
  }
}
