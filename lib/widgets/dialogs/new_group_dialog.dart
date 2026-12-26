import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:image_picker/image_picker.dart';
import '../../utils/constants.dart';
import '../../widgets/user_avatar.dart';
import '../../widgets/custom_button.dart';
import '../../providers/auth_provider.dart';
import '../../services/firestore_service.dart';
import '../../services/chat_service.dart';
import '../../services/cloudinary_service.dart';
import '../../models/user_model.dart';
import '../../utils/logger.dart';
import '../../screens/home/chat_detail_screen.dart';

class NewGroupDialog extends StatefulWidget {
  const NewGroupDialog({super.key});

  @override
  State<NewGroupDialog> createState() => _NewGroupDialogState();
}

class _NewGroupDialogState extends State<NewGroupDialog> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _descriptionController = TextEditingController();
  final ImagePicker _picker = ImagePicker();

  File? _selectedImage;
  bool _isCreating = false;
  final List<String> _selectedMemberIds = [];
  String _searchQuery = '';

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  Future<void> _pickGroupIcon() async {
    try {
      final XFile? image = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 500,
        maxHeight: 500,
        imageQuality: 85,
      );
      if (image != null) {
        setState(() {
          _selectedImage = File(image.path);
        });
      }
    } catch (e) {
      AppLogger.error("[NewGroupDialog] Pick image error: $e");
    }
  }

  Future<void> _handleCreateGroup() async {
    final name = _nameController.text.trim();
    final description = _descriptionController.text.trim();

    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a group name')),
      );
      return;
    }

    if (name.length > 100) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Group name cannot exceed 100 characters'),
        ),
      );
      return;
    }

    setState(() => _isCreating = true);

    try {
      final authProvider = Provider.of<AuthProvider>(context, listen: false);
      final chatService = Provider.of<ChatService>(context, listen: false);
      final cloudinary = Provider.of<CloudinaryService>(context, listen: false);
      final currentUser = authProvider.appUser;

      if (currentUser == null) {
        throw Exception("User session not found");
      }

      // Upload group icon if selected
      String? groupIconUrl;
      if (_selectedImage != null) {
        AppLogger.debug(
          "[NewGroupDialog] Uploading group icon to Cloudinary...",
        );
        groupIconUrl = await cloudinary.uploadFile(
          _selectedImage!,
          resourceType: 'image',
        );
        AppLogger.debug(
          "[NewGroupDialog] Cloudinary upload success. URL: $groupIconUrl",
        );
      }

      // Add creator as participant
      final List<String> allParticipants = [
        currentUser.uid,
        ..._selectedMemberIds,
      ];

      AppLogger.debug(
        "[NewGroupDialog] Creating group document on Firestore...",
      );
      final newChatId = await chatService.createGroupChat(
        title: name,
        description: description.isEmpty
            ? 'Only study discussion allowed.'
            : description,
        groupIcon: groupIconUrl,
        participantIds: allParticipants,
        creatorId: currentUser.uid,
      );

      AppLogger.debug(
        "[NewGroupDialog] Group chat successfully created. Chat ID: $newChatId",
      );

      if (mounted) {
        Navigator.pop(context); // Close bottom sheet

        // Push ChatDetailScreen for the new group chat
        Navigator.push(
          context,
          MaterialPageRoute(
            settings: RouteSettings(name: 'chat_detail_$newChatId'),
            builder: (_) => ChatDetailScreen(
              key: ValueKey('chat_$newChatId'),
              chatId: newChatId,
              otherParticipant: AppUser(
                uid: 'group_$newChatId',
                email: '',
                displayName: name,
                photoUrl: groupIconUrl,
              ),
            ),
          ),
        );
      }
    } catch (e) {
      AppLogger.error("[NewGroupDialog] Group creation failed: $e");
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Failed to create group: $e')));
      }
    } finally {
      if (mounted) {
        setState(() => _isCreating = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final authProvider = Provider.of<AuthProvider>(context);
    final firestoreService = Provider.of<FirestoreService>(context);
    final currentUser = authProvider.appUser;

    if (currentUser == null) {
      return const SizedBox.shrink();
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      padding: EdgeInsets.only(
        left: kDefaultPadding,
        right: kDefaultPadding,
        top: kDefaultPadding,
        bottom: MediaQuery.of(context).viewInsets.bottom + kDefaultPadding,
      ),
      decoration: BoxDecoration(
        color: isDark ? Colors.grey[900] : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.15),
            blurRadius: 20,
            offset: const Offset(0, -5),
          ),
        ],
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Handle bar
            Center(
              child: Container(
                width: 40,
                height: 5,
                decoration: BoxDecoration(
                  color: Colors.grey[400],
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
            const SizedBox(height: 15),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Create New Group',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const SizedBox(height: 10),

            if (_isCreating)
              const Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 40),
                  child: Column(
                    children: [
                      CircularProgressIndicator(color: kPrimaryColor),
                      SizedBox(height: 15),
                      Text(
                        'Setting up your group...',
                        style: TextStyle(fontWeight: FontWeight.w500),
                      ),
                    ],
                  ),
                ),
              )
            else ...[
              // Group Setup details
              Center(
                child: Stack(
                  children: [
                    CircleAvatar(
                      radius: 45,
                      backgroundColor: Colors.grey[200],
                      backgroundImage: _selectedImage != null
                          ? FileImage(_selectedImage!)
                          : null,
                      child: _selectedImage == null
                          ? const Icon(
                              Icons.groups,
                              size: 50,
                              color: Colors.grey,
                            )
                          : null,
                    ),
                    Positioned(
                      bottom: 0,
                      right: 0,
                      child: GestureDetector(
                        onTap: _pickGroupIcon,
                        child: const CircleAvatar(
                          radius: 16,
                          backgroundColor: kPrimaryColor,
                          child: Icon(
                            Icons.camera_alt,
                            size: 16,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // Group Name TextField
              TextField(
                controller: _nameController,
                maxLength: 100,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: 'Group Name',
                  hintText: 'Enter group subject...',
                  counterText: '${_nameController.text.length}/100',
                  prefixIcon: const Icon(Icons.edit, color: kPrimaryColor),
                ),
              ),
              const SizedBox(height: 10),

              // Group Description TextField
              TextField(
                controller: _descriptionController,
                maxLength: 200,
                onChanged: (_) => setState(() {}),
                maxLines: 2,
                decoration: InputDecoration(
                  labelText: 'Description / Rules',
                  hintText: 'e.g. Only study discussion allowed.',
                  counterText: '${_descriptionController.text.length}/200',
                  prefixIcon: const Icon(
                    Icons.description,
                    color: kPrimaryColor,
                  ),
                ),
              ),
              const SizedBox(height: 20),

              const Text(
                'Add Members',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),

              // Search connections
              TextField(
                onChanged: (val) {
                  setState(() {
                    _searchQuery = val.trim().toLowerCase();
                  });
                },
                decoration: InputDecoration(
                  hintText: 'Search connections...',
                  prefixIcon: const Icon(Icons.search, size: 20),
                  contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  fillColor: isDark ? Colors.grey[800] : Colors.grey[100],
                ),
              ),
              const SizedBox(height: 10),

              // Connections Stream checklist
              SizedBox(
                height: 200,
                child: StreamBuilder<List<AppUser>>(
                  stream: firestoreService.getConnections(
                    currentUser.friendIds,
                  ),
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const Center(child: CircularProgressIndicator());
                    }

                    final allConnections = snapshot.data ?? [];
                    final filteredConnections = allConnections.where((user) {
                      final name = (user.displayName ?? '').toLowerCase();
                      final email = user.email.toLowerCase();
                      final username = (user.username ?? '').toLowerCase();
                      return name.contains(_searchQuery) ||
                          email.contains(_searchQuery) ||
                          username.contains(_searchQuery);
                    }).toList();

                    if (filteredConnections.isEmpty) {
                      return const Center(
                        child: Text(
                          'No matching connections found',
                          style: TextStyle(color: kTextSecondaryColor),
                        ),
                      );
                    }

                    return ListView.builder(
                      itemCount: filteredConnections.length,
                      itemBuilder: (context, index) {
                        final user = filteredConnections[index];
                        final isSelected = _selectedMemberIds.contains(
                          user.uid,
                        );

                        return CheckboxListTile(
                          value: isSelected,
                          onChanged: (val) {
                            setState(() {
                              if (val == true) {
                                _selectedMemberIds.add(user.uid);
                              } else {
                                _selectedMemberIds.remove(user.uid);
                              }
                            });
                          },
                          title: Row(
                            children: [
                              UserAvatar(
                                radius: 18,
                                imageUrl: user.photoUrl,
                                name: user.displayName,
                              ),
                              const SizedBox(width: 15),
                              Expanded(
                                child: Text(
                                  user.displayName ?? 'User',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                          controlAffinity: ListTileControlAffinity.leading,
                          activeColor: kPrimaryColor,
                          checkboxShape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(4),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
              const SizedBox(height: 20),

              // Create Button
              CustomButton(
                text: 'Create Group (${_selectedMemberIds.length} added)',
                onPressed: _handleCreateGroup,
              ),
              const SizedBox(height: 15),
            ],
          ],
        ),
      ),
    );
  }
}
