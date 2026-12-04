import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:enough_mail/enough_mail.dart';

import 'models.dart';

/// The server refused the user name / password.
class MailAuthException implements Exception {
  MailAuthException(this.message);
  final String message;
  @override
  String toString() => 'Login rejected by the mail server: $message';
}

/// Reads and writes reader progress (UIDs / UIDLs).
abstract class ReaderState {
  Future<String?> getState(String key);
  Future<void> setState(String key, String? value);
}

/// Common interface: [fetchNew] then [ack] once the messages are stored.
/// Both implementations leave the mailbox untouched (no flags, no deletes).
abstract class MailReader {
  Future<List<IncomingEmail>> fetchNew();
  Future<void> ack();

  /// The newest [count] messages regardless of reader progress. Does not
  /// change the progress; used to re-download content for the email list.
  Future<List<IncomingEmail>> fetchRecent(int count);
  Future<String> testConnection();
}

const maxFetchPerCycle = 50;
const _timeout = Duration(seconds: 25);

MailReader createReader(MailSettings s, ReaderState state) =>
    s.protocol == IncomingProtocol.pop3 ? Pop3MailReader(s, state) : ImapMailReader(s, state);

String _stateKey(MailSettings s) =>
    'reader:${s.protocol.name}:${s.effectiveUsername}@${s.incomingHost}:${s.incomingPort}/${s.imapFolder}';

String describeError(Object e) {
  if (e is MailAuthException) return e.toString();
  if (e is SocketException) return 'Cannot reach the mail server (${e.message})';
  if (e is TimeoutException) return 'The mail server did not respond in time';
  if (e is HandshakeException) return 'Secure connection failed - check the port and SSL setting';
  if (e is ImapException) return e.message ?? e.toString();
  if (e is PopException) return e.message;
  if (e is SmtpException) return e.message ?? e.toString();
  return e.toString();
}

String htmlToText(String html) => html
    .replaceAll(RegExp(r'<(script|style|head)[^>]*>[\s\S]*?</\1>', caseSensitive: false), ' ')
    .replaceAll(RegExp(r'<(br|/p|/div|/li|/tr|/h\d)[^>]*>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'<[^>]+>'), ' ')
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll(RegExp(r'[ \t]+'), ' ')
    .replaceAll(RegExp(r'\n\s*\n+'), '\n\n')
    .trim();

/// Normalizes a parsed MIME message.
IncomingEmail toIncomingEmail(MimeMessage msg, {String serverUid = ''}) {
  final from = (msg.from?.isNotEmpty ?? false) ? msg.from!.first : null;
  final sender = (from?.email ?? msg.fromEmail ?? '').toLowerCase();
  final subject = msg.decodeSubject() ?? '';
  final date = msg.decodeDate()?.toUtc() ?? DateTime.now().toUtc();
  var messageId = (msg.getHeaderValue('message-id') ?? '').trim();
  if (messageId.isEmpty) {
    messageId = '<generated-${Object.hash(sender, subject, date.millisecondsSinceEpoch)}@local>';
  }
  final html = msg.decodeTextHtmlPart() ?? '';
  var text = msg.decodeTextPlainPart() ?? '';
  if (text.trim().isEmpty && html.isNotEmpty) text = htmlToText(html);

  final attachments = <AttachmentData>[];
  final taken = <String>{};
  void collect(ContentDisposition disposition) {
    for (final info in msg.findContentInfo(disposition: disposition)) {
      if (!taken.add(info.fetchId)) continue;
      final part = msg.getPart(info.fetchId);
      final type = info.mediaType?.text ?? 'application/octet-stream';
      final inline = disposition == ContentDisposition.inline;
      // An inline text part is the message body, not a file.
      if (inline && info.fileName == null && type.startsWith('text/')) continue;
      final data = part?.decodeContentBinary();
      if (data == null) continue;
      var cid = (part?.getHeaderValue('content-id') ?? '').trim();
      if (cid.startsWith('<')) cid = cid.substring(1);
      if (cid.endsWith('>')) cid = cid.substring(0, cid.length - 1);
      attachments.add(AttachmentData(
        filename: info.fileName ?? (inline ? 'image.${type.split('/').last}' : 'attachment.bin'),
        contentType: type,
        data: data,
        contentId: cid,
        // Shown in the body only when the HTML really refers to it.
        inline: inline && cid.isNotEmpty && html.contains('cid:$cid'),
      ));
    }
  }

  collect(ContentDisposition.attachment);
  collect(ContentDisposition.inline);
  return IncomingEmail(
    messageId: messageId,
    sender: sender,
    senderName: from?.personalName ?? '',
    to: [...?msg.to?.map((a) => a.email.toLowerCase())],
    cc: [...?msg.cc?.map((a) => a.email.toLowerCase())],
    subject: subject,
    date: date,
    bodyText: text.trim(),
    bodyHtml: html,
    attachments: attachments,
    loopHeader: msg.getHeaderValue('x-auto-forwarded-by') ?? '',
    serverUid: serverUid,
  );
}

// ---------------------------------------------------------------------- IMAP
class ImapMailReader implements MailReader {
  ImapMailReader(this.settings, this.state);
  final MailSettings settings;
  final ReaderState state;
  String? _pending;

  Future<(ImapClient, Mailbox)> _open() async {
    final client = ImapClient();
    await client.connectToServer(settings.incomingHost.trim(), settings.incomingPort,
        isSecure: settings.incomingSsl, timeout: _timeout);
    try {
      if (!settings.incomingSsl && client.serverInfo.supportsStartTls) await client.startTls();
      try {
        await client.login(settings.effectiveUsername, settings.password);
      } on ImapException catch (e) {
        throw MailAuthException(e.message ?? 'invalid credentials');
      }
      final folder = settings.imapFolder.trim().isEmpty ? 'INBOX' : settings.imapFolder.trim();
      final box = await client.selectMailboxByPath(folder);
      return (client, box);
    } catch (_) {
      await _close(client);
      rethrow;
    }
  }

  Future<void> _close(ImapClient client) async {
    try {
      await client.logout().timeout(const Duration(seconds: 5));
    } catch (_) {}
    try {
      await client.disconnect();
    } catch (_) {}
  }

  @override
  Future<String> testConnection() async {
    final (client, box) = await _open();
    await _close(client);
    return 'IMAP OK - ${box.messagesExists} messages in ${box.name}';
  }

  @override
  Future<List<IncomingEmail>> fetchNew() async {
    final (client, box) = await _open();
    try {
      final validity = '${box.uidValidity ?? 0}';
      final saved = jsonDecode(await state.getState(_stateKey(settings)) ?? '{}') as Map<String, dynamic>;
      var lastUid = 0;
      List<int> uids;
      if (saved['uidValidity'] == validity && saved['lastUid'] is int) {
        lastUid = saved['lastUid'] as int;
        final r = await client.uidSearchMessages(searchCriteria: 'UID ${lastUid + 1}:*');
        uids = [...?r.matchingSequence?.toList()].where((u) => u > lastUid).toList();
      } else {
        // First run (or mailbox rebuilt): start with the most recent N.
        final r = await client.uidSearchMessages(searchCriteria: 'ALL');
        final all = [...?r.matchingSequence?.toList()]..sort();
        uids = all.length > settings.maxEmails ? all.sublist(all.length - settings.maxEmails) : all;
      }
      uids.sort();
      if (uids.length > maxFetchPerCycle) uids = uids.sublist(0, maxFetchPerCycle);

      final emails = <IncomingEmail>[];
      if (uids.isNotEmpty) {
        final fetched = await client.uidFetchMessages(
          MessageSequence.fromIds(uids, isUid: true),
          '(UID BODY.PEEK[])', // PEEK: never marks mail as read
        );
        final messages = [...fetched.messages]..sort((a, b) => (a.uid ?? 0).compareTo(b.uid ?? 0));
        for (final m in messages) {
          emails.add(toIncomingEmail(m, serverUid: '${m.uid ?? ''}'));
        }
        lastUid = uids.last;
      }
      _pending = jsonEncode({'uidValidity': validity, 'lastUid': lastUid});
      return emails;
    } finally {
      await _close(client);
    }
  }

  @override
  Future<List<IncomingEmail>> fetchRecent(int count) async {
    final (client, _) = await _open();
    try {
      final r = await client.uidSearchMessages(searchCriteria: 'ALL');
      final all = [...?r.matchingSequence?.toList()]..sort();
      final uids = all.length > count ? all.sublist(all.length - count) : all;
      if (uids.isEmpty) return [];
      final fetched = await client.uidFetchMessages(MessageSequence.fromIds(uids, isUid: true), '(UID BODY.PEEK[])');
      final messages = [...fetched.messages]..sort((a, b) => (a.uid ?? 0).compareTo(b.uid ?? 0));
      return [for (final m in messages) toIncomingEmail(m, serverUid: '${m.uid ?? ''}')];
    } finally {
      await _close(client);
    }
  }

  @override
  Future<void> ack() async {
    if (_pending != null) await state.setState(_stateKey(settings), _pending);
    _pending = null;
  }
}

// ---------------------------------------------------------------------- POP3
class Pop3MailReader implements MailReader {
  Pop3MailReader(this.settings, this.state);
  final MailSettings settings;
  final ReaderState state;
  String? _pending;

  Future<PopClient> _open() async {
    final client = PopClient();
    await client.connectToServer(settings.incomingHost.trim(), settings.incomingPort,
        isSecure: settings.incomingSsl, timeout: _timeout);
    try {
      if (!settings.incomingSsl) {
        try {
          await client.startTls();
        } on PopException {
          // server offers no STLS: continue unencrypted as configured
        }
      }
      try {
        await client.login(settings.effectiveUsername, settings.password);
      } on PopException catch (e) {
        throw MailAuthException(e.message);
      }
      return client;
    } catch (_) {
      await _close(client);
      rethrow;
    }
  }

  Future<void> _close(PopClient client) async {
    try {
      await client.quit().timeout(const Duration(seconds: 5));
    } catch (_) {
      try {
        await client.disconnect();
      } catch (_) {}
    }
  }

  @override
  Future<String> testConnection() async {
    final client = await _open();
    try {
      final status = await client.status();
      return 'POP3 OK - ${status.numberOfMessages} messages';
    } finally {
      await _close(client);
    }
  }

  @override
  Future<List<IncomingEmail>> fetchNew() async {
    final client = await _open();
    try {
      final listing = await client.uidList();
      final server = [
        for (final l in listing)
          if (l.uid != null) (l.id, l.uid!)
      ];
      final serverUids = server.map((e) => e.$2).toSet();

      final savedRaw = await state.getState(_stateKey(settings));
      Set<String> seen;
      if (savedRaw == null) {
        // First run: only the most recent N count as new.
        final recent = server.length > settings.maxEmails ? server.sublist(server.length - settings.maxEmails) : server;
        seen = serverUids.difference(recent.map((e) => e.$2).toSet());
      } else {
        seen = (jsonDecode(savedRaw) as List).cast<String>().toSet();
      }

      final todo = server.where((e) => !seen.contains(e.$2)).take(maxFetchPerCycle).toList();
      final emails = <IncomingEmail>[];
      final fetched = <String>{};
      for (final (id, uid) in todo) {
        final msg = await client.retrieve(id); // RETR only - never DELE
        emails.add(toIncomingEmail(msg, serverUid: uid));
        fetched.add(uid);
      }
      // Keep only UIDLs still on the server so the state stays bounded.
      _pending = jsonEncode([...seen.intersection(serverUids), ...fetched]);
      return emails;
    } finally {
      await _close(client);
    }
  }

  @override
  Future<List<IncomingEmail>> fetchRecent(int count) async {
    final client = await _open();
    try {
      final listing = await client.uidList();
      final recent = listing.length > count ? listing.sublist(listing.length - count) : listing;
      return [for (final l in recent) toIncomingEmail(await client.retrieve(l.id), serverUid: l.uid ?? '')];
    } finally {
      await _close(client);
    }
  }

  @override
  Future<void> ack() async {
    if (_pending != null) await state.setState(_stateKey(settings), _pending);
    _pending = null;
  }
}
