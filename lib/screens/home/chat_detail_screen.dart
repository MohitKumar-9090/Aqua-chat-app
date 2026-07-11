import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:record/record.dart';
import 'package:path_provider/path_provider.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:share_plus/share_plus.dart';
import '../../services/call_manager.dart';
import '../../services/call_debug_service.dart';
import 'user_info_screen.dart';
import '../../models/user_model.dart';
import '../../models/message_model.dart';
import '../../utils/constants.dart';
import '../../utils/theme.dart';
import '../../utils/logger.dart';
import '../../widgets/user_avatar.dart';
import '../../widgets/media_viewers.dart';
import '../../services/chat_service.dart';
import '../../services/chat_export_service.dart';
import '../../services/firestore_service.dart';
import '../../services/cloudinary_service.dart';
import '../../services/typing_service.dart';
import '../../services/presence_service.dart';
import '../../providers/auth_provider.dart';
import '../../services/notification_service.dart';
import '../../services/connection_service.dart';
import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../../models/chat_model.dart';
import '../../widgets/custom_button.dart';
import 'group_info_screen.dart';
import '../../widgets/chat/message_status_indicator.dart';

class ChatDetailScreen extends StatefulWidget {
  final String? chatId;
  final AppUser otherParticipant;

  const ChatDetailScreen({
    super.key,
    this.chatId,
    required this.otherParticipant,
  });

  @override
  State<ChatDetailScreen> createState() => _ChatDetailScreenState();
}

class _ChatDetailScreenState extends State<ChatDetailScreen> {
  final TextEditingController _messageController = TextEditingController();
  final ImagePicker _picker = ImagePicker();
  final AudioRecorder _audioRecorder = AudioRecorder();
  final FocusNode _messageFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();
  final Map<String, MessageModel> _messageCache = {};
  final Map<String, GlobalKey> _messageKeys = {};
  final Set<String> _selectedMessageIds = {};

  // Optimistic Messaging State
  final List<MessageModel> _pendingMessages = [];
  final Map<String, String> _pendingMessageStatuses = {};
  final Map<String, DateTime> _sendStartTime = {};

  String? _currentChatId;
  bool _isRecording = false;
  bool _isUploading = false;
  bool _showSendButton = false;
  bool _isSelectionMode = false;
  bool _isSearchMode = false;
  String _searchQuery = '';
  int _activeSearchIndex = 0;
  List<String> _searchResultIds = [];
  MessageModel? _replyingTo;
  bool _showEmojiPicker = false;
  bool _canSendCachedValue = true;

  final _openStopwatch = Stopwatch()..start();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _openStopwatch.stop();
      AppLogger.debug("[PERF_PROFILE] Time taken to open ChatDetailScreen: ${_openStopwatch.elapsedMilliseconds} ms");
      _initChatIfMissing();
      _precheckCanSend();
    });
    _currentChatId = widget.chatId;
    NotificationService.activeChatId = _currentChatId;
    if (CallManager.instance.isCallActive) {
      CallDebugService.log('OPEN_CHAT_DURING_CALL', data: {
        'chatId': widget.chatId,
        'otherUid': widget.otherParticipant.uid,
      });
    }
    _messageController.addListener(_handleTextChange);
    _messageFocusNode.addListener(() {
      setState(() {
        if (_messageFocusNode.hasFocus) {
          _showEmojiPicker = false;
        }
      });
    });
    if (_currentChatId != null) {
      _markRead();
    }
  }

  void _handleTextChange() {
    final shouldShow = _messageController.text.trim().isNotEmpty;
    if (shouldShow != _showSendButton) {
      setState(() => _showSendButton = shouldShow);
    }

    // Trigger typing indicator
    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    final typingService = Provider.of<TypingService>(context, listen: false);
    if (authProvider.firebaseUser != null && _currentChatId != null) {
      typingService.setTyping(_currentChatId!, authProvider.firebaseUser!.uid);
    }
  }

  void _markRead() {
    final uid = Provider.of<AuthProvider>(
      context,
      listen: false,
    ).firebaseUser?.uid;
    if (uid != null && _currentChatId != null) {
      final chatService = Provider.of<ChatService>(context, listen: false);
      chatService.markMessagesAsDelivered(_currentChatId!, uid);
      chatService.markMessagesAsSeen(_currentChatId!, uid);
    }
  }

  @override
  void dispose() {
    NotificationService.activeChatId = null;
    _messageController.removeListener(_handleTextChange);
    _messageController.dispose();
    _searchController.dispose();
    _scrollController.dispose();
    _audioRecorder.dispose();
    _messageFocusNode.dispose();
    super.dispose();
  }

  Future<void> _initChatIfMissing() async {
    if (_currentChatId == null) {
      final authProvider = Provider.of<AuthProvider>(context, listen: false);
      final chatService = Provider.of<ChatService>(context, listen: false);
      final currentUser = authProvider.appUser!;

      _currentChatId = await chatService.getOrCreateDirectChat(
        currentUser.uid,
        widget.otherParticipant.uid,
        widget.otherParticipant.displayName ?? 'User',
      );
      NotificationService.activeChatId = _currentChatId;
      setState(() {});
      _markRead();
    }
  }

  List<MessageModel> get _selectedMessages {
    return _selectedMessageIds
        .map((id) => _messageCache[id])
        .whereType<MessageModel>()
        .where((message) => !message.isDeleted && message.type != 'deleted')
        .toList();
  }

  bool _isBlockedByMe(AppUser? currentUser, AppUser peer) {
    return currentUser?.blockedUsers.contains(peer.uid) ?? false;
  }

  bool _isBlockedByOther(AppUser? currentUser, AppUser peer) {
    final currentUid = currentUser?.uid;
    if (currentUid == null) return false;
    return peer.blockedUsers.contains(currentUid) ||
        (currentUser?.blockedBy.contains(peer.uid) ?? false);
  }

  Future<void> _precheckCanSend() async {
    try {
      final authProvider = Provider.of<AuthProvider>(context, listen: false);
      final currentUser = authProvider.appUser;
      if (currentUser == null) return;
      
      final isGroupChat = _currentChatId != null && _currentChatId!.startsWith('group_');
      if (isGroupChat) {
        if (mounted) {
          setState(() {
            _canSendCachedValue = true;
          });
        }
        return;
      }

      final isBlockedByMe = currentUser.blockedUsers.contains(widget.otherParticipant.uid);
      final isBlockedByOther = currentUser.blockedBy.contains(widget.otherParticipant.uid);
      final isBlocked = isBlockedByMe || isBlockedByOther;

      if (isBlocked) {
        if (mounted) {
          setState(() {
            _canSendCachedValue = false;
          });
        }
        return;
      }
      
      final connected = currentUser.friendIds.contains(widget.otherParticipant.uid);
      if (!connected) {
        if (mounted) {
          setState(() {
            _canSendCachedValue = false;
          });
        }
        return;
      }
      
      if (mounted) {
        setState(() {
          _canSendCachedValue = true;
        });
      }
    } catch (e) {
      AppLogger.error("[ChatDetailScreen] error during precheck: $e");
    }
  }

  Future<bool> _canSendToPeer() async {
    await _precheckCanSend();
    
    if (!_canSendCachedValue) {
      // Active Room Verification fallback check to bypass sync lag issues on reconnection
      final authProvider = Provider.of<AuthProvider>(context, listen: false);
      final currentUser = authProvider.appUser;
      if (currentUser != null) {
        final isBlockedByMe = currentUser.blockedUsers.contains(widget.otherParticipant.uid);
        final isBlockedByOther = currentUser.blockedBy.contains(widget.otherParticipant.uid);
        if (!isBlockedByMe && !isBlockedByOther) {
          final connectionService = Provider.of<ConnectionService>(context, listen: false);
          final actuallyConnected = await connectionService.isConnected(
            currentUser.uid,
            widget.otherParticipant.uid,
          );
          if (actuallyConnected) {
            if (mounted) {
              setState(() {
                _canSendCachedValue = true;
              });
            }
            return true;
          }
        }
      }

      if (mounted) {
        final authProvider = Provider.of<AuthProvider>(context, listen: false);
        final currentUser = authProvider.appUser;
        if (currentUser != null) {
          final isBlockedByMe = currentUser.blockedUsers.contains(widget.otherParticipant.uid);
          final isBlockedByOther = currentUser.blockedBy.contains(widget.otherParticipant.uid);
          final isBlocked = isBlockedByMe || isBlockedByOther;

          if (isBlocked) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('You cannot send messages to this contact.'),
                backgroundColor: kErrorColor,
              ),
            );
          } else {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Connect first to continue.')),
            );
          }
        }
      }
      return false;
    }
    
    return true;
  }

  void _enterSelectionMode(MessageModel message) {
    if (message.id.startsWith('temp_')) return;
    setState(() {
      _isSearchMode = false;
      _isSelectionMode = true;
      _selectedMessageIds.add(message.id);
    });
  }

  void _toggleSelection(MessageModel message) {
    if (message.id.startsWith('temp_')) return;
    setState(() {
      if (_selectedMessageIds.contains(message.id)) {
        _selectedMessageIds.remove(message.id);
      } else {
        _selectedMessageIds.add(message.id);
      }
      _isSelectionMode = _selectedMessageIds.isNotEmpty;
    });
  }

  void _clearSelection() {
    setState(() {
      _selectedMessageIds.clear();
      _isSelectionMode = false;
    });
  }

  void _openSearch() {
    setState(() {
      _selectedMessageIds.clear();
      _isSelectionMode = false;
      _isSearchMode = true;
      _searchQuery = '';
      _searchController.clear();
      _activeSearchIndex = 0;
    });
  }

  void _closeSearch() {
    setState(() {
      _isSearchMode = false;
      _searchQuery = '';
      _searchController.clear();
      _activeSearchIndex = 0;
      _searchResultIds = [];
    });
  }

  void _updateSearchResults(List<MessageModel> messages) {
    if (_searchQuery.trim().isEmpty) {
      _searchResultIds = [];
      _activeSearchIndex = 0;
      return;
    }

    final query = _searchQuery.toLowerCase();
    _searchResultIds = messages
        .where(
          (message) => _searchableText(message).toLowerCase().contains(query),
        )
        .map((message) => message.id)
        .toList();

    if (_activeSearchIndex >= _searchResultIds.length) {
      _activeSearchIndex = _searchResultIds.isEmpty
          ? 0
          : _searchResultIds.length - 1;
    }
  }

  String _searchableText(MessageModel message) {
    return [
      message.senderName,
      message.body,
      message.fileName ?? '',
      message.type,
    ].join(' ');
  }

  bool _isCurrentSearchResult(MessageModel message) {
    return _searchResultIds.isNotEmpty &&
        _activeSearchIndex < _searchResultIds.length &&
        _searchResultIds[_activeSearchIndex] == message.id;
  }

  void _moveSearchResult(int delta) {
    if (_searchResultIds.isEmpty) return;
    setState(() {
      _activeSearchIndex =
          (_activeSearchIndex + delta) % _searchResultIds.length;
      if (_activeSearchIndex < 0) {
        _activeSearchIndex = _searchResultIds.length - 1;
      }
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final key = _messageKeys[_searchResultIds[_activeSearchIndex]];
      final context = key?.currentContext;
      if (context != null) {
        Scrollable.ensureVisible(
          context,
          duration: const Duration(milliseconds: 250),
          alignment: 0.35,
        );
      }
    });
  }

  Future<void> _sendMessage({
    String type = 'text',
    String? mediaUrl,
    String? fileName,
  }) async {
    final text = _messageController.text.trim();
    if (text.isEmpty && mediaUrl == null) return;
    final replyingTo = _replyingTo;

    // Capture and clear IMMEDIATELY (optimistic UX, double-tap prevention)
    _messageController.clear();
    setState(() {
      _showSendButton = false;
      _replyingTo = null;
    });
    _messageFocusNode.requestFocus(); // Keep keyboard open and active

    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    final chatService = Provider.of<ChatService>(context, listen: false);

    await _initChatIfMissing();

    if (!mounted) return;

    final currentUser = authProvider.appUser!;
    final clientCreatedAt = DateTime.now().millisecondsSinceEpoch;
    final clientCreatedAtStr = clientCreatedAt.toString();

    // Create optimistic message model
    final message = MessageModel(
      id: 'temp_$clientCreatedAt', // Temp ID representing local optimistic message
      senderId: currentUser.uid,
      senderName: currentUser.displayName ?? 'User',
      type: type,
      body: text,
      mediaUrl: mediaUrl,
      fileName: fileName,
      createdAt: DateTime.now(),
      clientCreatedAt: clientCreatedAt,
      sent: false, // Locally queued state
      replyToId: replyingTo?.id,
      replyToBody: replyingTo?.body,
      replyToName: replyingTo?.senderName,
      replyToType: replyingTo?.type,
    );

    // Profile Start Time
    final startTimeClick = DateTime.now();
    _sendStartTime[clientCreatedAtStr] = startTimeClick;

    // Insert optimistic message instantly
    setState(() {
      _pendingMessages.insert(0, message);
      _pendingMessageStatuses[clientCreatedAtStr] = 'sending';
    });

    final optimisticEnd = DateTime.now();
    debugPrint("[PERF_PROFILE] Step 1: Send Button Clicked at $startTimeClick");
    debugPrint(
      "[PERF_PROFILE] Step 2: Optimistic UI Update Start: $startTimeClick, End: $optimisticEnd, Duration: ${optimisticEnd.difference(startTimeClick).inMilliseconds} ms",
    );

    AppLogger.debug(
      "[ChatDetailScreen] _sendMessage() starting Firestore write — message type: $type, body: ${message.body}, mediaUrl: $mediaUrl",
    );

    // Validate connection before Firestore write (non-blocking to UI)
    final canSend = await _canSendToPeer();
    if (!canSend) {
      // Remove optimistic message and abort
      if (mounted) {
        setState(() {
          _pendingMessages.removeWhere(
            (m) => m.clientCreatedAt == clientCreatedAt,
          );
          _pendingMessageStatuses.remove(clientCreatedAtStr);
        });
      }
      return;
    }

    // Asynchronous non-blocking Firestore write
    final firestoreStart = DateTime.now();
    debugPrint(
      "[PERF_PROFILE] Step 3: ChatService.sendMessage() start at $firestoreStart",
    );

    chatService
        .sendMessage(_currentChatId!, message)
        .then((_) {
          final firestoreEnd = DateTime.now();
          debugPrint(
            "[PERF_PROFILE] Step 4: Firestore Write Success at $firestoreEnd, Duration: ${firestoreEnd.difference(firestoreStart).inMilliseconds} ms",
          );
          final totalSendDuration = firestoreEnd.difference(startTimeClick).inMilliseconds;
          AppLogger.debug("[PERF_PROFILE] Time taken to send a message: $totalSendDuration ms");

          if (mounted) {
            setState(() {
              _pendingMessages.removeWhere(
                (m) => m.clientCreatedAt == clientCreatedAt,
              );
              _pendingMessageStatuses.remove(clientCreatedAtStr);
            });
          }
        })
        .catchError((e) {
          AppLogger.error("[ChatDetailScreen] Firestore write FAILED: $e");
          final firestoreEnd = DateTime.now();
          debugPrint(
            "[PERF_PROFILE] Step 4: Firestore Write Failed at $firestoreEnd, Duration: ${firestoreEnd.difference(firestoreStart).inMilliseconds} ms",
          );

          if (mounted) {
            setState(() {
              _pendingMessageStatuses[clientCreatedAtStr] = 'failed';
            });
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: const Text('Failed to send message'),
                action: SnackBarAction(
                  label: 'Retry',
                  onPressed: () => _retryMessage(message),
                ),
              ),
            );
          }
        });

    // Clear typing status
    final typingService = Provider.of<TypingService>(context, listen: false);
    if (authProvider.firebaseUser != null && _currentChatId != null) {
      typingService.clearTyping(
        _currentChatId!,
        authProvider.firebaseUser!.uid,
      );
    }
  }

  void _retryMessage(MessageModel message) {
    _canSendToPeer().then((canSend) {
      if (!canSend) return;

    final clientCreatedAtStr = message.clientCreatedAt.toString();
    setState(() {
      _pendingMessageStatuses[clientCreatedAtStr] = 'sending';
    });

    final chatService = Provider.of<ChatService>(context, listen: false);
    final firestoreStart = DateTime.now();
    debugPrint(
      "[PERF_PROFILE] Step 3 (Retry): ChatService.sendMessage() start at $firestoreStart",
    );

    chatService
        .sendMessage(_currentChatId!, message)
        .then((_) {
          final firestoreEnd = DateTime.now();
          debugPrint(
            "[PERF_PROFILE] Step 4 (Retry): Firestore Write Success at $firestoreEnd, Duration: ${firestoreEnd.difference(firestoreStart).inMilliseconds} ms",
          );

          if (mounted) {
            setState(() {
              _pendingMessages.removeWhere(
                (m) => m.clientCreatedAt == message.clientCreatedAt,
              );
              _pendingMessageStatuses.remove(clientCreatedAtStr);
            });
          }
        })
        .catchError((e) {
          AppLogger.error(
            "[ChatDetailScreen] Firestore write retry FAILED: $e",
          );
          final firestoreEnd = DateTime.now();
          debugPrint(
            "[PERF_PROFILE] Step 4 (Retry): Firestore Write Failed at $firestoreEnd, Duration: ${firestoreEnd.difference(firestoreStart).inMilliseconds} ms",
          );

          if (mounted) {
            setState(() {
              _pendingMessageStatuses[clientCreatedAtStr] = 'failed';
            });
          }
        });
    });
  }

  void _pickImage() async {
    AppLogger.debug("[ChatDetailScreen] Picking image...");
    if (!await _canSendToPeer()) return;
    final XFile? image = await _picker.pickImage(source: ImageSource.gallery);
    if (image != null) {
      AppLogger.debug("[ChatDetailScreen] Image picked: ${image.path}");
      _uploadAndSend(File(image.path), 'image');
    }
  }

  void _pickVideo() async {
    AppLogger.debug("[ChatDetailScreen] Picking video...");
    if (!await _canSendToPeer()) return;
    final XFile? video = await _picker.pickVideo(source: ImageSource.gallery);
    if (video != null) {
      AppLogger.debug("[ChatDetailScreen] Video picked: ${video.path}");
      _uploadAndSend(File(video.path), 'video');
    }
  }

  void _pickFile() async {
    AppLogger.debug("[ChatDetailScreen] Picking file...");
    if (!await _canSendToPeer()) return;
    FilePickerResult? result = await FilePicker.platform.pickFiles();
    if (result != null) {
      AppLogger.debug(
        "[ChatDetailScreen] File picked: ${result.files.single.path}",
      );
      _uploadAndSend(
        File(result.files.single.path!),
        'file',
        fileName: result.files.single.name,
      );
    }
  }

  void _uploadAndSend(File file, String type, {String? fileName}) async {
    AppLogger.debug(
      "[ChatDetailScreen] _uploadAndSend() starting — Selected file path: ${file.path}, type: $type, name: $fileName",
    );
    if (!await _canSendToPeer()) return;
    setState(() => _isUploading = true);

    // PRODUCTION RESTORE: Determine and pass the correct Cloudinary resource type for voice recordings and files
    String resourceType = 'auto';
    if (type == 'image')
      resourceType = 'image';
    else if (type == 'video')
      resourceType = 'video';
    else if (type == 'voice')
      resourceType = 'video'; // Cloudinary treats audios as video resourceType
    else if (type == 'file')
      resourceType = 'raw';

    final cloudinary = Provider.of<CloudinaryService>(context, listen: false);
    final url = await cloudinary.uploadFile(file, resourceType: resourceType);
    setState(() => _isUploading = false);

    // Logging media upload results
    AppLogger.debug(
      "[ChatDetailScreen] Media upload result - type: $type, resourceType: $resourceType, success: ${url != null}, URL: $url",
    );

    if (url != null) {
      AppLogger.debug(
        "[ChatDetailScreen] Upload SUCCESS: $url. Sending message...",
      );
      _sendMessage(type: type, mediaUrl: url, fileName: fileName);
    } else {
      AppLogger.error("[ChatDetailScreen] Upload FAILED");
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Failed to upload media')));
      }
    }
  }

  void _toggleRecording() async {
    AppLogger.debug(
      "[ChatDetailScreen] Voice recording toggled. Current state: $_isRecording",
    );
    try {
      if (_isRecording) {
        // Stop recording
          final path = await _audioRecorder.stop();
          setState(() {
            _isRecording = false;
          });
          _setRecordingPresence(false);
          AppLogger.debug(
            "[ChatDetailScreen] Recording stopped. File path: $path",
        );
        if (path != null) {
          _uploadAndSend(File(path), 'voice');
        }
      } else {
        if (!await _canSendToPeer()) return;
        // Check and request permission
        if (await _audioRecorder.hasPermission()) {
          final directory = await getTemporaryDirectory();

          // Dynamically check and select the best supported audio encoder for the platform
          AudioEncoder encoder = AudioEncoder.aacLc;
          String extension = 'm4a';

          if (!await _audioRecorder.isEncoderSupported(encoder)) {
            AppLogger.debug(
              "[ChatDetailScreen] aacLc encoder not supported on this platform. Checking opus...",
            );
            if (await _audioRecorder.isEncoderSupported(AudioEncoder.opus)) {
              encoder = AudioEncoder.opus;
              extension = 'opus';
            } else {
              AppLogger.debug(
                "[ChatDetailScreen] opus encoder not supported, falling back to pcm16bits (wav)",
              );
              encoder = AudioEncoder.pcm16bits;
              extension = 'wav';
            }
          }

          final path =
              '${directory.path}/voice_${DateTime.now().millisecondsSinceEpoch}.$extension';
          AppLogger.debug(
            "[ChatDetailScreen] Starting voice recording with encoder: $encoder, extension: $extension, path: $path",
          );

          await _audioRecorder.start(
            RecordConfig(encoder: encoder),
            path: path,
          );

          setState(() {
            _isRecording = true;
          });
          _setRecordingPresence(true);
          AppLogger.debug(
            "[ChatDetailScreen] Recording started successfully at: $path",
          );
        } else {
          AppLogger.error(
            "[ChatDetailScreen] Audio recording permission denied",
          );
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Microphone permission denied')),
            );
          }
        }
      }
    } catch (e) {
      AppLogger.error("[ChatDetailScreen] Error during voice recording: $e");
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error recording audio: $e')));
      }
      setState(() {
        _isRecording = false;
      });
      _setRecordingPresence(false);
    }
  }

  void _setRecordingPresence(bool isRecording) {
    final uid = Provider.of<AuthProvider>(
      context,
      listen: false,
    ).firebaseUser?.uid;
    if (uid == null) return;
    unawaited(
      Provider.of<PresenceService>(
        context,
        listen: false,
      ).setRecordingAudio(uid, isRecording),
    );
  }

  String _formatLastSeen(DateTime lastSeen) {
    final now = DateTime.now();
    final sameDay = now.year == lastSeen.year &&
        now.month == lastSeen.month &&
        now.day == lastSeen.day;
    final yesterday = now.subtract(const Duration(days: 1));
    final wasYesterday = yesterday.year == lastSeen.year &&
        yesterday.month == lastSeen.month &&
        yesterday.day == lastSeen.day;
    final time = DateFormat('h:mm a').format(lastSeen);

    if (sameDay) return 'Last seen today at $time';
    if (wasYesterday) return 'Last seen yesterday at $time';
    return 'Last seen ${DateFormat('MMM d, h:mm a').format(lastSeen)}';
  }

  String _presenceLabel(AppUser user) {
    if (user.isOnCall) return 'On call';
    if (user.isRecordingAudio) return 'Recording audio...';
    if (user.isOnline) return 'Online';
    if (user.lastSeen != null) return _formatLastSeen(user.lastSeen!);
    return 'Offline';
  }

  Color _presenceColor(AppUser user) {
    if (user.isOnCall || user.isRecordingAudio || user.isOnline) {
      return Colors.green;
    }
    return kTextSecondaryColor;
  }

  Widget _buildSubtitle(AppUser user, {required bool isBlocked}) {
    if (isBlocked) {
      return const Text(
        'Unavailable',
        style: TextStyle(fontSize: 12, color: kTextSecondaryColor),
      );
    }

    if (user.isOnCall) {
      return const Text(
        'On call',
        style: TextStyle(
          fontSize: 12,
          color: Colors.green,
          fontWeight: FontWeight.bold,
        ),
      );
    }

    if (user.isRecordingAudio) {
      return const Text(
        'Recording audio...',
        style: TextStyle(
          fontSize: 12,
          color: Colors.green,
          fontWeight: FontWeight.bold,
        ),
      );
    }

    if (_currentChatId == null) {
      return Text(
        _presenceLabel(user),
        style: TextStyle(
          fontSize: 12,
          color: _presenceColor(user),
        ),
      );
    }

    final typingService = Provider.of<TypingService>(context, listen: false);
    return StreamBuilder<DatabaseEvent>(
      stream: typingService.getTypingStream(_currentChatId!),
      builder: (context, snapshot) {
        bool isTyping = false;
        if (snapshot.hasData && snapshot.data!.snapshot.value != null) {
          final typingData = snapshot.data!.snapshot.value;
          if (typingData is Map) {
            final userTyping = typingData[user.uid];
            if (userTyping is Map && userTyping['isTyping'] == true) {
              isTyping = true;
            }
          }
        }

        if (isTyping) {
          return const Text(
            'typing...',
            style: TextStyle(
              fontSize: 12,
              color: Colors.green,
              fontWeight: FontWeight.bold,
            ),
          );
        }

        return Text(
          _presenceLabel(user),
          style: TextStyle(
            fontSize: 12,
            color: _presenceColor(user),
          ),
        );
      },
    );
  }

  Widget _buildBlockedInputFeedback(bool isBlockedByMe) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(15),
      color: Colors.grey.withOpacity(0.1),
      child: Center(
        child: Text(
          isBlockedByMe
              ? 'You have blocked this contact. Unblock them to chat.'
              : 'You cannot send messages to this contact.',
          style: const TextStyle(
            color: kErrorColor,
            fontWeight: FontWeight.bold,
            fontSize: 13,
          ),
        ),
      ),
    );
  }

  PreferredSizeWidget _buildSelectionAppBar(AppUser currentUser) {
    return AppBar(
      flexibleSpace: AppTheme.appBarGlass(context),
      leading: IconButton(
        icon: const Icon(Icons.close),
        onPressed: _clearSelection,
      ),
      title: Text('${_selectedMessageIds.length} selected'),
      actions: [
        IconButton(
          tooltip: 'Copy',
          icon: const Icon(Icons.copy),
          onPressed: _copySelectedMessages,
        ),
        IconButton(
          tooltip: 'Share',
          icon: const Icon(Icons.share),
          onPressed: _shareSelectedMessages,
        ),
        IconButton(
          tooltip: 'Forward',
          icon: const Icon(Icons.forward),
          onPressed: () => _showForwardSheet(currentUser),
        ),
        IconButton(
          tooltip: 'Delete',
          icon: const Icon(Icons.delete_outline),
          onPressed: () => _showDeleteSelectedSheet(currentUser),
        ),
      ],
    );
  }

  PreferredSizeWidget _buildSearchAppBar() {
    final total = _searchResultIds.length;
    final active = total == 0 ? 0 : _activeSearchIndex + 1;
    return AppBar(
      flexibleSpace: AppTheme.appBarGlass(context),
      leading: IconButton(
        icon: const Icon(Icons.arrow_back),
        onPressed: _closeSearch,
      ),
      title: TextField(
        controller: _searchController,
        autofocus: true,
        decoration: const InputDecoration(
          hintText: 'Search messages',
          border: InputBorder.none,
          filled: false,
        ),
        onChanged: (value) {
          setState(() {
            _searchQuery = value;
            _activeSearchIndex = 0;
          });
        },
      ),
      actions: [
        Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text('$active/$total', style: const TextStyle(fontSize: 12)),
          ),
        ),
        IconButton(
          tooltip: 'Previous',
          icon: const Icon(Icons.keyboard_arrow_up),
          onPressed: total == 0 ? null : () => _moveSearchResult(-1),
        ),
        IconButton(
          tooltip: 'Next',
          icon: const Icon(Icons.keyboard_arrow_down),
          onPressed: total == 0 ? null : () => _moveSearchResult(1),
        ),
      ],
    );
  }

  PreferredSizeWidget _buildNormalAppBar(
    AppUser user,
    AppUser? currentUser,
    bool isBlocked,
    bool isBlockedByMe,
  ) {
    final isConnected = currentUser != null && currentUser.friendIds.contains(user.uid);
    final canCall = !isBlocked;
    return AppBar(
      flexibleSpace: AppTheme.appBarGlass(context),
      title: GestureDetector(
        onTap: () {
          AppLogger.debug("[ChatDetailScreen] Tapped peer user info header");
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) =>
                  UserInfoScreen(user: user, chatId: _currentChatId),
            ),
          );
        },
        child: Row(
          children: [
            UserAvatar(
              radius: 18,
              imageUrl: user.photoUrl,
              name: user.displayName,
              showStatus: !isBlocked,
              isOnline: !isBlocked && user.isOnline,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    user.displayName ?? 'User',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  _buildSubtitle(user, isBlocked: isBlocked),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        if (canCall) ...[
          IconButton(
            icon: Icon(
              Icons.videocam_outlined,
              color: isConnected ? null : Colors.grey,
            ),
            onPressed: () {
              if (!isConnected) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('You can only call confirmed connections.'),
                  ),
                );
                return;
              }
              AppLogger.debug("[ChatDetailScreen] Video call button pressed");
              CallManager.instance.startCall(
                otherParticipant: user,
                isVideo: true,
              );
            },
          ),
          IconButton(
            icon: Icon(
              Icons.call_outlined,
              color: isConnected ? null : Colors.grey,
            ),
            onPressed: () {
              if (!isConnected) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('You can only call confirmed connections.'),
                  ),
                );
                return;
              }
              AppLogger.debug("[ChatDetailScreen] Audio call button pressed");
              CallManager.instance.startCall(
                otherParticipant: user,
                isVideo: false,
              );
            },
          ),
        ],
        PopupMenuButton<String>(
          icon: const Icon(Icons.more_vert),
          onSelected: (value) =>
              _handleChatMenuAction(value, currentUser, user, isBlockedByMe),
          itemBuilder: (context) => [
            PopupMenuItem(
              value: 'block',
              child: Text(isBlockedByMe ? 'Unblock User' : 'Block User'),
            ),
            const PopupMenuItem(value: 'clear', child: Text('Clear Chat')),
            const PopupMenuItem(value: 'export', child: Text('Export Chat')),
            const PopupMenuItem(value: 'media', child: Text('Media & Files')),
            const PopupMenuItem(value: 'report', child: Text('Report User')),
          ],
        ),
      ],
    );
  }

  Future<void> _handleChatMenuAction(
    String value,
    AppUser? currentUser,
    AppUser peer,
    bool isBlockedByMe,
  ) async {
    switch (value) {
      case 'search':
        _openSearch();
        break;
      case 'block':
        if (currentUser != null) {
          await _toggleBlockStatus(currentUser, peer, isBlockedByMe);
        }
        break;
      case 'clear':
        if (currentUser != null) {
          await _confirmClearChat(currentUser);
        }
        break;
      case 'export':
        if (currentUser != null) {
          _showExportOptions(currentUser, peer);
        }
        break;
      case 'media':
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => UserInfoScreen(user: peer, chatId: _currentChatId),
          ),
        );
        break;
      case 'report':
        if (currentUser != null) {
          await _showReportDialog(currentUser, peer);
        }
        break;
    }
  }

  Future<void> _toggleBlockStatus(
    AppUser currentUser,
    AppUser peer,
    bool isBlockedByMe,
  ) async {
    final firestoreService = Provider.of<FirestoreService>(
      context,
      listen: false,
    );
    await firestoreService.setBlockStatus(
      currentUid: currentUser.uid,
      otherUid: peer.uid,
      shouldBlock: !isBlockedByMe,
    );

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isBlockedByMe
                ? 'Unblocked ${peer.displayName ?? 'user'}'
                : 'Blocked ${peer.displayName ?? 'user'}',
          ),
          backgroundColor: isBlockedByMe ? kSuccessColor : kErrorColor,
        ),
      );
    }
  }

  Future<void> _confirmClearChat(AppUser currentUser) async {
    if (_currentChatId == null) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear chat?'),
        content: const Text(
          'This removes the chat history from your view only.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: kErrorColor),
            child: const Text('Clear'),
          ),
        ],
      ),
    );

    if (confirm == true && mounted) {
      final chatService = Provider.of<ChatService>(context, listen: false);
      await chatService.clearChatForUser(_currentChatId!, currentUser.uid);
    }
  }

  void _showExportOptions(AppUser currentUser, AppUser peer) {
    showModalBottomSheet(
      context: context,
      builder: (context) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: const Text('TXT'),
              onTap: () {
                Navigator.pop(context);
                _exportChat(currentUser, peer, 'txt');
              },
            ),
            ListTile(
              leading: const Icon(Icons.picture_as_pdf_outlined),
              title: const Text('PDF'),
              onTap: () {
                Navigator.pop(context);
                _exportChat(currentUser, peer, 'pdf');
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _exportChat(
    AppUser currentUser,
    AppUser peer,
    String format,
  ) async {
    if (_currentChatId == null) return;
    try {
      final chatService = Provider.of<ChatService>(context, listen: false);
      final allMessages = await chatService.getAllMessages(_currentChatId!);
      final exportable = allMessages
          .where(
            (message) =>
                message.isVisibleTo(currentUser.uid) && message.isExportable,
          )
          .toList();
      final title = peer.displayName ?? 'Chat';
      final file = format == 'pdf'
          ? await ChatExportService.exportPdf(
              chatTitle: title,
              messages: exportable,
            )
          : await ChatExportService.exportTxt(
              chatTitle: title,
              messages: exportable,
            );
      await Share.shareXFiles([
        XFile(file.path),
      ], subject: 'AquaChat export: $title');
    } catch (e) {
      AppLogger.error("[ChatDetailScreen] Export failed: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Export failed: $e'),
            backgroundColor: kErrorColor,
          ),
        );
      }
    }
  }

  Future<void> _showReportDialog(AppUser currentUser, AppUser peer) async {
    final controller = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Report user'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 3,
          decoration: const InputDecoration(hintText: 'Reason'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            style: TextButton.styleFrom(foregroundColor: kErrorColor),
            child: const Text('Report'),
          ),
        ],
      ),
    );
    controller.dispose();

    if (reason == null || reason.isEmpty) return;
    final firestoreService = Provider.of<FirestoreService>(
      context,
      listen: false,
    );
    await firestoreService.reportUser(
      reporterId: currentUser.uid,
      reportedUserId: peer.uid,
      reason: reason,
      chatId: _currentChatId,
    );

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Report submitted'),
          backgroundColor: kSuccessColor,
        ),
      );
    }
  }

  void _copySelectedMessages() {
    final text = _selectedMessages
        .map(_messageTextForShare)
        .where((text) => text.isNotEmpty)
        .join('\n');
    if (text.isEmpty) return;
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Copied selected messages')));
  }

  Future<void> _shareSelectedMessages() async {
    final text = _selectedMessages
        .map(_messageTextForShare)
        .where((text) => text.isNotEmpty)
        .join('\n');
    if (text.isEmpty) return;
    await Share.share(text, subject: 'AquaChat messages');
  }

  String _messageTextForShare(MessageModel message) {
    final content = _plainMessageContent(message);
    if (content.isEmpty) return '';
    return '[${DateFormat('yyyy-MM-dd HH:mm').format(message.createdAt)}] ${message.senderName}: $content';
  }

  String _plainMessageContent(MessageModel message) {
    if (message.isDeleted || message.type == 'deleted') return '';
    if (message.body.trim().isNotEmpty) return message.body.trim();
    switch (message.type) {
      case 'image':
        return message.mediaUrl ?? '[Photo]';
      case 'video':
        return message.mediaUrl ?? '[Video]';
      case 'voice':
        return message.mediaUrl ?? '[Voice note]';
      case 'file':
        return message.fileName ?? message.mediaUrl ?? '[Document]';
      default:
        return '';
    }
  }

  void _showDeleteSelectedSheet(AppUser currentUser) {
    final selected = _selectedMessages;
    final canDeleteForEveryone =
        selected.isNotEmpty &&
        selected.every((message) => message.senderId == currentUser.uid);

    showModalBottomSheet(
      context: context,
      builder: (context) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('Delete for Me'),
              onTap: () async {
                Navigator.pop(context);
                await _deleteSelectedForMe(currentUser);
              },
            ),
            if (canDeleteForEveryone)
              ListTile(
                leading: const Icon(Icons.delete_forever, color: kErrorColor),
                title: const Text(
                  'Delete for Everyone',
                  style: TextStyle(color: kErrorColor),
                ),
                onTap: () async {
                  Navigator.pop(context);
                  await _deleteSelectedForEveryone(currentUser);
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteSelectedForMe(AppUser currentUser) async {
    if (_currentChatId == null || _selectedMessageIds.isEmpty) return;
    final chatService = Provider.of<ChatService>(context, listen: false);
    await chatService.deleteMessagesForMe(
      _currentChatId!,
      _selectedMessageIds.toList(),
      currentUser.uid,
    );
    _clearSelection();
  }

  Future<void> _deleteSelectedForEveryone(AppUser currentUser) async {
    if (_currentChatId == null) return;
    final chatService = Provider.of<ChatService>(context, listen: false);
    await chatService.deleteMessagesForEveryone(
      _currentChatId!,
      _selectedMessages,
      currentUser.uid,
    );
    _clearSelection();
  }

  void _showForwardSheet(AppUser currentUser) {
    final messages = _selectedMessages;
    if (messages.isEmpty) return;
    final firestoreService = Provider.of<FirestoreService>(
      context,
      listen: false,
    );

    showModalBottomSheet(
      context: context,
      builder: (context) => SafeArea(
        child: StreamBuilder<List<AppUser>>(
          stream: firestoreService.getConnections(currentUser.friendIds),
          builder: (context, snapshot) {
            if (!snapshot.hasData) {
              return const SizedBox(
                height: 160,
                child: Center(child: CircularProgressIndicator()),
              );
            }
            final users = snapshot.data!;
            if (users.isEmpty) {
              return const SizedBox(
                height: 120,
                child: Center(child: Text('No connections available')),
              );
            }
            return ListView.builder(
              shrinkWrap: true,
              itemCount: users.length,
              itemBuilder: (context, index) {
                final user = users[index];
                return ListTile(
                  leading: UserAvatar(
                    radius: 20,
                    imageUrl: user.photoUrl,
                    name: user.displayName,
                  ),
                  title: Text(user.displayName ?? 'User'),
                  onTap: () async {
                    Navigator.pop(context);
                    await _forwardMessagesTo(user, currentUser, messages);
                  },
                );
              },
            );
          },
        ),
      ),
    );
  }

  Future<void> _forwardMessagesTo(
    AppUser target,
    AppUser currentUser,
    List<MessageModel> messages,
  ) async {
    final connectionService = Provider.of<ConnectionService>(
      context,
      listen: false,
    );
    final connected = await connectionService.isConnected(
      currentUser.uid,
      target.uid,
    );
    if (!connected) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Connect first to continue.')),
        );
      }
      return;
    }

    final chatService = Provider.of<ChatService>(context, listen: false);
    final chatId = await chatService.getOrCreateDirectChat(
      currentUser.uid,
      target.uid,
      target.displayName ?? 'User',
    );

    for (final source in messages) {
      final forwarded = MessageModel(
        id: '',
        senderId: currentUser.uid,
        senderName: currentUser.displayName ?? 'User',
        type: source.type,
        body: source.body,
        mediaUrl: source.mediaUrl,
        fileName: source.fileName,
        createdAt: DateTime.now(),
      );
      await chatService.sendMessage(chatId, forwarded);
    }

    _clearSelection();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Forwarded to ${target.displayName ?? 'user'}')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final chatService = Provider.of<ChatService>(context);
    final authProvider = Provider.of<AuthProvider>(context);
    final currentUser = authProvider.appUser;
    final firestoreService = Provider.of<FirestoreService>(context);

    final isGroup =
        _currentChatId != null && _currentChatId!.startsWith('group_');
    if (isGroup) {
      return StreamBuilder<DocumentSnapshot>(
        stream: FirebaseFirestore.instance
            .collection('chats')
            .doc(_currentChatId)
            .snapshots(),
        builder: (context, chatSnapshot) {
          if (!chatSnapshot.hasData)
            return const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            );
          final chatData =
              chatSnapshot.data!.data() as Map<String, dynamic>? ?? {};
          final chatModel = ChatModel.fromMap(chatData, chatSnapshot.data!.id);

          final title = chatModel.title;
          final avatar = chatModel.groupIcon;
          final memberCount = chatModel.participantIds.length;
          final isRestricted =
              chatModel.messagesRestricted &&
              !chatModel.admins.contains(currentUser?.uid);

          return WillPopScope(
            onWillPop: _onWillPop,
            child: Scaffold(
              appBar: AppBar(
                flexibleSpace: AppTheme.appBarGlass(context),
                title: GestureDetector(
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) =>
                            GroupInfoScreen(chatId: _currentChatId!),
                      ),
                    );
                  },
                  child: Row(
                    children: [
                      UserAvatar(
                        radius: 18,
                        imageUrl: avatar,
                        name: title,
                        showStatus: false,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              '$memberCount members',
                              style: const TextStyle(
                                fontSize: 12,
                                color: kTextSecondaryColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                actions: [
                  IconButton(
                    icon: const Icon(Icons.videocam_outlined),
                    onPressed: () => _showGroupCallSimulation(true, title),
                  ),
                  IconButton(
                    icon: const Icon(Icons.call_outlined),
                    onPressed: () => _showGroupCallSimulation(false, title),
                  ),
                  IconButton(
                    icon: const Icon(Icons.more_vert),
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) =>
                              GroupInfoScreen(chatId: _currentChatId!),
                        ),
                      );
                    },
                  ),
                ],
              ),
              body: Column(
                children: [
                  if (_isUploading) const LinearProgressIndicator(),
                  Expanded(
                    child: StreamBuilder<List<MessageModel>>(
                      stream: chatService.getMessages(_currentChatId!),
                      builder: (context, snapshot) {
                        if (!snapshot.hasData)
                          return const Center(
                            child: CircularProgressIndicator(),
                          );

                        final remoteMessages = snapshot.data!;
                        final remoteClientCreatedAts = remoteMessages
                            .map((m) => m.clientCreatedAt)
                            .where((c) => c != null)
                            .toSet();

                        if (remoteClientCreatedAts.isNotEmpty) {
                          _pendingMessages.removeWhere(
                            (pm) => remoteClientCreatedAts.contains(
                              pm.clientCreatedAt,
                            ),
                          );
                        }

                        final uniquePending = _pendingMessages
                            .where(
                              (pm) =>
                                  pm.clientCreatedAt == null ||
                                  !remoteClientCreatedAts.contains(
                                    pm.clientCreatedAt,
                                  ),
                            )
                            .toList();

                        final messages = [...uniquePending, ...remoteMessages];
                        messages.sort(
                          (a, b) => b.createdAt.compareTo(a.createdAt),
                        );

                        // Auto-mark as read
                        if (messages.isNotEmpty) {
                          final lastMessage = messages.first;
                          final uid = currentUser?.uid;
                          if (lastMessage.senderId != uid &&
                              !lastMessage.seenBy.contains(uid)) {
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              _markRead();
                            });
                          }
                        }

                        return ListView.builder(
                          physics: const BouncingScrollPhysics(
                            parent: AlwaysScrollableScrollPhysics(),
                          ),
                          reverse: true,
                          padding: const EdgeInsets.all(kDefaultPadding),
                          itemCount: messages.length,
                          itemBuilder: (context, index) {
                            final message = messages[index];
                            bool isMe = message.senderId == currentUser?.uid;
                            return RepaintBoundary(
                              child: _buildMessageBubble(message, isMe),
                            );
                          },
                        );
                      },
                    ),
                  ),
                  isRestricted
                      ? Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(15),
                          color: Colors.grey.withOpacity(0.1),
                          child: const Center(
                            child: Text(
                              'Only admins can send messages to this group.',
                              style: TextStyle(
                                color: kErrorColor,
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        )
                      : _buildMessageInput(),
                  if (_showEmojiPicker) _buildEmojiPicker(),
                ],
              ),
            ),
          );
        },
      );
    }

    return StreamBuilder<AppUser?>(
      stream: firestoreService.getUserStream(widget.otherParticipant.uid),
      builder: (context, userSnapshot) {
        final user = userSnapshot.data ?? widget.otherParticipant;

        AppLogger.debug(
          "[ChatDetailScreen] StreamBuilder update — UID: ${user.uid}, isOnline: ${user.isOnline}, lastSeen: ${user.lastSeen}",
        );

        final isBlockedByMe = _isBlockedByMe(currentUser, user);
        final isBlockedByOther = _isBlockedByOther(currentUser, user);
        final isBlocked = isBlockedByMe || isBlockedByOther;

        return WillPopScope(
          onWillPop: _onWillPop,
          child: Scaffold(
            appBar: currentUser != null && _isSelectionMode
                ? _buildSelectionAppBar(currentUser)
                : (_isSearchMode
                      ? _buildSearchAppBar()
                      : _buildNormalAppBar(
                          user,
                          currentUser,
                          isBlocked,
                          isBlockedByMe,
                        )),
            body: Column(
              children: [
                if (_isUploading) const LinearProgressIndicator(),
                Expanded(
                  child: _currentChatId == null
                      ? const Center(
                          child: Text(
                            'Start a conversation',
                            style: TextStyle(color: kTextSecondaryColor),
                          ),
                        )
                      : StreamBuilder<List<MessageModel>>(
                          stream: chatService.getMessages(_currentChatId!),
                          builder: (context, snapshot) {
                            if (!snapshot.hasData)
                              return const Center(
                                child: CircularProgressIndicator(),
                              );

                            final remoteMessages = snapshot.data!;

                            // 1. Deduplication: Find clientCreatedAts of remote messages
                            final remoteClientCreatedAts = remoteMessages
                                .map((m) => m.clientCreatedAt)
                                .where((c) => c != null)
                                .toSet();

                            // Clean up local state synchronously to free memory
                            if (remoteClientCreatedAts.isNotEmpty) {
                              _pendingMessages.removeWhere(
                                (pm) => remoteClientCreatedAts.contains(
                                  pm.clientCreatedAt,
                                ),
                              );
                            }

                            // Filter local pending messages that are not yet present in the remote stream
                            final uniquePending = _pendingMessages
                                .where(
                                  (pm) =>
                                      pm.clientCreatedAt == null ||
                                      !remoteClientCreatedAts.contains(
                                        pm.clientCreatedAt,
                                      ),
                                )
                                .toList();

                            // 2. Merge and sort
                            final messages = [
                              ...uniquePending,
                              ...remoteMessages,
                            ];
                            messages.sort(
                              (a, b) => b.createdAt.compareTo(a.createdAt),
                            );
                            final currentUid = currentUser?.uid;
                            final visibleMessages = currentUid == null
                                ? messages
                                : messages
                                      .where((m) => m.isVisibleTo(currentUid))
                                      .toList();

                            _messageCache
                              ..clear()
                              ..addEntries(
                                visibleMessages.map((m) => MapEntry(m.id, m)),
                              );
                            _updateSearchResults(visibleMessages);

                            // 3. Trace Performance: Log Step 5 (Local UI Sync Latency)
                            for (var msg in visibleMessages) {
                              if (msg.senderId == currentUser?.uid &&
                                  msg.clientCreatedAt != null) {
                                final key = msg.clientCreatedAt.toString();
                                if (_sendStartTime.containsKey(key)) {
                                  final startTime = _sendStartTime[key]!;
                                  final receiveTime = DateTime.now();
                                  final duration = receiveTime.difference(
                                    startTime,
                                  );
                                  debugPrint(
                                    "[PERF_PROFILE] Step 5: Local UI Sync Completed for message: '${msg.body}'",
                                  );
                                  debugPrint(
                                    "[PERF_PROFILE] Total Latency (Click to Synced UI): ${duration.inMilliseconds} ms",
                                  );
                                  _sendStartTime.remove(
                                    key,
                                  ); // Log exactly once
                                }
                              }
                            }

                            // Auto-mark as read when new messages arrive and the last one is not seen
                            if (visibleMessages.isNotEmpty) {
                              final lastMessage = visibleMessages
                                  .first; // reverse: true, so index 0 is newest
                              final uid = currentUser?.uid;
                              if (lastMessage.senderId != uid &&
                                  !lastMessage.seenBy.contains(uid)) {
                                WidgetsBinding.instance.addPostFrameCallback((
                                  _,
                                ) {
                                  _markRead();
                                });
                              }
                            }

                            return ListView.builder(
                              controller: _scrollController,
                              physics: const BouncingScrollPhysics(
                                parent: AlwaysScrollableScrollPhysics(),
                              ),
                              reverse: true,
                              padding: const EdgeInsets.all(kDefaultPadding),
                              itemCount: visibleMessages.length,
                              itemBuilder: (context, index) {
                                final message = visibleMessages[index];
                                bool isMe =
                                    message.senderId == currentUser?.uid;
                                _messageKeys.putIfAbsent(
                                  message.id,
                                  () => GlobalKey(),
                                );
                                return KeyedSubtree(
                                  key: _messageKeys[message.id],
                                  child: RepaintBoundary(
                                    child: _buildMessageBubble(message, isMe),
                                  ),
                                );
                              },
                            );
                          },
                        ),
                ),
                if (isBlocked)
                  _buildBlockedInputFeedback(isBlockedByMe)
                else
                  _buildMessageInput(),
                if (_showEmojiPicker) _buildEmojiPicker(),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildReplyPreviewInBubble(MessageModel message, bool isMe) {
    String previewText = message.replyToBody ?? '';
    if (previewText.isEmpty) {
      if (message.replyToType == 'image')
        previewText = '📷 Photo';
      else if (message.replyToType == 'video')
        previewText = '🎥 Video';
      else if (message.replyToType == 'file')
        previewText = '📁 File';
      else if (message.replyToType == 'voice')
        previewText = '🎤 Voice message';
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: isMe
            ? Colors.white.withOpacity(0.15)
            : Colors.black.withOpacity(0.05),
        borderRadius: BorderRadius.circular(8),
        border: Border(
          left: BorderSide(
            color: isMe ? Colors.white : kPrimaryColor,
            width: 3,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            message.replyToName ?? 'User',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: isMe ? Colors.white : kPrimaryColor,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 1),
          Text(
            previewText,
            style: TextStyle(
              color: isMe ? Colors.white70 : kTextSecondaryColor,
              fontSize: 11,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  void _handleMessageTap(MessageModel message) {
    if (_isSelectionMode) {
      _toggleSelection(message);
      return;
    }

    if (message.isDeleted || message.type == 'deleted') return;

    if (message.type == 'image' && message.mediaUrl?.isNotEmpty == true) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => FullScreenImageViewer(
            imageUrl: message.mediaUrl!,
            name: 'Photo from ${message.senderName}',
          ),
        ),
      );
    } else if (message.type == 'video' &&
        message.mediaUrl?.isNotEmpty == true) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => VideoPlayerWidget(
            videoUrl: message.mediaUrl!,
            name: 'Video from ${message.senderName}',
          ),
        ),
      );
    } else if (message.type == 'file' && message.mediaUrl?.isNotEmpty == true) {
      Share.share(
        message.mediaUrl!,
        subject: message.fileName ?? 'AquaChat file',
      );
    }
  }

  Widget _buildDeletedMessage(bool isMe) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.block,
          size: 16,
          color: isMe ? Colors.white70 : AppTheme.textSecondary(context),
        ),
        const SizedBox(width: 6),
        Text(
          'This message was deleted',
          style: TextStyle(
            color: isMe ? Colors.white70 : AppTheme.textSecondary(context),
            fontStyle: FontStyle.italic,
          ),
        ),
      ],
    );
  }

  Widget _buildHighlightedBody(String text, bool isMe) {
    final query = _searchQuery.trim();
    final baseStyle = TextStyle(
      color: isMe ? Colors.white : AppTheme.textPrimary(context),
    );
    if (query.isEmpty) {
      return Text(text, style: baseStyle);
    }

    final lowerText = text.toLowerCase();
    final lowerQuery = query.toLowerCase();
    final spans = <TextSpan>[];
    var start = 0;

    while (true) {
      final index = lowerText.indexOf(lowerQuery, start);
      if (index < 0) {
        spans.add(TextSpan(text: text.substring(start), style: baseStyle));
        break;
      }
      if (index > start) {
        spans.add(
          TextSpan(text: text.substring(start, index), style: baseStyle),
        );
      }
      spans.add(
        TextSpan(
          text: text.substring(index, index + query.length),
          style: baseStyle.copyWith(
            backgroundColor: Colors.yellowAccent.withOpacity(0.75),
            color: Colors.black,
            fontWeight: FontWeight.bold,
          ),
        ),
      );
      start = index + query.length;
    }

    return RichText(text: TextSpan(children: spans));
  }

  Widget _buildMessageBubble(MessageModel message, bool isMe) {
    // Determine the status of this message
    final isTemp = message.id.startsWith('temp_');
    final clientCreatedAtStr = message.clientCreatedAt?.toString();
    final localStatus = clientCreatedAtStr != null
        ? _pendingMessageStatuses[clientCreatedAtStr]
        : null;

    final isFailed = localStatus == 'failed';
    final isSending = isTemp || !message.sent || localStatus == 'sending';

    // UPDATED: WhatsApp style tick logic matching production schema
    bool isSeen = message.seenBy.isNotEmpty || message.readBy.isNotEmpty;
    bool isDelivered = message.deliveredTo.isNotEmpty;
    final isSelected = _selectedMessageIds.contains(message.id);
    final isCurrentSearch = _isCurrentSearchResult(message);

    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          GestureDetector(
            onTap: () => _handleMessageTap(message),
            onLongPress: () {
              _enterSelectionMode(message);
              _showReactionDialog(message);
            },
            child: Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
              constraints: BoxConstraints(
                maxWidth: MediaQuery.of(context).size.width * 0.75,
              ),
              decoration: BoxDecoration(
                color: isMe ? AppTheme.bubbleSent(context) : AppTheme.bubbleReceived(context),
                border: Border.all(
                  color: isSelected
                      ? (isMe ? Colors.white : Theme.of(context).primaryColor)
                      : (isCurrentSearch ? Colors.amber : Colors.transparent),
                  width: isSelected || isCurrentSearch ? 2 : 0,
                ),
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(20),
                  topRight: const Radius.circular(20),
                  bottomLeft: Radius.circular(isMe ? 20 : 4),
                  bottomRight: Radius.circular(isMe ? 4 : 20),
                ),
                boxShadow: (Theme.of(context).brightness == Brightness.dark)
                    ? const [
                        BoxShadow(
                          color: Color(0x0A00C8FF), // Very soft ambient aqua shadow
                          blurRadius: 8,
                          offset: Offset(0, 2),
                        )
                      ]
                    : null,
              ),
              child: Column(
                crossAxisAlignment: isMe
                    ? CrossAxisAlignment.end
                    : CrossAxisAlignment.start,
                children: [
                  if (!isMe &&
                      _currentChatId != null &&
                      _currentChatId!.startsWith('group_'))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        message.senderName,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                          color: _getSenderColor(message.senderId),
                        ),
                      ),
                    ),
                  if (message.replyToId != null)
                    _buildReplyPreviewInBubble(message, isMe),
                  if (message.isDeleted || message.type == 'deleted')
                    _buildDeletedMessage(isMe)
                  else if (message.type == 'image')
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child:
                          (message.mediaUrl != null &&
                              message.mediaUrl!.isNotEmpty)
                          ? CachedNetworkImage(
                              imageUrl: message.mediaUrl!,
                              height: 200,
                              width: double.infinity,
                              fit: BoxFit.cover,
                              memCacheHeight: 400,
                              placeholder: (context, url) => Container(
                                color: Colors.grey[200],
                                child: const Center(
                                  child: CircularProgressIndicator(),
                                ),
                              ),
                              errorWidget: (context, url, error) =>
                                  const Icon(Icons.error),
                            )
                          : Container(
                              height: 200,
                              color: Colors.grey[300],
                              child: const Center(
                                child: Icon(
                                  Icons.broken_image,
                                  color: Colors.grey,
                                  size: 50,
                                ),
                              ),
                            ),
                    )
                  else if (message.type == 'video')
                    Container(
                      height: 200,
                      width: double.infinity,
                      decoration: BoxDecoration(
                        color: Colors.black,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Center(
                        child: Icon(
                          Icons.play_circle_fill,
                          color: Colors.white,
                          size: 50,
                        ),
                      ),
                    )
                  else if (message.type == 'call')
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.call,
                          color: isMe ? Colors.white : kPrimaryColor,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            message.body,
                            style: TextStyle(
                              color: isMe
                                  ? Colors.white
                                  : AppTheme.textPrimary(context),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    )
                  else if (message.type == 'file')
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.insert_drive_file,
                          color: Colors.white70,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            message.fileName ?? 'File',
                            style: TextStyle(
                              color: isMe
                                  ? Colors.white
                                  : AppTheme.textPrimary(context),
                            ),
                          ),
                        ),
                      ],
                    )
                  else if (message.type == 'voice')
                    VoicePlayerWidget(
                      audioUrl: message.mediaUrl ?? '',
                      isMe: isMe,
                    )
                  else if (message.type == 'poll')
                    _buildPollWidget(message, isMe)
                  else if (message.type == 'event')
                    _buildEventWidget(message, isMe),
                  if (message.body.isNotEmpty &&
                      message.type != 'call' &&
                      message.type != 'poll' &&
                      message.type != 'event' &&
                      !message.isDeleted &&
                      message.type != 'deleted')
                    Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: _buildHighlightedBody(message.body, isMe),
                    ),
                  const SizedBox(height: 5),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        DateFormat('HH:mm').format(message.createdAt),
                        style: TextStyle(
                          fontSize: 10,
                          color: isMe
                              ? Colors.white70
                              : AppTheme.textSecondary(context),
                        ),
                      ),
                      if (isMe) ...[
                        const SizedBox(width: 5),
                        if (isFailed)
                          const Icon(
                            Icons.error_outline,
                            size: 14,
                            color: Colors.redAccent,
                          )
                        else if (isSending)
                          const Icon(
                            Icons.access_time_outlined,
                            size: 14,
                            color: Colors.white70,
                          )
                        else
                          MessageStatusIndicator(
                            message: message,
                            size: 14,
                            color: Colors.white70,
                          ),
                      ],
                    ],
                  ),
                  if (isFailed && isMe) ...[
                    const SizedBox(height: 5),
                    GestureDetector(
                      onTap: () => _retryMessage(message),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: const [
                          Icon(Icons.refresh, size: 12, color: Colors.white),
                          SizedBox(width: 4),
                          Text(
                            'Retry send',
                            style: TextStyle(
                              fontSize: 10,
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              decoration: TextDecoration.underline,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          _buildReactionsBadge(message, isMe),
        ],
      ),
    );
  }

  Widget _buildReplyBar() {
    String previewText = _replyingTo!.body;
    if (previewText.isEmpty) {
      if (_replyingTo!.type == 'image')
        previewText = '📷 Photo';
      else if (_replyingTo!.type == 'video')
        previewText = '🎥 Video';
      else if (_replyingTo!.type == 'file')
        previewText = '📁 File';
      else if (_replyingTo!.type == 'voice')
        previewText = '🎤 Voice message';
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: AppTheme.replyBarBackground(context),
        borderRadius: BorderRadius.circular(15),
        border: const Border(left: BorderSide(color: kPrimaryColor, width: 4)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _replyingTo!.senderName,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    color: kPrimaryColor,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  previewText,
                  style: TextStyle(
                    color: AppTheme.textSecondary(context),
                    fontSize: 12,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          IconButton(
            constraints: const BoxConstraints(),
            padding: EdgeInsets.zero,
            icon: Icon(
              Icons.close,
              size: 18,
              color: AppTheme.textSecondary(context),
            ),
            onPressed: () {
              setState(() {
                _replyingTo = null;
              });
            },
          ),
        ],
      ),
    );
  }

  void _toggleEmojiPicker() {
    if (_showEmojiPicker) {
      _messageFocusNode.requestFocus();
    } else {
      _messageFocusNode.unfocus();
      SystemChannels.textInput.invokeMethod('TextInput.hide');
    }
    setState(() {
      _showEmojiPicker = !_showEmojiPicker;
    });
  }

  Future<bool> _onWillPop() async {
    if (_showEmojiPicker) {
      setState(() {
        _showEmojiPicker = false;
      });
      return false;
    }
    return true;
  }

  Widget _buildEmojiPicker() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      height: 250,
      child: EmojiPicker(
        textEditingController: _messageController,
        config: Config(
          height: 250,
          checkPlatformCompatibility: true,
          emojiViewConfig: EmojiViewConfig(
            columns: 7,
            emojiSizeMax: 28.0,
            backgroundColor: isDark
                ? const Color(0xFF1E1E1E)
                : const Color(0xFFF2F2F2),
          ),
          categoryViewConfig: CategoryViewConfig(
            backgroundColor: isDark
                ? const Color(0xFF1E1E1E)
                : const Color(0xFFF2F2F2),
            indicatorColor: kPrimaryColor,
            iconColorSelected: kPrimaryColor,
            backspaceColor: kPrimaryColor,
          ),
        ),
      ),
    );
  }

  Widget _buildMessageInput() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      color: Colors.transparent,
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_replyingTo != null) _buildReplyBar(),
            Row(
              children: [
                Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    decoration: BoxDecoration(
                      color: AppTheme.inputBackground(context),
                      borderRadius: BorderRadius.circular(25),
                      border: Border.all(
                        color: _messageFocusNode.hasFocus
                            ? (Theme.of(context).brightness == Brightness.dark
                                ? const Color(0xFF00C8FF)
                                : kPrimaryColor)
                            : Colors.transparent,
                        width: 1.5,
                      ),
                      boxShadow: _messageFocusNode.hasFocus
                          ? [
                              BoxShadow(
                                color: Theme.of(context).brightness == Brightness.dark
                                    ? const Color(0x2600C8FF)
                                    : kPrimaryColor.withOpacity(0.15),
                                blurRadius: 8,
                                spreadRadius: 1,
                              )
                            ]
                          : [
                              BoxShadow(
                                color: Colors.black.withOpacity(0.05),
                                blurRadius: 5,
                                offset: const Offset(0, 1),
                              ),
                            ],
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          icon: Icon(
                            _showEmojiPicker
                                ? Icons.keyboard
                                : Icons.emoji_emotions_outlined,
                            color: AppTheme.textSecondary(context),
                          ),
                          onPressed: _toggleEmojiPicker,
                        ),
                        Expanded(
                          child: _isRecording
                              ? const Padding(
                                  padding: EdgeInsets.symmetric(
                                    vertical: 12,
                                    horizontal: 10,
                                  ),
                                  child: Text(
                                    'Recording audio...',
                                    style: TextStyle(
                                      color: Colors.red,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                )
                              : TextField(
                                  controller: _messageController,
                                  focusNode: _messageFocusNode,
                                  maxLines: 5,
                                  minLines: 1,
                                  style: TextStyle(
                                    color: AppTheme.textPrimary(context),
                                  ),
                                  decoration: InputDecoration(
                                    hintText: 'Message',
                                    hintStyle: TextStyle(
                                      color: AppTheme.textSecondary(context),
                                    ),
                                    border: InputBorder.none,
                                    contentPadding: const EdgeInsets.symmetric(
                                      vertical: 10,
                                    ),
                                  ),
                                ),
                        ),
                        IconButton(
                          icon: Icon(
                            Icons.attach_file,
                            color: AppTheme.textSecondary(context),
                          ),
                          onPressed: () {
                            AppLogger.debug(
                              "[ChatDetailScreen] File attachment requested",
                            );
                            _showAttachmentOptions();
                          },
                        ),
                        if (!_showSendButton && !_isRecording)
                          IconButton(
                            icon: Icon(
                              Icons.camera_alt,
                              color: AppTheme.textSecondary(context),
                            ),
                            onPressed: () {
                              AppLogger.debug(
                                "[ChatDetailScreen] Camera attachment requested",
                              );
                              _pickImage();
                            },
                          ),
                        const SizedBox(width: 5),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 5),
                GestureDetector(
                  onTap: _showSendButton
                      ? () => _sendMessage()
                      : _toggleRecording,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: (_isRecording || !_showSendButton)
                          ? null
                          : const LinearGradient(
                              colors: [Color(0xFF00C8FF), Color(0xFF00E5FF)],
                              begin: Alignment.bottomLeft,
                              end: Alignment.topRight,
                            ),
                      color: _isRecording
                          ? Colors.red
                          : (_showSendButton
                              ? null
                              : (Theme.of(context).brightness == Brightness.dark
                                  ? const Color(0xFF161B22)
                                  : kPrimaryColor)),
                      boxShadow: (Theme.of(context).brightness == Brightness.dark && !_isRecording && _showSendButton)
                          ? const [
                              BoxShadow(
                                color: Color(0x3300C8FF),
                                blurRadius: 8,
                                offset: Offset(0, 2),
                              )
                            ]
                          : null,
                    ),
                    child: Center(
                      child: Icon(
                        _showSendButton
                            ? Icons.send
                            : (_isRecording ? Icons.stop : Icons.mic),
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _showAttachmentOptions() {
    final isGroup =
        _currentChatId != null && _currentChatId!.startsWith('group_');

    showModalBottomSheet(
      context: context,
      builder: (context) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.image),
              title: const Text('Image'),
              onTap: () {
                Navigator.pop(context);
                _pickImage();
              },
            ),
            ListTile(
              leading: const Icon(Icons.videocam),
              title: const Text('Video'),
              onTap: () {
                Navigator.pop(context);
                _pickVideo();
              },
            ),
            ListTile(
              leading: const Icon(Icons.insert_drive_file),
              title: const Text('File'),
              onTap: () {
                Navigator.pop(context);
                _pickFile();
              },
            ),
            if (isGroup) ...[
              ListTile(
                leading: const Icon(Icons.poll_outlined, color: kPrimaryColor),
                title: const Text('Create Poll'),
                onTap: () async {
                  if (!await _canSendToPeer()) return;

                  Navigator.pop(context);
                  _showPollCreationSheet();
                },
              ),
              ListTile(
                leading: const Icon(
                  Icons.event_note_outlined,
                  color: kPrimaryColor,
                ),
                title: const Text('Create Event'),
                onTap: () async {
                  if (!await _canSendToPeer()) return;

                  Navigator.pop(context);
                  _showEventCreationSheet();
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  Color _getSenderColor(String senderId) {
    final hash = senderId.hashCode;
    final hue = (hash % 360).toDouble();
    return HSLColor.fromAHSL(1.0, hue, 0.75, 0.4).toColor();
  }

  Widget _buildPollWidget(MessageModel message, bool isMe) {
    try {
      final data = jsonDecode(message.mediaUrl ?? '{}');
      final options = List<String>.from(data['options'] ?? []);
      final votes = Map<String, dynamic>.from(data['votes'] ?? {});
      final question = message.body;

      final authProvider = Provider.of<AuthProvider>(context, listen: false);
      final currentUid = authProvider.appUser?.uid ?? '';

      int totalVotes = 0;
      for (final option in options) {
        final optVotes = List<String>.from(votes[option] ?? []);
        totalVotes += optVotes.length;
      }

      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isMe
              ? Colors.white.withOpacity(0.12)
              : Colors.black.withOpacity(0.05),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.poll, size: 20, color: kPrimaryColor),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    question,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ...options.map((option) {
              final optVotes = List<String>.from(votes[option] ?? []);
              final hasVoted = optVotes.contains(currentUid);
              final pct = totalVotes == 0 ? 0.0 : optVotes.length / totalVotes;

              return Padding(
                padding: const EdgeInsets.only(bottom: 6.0),
                child: GestureDetector(
                  onTap: () {
                    if (hasVoted) {
                      optVotes.remove(currentUid);
                    } else {
                      for (final opt in options) {
                        final list = List<String>.from(votes[opt] ?? []);
                        list.remove(currentUid);
                        votes[opt] = list;
                      }
                      optVotes.add(currentUid);
                    }
                    votes[option] = optVotes;
                    final updatedUrl = jsonEncode({
                      'options': options,
                      'votes': votes,
                    });
                    FirebaseFirestore.instance
                        .collection('chats')
                        .doc(_currentChatId)
                        .collection('messages')
                        .doc(message.id)
                        .update({'mediaUrl': updatedUrl});
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: hasVoted
                          ? kPrimaryColor.withOpacity(0.2)
                          : Colors.grey.withOpacity(0.08),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: hasVoted ? kPrimaryColor : Colors.transparent,
                      ),
                    ),
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: FractionallySizedBox(
                              widthFactor: pct,
                              child: Container(
                                decoration: BoxDecoration(
                                  color: kPrimaryColor.withOpacity(0.12),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              option,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                              ),
                            ),
                            Text(
                              '${optVotes.length} (${(pct * 100).toInt()}%)',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }).toList(),
            const SizedBox(height: 4),
            Text(
              'Total votes: $totalVotes',
              style: const TextStyle(fontSize: 11, color: kTextSecondaryColor),
            ),
          ],
        ),
      );
    } catch (e) {
      return Text('Failed to render poll: $e');
    }
  }

  Widget _buildEventWidget(MessageModel message, bool isMe) {
    try {
      final data = jsonDecode(message.mediaUrl ?? '{}');
      final date = data['date'] ?? '';
      final time = data['time'] ?? '';
      final description = data['description'] ?? '';
      final rsvp = Map<String, dynamic>.from(
        data['rsvp'] ?? {'yes': [], 'no': [], 'maybe': []},
      );
      final title = message.body;

      final authProvider = Provider.of<AuthProvider>(context, listen: false);
      final currentUid = authProvider.appUser?.uid ?? '';

      final List<String> yesList = List<String>.from(rsvp['yes'] ?? []);
      final List<String> noList = List<String>.from(rsvp['no'] ?? []);
      final List<String> maybeList = List<String>.from(rsvp['maybe'] ?? []);

      Widget rsvpButton(
        String type,
        String label,
        List<String> list,
        Color color,
      ) {
        final selected = list.contains(currentUid);
        return Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2.0),
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: selected ? color : Colors.grey[200],
                foregroundColor: selected ? Colors.white : Colors.black87,
                elevation: 0,
                padding: const EdgeInsets.symmetric(vertical: 6),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              onPressed: () {
                yesList.remove(currentUid);
                noList.remove(currentUid);
                maybeList.remove(currentUid);
                if (!selected) {
                  if (type == 'yes') yesList.add(currentUid);
                  if (type == 'no') noList.add(currentUid);
                  if (type == 'maybe') maybeList.add(currentUid);
                }
                rsvp['yes'] = yesList;
                rsvp['no'] = noList;
                rsvp['maybe'] = maybeList;
                final updatedUrl = jsonEncode({
                  'date': date,
                  'time': time,
                  'description': description,
                  'rsvp': rsvp,
                });
                FirebaseFirestore.instance
                    .collection('chats')
                    .doc(_currentChatId)
                    .collection('messages')
                    .doc(message.id)
                    .update({'mediaUrl': updatedUrl});
              },
              child: Text(
                '$label (${list.length})',
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        );
      }

      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isMe
              ? Colors.white.withOpacity(0.12)
              : Colors.black.withOpacity(0.05),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.event_note, size: 22, color: kPrimaryColor),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                      Text(
                        '$date • $time',
                        style: const TextStyle(
                          fontSize: 11,
                          color: kPrimaryColor,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (description.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                description,
                style: const TextStyle(
                  fontSize: 12,
                  color: kTextSecondaryColor,
                ),
              ),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                rsvpButton('yes', 'Going', yesList, Colors.green),
                rsvpButton('no', 'No', noList, Colors.red),
                rsvpButton('maybe', 'Maybe', maybeList, Colors.orange),
              ],
            ),
          ],
        ),
      );
    } catch (e) {
      return Text('Failed to render event: $e');
    }
  }

  void _showReactionDialog(MessageModel message) {
    if (message.id.startsWith('temp_')) return;
    final currentUid = Provider.of<AuthProvider>(
      context,
      listen: false,
    ).appUser?.uid;
    if (currentUid == null) return;

    showDialog(
      context: context,
      barrierColor: Colors.black.withOpacity(0.2),
      builder: (context) {
        return Center(
          child: Material(
            color: Colors.transparent,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              margin: const EdgeInsets.symmetric(horizontal: 20),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                borderRadius: BorderRadius.circular(30),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.15),
                    blurRadius: 10,
                    spreadRadius: 1,
                    offset: const Offset(0, 5),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: ['👍', '❤️', '😂', '😮', '😢', '🙏'].map((emoji) {
                  final hasReacted = message.reactions[currentUid] == emoji;
                  return GestureDetector(
                    onTap: () {
                      Navigator.pop(context);
                      _toggleReaction(message, emoji);
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: hasReacted
                            ? kPrimaryColor.withOpacity(0.15)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(emoji, style: const TextStyle(fontSize: 28)),
                    ),
                  );
                }).toList(),
              ),
            ),
          ),
        );
      },
    );
  }

  void _toggleReaction(MessageModel message, String emoji) {
    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    final chatService = Provider.of<ChatService>(context, listen: false);
    final currentUid = authProvider.appUser?.uid;
    if (currentUid == null || _currentChatId == null) return;

    chatService
        .toggleMessageReaction(_currentChatId!, message.id, currentUid, emoji)
        .catchError((e) {
          AppLogger.error("[ChatDetailScreen] Toggle reaction failed: $e");
        });
  }

  Widget _buildReactionsBadge(MessageModel message, bool isMe) {
    final reactions = message.reactions;
    if (reactions.isEmpty) return const SizedBox.shrink();

    final uniqueEmojis = reactions.values.toSet().take(3).toList();
    final totalCount = reactions.length;

    return Positioned(
      bottom: 2,
      right: isMe ? 12 : null,
      left: isMe ? null : 12,
      child: GestureDetector(
        onTap: () => _showReactionDetailsSheet(message),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            borderRadius: BorderRadius.circular(10),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.1),
                blurRadius: 4,
                offset: const Offset(0, 2),
              ),
            ],
            border: Border.all(
              color: Theme.of(context).brightness == Brightness.dark
                  ? Colors.grey.shade800
                  : Colors.grey.shade200,
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ...uniqueEmojis.map(
                (emoji) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 1),
                  child: Text(emoji, style: const TextStyle(fontSize: 12)),
                ),
              ),
              if (totalCount > 1) ...[
                const SizedBox(width: 3),
                Text(
                  '$totalCount',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: Theme.of(context).brightness == Brightness.dark
                        ? Colors.grey.shade300
                        : Colors.grey.shade700,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _showReactionDetailsSheet(MessageModel message) {
    final reactions = message.reactions;
    if (reactions.isEmpty) return;

    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        return SafeArea(
          child: Container(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Message Reactions',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: reactions.length,
                    itemBuilder: (context, index) {
                      final uid = reactions.keys.elementAt(index);
                      final emoji = reactions.values.elementAt(index);

                      return FutureBuilder<DocumentSnapshot>(
                        future: FirebaseFirestore.instance
                            .collection('users')
                            .doc(uid)
                            .get(),
                        builder: (context, snapshot) {
                          String name = 'Loading...';
                          String? photoUrl;
                          if (snapshot.hasData && snapshot.data!.exists) {
                            final data =
                                snapshot.data!.data() as Map<String, dynamic>?;
                            name = data?['displayName'] ?? 'User';
                            photoUrl = data?['photoUrl'];
                          }
                          return ListTile(
                            leading: UserAvatar(
                              radius: 18,
                              imageUrl: photoUrl,
                              name: name,
                            ),
                            title: Text(name),
                            trailing: Text(
                              emoji,
                              style: const TextStyle(fontSize: 24),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showPollCreationSheet() {
    final questionController = TextEditingController();
    final List<TextEditingController> optionControllers = [
      TextEditingController(text: 'Saturday'),
      TextEditingController(text: 'Sunday'),
    ];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => StatefulBuilder(
        builder: (context, setModalState) => Container(
          padding: EdgeInsets.only(
            left: kDefaultPadding,
            right: kDefaultPadding,
            top: kDefaultPadding,
            bottom: MediaQuery.of(context).viewInsets.bottom + kDefaultPadding,
          ),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Create a Poll',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: kTextPrimaryColor,
                ),
              ),
              const SizedBox(height: 15),
              TextField(
                controller: questionController,
                decoration: const InputDecoration(
                  labelText: 'Poll Question',
                  hintText: 'Match kab rakhe?',
                ),
              ),
              const SizedBox(height: 15),
              const Text(
                'Options',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),
              ...List.generate(optionControllers.length, (idx) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8.0),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: optionControllers[idx],
                          decoration: InputDecoration(
                            labelText: 'Option ${idx + 1}',
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                          ),
                        ),
                      ),
                      if (optionControllers.length > 2)
                        IconButton(
                          icon: const Icon(
                            Icons.remove_circle_outline,
                            color: kErrorColor,
                          ),
                          onPressed: () {
                            setModalState(() {
                              optionControllers.removeAt(idx);
                            });
                          },
                        ),
                    ],
                  ),
                );
              }),
              TextButton.icon(
                icon: const Icon(Icons.add, color: kPrimaryColor),
                label: const Text(
                  'Add Option',
                  style: TextStyle(color: kPrimaryColor),
                ),
                onPressed: () {
                  setModalState(() {
                    optionControllers.add(TextEditingController());
                  });
                },
              ),
              const SizedBox(height: 15),
              CustomButton(
                text: 'Send Poll',
                onPressed: () async {
                  final question = questionController.text.trim();
                  final options = optionControllers
                      .map((c) => c.text.trim())
                      .where((t) => t.isNotEmpty)
                      .toList();

                  if (question.isEmpty || options.length < 2) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Please enter a question and at least 2 options',
                        ),
                      ),
                    );
                    return;
                  }

                  Navigator.pop(context);

                  final authProvider = Provider.of<AuthProvider>(
                    context,
                    listen: false,
                  );
                  final chatService = Provider.of<ChatService>(
                    context,
                    listen: false,
                  );
                  await _initChatIfMissing();

                  final message = MessageModel(
                    id: '',
                    senderId: authProvider.appUser!.uid,
                    senderName: authProvider.appUser!.displayName ?? 'User',
                    type: 'poll',
                    body: question,
                    mediaUrl: jsonEncode({'options': options, 'votes': {}}),
                    createdAt: DateTime.now(),
                  );
                  await chatService.sendMessage(_currentChatId!, message);
                },
              ),
              const SizedBox(height: 10),
            ],
          ),
        ),
      ),
    );
  }

  void _showEventCreationSheet() {
    final titleController = TextEditingController();
    final descController = TextEditingController();
    String dateStr = DateFormat('yyyy-MM-dd').format(DateTime.now());
    String timeStr = '18:00';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => StatefulBuilder(
        builder: (context, setModalState) => Container(
          padding: EdgeInsets.only(
            left: kDefaultPadding,
            right: kDefaultPadding,
            top: kDefaultPadding,
            bottom: MediaQuery.of(context).viewInsets.bottom + kDefaultPadding,
          ),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Schedule an Event',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: kTextPrimaryColor,
                ),
              ),
              const SizedBox(height: 15),
              TextField(
                controller: titleController,
                decoration: const InputDecoration(
                  labelText: 'Event Title',
                  hintText: 'Weekend Cricket Match',
                ),
              ),
              const SizedBox(height: 15),
              TextField(
                controller: descController,
                decoration: const InputDecoration(
                  labelText: 'Description',
                  hintText: 'Please carry your kit.',
                ),
              ),
              const SizedBox(height: 15),
              Row(
                children: [
                  Expanded(
                    child: ListTile(
                      title: const Text(
                        'Date',
                        style: TextStyle(
                          fontSize: 12,
                          color: kTextSecondaryColor,
                        ),
                      ),
                      subtitle: Text(
                        dateStr,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      trailing: const Icon(
                        Icons.calendar_today,
                        size: 20,
                        color: kPrimaryColor,
                      ),
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: DateTime.now(),
                          firstDate: DateTime.now(),
                          lastDate: DateTime.now().add(
                            const Duration(days: 365),
                          ),
                        );
                        if (picked != null) {
                          setModalState(() {
                            dateStr = DateFormat('yyyy-MM-dd').format(picked);
                          });
                        }
                      },
                    ),
                  ),
                  Expanded(
                    child: ListTile(
                      title: const Text(
                        'Time',
                        style: TextStyle(
                          fontSize: 12,
                          color: kTextSecondaryColor,
                        ),
                      ),
                      subtitle: Text(
                        timeStr,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      trailing: const Icon(
                        Icons.access_time,
                        size: 20,
                        color: kPrimaryColor,
                      ),
                      onTap: () async {
                        final picked = await showTimePicker(
                          context: context,
                          initialTime: const TimeOfDay(hour: 18, minute: 0),
                        );
                        if (picked != null) {
                          setModalState(() {
                            timeStr = picked.format(context);
                          });
                        }
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              CustomButton(
                text: 'Schedule Event',
                onPressed: () async {
                  final title = titleController.text.trim();
                  final desc = descController.text.trim();

                  if (title.isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Please enter an event title'),
                      ),
                    );
                    return;
                  }

                  Navigator.pop(context);

                  final authProvider = Provider.of<AuthProvider>(
                    context,
                    listen: false,
                  );
                  final chatService = Provider.of<ChatService>(
                    context,
                    listen: false,
                  );
                  await _initChatIfMissing();

                  final message = MessageModel(
                    id: '',
                    senderId: authProvider.appUser!.uid,
                    senderName: authProvider.appUser!.displayName ?? 'User',
                    type: 'event',
                    body: title,
                    mediaUrl: jsonEncode({
                      'date': dateStr,
                      'time': timeStr,
                      'description': desc,
                      'rsvp': {'yes': [], 'no': [], 'maybe': []},
                    }),
                    createdAt: DateTime.now(),
                  );
                  await chatService.sendMessage(_currentChatId!, message);
                },
              ),
              const SizedBox(height: 10),
            ],
          ),
        ),
      ),
    );
  }

  void _showGroupCallSimulation(bool isVideo, String groupTitle) {
    bool isMuted = false;
    bool isCameraOff = false;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(
        builder: (context, setModalState) {
          return Dialog(
            backgroundColor: Colors.grey[950],
            insetPadding: EdgeInsets.zero,
            child: Container(
              width: double.infinity,
              height: double.infinity,
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  const SizedBox(height: 40),
                  Text(
                    isVideo ? 'Group Video Call' : 'Group Voice Call',
                    style: const TextStyle(
                      color: Colors.green,
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    groupTitle,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 10),
                  StreamBuilder<int>(
                    stream: Stream.periodic(
                      const Duration(seconds: 1),
                      (count) => count + 1,
                    ),
                    builder: (context, snap) {
                      final count = snap.data ?? 0;
                      final min = (count ~/ 60).toString().padLeft(2, '0');
                      final sec = (count % 60).toString().padLeft(2, '0');
                      return Text(
                        '$min:$sec',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 16,
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 30),
                  Expanded(
                    child: GridView.count(
                      crossAxisCount: 2,
                      crossAxisSpacing: 15,
                      mainAxisSpacing: 15,
                      children: List.generate(4, (index) {
                        List<String> simNames = [
                          'Abhishek Kumar',
                          'Story adda',
                          'Akash Bhardwaj',
                          'You',
                        ];
                        return Container(
                          decoration: BoxDecoration(
                            color: Colors.grey[900],
                            borderRadius: BorderRadius.circular(15),
                            border: Border.all(
                              color: index == 3
                                  ? kPrimaryColor
                                  : Colors.transparent,
                              width: 2,
                            ),
                          ),
                          child: Stack(
                            children: [
                              Center(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    CircleAvatar(
                                      radius: 35,
                                      backgroundColor: kPrimaryColor
                                          .withOpacity(0.2),
                                      child: Text(
                                        simNames[index][0],
                                        style: const TextStyle(
                                          fontSize: 24,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    Text(
                                      simNames[index],
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    const SizedBox(height: 5),
                                    Text(
                                      index == 3
                                          ? (isMuted ? 'Muted' : 'Speaking...')
                                          : 'Speaking...',
                                      style: TextStyle(
                                        color: (index == 3 && isMuted)
                                            ? Colors.orange
                                            : Colors.green,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (isVideo && index != 3)
                                Positioned(
                                  bottom: 8,
                                  right: 8,
                                  child: Container(
                                    padding: const EdgeInsets.all(4),
                                    decoration: const BoxDecoration(
                                      color: Colors.black54,
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(
                                      Icons.videocam,
                                      size: 14,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        );
                      }),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      CircleAvatar(
                        radius: 26,
                        backgroundColor: isMuted
                            ? Colors.white
                            : Colors.grey[850],
                        child: IconButton(
                          icon: Icon(
                            isMuted ? Icons.mic_off : Icons.mic,
                            color: isMuted ? Colors.black : Colors.white,
                          ),
                          onPressed: () {
                            setModalState(() {
                              isMuted = !isMuted;
                            });
                          },
                        ),
                      ),
                      CircleAvatar(
                        radius: 30,
                        backgroundColor: Colors.red,
                        child: IconButton(
                          icon: const Icon(
                            Icons.call_end,
                            color: Colors.white,
                            size: 28,
                          ),
                          onPressed: () => Navigator.pop(context),
                        ),
                      ),
                      CircleAvatar(
                        radius: 26,
                        backgroundColor: isCameraOff
                            ? Colors.white
                            : Colors.grey[850],
                        child: IconButton(
                          icon: Icon(
                            isCameraOff ? Icons.videocam_off : Icons.videocam,
                            color: isCameraOff ? Colors.black : Colors.white,
                          ),
                          onPressed: () {
                            setModalState(() {
                              isCameraOff = !isCameraOff;
                            });
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 40),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
