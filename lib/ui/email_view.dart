import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../core/app_controller.dart';
import '../core/device_files.dart';
import '../core/models.dart';
import 'common.dart';

/// Builds the page shown in the mail viewer.
///
/// Scripts never run and nothing is loaded from the internet unless
/// [remoteImages] is set (remote images are how senders track opens).
/// Images embedded in the mail (cid:) are inlined from the stored files.
String buildMailHtml(StoredEmail e, {required bool remoteImages}) {
  var body = e.bodyHtml;
  for (final a in e.attachments) {
    if (a.cid.isEmpty || !a.available || a.size > 4 * 1024 * 1024 || !body.contains('cid:${a.cid}')) continue;
    try {
      final data = base64Encode(File(a.file).readAsBytesSync());
      body = body.replaceAll('cid:${a.cid}', 'data:${a.type.isEmpty ? 'image/png' : a.type};base64,$data');
    } catch (_) {}
  }
  final images = remoteImages ? 'data: https: http:' : 'data:';
  return '''<!DOCTYPE html>
<html><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src $images; font-src data:">
<style>
html, body { background: #ffffff; color: #1f1f1f; }
body { margin: 12px 14px 28px; font-family: sans-serif; font-size: 15px; line-height: 1.45; overflow-wrap: break-word; }
img { max-width: 100%; height: auto; }
pre { white-space: pre-wrap; }
blockquote { margin-left: 8px; padding-left: 10px; border-left: 3px solid #c9d3e0; }
</style></head><body>
$body
</body></html>''';
}

final _remoteImage = RegExp(r'''(<img[^>]+src\s*=\s*["']?\s*https?:|url\(\s*["']?https?:|background\s*=\s*["']?https?:)''', caseSensitive: false);

bool hasRemoteImages(String html) => _remoteImage.hasMatch(html);

String formatSize(int bytes) {
  if (bytes <= 0) return '';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(bytes < 10240 ? 1 : 0)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

IconData attachmentIcon(StoredAttachment a) {
  final name = a.name.toLowerCase();
  final type = a.type.toLowerCase();
  if (type.startsWith('image/')) return Icons.image_outlined;
  if (type == 'application/pdf' || name.endsWith('.pdf')) return Icons.picture_as_pdf_outlined;
  if (type.startsWith('audio/')) return Icons.audiotrack_outlined;
  if (type.startsWith('video/')) return Icons.movie_outlined;
  if (RegExp(r'\.(xlsx?|csv|ods)$').hasMatch(name)) return Icons.table_chart_outlined;
  if (RegExp(r'\.(docx?|odt|rtf|txt)$').hasMatch(name)) return Icons.description_outlined;
  if (RegExp(r'\.(pptx?|odp)$').hasMatch(name)) return Icons.slideshow_outlined;
  if (RegExp(r'\.(zip|rar|7z|gz|tar)$').hasMatch(name)) return Icons.folder_zip_outlined;
  return Icons.insert_drive_file_outlined;
}

/// One email, laid out like a mail client: subject, sender, recipients,
/// attachments, then the message as the sender formatted it.
class EmailDetailPage extends StatefulWidget {
  const EmailDetailPage({super.key, required this.email, this.app});
  final StoredEmail email;

  /// Needed for the actions in the menu; the page is read-only without it.
  final AppController? app;

  @override
  State<EmailDetailPage> createState() => _EmailDetailPageState();
}

class _EmailDetailPageState extends State<EmailDetailPage> {
  WebViewController? _web;
  bool _showImages = false;
  bool _details = false;

  StoredEmail get e => widget.email;
  bool get _isHtml => e.bodyHtml.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    if (_isHtml) {
      _web = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.disabled)
        ..setBackgroundColor(const Color(0xFFFFFFFF))
        ..setNavigationDelegate(NavigationDelegate(onNavigationRequest: _onNavigate))
        ..loadHtmlString(buildMailHtml(e, remoteImages: false));
    }
  }

  NavigationDecision _onNavigate(NavigationRequest request) {
    final url = request.url;
    if (url.startsWith('about:') || url.startsWith('data:')) return NavigationDecision.navigate;
    if (RegExp(r'^(https?|mailto|tel):', caseSensitive: false).hasMatch(url)) _openLink(url);
    return NavigationDecision.prevent; // the viewer itself never leaves the mail
  }

  Future<void> _openLink(String url) async {
    final ok = await confirm(context, title: 'Open this link?', message: url, action: 'Open');
    if (!ok) return;
    try {
      await DeviceFiles.openUrl(url);
    } catch (err) {
      if (mounted) showMessage(context, '$err', error: true);
    }
  }

  /// For a request the app did not recognise when the mail arrived.
  Future<void> _checkRequest() async {
    try {
      final outcome = await widget.app!.processAsRequest(e);
      if (!mounted) return;
      if (outcome != null) {
        showMessage(context, outcome);
      } else {
        _showPlainText(notFound: true);
      }
    } catch (err) {
      if (mounted) showMessage(context, '$err', error: true);
    }
  }

  /// The plain text of the mail, which is what request detection reads.
  /// Characters outside plain English text are written as \uXXXX so that
  /// invisible ones can be seen.
  void _showPlainText({bool notFound = false}) {
    final shown = StringBuffer();
    for (final rune in e.bodyText.runes) {
      if (rune == 10 || (rune >= 32 && rune < 127)) {
        shown.writeCharCode(rune);
      } else {
        shown.write('\\u${rune.toRadixString(16).toUpperCase().padLeft(4, '0')}');
      }
    }
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(notFound ? 'No forwarding request found' : 'Plain text'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (notFound)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text('Request detection reads this text of the email and found no request in it:'),
                ),
              SelectableText(
                shown.isEmpty ? '(empty)' : shown.toString(),
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
              ),
            ],
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
      ),
    );
  }

  void _loadImages() {
    setState(() => _showImages = true);
    _web?.loadHtmlString(buildMailHtml(e, remoteImages: true));
  }

  Future<void> _open(StoredAttachment a) async {
    try {
      await DeviceFiles.open(a.file, a.type);
    } catch (err) {
      if (mounted) showMessage(context, '$err', error: true);
    }
  }

  Future<void> _save(StoredAttachment a) async {
    try {
      final where = await DeviceFiles.saveToDownloads(a.file, a.name, a.type);
      if (mounted) showMessage(context, 'Saved "${a.name}" to $where.');
    } catch (err) {
      if (mounted) showMessage(context, 'Could not save the file: $err', error: true);
    }
  }

  void _attachmentMenu(StoredAttachment a) {
    if (!a.available) {
      showMessage(context, 'This file was not kept on the phone. It is still in your mailbox.', error: true);
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(attachmentIcon(a)),
              title: Text(a.name, maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text(formatSize(a.size)),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.open_in_new),
              title: const Text('Open'),
              onTap: () {
                Navigator.pop(ctx);
                _open(a);
              },
            ),
            ListTile(
              leading: const Icon(Icons.download_outlined),
              title: const Text('Save to Downloads'),
              onTap: () {
                Navigator.pop(ctx);
                _save(a);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final header = _header(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Email'),
        actions: [
          Padding(padding: const EdgeInsets.only(right: 4), child: emailStatusChip(e.status)),
          PopupMenuButton<String>(
            onSelected: (v) => v == 'request' ? _checkRequest() : _showPlainText(),
            itemBuilder: (_) => [
              if (widget.app != null && e.status != 'REQUEST')
                const PopupMenuItem(value: 'request', child: Text('Check for a forwarding request')),
              const PopupMenuItem(value: 'text', child: Text('Show plain text')),
            ],
          ),
        ],
      ),
      body: _isHtml
          ? Column(
              children: [
                // The message keeps most of the screen; a long header scrolls on its own.
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.42),
                  child: SingleChildScrollView(child: header),
                ),
                const Divider(),
                Expanded(child: WebViewWidget(controller: _web!)),
              ],
            )
          : ListView(
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                header,
                const Divider(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: SelectableText(
                    e.bodyText.isEmpty ? '(no text content)' : e.bodyText,
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(height: 1.45),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _header(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final name = e.senderName.isEmpty ? e.sender : e.senderName;
    final files = e.fileAttachments;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Text(
            e.subject.isEmpty ? '(no subject)' : e.subject,
            style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
        InkWell(
          onTap: () => setState(() => _details = !_details),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(
                  backgroundColor: theme.colorScheme.primaryContainer,
                  foregroundColor: theme.colorScheme.onPrimaryContainer,
                  child: Text(name.isEmpty ? '?' : name[0].toUpperCase()),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: theme.textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                      if (_details) ...[
                        const SizedBox(height: 4),
                        _line('From', e.sender, muted),
                        if (e.to.isNotEmpty) _line('To', e.to.join(', '), muted),
                        if (e.cc.isNotEmpty) _line('Cc', e.cc.join(', '), muted),
                        _line('Date', formatFullDateTime(e.date), muted),
                        if (e.note.isNotEmpty) _line('Note', e.note, muted),
                      ] else ...[
                        Text(
                          e.to.isEmpty ? e.sender : 'To: ${e.to.join(', ')}',
                          style: muted,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(formatFullDateTime(e.date), style: muted),
                      ],
                    ],
                  ),
                ),
                Icon(_details ? Icons.expand_less : Icons.expand_more, color: theme.colorScheme.onSurfaceVariant),
              ],
            ),
          ),
        ),
        if (files.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
            child: Text('${files.length} attachment${files.length == 1 ? '' : 's'}', style: muted),
          ),
          SizedBox(
            height: 60,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: files.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) => _AttachmentTile(
                attachment: files[i],
                onTap: () => _attachmentMenu(files[i]),
                onSave: files[i].available ? () => _save(files[i]) : null,
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (_isHtml && !_showImages && hasRemoteImages(e.bodyHtml))
          Container(
            width: double.infinity,
            color: theme.colorScheme.surfaceContainerHighest,
            padding: const EdgeInsets.fromLTRB(16, 2, 8, 2),
            child: Row(
              children: [
                Icon(Icons.hide_image_outlined, size: 18, color: theme.colorScheme.onSurfaceVariant),
                const SizedBox(width: 10),
                Expanded(child: Text('Pictures from the internet are hidden.', style: theme.textTheme.bodySmall)),
                TextButton(onPressed: _loadImages, child: const Text('Show pictures')),
              ],
            ),
          ),
      ],
    );
  }

  Widget _line(String label, String value, TextStyle? style) => Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 42, child: Text(label, style: style)),
            Expanded(child: SelectableText(value, style: style)),
          ],
        ),
      );
}

class _AttachmentTile extends StatelessWidget {
  const _AttachmentTile({required this.attachment, required this.onTap, required this.onSave});
  final StoredAttachment attachment;
  final VoidCallback onTap;
  final VoidCallback? onSave;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final a = attachment;
    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          width: 232,
          padding: const EdgeInsets.only(left: 12),
          child: Row(
            children: [
              Icon(attachmentIcon(a), color: theme.colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium),
                    Text(
                      a.available ? formatSize(a.size) : 'Not on this phone',
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Save to Downloads',
                icon: const Icon(Icons.download_outlined),
                onPressed: onSave,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Widget emailStatusChip(String status) => switch (status) {
      'REQUEST' => const StatusChip('Request', tone: ChipTone.warning),
      'FORWARDED' => const StatusChip('Forwarded', tone: ChipTone.success),
      _ => const StatusChip('Received'),
    };
