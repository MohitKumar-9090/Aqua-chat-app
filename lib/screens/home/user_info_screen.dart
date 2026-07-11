import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:share_plus/share_plus.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../models/user_model.dart';
import '../../models/message_model.dart';
import '../../providers/auth_provider.dart';
import '../../services/chat_service.dart';
import '../../services/firestore_service.dart';
import '../../utils/constants.dart';
import '../../utils/theme.dart';
import '../../utils/logger.dart';
import '../../widgets/user_avatar.dart';
import '../../widgets/media_viewers.dart';
import '../../services/call_manager.dart';

class UserInfoScreen extends StatefulWidget {
  final AppUser user;
  final String? chatId;

  const UserInfoScreen({super.key, required this.user, this.chatId});

  @override
  State<UserInfoScreen> createState() => _UserInfoScreenState();
}

class _UserInfoScreenState extends State<UserInfoScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  // Multi-Selection State
  bool _isSelectionMode = false;
  final Set<String> _selectedMessageIds = {};
  final Set<String> _selectedMediaUrls = {};
  final Map<String, MessageModel> _messageCache = {};
  int _activeTab = 0; // 0: Photos, 1: Videos, 2: Documents, 3: Links, 4: Voice

  // Download state
  bool _isDownloading = false;
  double _downloadProgress = 0.0;

  // Track user blocks dynamically
  bool _isBlockingInProgress = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 5, vsync: this);
    _tabController.addListener(_handleTabChange);
    AppLogger.debug(
      "[UserInfoScreen] Opened for peer UID: ${widget.user.uid}, Chat ID: ${widget.chatId}",
    );
  }

  void _handleTabChange() {
    if (_tabController.indexIsChanging && _isSelectionMode) {
      _clearSelection();
    }
    _activeTab = _tabController.index;
  }

  @override
  void dispose() {
    _tabController.removeListener(_handleTabChange);
    _tabController.dispose();
    super.dispose();
  }

  List<String> _linksInMessage(MessageModel message) {
    final regex = RegExp(r'((https?:\/\/|www\.)[^\s]+)', caseSensitive: false);
    return regex
        .allMatches(message.body)
        .map((match) => match.group(0)!)
        .toList();
  }

  void _toggleSelection(MessageModel message) {
    final selectedValue =
        message.mediaUrl ?? _linksInMessage(message).join('\n');
    if (selectedValue.trim().isEmpty) return;
    setState(() {
      if (_selectedMessageIds.contains(message.id)) {
        _selectedMessageIds.remove(message.id);
        _selectedMediaUrls.remove(selectedValue);
      } else {
        _selectedMessageIds.add(message.id);
        _selectedMediaUrls.add(selectedValue);
      }

      if (_selectedMessageIds.isEmpty) {
        _isSelectionMode = false;
      }
    });
  }

  void _selectAll(List<MessageModel> activeTabMessages) {
    setState(() {
      for (final msg in activeTabMessages) {
        final selectedValue = msg.mediaUrl ?? _linksInMessage(msg).join('\n');
        if (selectedValue.trim().isNotEmpty) {
          _selectedMessageIds.add(msg.id);
          _selectedMediaUrls.add(selectedValue);
        }
      }
      _isSelectionMode = true;
    });
  }

  void _clearSelection() {
    setState(() {
      _selectedMessageIds.clear();
      _selectedMediaUrls.clear();
      _isSelectionMode = false;
    });
  }

  List<MessageModel> _activeTabMessages() {
    return _messageCache.values.where((message) {
      switch (_activeTab) {
        case 0:
          return message.type == 'image';
        case 1:
          return message.type == 'video';
        case 2:
          return message.type == 'file';
        case 3:
          return _linksInMessage(message).isNotEmpty;
        case 4:
          return message.type == 'voice';
        default:
          return false;
      }
    }).toList();
  }

  Future<void> _handleDeleteSelected() async {
    if (_selectedMessageIds.isEmpty || widget.chatId == null) return;
    final currentUser = Provider.of<AuthProvider>(
      context,
      listen: false,
    ).appUser;
    if (currentUser == null) return;
    final selectedMessages = _selectedMessageIds
        .map((id) => _messageCache[id])
        .whereType<MessageModel>()
        .where((message) => !message.isDeleted && message.type != 'deleted')
        .toList();
    final canDeleteForEveryone =
        selectedMessages.isNotEmpty &&
        selectedMessages.every(
          (message) => message.senderId == currentUser.uid,
        );

    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('Delete for Me'),
              onTap: () => Navigator.pop(context, 'me'),
            ),
            if (canDeleteForEveryone)
              ListTile(
                leading: const Icon(Icons.delete_forever, color: kErrorColor),
                title: const Text(
                  'Delete for Everyone',
                  style: TextStyle(color: kErrorColor),
                ),
                onTap: () => Navigator.pop(context, 'everyone'),
              ),
          ],
        ),
      ),
    );

    if (action != null && mounted) {
      try {
        final chatService = Provider.of<ChatService>(context, listen: false);
        if (action == 'everyone') {
          await chatService.deleteMessagesForEveryone(
            widget.chatId!,
            selectedMessages,
            currentUser.uid,
          );
        } else {
          await chatService.deleteMessagesForMe(
            widget.chatId!,
            _selectedMessageIds.toList(),
            currentUser.uid,
          );
        }
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Selected messages deleted successfully'),
          ),
        );
        _clearSelection();
      } catch (e) {
        AppLogger.error("[UserInfoScreen] Bulk delete failed: $e");
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Deletion failed: $e'),
            backgroundColor: kErrorColor,
          ),
        );
      }
    }
  }

  Future<void> _handleDownloadSelected() async {
    if (_selectedMediaUrls.isEmpty) return;

    if (_activeTab == 3) {
      await Clipboard.setData(
        ClipboardData(text: _selectedMediaUrls.join('\n')),
      );
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Links copied')));
      }
      _clearSelection();
      return;
    }

    setState(() {
      _isDownloading = true;
      _downloadProgress = 0.0;
    });

    try {
      if (Platform.isAndroid) {
        await Permission.storage.request();
      }
      final dio = Dio();
      int successCount = 0;
      int index = 0;

      for (final url in _selectedMediaUrls) {
        final String extension = url.split('?').first.split('.').last;
        final String fileName =
            'media_${DateTime.now().millisecondsSinceEpoch}_$index.$extension';
        String savePath = Platform.isAndroid
            ? '/storage/emulated/0/Download/$fileName'
            : '${(await getApplicationDocumentsDirectory()).path}/$fileName';

        await dio.download(url, savePath);
        successCount++;
        index++;

        setState(() {
          _downloadProgress = successCount / _selectedMediaUrls.length;
        });
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Successfully saved $successCount files to device!'),
            backgroundColor: kSuccessColor,
          ),
        );
      }
    } catch (e) {
      AppLogger.error("[UserInfoScreen] Bulk download failed: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Download failed: $e'),
            backgroundColor: kErrorColor,
          ),
        );
      }
    } finally {
      setState(() {
        _isDownloading = false;
        _clearSelection();
      });
    }
  }

  Future<void> _handleShareSelected() async {
    if (_selectedMediaUrls.isEmpty) return;
    try {
      final joinedUrls = _selectedMediaUrls.join('\n');
      await Share.share(joinedUrls, subject: 'Shared Media from AquaChat');
      _clearSelection();
    } catch (e) {
      AppLogger.error("[UserInfoScreen] Bulk share error: $e");
    }
  }

  Future<void> _toggleBlockStatus(
    AppUser currentUser,
    FirestoreService firestoreService,
  ) async {
    if (_isBlockingInProgress || currentUser.uid == widget.user.uid) return;

    setState(() {
      _isBlockingInProgress = true;
    });

    try {
      final isBlocked = currentUser.blockedUsers.contains(widget.user.uid);
      await firestoreService.setBlockStatus(
        currentUid: currentUser.uid,
        otherUid: widget.user.uid,
        shouldBlock: !isBlocked,
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isBlocked
                  ? 'Unblocked ${widget.user.displayName}'
                  : 'Blocked ${widget.user.displayName}',
            ),
            backgroundColor: isBlocked ? kSuccessColor : kErrorColor,
          ),
        );
      }
    } catch (e) {
      AppLogger.error("[UserInfoScreen] Toggle block status failed: $e");
    } finally {
      setState(() {
        _isBlockingInProgress = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final authProvider = Provider.of<AuthProvider>(context);
    final currentUser = authProvider.appUser;
    final firestoreService = Provider.of<FirestoreService>(context);
    final chatService = Provider.of<ChatService>(context);

    if (currentUser == null)
      return const Scaffold(body: Center(child: CircularProgressIndicator()));

    return StreamBuilder<AppUser?>(
      stream: firestoreService.getUserStream(widget.user.uid),
      builder: (context, snapshot) {
        final peerUser = snapshot.data ?? widget.user;
        final isBlockedByMe = currentUser.blockedUsers.contains(peerUser.uid);
        final isBlockedByOther =
            peerUser.blockedUsers.contains(currentUser.uid) ||
            currentUser.blockedBy.contains(peerUser.uid);
        final isBlocked = isBlockedByMe || isBlockedByOther;

        return Scaffold(
          appBar: _isSelectionMode
              ? AppBar(
                  backgroundColor: Theme.of(context).brightness == Brightness.dark ? Colors.transparent : kPrimaryColor,
                  flexibleSpace: AppTheme.appBarGlass(context),
                  leading: IconButton(
                    icon: const Icon(Icons.close, color: Colors.white),
                    onPressed: _clearSelection,
                  ),
                  title: Text(
                    '${_selectedMessageIds.length} selected',
                    style: const TextStyle(color: Colors.white, fontSize: 18),
                  ),
                  actions: [
                    IconButton(
                      icon: const Icon(Icons.select_all, color: Colors.white),
                      tooltip: 'Select All',
                      onPressed: () => _selectAll(_activeTabMessages()),
                    ),
                    IconButton(
                      icon: const Icon(Icons.share, color: Colors.white),
                      tooltip: 'Share',
                      onPressed: _handleShareSelected,
                    ),
                    IconButton(
                      icon: const Icon(Icons.download, color: Colors.white),
                      tooltip: 'Save to Device',
                      onPressed: _handleDownloadSelected,
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete, color: Colors.white),
                      tooltip: 'Delete',
                      onPressed: _handleDeleteSelected,
                    ),
                  ],
                )
              : AppBar(
                  flexibleSpace: AppTheme.appBarGlass(context),
                  title: const Text('Contact Info'),
                  leading: IconButton(
                    icon: const Icon(Icons.arrow_back),
                    onPressed: () => Navigator.pop(context),
                  ),
                ),
          body: _isDownloading
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const CircularProgressIndicator(color: kPrimaryColor),
                      const SizedBox(height: 20),
                      Text(
                        'Downloading media: ${(_downloadProgress * 100).toStringAsFixed(0)}%',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                )
              : NestedScrollView(
                  headerSliverBuilder: (context, innerBoxIsScrolled) {
                    return [
                      SliverToBoxAdapter(
                        child: Column(
                          children: [
                            const SizedBox(height: 20),
                            // Profile Picture Avatar
                            GestureDetector(
                              onTap: () {
                                if (peerUser.photoUrl != null) {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => FullScreenImageViewer(
                                        imageUrl: peerUser.photoUrl!,
                                        name: peerUser.displayName ?? 'Contact',
                                      ),
                                    ),
                                  );
                                }
                              },
                              child: Hero(
                                tag:
                                    peerUser.photoUrl ??
                                    'avatar_${peerUser.uid}',
                                child: UserAvatar(
                                  radius: 60,
                                  imageUrl: peerUser.photoUrl,
                                  name: peerUser.displayName,
                                ),
                              ),
                            ),
                            const SizedBox(height: 15),
                            // Display Name
                            Text(
                              peerUser.displayName ?? 'No Name Set',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 22,
                              ),
                            ),
                            const SizedBox(height: 5),
                            // Online/Offline status
                            Text(
                              isBlocked
                                  ? 'Unavailable'
                                  : (peerUser.isOnline
                                        ? 'Online'
                                        : (peerUser.lastSeen != null
                                              ? 'Last seen ${DateFormat('HH:mm').format(peerUser.lastSeen!)}'
                                              : 'Offline')),
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                                color: !isBlocked && peerUser.isOnline
                                    ? Colors.green
                                    : kTextSecondaryColor,
                              ),
                            ),
                            const SizedBox(height: 25),
                            // Action Buttons
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                              children: [
                                _buildActionButton(
                                  icon: Icons.message_outlined,
                                  label: 'Message',
                                  onPressed: () => Navigator.pop(context),
                                ),
                                if (!isBlocked) ...[
                                  _buildActionButton(
                                    icon: Icons.call_outlined,
                                    label: 'Voice Call',
                                    onPressed: () {
                                      CallManager.instance.startCall(
                                        otherParticipant: peerUser,
                                        isVideo: false,
                                      );
                                    },
                                  ),
                                  _buildActionButton(
                                    icon: Icons.videocam_outlined,
                                    label: 'Video Call',
                                    onPressed: () {
                                      CallManager.instance.startCall(
                                        otherParticipant: peerUser,
                                        isVideo: true,
                                      );
                                    },
                                  ),
                                ],
                                _buildActionButton(
                                  icon: isBlockedByMe
                                      ? Icons.lock_open
                                      : Icons.block,
                                  label: isBlockedByMe ? 'Unblock' : 'Block',
                                  isDestructive: !isBlockedByMe,
                                  onPressed: () => _toggleBlockStatus(
                                    currentUser,
                                    firestoreService,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 30),
                            // User Details Card
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: kDefaultPadding,
                              ),
                              child: Card(
                                elevation: 0,
                                color: Theme.of(context).cardColor,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(
                                    kCardRadius,
                                  ),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(
                                    kDefaultPadding,
                                  ),
                                  child: Column(
                                    children: [
                                      _buildDetailRow(
                                        context,
                                        Icons.alternate_email,
                                        'Username',
                                        '@${peerUser.username ?? "username"}',
                                      ),
                                      const Divider(height: 30),
                                      _buildDetailRow(
                                        context,
                                        Icons.email_outlined,
                                        'Email Address',
                                        peerUser.email,
                                      ),
                                      const Divider(height: 30),
                                      _buildDetailRow(
                                        context,
                                        Icons.info_outlined,
                                        'About / Bio',
                                        peerUser.bio ??
                                            'Hey there! I am using AquaChat.',
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 30),
                            // Media Management Header
                            const Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: kDefaultPadding + 10,
                              ),
                              child: Row(
                                children: [
                                  Text(
                                    'Media, links and docs',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 10),
                          ],
                        ),
                      ),
                      SliverPersistentHeader(
                        pinned: true,
                        delegate: _SliverAppBarDelegate(
                          TabBar(
                            controller: _tabController,
                            indicatorColor: kPrimaryColor,
                            labelColor: kPrimaryColor,
                            unselectedLabelColor: kTextSecondaryColor,
                            tabs: [
                              _buildTabHeader(Icons.image, 'Photos'),
                              _buildTabHeader(Icons.videocam, 'Videos'),
                              _buildTabHeader(
                                Icons.insert_drive_file,
                                'Documents',
                              ),
                              _buildTabHeader(Icons.link, 'Links'),
                              _buildTabHeader(Icons.mic, 'Voice Notes'),
                            ],
                          ),
                        ),
                      ),
                    ];
                  },
                  body: widget.chatId == null
                      ? const Center(
                          child: Padding(
                            padding: EdgeInsets.all(kDefaultPadding),
                            child: Text(
                              'No media shared yet.',
                              style: TextStyle(color: kTextSecondaryColor),
                            ),
                          ),
                        )
                      : StreamBuilder<List<MessageModel>>(
                          stream: chatService.getMessages(widget.chatId!),
                          builder: (context, snapshot) {
                            if (!snapshot.hasData) {
                              return const Center(
                                child: CircularProgressIndicator(
                                  color: kPrimaryColor,
                                ),
                              );
                            }

                            final messages = snapshot.data!
                                .where(
                                  (m) =>
                                      m.isVisibleTo(currentUser.uid) &&
                                      m.isExportable,
                                )
                                .toList();
                            _messageCache
                              ..clear()
                              ..addEntries(
                                messages.map((m) => MapEntry(m.id, m)),
                              );
                            final images = messages
                                .where((m) => m.type == 'image')
                                .toList();
                            final videos = messages
                                .where((m) => m.type == 'video')
                                .toList();
                            final files = messages
                                .where((m) => m.type == 'file')
                                .toList();
                            final links = messages
                                .where((m) => _linksInMessage(m).isNotEmpty)
                                .toList();
                            final voiceNotes = messages
                                .where((m) => m.type == 'voice')
                                .toList();

                            return TabBarView(
                              controller: _tabController,
                              children: [
                                _buildImagesTab(images),
                                _buildVideosTab(videos),
                                _buildFilesTab(files),
                                _buildLinksTab(links),
                                _buildVoiceTab(voiceNotes),
                              ],
                            );
                          },
                        ),
                ),
        );
      },
    );
  }

  Widget _buildTabHeader(IconData icon, String label) {
    return Tab(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 16),
            const SizedBox(width: 4),
            Text(label, style: const TextStyle(fontSize: 12)),
          ],
        ),
      ),
    );
  }

  // ----------------------------------------------------
  // IMAGES TAB
  // ----------------------------------------------------
  Widget _buildImagesTab(List<MessageModel> messages) {
    if (messages.isEmpty) {
      return const Center(
        child: Text(
          'No images found',
          style: TextStyle(color: kTextSecondaryColor),
        ),
      );
    }

    return Scaffold(
      floatingActionButton: _isSelectionMode && _activeTab == 0
          ? FloatingActionButton.extended(
              backgroundColor: kPrimaryColor,
              onPressed: () => _selectAll(messages),
              label: const Text(
                'Select All',
                style: TextStyle(color: Colors.white),
              ),
              icon: const Icon(Icons.select_all, color: Colors.white),
            )
          : null,
      body: GridView.builder(
        padding: const EdgeInsets.all(kDefaultPadding),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          childAspectRatio: 1.0,
        ),
        itemCount: messages.length,
        itemBuilder: (context, index) {
          final message = messages[index];
          final url = message.mediaUrl!;
          final isSelected = _selectedMessageIds.contains(message.id);

          return GestureDetector(
            onLongPress: () {
              if (!_isSelectionMode) {
                setState(() {
                  _isSelectionMode = true;
                });
                _toggleSelection(message);
              }
            },
            onTap: () {
              if (_isSelectionMode) {
                _toggleSelection(message);
              } else {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => FullScreenImageViewer(
                      imageUrl: url,
                      name: 'Image from ${message.senderName}',
                    ),
                  ),
                );
              }
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: CachedNetworkImage(
                    imageUrl: url,
                    fit: BoxFit.cover,
                    memCacheWidth: 250,
                    placeholder: (context, url) =>
                        Container(color: Colors.grey.shade200),
                    errorWidget: (context, url, error) =>
                        const Icon(Icons.error),
                  ),
                ),
                if (_isSelectionMode)
                  Positioned(
                    top: 5,
                    left: 5,
                    child: Container(
                      decoration: BoxDecoration(
                        color: isSelected ? kPrimaryColor : Colors.black45,
                        shape: BoxShape.circle,
                      ),
                      padding: const EdgeInsets.all(2),
                      child: Icon(
                        isSelected ? Icons.check : Icons.circle_outlined,
                        color: Colors.white,
                        size: 16,
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  // ----------------------------------------------------
  // VIDEOS TAB
  // ----------------------------------------------------
  Widget _buildVideosTab(List<MessageModel> messages) {
    if (messages.isEmpty) {
      return const Center(
        child: Text(
          'No videos found',
          style: TextStyle(color: kTextSecondaryColor),
        ),
      );
    }

    return Scaffold(
      floatingActionButton: _isSelectionMode && _activeTab == 1
          ? FloatingActionButton.extended(
              backgroundColor: kPrimaryColor,
              onPressed: () => _selectAll(messages),
              label: const Text(
                'Select All',
                style: TextStyle(color: Colors.white),
              ),
              icon: const Icon(Icons.select_all, color: Colors.white),
            )
          : null,
      body: GridView.builder(
        padding: const EdgeInsets.all(kDefaultPadding),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          childAspectRatio: 1.0,
        ),
        itemCount: messages.length,
        itemBuilder: (context, index) {
          final message = messages[index];
          final url = message.mediaUrl!;
          final isSelected = _selectedMessageIds.contains(message.id);

          return GestureDetector(
            onLongPress: () {
              if (!_isSelectionMode) {
                setState(() {
                  _isSelectionMode = true;
                });
                _toggleSelection(message);
              }
            },
            onTap: () {
              if (_isSelectionMode) {
                _toggleSelection(message);
              } else {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => VideoPlayerWidget(videoUrl: url),
                  ),
                );
              }
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Video thumbnail display
                Container(
                  decoration: BoxDecoration(
                    color: Colors.black87,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Center(
                    child: Icon(
                      Icons.play_circle_fill,
                      color: Colors.white,
                      size: 40,
                    ),
                  ),
                ),
                if (_isSelectionMode)
                  Positioned(
                    top: 5,
                    left: 5,
                    child: Container(
                      decoration: BoxDecoration(
                        color: isSelected ? kPrimaryColor : Colors.black45,
                        shape: BoxShape.circle,
                      ),
                      padding: const EdgeInsets.all(2),
                      child: Icon(
                        isSelected ? Icons.check : Icons.circle_outlined,
                        color: Colors.white,
                        size: 16,
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  // ----------------------------------------------------
  // LINKS TAB
  // ----------------------------------------------------
  Widget _buildLinksTab(List<MessageModel> messages) {
    if (messages.isEmpty) {
      return const Center(
        child: Text(
          'No links found',
          style: TextStyle(color: kTextSecondaryColor),
        ),
      );
    }

    return Scaffold(
      floatingActionButton: _isSelectionMode && _activeTab == 3
          ? FloatingActionButton.extended(
              backgroundColor: kPrimaryColor,
              onPressed: () => _selectAll(messages),
              label: const Text(
                'Select All',
                style: TextStyle(color: Colors.white),
              ),
              icon: const Icon(Icons.select_all, color: Colors.white),
            )
          : null,
      body: ListView.separated(
        padding: const EdgeInsets.all(kDefaultPadding),
        itemCount: messages.length,
        separatorBuilder: (_, __) => const Divider(height: 25),
        itemBuilder: (context, index) {
          final message = messages[index];
          final links = _linksInMessage(message);
          final isSelected = _selectedMessageIds.contains(message.id);
          final firstLink = links.first;

          return GestureDetector(
            onLongPress: () {
              if (!_isSelectionMode) {
                setState(() {
                  _isSelectionMode = true;
                });
                _toggleSelection(message);
              }
            },
            onTap: () {
              if (_isSelectionMode) {
                _toggleSelection(message);
              } else {
                Share.share(firstLink, subject: 'AquaChat link');
              }
            },
            child: Row(
              children: [
                if (_isSelectionMode) ...[
                  IconButton(
                    icon: Icon(
                      isSelected
                          ? Icons.check_box
                          : Icons.check_box_outline_blank,
                      color: kPrimaryColor,
                    ),
                    onPressed: () => _toggleSelection(message),
                  ),
                  const SizedBox(width: 5),
                ],
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: kPrimaryColor.withOpacity(0.1),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.link, color: kPrimaryColor),
                ),
                const SizedBox(width: 15),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        firstLink,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Sent by ${message.senderName} • ${DateFormat('yyyy-MM-dd HH:mm').format(message.createdAt)}',
                        style: const TextStyle(
                          color: kTextSecondaryColor,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.copy, color: kPrimaryColor),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: firstLink));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Link copied')),
                      );
                    }
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.share, color: kPrimaryColor),
                  onPressed: () =>
                      Share.share(firstLink, subject: 'AquaChat link'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  // ----------------------------------------------------
  // VOICE TAB
  // ----------------------------------------------------
  Widget _buildVoiceTab(List<MessageModel> messages) {
    if (messages.isEmpty) {
      return const Center(
        child: Text(
          'No voice notes found',
          style: TextStyle(color: kTextSecondaryColor),
        ),
      );
    }

    return Scaffold(
      floatingActionButton: _isSelectionMode && _activeTab == 4
          ? FloatingActionButton.extended(
              backgroundColor: kPrimaryColor,
              onPressed: () => _selectAll(messages),
              label: const Text(
                'Select All',
                style: TextStyle(color: Colors.white),
              ),
              icon: const Icon(Icons.select_all, color: Colors.white),
            )
          : null,
      body: ListView.separated(
        padding: const EdgeInsets.all(kDefaultPadding),
        itemCount: messages.length,
        separatorBuilder: (_, __) => const SizedBox(height: 15),
        itemBuilder: (context, index) {
          final message = messages[index];
          final url = message.mediaUrl!;
          final isSelected = _selectedMessageIds.contains(message.id);

          return GestureDetector(
            onLongPress: () {
              if (!_isSelectionMode) {
                setState(() {
                  _isSelectionMode = true;
                });
                _toggleSelection(message);
              }
            },
            onTap: () {
              if (_isSelectionMode) {
                _toggleSelection(message);
              }
            },
            child: Row(
              children: [
                if (_isSelectionMode) ...[
                  IconButton(
                    icon: Icon(
                      isSelected
                          ? Icons.check_box
                          : Icons.check_box_outline_blank,
                      color: kPrimaryColor,
                    ),
                    onPressed: () => _toggleSelection(message),
                  ),
                  const SizedBox(width: 5),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Voice message from ${message.senderName}',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 4),
                      VoicePlayerWidget(audioUrl: url),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  // ----------------------------------------------------
  // FILES TAB
  // ----------------------------------------------------
  Widget _buildFilesTab(List<MessageModel> messages) {
    if (messages.isEmpty) {
      return const Center(
        child: Text(
          'No documents found',
          style: TextStyle(color: kTextSecondaryColor),
        ),
      );
    }

    return Scaffold(
      floatingActionButton: _isSelectionMode && _activeTab == 2
          ? FloatingActionButton.extended(
              backgroundColor: kPrimaryColor,
              onPressed: () => _selectAll(messages),
              label: const Text(
                'Select All',
                style: TextStyle(color: Colors.white),
              ),
              icon: const Icon(Icons.select_all, color: Colors.white),
            )
          : null,
      body: ListView.separated(
        padding: const EdgeInsets.all(kDefaultPadding),
        itemCount: messages.length,
        separatorBuilder: (_, __) => const Divider(height: 25),
        itemBuilder: (context, index) {
          final message = messages[index];
          final url = message.mediaUrl!;
          final isSelected = _selectedMessageIds.contains(message.id);

          return GestureDetector(
            onLongPress: () {
              if (!_isSelectionMode) {
                setState(() {
                  _isSelectionMode = true;
                });
                _toggleSelection(message);
              }
            },
            onTap: () {
              if (_isSelectionMode) {
                _toggleSelection(message);
              } else {
                // Trigger download or native share sheet
                Share.share(url);
              }
            },
            child: Row(
              children: [
                if (_isSelectionMode) ...[
                  IconButton(
                    icon: Icon(
                      isSelected
                          ? Icons.check_box
                          : Icons.check_box_outline_blank,
                      color: kPrimaryColor,
                    ),
                    onPressed: () => _toggleSelection(message),
                  ),
                  const SizedBox(width: 5),
                ],
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: kPrimaryColor.withOpacity(0.1),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.insert_drive_file,
                    color: kPrimaryColor,
                  ),
                ),
                const SizedBox(width: 15),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        message.fileName ?? 'Document File',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Sent by ${message.senderName} • ${DateFormat('yyyy-MM-dd HH:mm').format(message.createdAt)}',
                        style: const TextStyle(
                          color: kTextSecondaryColor,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.download, color: kPrimaryColor),
                  onPressed: () async {
                    if (Platform.isAndroid) {
                      await Permission.storage.request();
                    }
                    final dio = Dio();
                    final name =
                        message.fileName ??
                        'file_${DateTime.now().millisecondsSinceEpoch}.bin';
                    String savePath = Platform.isAndroid
                        ? '/storage/emulated/0/Download/$name'
                        : '${(await getApplicationDocumentsDirectory()).path}/$name';

                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Downloading file...'),
                        duration: Duration(seconds: 1),
                      ),
                    );

                    await dio.download(url, savePath);

                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Saved to $savePath'),
                          backgroundColor: kSuccessColor,
                        ),
                      );
                    }
                  },
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildActionButton({
    required IconData icon,
    required String label,
    required VoidCallback onPressed,
    bool isDestructive = false,
  }) {
    final color = isDestructive ? kErrorColor : kPrimaryColor;
    return GestureDetector(
      onTap: onPressed,
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: color.withOpacity(0.1),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: color),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.w600,
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailRow(
    BuildContext context,
    IconData icon,
    String label,
    String value,
  ) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: kPrimaryColor, size: 22),
        const SizedBox(width: 15),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(
                  color: kTextSecondaryColor,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                style: TextStyle(
                  color: Theme.of(context).brightness == Brightness.dark
                      ? Colors.white
                      : kTextPrimaryColor,
                  fontWeight: FontWeight.w500,
                  fontSize: 15,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// Persistent Header Delegate for Pinned TabBar
class _SliverAppBarDelegate extends SliverPersistentHeaderDelegate {
  final TabBar tabBar;

  _SliverAppBarDelegate(this.tabBar);

  @override
  double get minExtent => tabBar.preferredSize.height;
  @override
  double get maxExtent => tabBar.preferredSize.height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return Container(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: tabBar,
    );
  }

  @override
  bool shouldRebuild(_SliverAppBarDelegate oldDelegate) {
    return false;
  }
}
