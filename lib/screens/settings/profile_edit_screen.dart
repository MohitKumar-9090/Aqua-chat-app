import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:image_picker/image_picker.dart';
import '../../utils/constants.dart';
import '../../utils/theme.dart';
import '../../utils/logger.dart';
import '../../widgets/custom_button.dart';
import '../../widgets/custom_textfield.dart';
import '../../widgets/user_avatar.dart';
import '../../providers/auth_provider.dart';
import '../../services/firestore_service.dart';
import '../../services/cloudinary_service.dart';
import '../../models/user_model.dart';

class ProfileEditScreen extends StatefulWidget {
  const ProfileEditScreen({super.key});

  @override
  State<ProfileEditScreen> createState() => _ProfileEditScreenState();
}

class _ProfileEditScreenState extends State<ProfileEditScreen> {
  late TextEditingController _displayNameController;
  late TextEditingController _usernameController;
  late TextEditingController _bioController;

  final ImagePicker _picker = ImagePicker();
  String? _uploadedPhotoUrl;
  bool _isUploading = false;
  bool _isSaving = false;
  bool _isInitialized = false;

  @override
  void initState() {
    super.initState();
    _displayNameController = TextEditingController();
    _usernameController = TextEditingController();
    _bioController = TextEditingController();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_isInitialized) {
      final user = Provider.of<AuthProvider>(context).appUser;
      if (user != null) {
        AppLogger.debug(
          "[ProfileEditScreen] didChangeDependencies: hydrating profile details "
          "from loaded AppUser — UID: ${user.uid}, Name: ${user.displayName}, "
          "Username: ${user.username}, Bio: ${user.bio}, Photo: ${user.photoUrl}",
        );
        _displayNameController.text = user.displayName ?? '';
        _usernameController.text = user.username ?? '';
        _bioController.text = user.bio ?? '';
        _uploadedPhotoUrl = user.photoUrl;
        _isInitialized = true;
      }
    }
  }

  @override
  void dispose() {
    _displayNameController.dispose();
    _usernameController.dispose();
    _bioController.dispose();
    super.dispose();
  }

  Future<void> _pickAndUploadImage(ImageSource source) async {
    AppLogger.debug("[ProfileEditScreen] Picking image from source: $source");
    try {
      final XFile? file = await _picker.pickImage(
        source: source,
        imageQuality: 70,
      );
      if (file == null) return;

      setState(() => _isUploading = true);
      AppLogger.debug(
        "[ProfileEditScreen] Image picked: ${file.path}. Uploading to Cloudinary...",
      );

      final cloudinary = Provider.of<CloudinaryService>(context, listen: false);
      final url = await cloudinary.uploadFile(File(file.path));

      setState(() {
        _isUploading = false;
        if (url != null) {
          _uploadedPhotoUrl = url;
          AppLogger.debug("[ProfileEditScreen] Image upload SUCCESS: $url");
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Failed to upload image')),
          );
        }
      });
    } catch (e) {
      AppLogger.error("[ProfileEditScreen] Image picking/upload error: $e");
      setState(() => _isUploading = false);
    }
  }

  Future<void> _saveProfile() async {
    setState(() => _isSaving = true);
    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    final firestoreService = Provider.of<FirestoreService>(
      context,
      listen: false,
    );
    final user = authProvider.appUser;

    if (user != null) {
      try {
        final updatedUser = AppUser(
          uid: user.uid,
          email: user.email,
          displayName: _displayNameController.text.trim(),
          username: _usernameController.text.trim(),
          bio: _bioController.text.trim(),
          photoUrl: _uploadedPhotoUrl,
          isOnline: user.isOnline,
          lastSeen: user.lastSeen,
          createdAt: user.createdAt,
          friendIds: user.friendIds,
          themeMode: user.themeMode,
          blockedUsers: user.blockedUsers,
          blockedBy: user.blockedBy,
          statusPrivacy: user.statusPrivacy,
          statusPrivacyAllowedUids: user.statusPrivacyAllowedUids,
        );

        AppLogger.debug(
          "[ProfileEditScreen] _saveProfile() writing to Firestore /users/${user.uid} with fields: "
          "displayName: '${updatedUser.displayName}', username: '${updatedUser.username}', "
          "bio: '${updatedUser.bio}', photoUrl: '${updatedUser.photoUrl}'",
        );
        await firestoreService.saveUserData(updatedUser);
        AppLogger.debug(
          "[ProfileEditScreen] Profile saved successfully for UID: ${user.uid}",
        );

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Profile saved successfully!'),
              backgroundColor: Colors.green,
            ),
          );
          Navigator.pop(context);
        }
      } catch (e) {
        AppLogger.error("[ProfileEditScreen] Error saving profile: $e");
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('Error saving profile: $e')));
        }
      }
    }
    setState(() => _isSaving = false);
  }

  @override
  Widget build(BuildContext context) {
    final user = Provider.of<AuthProvider>(context).appUser;

    return Scaffold(
      appBar: AppBar(
        flexibleSpace: AppTheme.appBarGlass(context),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Profile',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            Text(
              user?.email ?? 'loading...',
              style: const TextStyle(fontSize: 12, color: kTextSecondaryColor),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
      body: _isSaving
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(kDefaultPadding),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Column(
                      children: [
                        Stack(
                          alignment: Alignment.center,
                          children: [
                            UserAvatar(
                              radius: 60,
                              imageUrl: _uploadedPhotoUrl,
                              name: _displayNameController.text.isNotEmpty
                                  ? _displayNameController.text
                                  : user?.displayName,
                            ),
                            if (_isUploading)
                              Positioned.fill(
                                child: Container(
                                  decoration: const BoxDecoration(
                                    color: Colors.black45,
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Center(
                                    child: CircularProgressIndicator(
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 20),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            _buildImageAction(
                              Icons.image_outlined,
                              'Gallery',
                              onTap: () =>
                                  _pickAndUploadImage(ImageSource.gallery),
                            ),
                            const SizedBox(width: 15),
                            _buildImageAction(
                              Icons.camera_alt_outlined,
                              'Camera',
                              isPrimary: true,
                              onTap: () =>
                                  _pickAndUploadImage(ImageSource.camera),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 40),
                  _buildFieldLabel('DISPLAY NAME'),
                  CustomTextField(
                    controller: _displayNameController,
                    hintText: 'Display name',
                    prefixIcon: Icons.person_outline,
                  ),
                  const SizedBox(height: 20),
                  _buildFieldLabel('USERNAME'),
                  CustomTextField(
                    controller: _usernameController,
                    hintText: 'Username',
                    prefixIcon: Icons.alternate_email,
                  ),
                  const SizedBox(height: 20),
                  _buildFieldLabel('BIO / ABOUT'),
                  CustomTextField(
                    controller: _bioController,
                    hintText: 'Bio',
                    prefixIcon: Icons.info_outline,
                  ),
                  const SizedBox(height: 40),
                  CustomButton(
                    text: 'Save Profile',
                    onPressed: _saveProfile,
                    isLoading: _isSaving || _isUploading,
                  ),
                  const SizedBox(height: 20),
                ],
              ),
            ),
    );
  }

  Widget _buildFieldLabel(String label) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8.0, left: 4),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.bold,
          color: kTextSecondaryColor,
        ),
      ),
    );
  }

  Widget _buildImageAction(
    IconData icon,
    String label, {
    bool isPrimary = false,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: _isUploading || _isSaving ? null : onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        decoration: BoxDecoration(
          color: isPrimary ? kPrimaryColor : Theme.of(context).cardColor,
          borderRadius: BorderRadius.circular(kDefaultRadius),
          border: Border.all(color: kPrimaryColor.withOpacity(0.2)),
          boxShadow: kDefaultShadow,
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 18,
              color: isPrimary ? Colors.white : kPrimaryColor,
            ),
            const SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(
                color: isPrimary ? Colors.white : kPrimaryColor,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
