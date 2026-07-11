import 'package:flutter/material.dart';
import '../../models/message_model.dart';

class MessageStatusIndicator extends StatelessWidget {
  final MessageModel message;
  final double size;
  final Color? color;

  const MessageStatusIndicator({
    super.key,
    required this.message,
    this.size = 14.0,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    if (!message.sent) {
      return Icon(
        Icons.access_time_rounded,
        size: size,
        color: color ?? Colors.grey.withOpacity(0.6),
      );
    }

    if (message.seen) {
      return Icon(
        Icons.done_all_rounded,
        size: size,
        color: Colors.blue,
      );
    }

    if (message.delivered) {
      return Icon(
        Icons.done_all_rounded,
        size: size,
        color: color ?? Colors.grey.withOpacity(0.6),
      );
    }

    // Default: sent but not delivered (single tick)
    return Icon(
      Icons.done_rounded,
      size: size,
      color: color ?? Colors.grey.withOpacity(0.6),
    );
  }
}
