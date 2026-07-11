import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:image_picker/image_picker.dart';
import '../../utils/constants.dart';
import '../../widgets/custom_button.dart';
import '../../providers/auth_provider.dart';
import '../../services/chat_service.dart';
import '../../services/cloudinary_service.dart';
import '../../models/chat_model.dart';
import '../../utils/logger.dart';
import '../../widgets/user_avatar.dart';

class NewCommunityDialog extends StatefulWidget {
  const NewCommunityDialog({super.key});

  @override
  State<NewCommunityDialog> createState() => _NewCommunityDialogState();
}

class _NewCommunityDialogState extends State<NewCommunityDialog> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _descriptionController = TextEditingController();
  final ImagePicker _picker = ImagePicker();

  File? _selectedImage;
  bool _isCreating = false;
  final List<String> _selectedGroupIds = [];
  String _searchQuery = '';

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  Future<void> _pickCommunityIcon() async {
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
      AppLogger.error("[NewCommunityDialog] Pick image error: $e");
    }
  }

  Future<void> _handleCreateCommunity() async {
    final name = _nameController.text.trim();
    final description = _descriptionController.text.trim();

    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a community name')),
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

      String? iconUrl;
      if (_selectedImage != null) {
        iconUrl = await cloudinary.uploadFile(
          _selectedImage!,
          resourceType: 'image',
        );
      }

      final commId = await chatService.createCommunity(
        name: name,
        description: description.isEmpty ? 'Umbrella community.' : description,
        iconUrl: iconUrl,
        creatorId: currentUser.uid,
        groupIds: _selectedGroupIds,
      );

      AppLogger.debug("[NewCommunityDialog] Community created successfully: $commId");

      if (mounted) {
        Navigator.pop(context, true);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Community created successfully!')),
        );
      }
    } catch (e) {
      AppLogger.error("[NewCommunityDialog] Community creation failed: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to create community: $e')),
        );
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
    final chatService = Provider.of<ChatService>(context);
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
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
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
                  'Create Community',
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
                      Text('Setting up community...'),
                    ],
                  ),
                ),
              )
            else ...[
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
                              Icons.groups_outlined,
                              size: 50,
                              color: Colors.grey,
                            )
                          : null,
                    ),
                    Positioned(
                      bottom: 0,
                      right: 0,
                      child: GestureDetector(
                        onTap: _pickCommunityIcon,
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

              TextField(
                controller: _nameController,
                maxLength: 100,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Community Name',
                  hintText: 'Enter community name...',
                  prefixIcon: Icon(Icons.edit, color: kPrimaryColor),
                ),
              ),
              const SizedBox(height: 10),

              TextField(
                controller: _descriptionController,
                maxLength: 200,
                onChanged: (_) => setState(() {}),
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Description',
                  hintText: 'Describe this community umbrella...',
                  prefixIcon: Icon(Icons.description, color: kPrimaryColor),
                ),
              ),
              const SizedBox(height: 20),

              const Text(
                'Link Subgroups',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),

              TextField(
                onChanged: (val) {
                  setState(() {
                    _searchQuery = val.trim().toLowerCase();
                  });
                },
                decoration: InputDecoration(
                  hintText: 'Search your groups...',
                  prefixIcon: const Icon(Icons.search, size: 20),
                  contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  fillColor: isDark ? Colors.grey[800] : Colors.grey[100],
                ),
              ),
              const SizedBox(height: 10),

              // Filtered list of user's active groups that they can link
              SizedBox(
                height: 200,
                child: StreamBuilder<List<ChatModel>>(
                  stream: chatService.getChats(currentUser.uid),
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const Center(child: CircularProgressIndicator());
                    }

                    final allChats = snapshot.data ?? [];
                    // Only show groups that the user is an admin of
                    final myGroups = allChats.where((chat) {
                      return chat.type == 'group' &&
                          chat.admins.contains(currentUser.uid) &&
                          !chat.title.startsWith('📢') &&
                          chat.title.toLowerCase().contains(_searchQuery);
                    }).toList();

                    if (myGroups.isEmpty) {
                      return const Center(
                        child: Text(
                          'No groups available to link',
                          style: TextStyle(color: kTextSecondaryColor),
                        ),
                      );
                    }

                    return ListView.builder(
                      itemCount: myGroups.length,
                      itemBuilder: (context, index) {
                        final chat = myGroups[index];
                        final isSelected = _selectedGroupIds.contains(chat.id);

                        return CheckboxListTile(
                          value: isSelected,
                          onChanged: (val) {
                            setState(() {
                              if (val == true) {
                                _selectedGroupIds.add(chat.id);
                              } else {
                                _selectedGroupIds.remove(chat.id);
                              }
                            });
                          },
                          title: Row(
                            children: [
                              UserAvatar(
                                radius: 18,
                                imageUrl: chat.groupIcon,
                                name: chat.title,
                              ),
                              const SizedBox(width: 15),
                              Expanded(
                                child: Text(
                                  chat.title,
                                  style: const TextStyle(fontWeight: FontWeight.w600),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                          controlAffinity: ListTileControlAffinity.leading,
                          activeColor: kPrimaryColor,
                        );
                      },
                    );
                  },
                ),
              ),
              const SizedBox(height: 20),

              CustomButton(
                text: 'Create Community (${_selectedGroupIds.length} groups linked)',
                onPressed: _handleCreateCommunity,
              ),
              const SizedBox(height: 15),
            ],
          ],
        ),
      ),
    );
  }
}
