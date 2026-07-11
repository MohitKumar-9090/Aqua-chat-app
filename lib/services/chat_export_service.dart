import 'dart:convert';
import 'dart:io';

import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';

import '../models/message_model.dart';

class ChatExportService {
  static final DateFormat _stamp = DateFormat('yyyy-MM-dd HH:mm');

  static Future<File> exportTxt({
    required String chatTitle,
    required List<MessageModel> messages,
  }) async {
    final directory = await getTemporaryDirectory();
    final file = File('${directory.path}/${_fileBase(chatTitle)}.txt');
    await file.writeAsString(
      buildTranscript(chatTitle: chatTitle, messages: messages),
      encoding: utf8,
      flush: true,
    );
    return file;
  }

  static Future<File> exportPdf({
    required String chatTitle,
    required List<MessageModel> messages,
  }) async {
    final directory = await getTemporaryDirectory();
    final file = File('${directory.path}/${_fileBase(chatTitle)}.pdf');
    final bytes = _buildSimplePdf(
      buildTranscript(chatTitle: chatTitle, messages: messages),
    );
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  static String buildTranscript({
    required String chatTitle,
    required List<MessageModel> messages,
  }) {
    final exportable =
        messages.where((message) => message.isExportable).toList()
          ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

    final buffer = StringBuffer()
      ..writeln('AquaChat export: $chatTitle')
      ..writeln('Exported: ${_stamp.format(DateTime.now())}')
      ..writeln();

    for (final message in exportable) {
      buffer.writeln(
        '[${_stamp.format(message.createdAt)}] ${message.senderName}: ${_messageText(message)}',
      );
    }

    if (exportable.isEmpty) {
      buffer.writeln('No messages to export.');
    }

    return buffer.toString();
  }

  static String _messageText(MessageModel message) {
    if (message.body.trim().isNotEmpty) return message.body.trim();

    switch (message.type) {
      case 'image':
        return '[Photo] ${message.mediaUrl ?? ''}'.trim();
      case 'video':
        return '[Video] ${message.mediaUrl ?? ''}'.trim();
      case 'voice':
        return '[Voice note] ${message.mediaUrl ?? ''}'.trim();
      case 'file':
        return '[Document] ${message.fileName ?? message.mediaUrl ?? ''}'
            .trim();
      case 'call':
        return message.body.trim().isNotEmpty ? message.body.trim() : '[Call]';
      default:
        return '[Message]';
    }
  }

  static String _fileBase(String chatTitle) {
    final cleaned = chatTitle
        .replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');
    final name = cleaned.isEmpty ? 'chat' : cleaned;
    return 'aquachat_${name}_${DateTime.now().millisecondsSinceEpoch}';
  }

  static List<int> _buildSimplePdf(String transcript) {
    final lines = <String>[];
    for (final line in transcript.split('\n')) {
      lines.addAll(_wrapLine(line, 92));
    }

    final pages = <List<String>>[];
    for (var i = 0; i < lines.length; i += 44) {
      pages.add(lines.skip(i).take(44).toList());
    }
    if (pages.isEmpty) pages.add(['No messages to export.']);

    final objects = <String>[
      '<< /Type /Catalog /Pages 2 0 R >>',
      '',
      '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    ];

    final kids = <String>[];
    for (final pageLines in pages) {
      final pageId = objects.length + 1;
      final contentId = pageId + 1;
      kids.add('$pageId 0 R');
      final content = _pageContent(pageLines);

      objects.add(
        '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] '
        '/Resources << /Font << /F1 3 0 R >> >> /Contents $contentId 0 R >>',
      );
      objects.add(
        '<< /Length ${latin1.encode(content).length} >>\n'
        'stream\n$content\nendstream',
      );
    }

    objects[1] =
        '<< /Type /Pages /Kids [${kids.join(' ')}] /Count ${kids.length} >>';

    final buffer = StringBuffer('%PDF-1.4\n');
    final offsets = <int>[0];
    for (var i = 0; i < objects.length; i++) {
      offsets.add(latin1.encode(buffer.toString()).length);
      buffer
        ..writeln('${i + 1} 0 obj')
        ..writeln(objects[i])
        ..writeln('endobj');
    }

    final xrefOffset = latin1.encode(buffer.toString()).length;
    buffer
      ..writeln('xref')
      ..writeln('0 ${objects.length + 1}')
      ..writeln('0000000000 65535 f ');

    for (final offset in offsets.skip(1)) {
      buffer.writeln('${offset.toString().padLeft(10, '0')} 00000 n ');
    }

    buffer
      ..writeln('trailer')
      ..writeln('<< /Size ${objects.length + 1} /Root 1 0 R >>')
      ..writeln('startxref')
      ..writeln(xrefOffset)
      ..writeln('%%EOF');

    return latin1.encode(buffer.toString());
  }

  static String _pageContent(List<String> lines) {
    final buffer = StringBuffer()
      ..writeln('BT')
      ..writeln('/F1 10 Tf')
      ..writeln('50 750 Td');

    for (final line in lines) {
      buffer
        ..writeln('(${_pdfText(line)}) Tj')
        ..writeln('0 -15 Td');
    }

    buffer.writeln('ET');
    return buffer.toString();
  }

  static List<String> _wrapLine(String line, int limit) {
    if (line.isEmpty) return [''];
    final normalized = line.replaceAll('\r', '').replaceAll('\t', '  ');
    final chunks = <String>[];
    var remaining = normalized;

    while (remaining.length > limit) {
      var cut = remaining.lastIndexOf(' ', limit);
      if (cut < 20) cut = limit;
      chunks.add(remaining.substring(0, cut).trimRight());
      remaining = remaining.substring(cut).trimLeft();
    }

    chunks.add(remaining);
    return chunks;
  }

  static String _pdfText(String input) {
    final ascii = input
        .replaceAll('•', '-')
        .runes
        .map(
          (rune) => rune >= 32 && rune <= 126 ? String.fromCharCode(rune) : '?',
        )
        .join();
    return ascii
        .replaceAll('\\', '\\\\')
        .replaceAll('(', r'\(')
        .replaceAll(')', r'\)');
  }
}
