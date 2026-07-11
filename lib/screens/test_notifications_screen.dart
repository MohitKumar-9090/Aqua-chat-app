import 'package:flutter/material.dart';
import '../../services/notification_service.dart';
import '../../utils/constants.dart';

class TestNotificationsScreen extends StatefulWidget {
  const TestNotificationsScreen({super.key});

  @override
  State<TestNotificationsScreen> createState() =>
      _TestNotificationsScreenState();
}

class _TestNotificationsScreenState extends State<TestNotificationsScreen> {
  final _chatIdController = TextEditingController(text: 'direct_test_chat_123');
  final _senderIdController = TextEditingController(text: 'test_sender_uid');
  final _senderNameController = TextEditingController(text: 'John Doe');
  final _msgTitleController = TextEditingController(
    text: 'New Message from John',
  );
  final _msgBodyController = TextEditingController(
    text: 'Hey there! How is the integration going?',
  );

  final _callIdController = TextEditingController(text: 'call_test_123_456');
  final _callerNameController = TextEditingController(text: 'Jane Smith');
  bool _isVideoCall = true;

  bool _isSuppressed = false;

  @override
  void dispose() {
    _chatIdController.dispose();
    _senderIdController.dispose();
    _senderNameController.dispose();
    _msgTitleController.dispose();
    _msgBodyController.dispose();
    _callIdController.dispose();
    _callerNameController.dispose();
    super.dispose();
  }

  void _triggerChatNotification() async {
    final data = {
      'type': 'chat',
      'chatId': _chatIdController.text.trim(),
      'senderId': _senderIdController.text.trim(),
      'senderName': _senderNameController.text.trim(),
      'title': _msgTitleController.text.trim(),
      'body': _msgBodyController.text.trim(),
    };

    if (_isSuppressed) {
      NotificationService.activeChatId = _chatIdController.text.trim();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Suppression active for chatId: ${NotificationService.activeChatId}. Suppressing notification.',
          ),
          backgroundColor: Colors.amber[800],
        ),
      );
    } else {
      NotificationService.activeChatId = null;
      await NotificationService.showChatNotificationStatic(data);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Chat Notification Triggered! Check your notification shade.',
          ),
          backgroundColor: Colors.green,
        ),
      );
    }
  }

  void _triggerCallNotification() async {
    final data = {
      'type': 'call',
      'callId': _callIdController.text.trim(),
      'callerId': 'caller_test_uid',
      'callerName': _callerNameController.text.trim(),
      'isVideo': _isVideoCall.toString(),
      'sdp':
          'v=0\r\no=- 4611731400 2 IN IP4 127.0.0.1\r\ns=-\r\nt=0 0\r\na=group:BUNDLE 0 1\r\n',
    };

    await NotificationService.showIncomingCallNotificationStatic(data);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Incoming Call Notification Triggered! Check your notification shade.',
        ),
        backgroundColor: Colors.teal,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Notification Debug Studio',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 20),
        ),
        elevation: 0,
        backgroundColor: Colors.transparent,
        flexibleSpace: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: isDark
                  ? [const Color(0xFF0F2027), const Color(0xFF203A43)]
                  : [const Color(0xFF56CCF2), const Color(0xFF2F80ED)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
        ),
      ),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: isDark
                ? [
                    const Color(0xFF0F2027),
                    const Color(0xFF203A43),
                    const Color(0xFF2C5364),
                  ]
                : [const Color(0xFFF9FBFC), const Color(0xFFE8F1F5)],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(kDefaultPadding),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildHeaderCard(isDark),
                const SizedBox(height: 25),
                _buildSectionTitle('1. Chat Notification Simulator', isDark),
                const SizedBox(height: 12),
                _buildChatSimulatorCard(isDark),
                const SizedBox(height: 25),
                _buildSectionTitle('2. Calling Notification Simulator', isDark),
                const SizedBox(height: 12),
                _buildCallSimulatorCard(isDark),
                const SizedBox(height: 30),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeaderCard(bool isDark) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withOpacity(0.06) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark
              ? Colors.white.withOpacity(0.1)
              : Colors.black.withOpacity(0.05),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.terminal_rounded,
                color: isDark ? Colors.cyanAccent : const Color(0xFF2F80ED),
                size: 28,
              ),
              const SizedBox(width: 10),
              Text(
                'AquaChat Notifications Auditor',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                  color: isDark ? Colors.white : Colors.black87,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'Test real-time Android channel alerts, direct keyboard replies from notification shade, open-on-click deep linking, and suppression filters.',
            style: TextStyle(
              fontSize: 13,
              color: isDark ? Colors.grey[400] : Colors.grey[700],
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionTitle(String title, bool isDark) {
    return Text(
      title,
      style: TextStyle(
        fontWeight: FontWeight.bold,
        fontSize: 15,
        color: isDark ? Colors.cyanAccent : const Color(0xFF2F80ED),
        letterSpacing: 0.5,
      ),
    );
  }

  Widget _buildChatSimulatorCard(bool isDark) {
    final cardBg = isDark ? Colors.white.withOpacity(0.05) : Colors.white;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark
              ? Colors.white.withOpacity(0.08)
              : Colors.black.withOpacity(0.04),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTextField('Chat ID', _chatIdController, isDark),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _buildTextField(
                  'Sender UID',
                  _senderIdController,
                  isDark,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildTextField(
                  'Sender Name',
                  _senderNameController,
                  isDark,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _buildTextField('Notification Title', _msgTitleController, isDark),
          const SizedBox(height: 12),
          _buildTextField(
            'Notification Message Body',
            _msgBodyController,
            isDark,
          ),
          const SizedBox(height: 18),

          // Suppression Toggle
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Simulate Currently Open Chat Screen',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Suppresses alert when ChatID matches active screen',
                    style: TextStyle(
                      fontSize: 11,
                      color: isDark ? Colors.grey[500] : Colors.grey[600],
                    ),
                  ),
                ],
              ),
              Switch(
                value: _isSuppressed,
                activeColor: isDark
                    ? Colors.cyanAccent
                    : const Color(0xFF2F80ED),
                onChanged: (val) {
                  setState(() => _isSuppressed = val);
                },
              ),
            ],
          ),

          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            height: 50,
            child: ElevatedButton.icon(
              onPressed: _triggerChatNotification,
              icon: const Icon(Icons.send_rounded, size: 18),
              label: const Text(
                'Fire Chat FCM Alert',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: isDark
                    ? const Color(0xFF00ADB5)
                    : const Color(0xFF2F80ED),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCallSimulatorCard(bool isDark) {
    final cardBg = isDark ? Colors.white.withOpacity(0.05) : Colors.white;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark
              ? Colors.white.withOpacity(0.08)
              : Colors.black.withOpacity(0.04),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTextField('Call Session ID', _callIdController, isDark),
          const SizedBox(height: 12),
          _buildTextField('Caller Name', _callerNameController, isDark),
          const SizedBox(height: 16),

          // Call Type Toggle
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Video Call Configuration',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                  color: isDark ? Colors.white : Colors.black87,
                ),
              ),
              Row(
                children: [
                  Text(
                    _isVideoCall ? 'VIDEO CALL' : 'VOICE CALL',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: _isVideoCall
                          ? Colors.tealAccent
                          : Colors.orangeAccent,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Switch(
                    value: _isVideoCall,
                    activeColor: Colors.tealAccent,
                    onChanged: (val) {
                      setState(() => _isVideoCall = val);
                    },
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            height: 50,
            child: ElevatedButton.icon(
              onPressed: _triggerCallNotification,
              icon: const Icon(Icons.phone_in_talk_rounded, size: 18),
              label: const Text(
                'Fire Call Ringing Intent',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.teal[600],
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTextField(
    String label,
    TextEditingController controller,
    bool isDark,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: isDark ? Colors.grey[400] : Colors.grey[700],
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          style: TextStyle(
            color: isDark ? Colors.white : Colors.black87,
            fontSize: 14,
          ),
          decoration: InputDecoration(
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
            filled: true,
            fillColor: isDark
                ? Colors.white.withOpacity(0.04)
                : Colors.grey[100],
            enabledBorder: OutlineInputBorder(
              borderSide: BorderSide(
                color: isDark
                    ? Colors.white.withOpacity(0.08)
                    : Colors.grey[300]!,
              ),
              borderRadius: BorderRadius.circular(10),
            ),
            focusedBorder: OutlineInputBorder(
              borderSide: BorderSide(
                color: isDark ? Colors.cyanAccent : const Color(0xFF2F80ED),
              ),
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        ),
      ],
    );
  }
}
