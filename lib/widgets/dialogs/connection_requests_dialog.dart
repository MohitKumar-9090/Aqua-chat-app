import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../utils/constants.dart';
import '../../services/firestore_service.dart';
import '../../providers/auth_provider.dart';
import '../../models/connection_request_model.dart';
import '../../models/user_model.dart';
import '../user_avatar.dart';

class ConnectionRequestsDialog extends StatelessWidget {
  const ConnectionRequestsDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final firestoreService = Provider.of<FirestoreService>(context, listen: false);
    final currentUser = Provider.of<AuthProvider>(context).appUser;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dialogBg = isDark ? const Color(0xFF111827) : Colors.white;
    final textColor = isDark ? Colors.white : kTextPrimaryColor;
    final subtitleColor = isDark ? const Color(0xFF8B949E) : kTextSecondaryColor;

    return Dialog(
      backgroundColor: dialogBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 440,
          maxHeight: MediaQuery.of(context).size.height * 0.78,
        ),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Header
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: kPrimaryColor.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.person_add_outlined,
                      color: kPrimaryColor,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Connection Requests',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: textColor,
                          ),
                        ),
                        Text(
                          'People who want to connect with you',
                          style: TextStyle(
                            fontSize: 12,
                            color: subtitleColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.close, color: subtitleColor, size: 22),
                    splashRadius: 20,
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Divider(
                height: 1,
                color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06),
              ),
              const SizedBox(height: 12),

              // Content
              if (currentUser == null)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 40),
                  child: Center(
                    child: CircularProgressIndicator(color: kPrimaryColor),
                  ),
                )
              else
                Flexible(
                  child: StreamBuilder<List<ConnectionRequestModel>>(
                    stream: firestoreService.getConnectionRequests(currentUser.uid),
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return const Padding(
                          padding: EdgeInsets.symmetric(vertical: 48),
                          child: Center(
                            child: CircularProgressIndicator(color: kPrimaryColor),
                          ),
                        );
                      }

                      if (snapshot.hasError) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 16),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.error_outline_rounded,
                                size: 44,
                                color: kErrorColor.withOpacity(0.8),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                'Failed to load requests',
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: textColor,
                                  fontSize: 15,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${snapshot.error}',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: subtitleColor,
                                  fontSize: 12,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        );
                      }

                      final requests = snapshot.data ?? [];
                      if (requests.isEmpty) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 20),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 72,
                                height: 72,
                                decoration: BoxDecoration(
                                  color: kPrimaryColor.withOpacity(0.08),
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.people_outline_rounded,
                                  size: 36,
                                  color: kPrimaryColor,
                                ),
                              ),
                              const SizedBox(height: 16),
                              Text(
                                'No Pending Requests',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  color: textColor,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'When someone sends you a connection request, it will appear here.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: subtitleColor,
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ),
                        );
                      }

                      return ListView.separated(
                        shrinkWrap: true,
                        itemCount: requests.length,
                        separatorBuilder: (context, _) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final req = requests[index];
                          return ConnectionRequestCard(
                            request: req,
                            onAccepted: () {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('Connection accepted!'),
                                    backgroundColor: kSuccessColor,
                                    duration: Duration(seconds: 2),
                                  ),
                                );
                              }
                            },
                            onRejected: () {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('Request declined'),
                                    duration: Duration(seconds: 2),
                                  ),
                                );
                              }
                            },
                          );
                        },
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class ConnectionRequestCard extends StatefulWidget {
  final ConnectionRequestModel request;
  final VoidCallback? onAccepted;
  final VoidCallback? onRejected;

  const ConnectionRequestCard({
    super.key,
    required this.request,
    this.onAccepted,
    this.onRejected,
  });

  @override
  State<ConnectionRequestCard> createState() => _ConnectionRequestCardState();
}

class _ConnectionRequestCardState extends State<ConnectionRequestCard> {
  bool _isAccepting = false;
  bool _isRejecting = false;

  String _formatTimestamp(DateTime dt) {
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inSeconds < 60) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    return DateFormat('MMM d').format(dt);
  }

  String _safeFallbackId(String uid) {
    if (uid.isEmpty) return 'User';
    return uid.length >= 6 ? 'User ${uid.substring(0, 6)}' : 'User $uid';
  }

  @override
  Widget build(BuildContext context) {
    final req = widget.request;
    final firestoreService = Provider.of<FirestoreService>(context, listen: false);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final cardBg = isDark ? const Color(0xFF161B22) : const Color(0xFFF7FCFE);
    final cardBorder = isDark
        ? const Color(0xFF00C8FF).withOpacity(0.18)
        : kPrimaryColor.withOpacity(0.18);
    final textColor = isDark ? Colors.white : kTextPrimaryColor;
    final subtitleColor = isDark ? const Color(0xFF8B949E) : kTextSecondaryColor;

    // Check if we already have sender data stored in the request doc
    final hasStoredSender = req.senderName != null && req.senderName!.isNotEmpty;

    if (hasStoredSender) {
      return _buildCardContent(
        context: context,
        senderName: req.senderName!,
        username: req.senderUsername,
        photoUrl: req.senderPhotoUrl,
        bio: req.senderBio,
        isDark: isDark,
        cardBg: cardBg,
        cardBorder: cardBorder,
        textColor: textColor,
        subtitleColor: subtitleColor,
      );
    }

    // Otherwise, fetch sender user profile dynamically
    return FutureBuilder<AppUser?>(
      future: firestoreService.getUserData(req.senderId),
      builder: (context, userSnapshot) {
        final sender = userSnapshot.data;
        final senderName = sender?.displayName ??
            sender?.username ??
            _safeFallbackId(req.senderId);
        final username = sender?.username;
        final photoUrl = sender?.photoUrl;
        final bio = sender?.bio;

        return _buildCardContent(
          context: context,
          senderName: senderName,
          username: username,
          photoUrl: photoUrl,
          bio: bio,
          isDark: isDark,
          cardBg: cardBg,
          cardBorder: cardBorder,
          textColor: textColor,
          subtitleColor: subtitleColor,
          isLoadingProfile: userSnapshot.connectionState == ConnectionState.waiting,
        );
      },
    );
  }

  Widget _buildCardContent({
    required BuildContext context,
    required String senderName,
    required String? username,
    required String? photoUrl,
    required String? bio,
    required bool isDark,
    required Color cardBg,
    required Color cardBorder,
    required Color textColor,
    required Color subtitleColor,
    bool isLoadingProfile = false,
  }) {
    final req = widget.request;
    final firestoreService = Provider.of<FirestoreService>(context, listen: false);
    final timeStr = _formatTimestamp(req.createdAt);
    final isBusy = _isAccepting || _isRejecting;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cardBorder, width: 1.2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(isDark ? 0.25 : 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Profile row
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              UserAvatar(
                radius: 24,
                imageUrl: photoUrl,
                name: senderName,
                showStatus: false,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            senderName,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: textColor,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: isDark
                                ? Colors.white.withOpacity(0.06)
                                : Colors.black.withOpacity(0.04),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            timeStr,
                            style: TextStyle(
                              fontSize: 11,
                              color: subtitleColor,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (username != null && username.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          '@$username',
                          style: TextStyle(
                            fontSize: 13,
                            color: kPrimaryColor,
                            fontWeight: FontWeight.w500,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    if (bio != null && bio.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(
                          bio,
                          style: TextStyle(
                            fontSize: 12,
                            color: subtitleColor,
                            height: 1.2,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: 12),

          // Actions Row
          Row(
            children: [
              // Decline button
              Expanded(
                child: SizedBox(
                  height: 38,
                  child: OutlinedButton(
                    onPressed: isBusy
                        ? null
                        : () async {
                            final messenger = ScaffoldMessenger.of(context);
                            setState(() => _isRejecting = true);
                            try {
                              await firestoreService.rejectConnectionRequest(req);
                              widget.onRejected?.call();
                            } catch (e) {
                              if (mounted) {
                                messenger.showSnackBar(
                                  SnackBar(
                                    content: Text('Failed: $e'),
                                    backgroundColor: kErrorColor,
                                  ),
                                );
                              }
                            } finally {
                              if (mounted) {
                                setState(() => _isRejecting = false);
                              }
                            }
                          },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: kErrorColor,
                      side: BorderSide(
                        color: isDark
                            ? kErrorColor.withOpacity(0.4)
                            : kErrorColor.withOpacity(0.3),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    child: _isRejecting
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: kErrorColor,
                            ),
                          )
                        : const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.close_rounded, size: 16),
                              SizedBox(width: 4),
                              Text(
                                'Decline',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
              ),
              const SizedBox(width: 10),

              // Accept button
              Expanded(
                child: SizedBox(
                  height: 38,
                  child: ElevatedButton(
                    onPressed: isBusy
                        ? null
                        : () async {
                            final messenger = ScaffoldMessenger.of(context);
                            setState(() => _isAccepting = true);
                            try {
                              await firestoreService.acceptConnectionRequest(req);
                              widget.onAccepted?.call();
                            } catch (e) {
                              if (mounted) {
                                messenger.showSnackBar(
                                  SnackBar(
                                    content: Text('Failed to accept: $e'),
                                    backgroundColor: kErrorColor,
                                  ),
                                );
                              }
                            } finally {
                              if (mounted) {
                                setState(() => _isAccepting = false);
                              }
                            }
                          },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: kPrimaryColor,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    child: _isAccepting
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.check_rounded, size: 16),
                              SizedBox(width: 4),
                              Text(
                                'Accept',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
