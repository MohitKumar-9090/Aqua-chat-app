import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart' hide AuthProvider;
import 'package:provider/provider.dart';
import '../../utils/constants.dart';
import '../../utils/theme.dart';
import '../../utils/logger.dart';
import '../../widgets/custom_button.dart';
import '../../widgets/custom_textfield.dart';
import '../../providers/auth_provider.dart';

class ChangePasswordScreen extends StatefulWidget {
  const ChangePasswordScreen({super.key});

  @override
  State<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends State<ChangePasswordScreen> {
  final TextEditingController _currentPasswordController =
      TextEditingController();
  final TextEditingController _newPasswordController = TextEditingController();
  final TextEditingController _confirmPasswordController =
      TextEditingController();

  bool _obscureCurrent = true;
  bool _obscureNew = true;
  bool _obscureConfirm = true;
  bool _isLoading = false;

  @override
  void dispose() {
    _currentPasswordController.dispose();
    _newPasswordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  Future<void> _handleChangePassword() async {
    final currentPassword = _currentPasswordController.text.trim();
    final newPassword = _newPasswordController.text.trim();
    final confirmPassword = _confirmPasswordController.text.trim();

    if (currentPassword.isEmpty ||
        newPassword.isEmpty ||
        confirmPassword.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please fill in all fields')),
      );
      return;
    }

    if (newPassword != confirmPassword) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('New passwords do not match')),
      );
      return;
    }

    if (newPassword.length < 6) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Password must be at least 6 characters')),
      );
      return;
    }

    setState(() => _isLoading = true);
    AppLogger.debug(
      "[ChangePasswordScreen] Attempting reauthentication & password update",
    );

    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user != null && user.email != null) {
        // Reauthenticate
        AuthCredential credential = EmailAuthProvider.credential(
          email: user.email!,
          password: currentPassword,
        );
        await user.reauthenticateWithCredential(credential);

        // Update password
        await user.updatePassword(newPassword);

        AppLogger.debug("[ChangePasswordScreen] Password updated successfully");
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Password updated successfully!'),
              backgroundColor: Colors.green,
            ),
          );
          Navigator.pop(context);
        }
      } else {
        throw Exception("User session not found.");
      }
    } on FirebaseAuthException catch (e) {
      AppLogger.error("[ChangePasswordScreen] Firebase error: ${e.message}");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message ?? 'An error occurred.')),
        );
      }
    } catch (e) {
      AppLogger.error("[ChangePasswordScreen] General error: $e");
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error: $e')));
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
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
              'Change Password',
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
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(kDefaultPadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'For security reasons, please verify your current password before updating to a new one.',
              style: TextStyle(color: kTextSecondaryColor, fontSize: 13),
            ),
            const SizedBox(height: 30),

            _buildLabel('CURRENT PASSWORD'),
            CustomTextField(
              controller: _currentPasswordController,
              hintText: 'Enter current password',
              prefixIcon: Icons.lock_outline,
              isPassword: _obscureCurrent,
              suffixIcon: _obscureCurrent
                  ? Icons.visibility_off
                  : Icons.visibility,
              onSuffixIconTap: () =>
                  setState(() => _obscureCurrent = !_obscureCurrent),
            ),
            const SizedBox(height: 20),

            _buildLabel('NEW PASSWORD'),
            CustomTextField(
              controller: _newPasswordController,
              hintText: 'Enter new password',
              prefixIcon: Icons.lock_open,
              isPassword: _obscureNew,
              suffixIcon: _obscureNew ? Icons.visibility_off : Icons.visibility,
              onSuffixIconTap: () => setState(() => _obscureNew = !_obscureNew),
            ),
            const SizedBox(height: 20),

            _buildLabel('CONFIRM NEW PASSWORD'),
            CustomTextField(
              controller: _confirmPasswordController,
              hintText: 'Confirm new password',
              prefixIcon: Icons.lock_outline,
              isPassword: _obscureConfirm,
              suffixIcon: _obscureConfirm
                  ? Icons.visibility_off
                  : Icons.visibility,
              onSuffixIconTap: () =>
                  setState(() => _obscureConfirm = !_obscureConfirm),
            ),

            const SizedBox(height: 40),
            CustomButton(
              text: 'Update Password',
              onPressed: _handleChangePassword,
              isLoading: _isLoading,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLabel(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8.0, left: 4),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.bold,
          color: kTextSecondaryColor,
        ),
      ),
    );
  }
}
