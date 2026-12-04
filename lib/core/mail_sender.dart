import 'dart:async';
import 'dart:io';

import 'package:enough_mail/enough_mail.dart';

import 'mail_reader.dart' show MailAuthException;
import 'models.dart';

const loopHeaderName = 'X-Auto-Forwarded-By';
const loopHeaderValue = 'PyMailWorkflow';

/// An outgoing automated email, before the mandatory self-copy is applied.
class OutgoingMail {
  OutgoingMail({
    required this.to,
    required this.subject,
    required this.text,
    required this.html,
    this.replyTo,
    this.inReplyTo,
    this.attachments = const [],
    this.extraHeaders = const {},
    this.selfCopyAsCc = false,
  });

  final List<String> to;
  final String subject;
  final String text;
  final String html;
  final String? replyTo;
  final String? inReplyTo;
  final List<AttachmentData> attachments;
  final Map<String, String> extraHeaders;

  /// The mandatory self-copy goes in Cc (visible) instead of Bcc.
  final bool selfCopyAsCc;
}

/// A rendered message plus its envelope recipients (To + the BCC self-copy).
class PreparedMail {
  PreparedMail(this.raw, this.recipients, this.subject, {this.mime});
  final String raw;
  final List<String> recipients;
  final String subject;
  final MimeMessage? mime;
}

abstract class MailSender {
  /// Builds the message: adds the primary address as BCC (mandatory
  /// self-copy) and the loop-prevention headers.
  PreparedMail prepare(OutgoingMail mail);

  /// Sends with retries on transient errors. Throws on final failure.
  Future<void> send(PreparedMail mail);

  Future<String> testConnection();
}

class SmtpMailSender implements MailSender {
  SmtpMailSender(this.settings, {this.maxAttempts = 3, this.baseDelay = const Duration(seconds: 2)});

  final MailSettings settings;
  final int maxAttempts;
  final Duration baseDelay;

  @override
  PreparedMail prepare(OutgoingMail mail) {
    final main = settings.mainAddress;
    final recipients = <String>[];
    for (final a in [...mail.to, main]) {
      if (!recipients.any((r) => r.toLowerCase() == a.toLowerCase())) recipients.add(a);
    }
    final builder = MessageBuilder()
      ..from = [MailAddress(null, main)]
      ..to = mail.to.map((a) => MailAddress(null, a)).toList()
      ..subject = mail.subject;
    if (mail.selfCopyAsCc) {
      builder.cc = [MailAddress(null, main)];
    } else {
      builder.bcc = [MailAddress(null, main)];
    }
    builder.addMultipartAlternative(plainText: mail.text, htmlText: mail.html);
    for (final att in mail.attachments) {
      MediaType type;
      try {
        type = MediaType.fromText(att.contentType);
      } catch (_) {
        type = MediaType.fromText('application/octet-stream');
      }
      builder.addBinary(att.data, type, filename: att.filename);
    }
    builder
      ..setHeader(loopHeaderName, loopHeaderValue)
      ..setHeader('Auto-Submitted', 'auto-generated');
    if (mail.replyTo != null) builder.setHeader('Reply-To', mail.replyTo);
    if (mail.inReplyTo != null && mail.inReplyTo!.isNotEmpty) {
      builder
        ..setHeader('In-Reply-To', mail.inReplyTo)
        ..setHeader('References', mail.inReplyTo);
    }
    mail.extraHeaders.forEach(builder.setHeader);
    final mime = builder.buildMimeMessage();
    return PreparedMail(mime.renderMessage(), recipients, mail.subject, mime: mime);
  }

  Future<SmtpClient> _open() async {
    final main = settings.mainAddress;
    final domain = main.contains('@') ? main.split('@').last : 'localhost';
    final client = SmtpClient(domain);
    await client.connectToServer(settings.smtpHost.trim(), settings.smtpPort,
        isSecure: settings.smtpSecurity == SmtpSecurity.ssl, timeout: const Duration(seconds: 25));
    try {
      await client.ehlo();
      if (settings.smtpSecurity == SmtpSecurity.starttls) {
        await client.startTls();
        await client.ehlo();
      }
      final password = settings.effectiveSmtpPassword;
      if (password.isNotEmpty) {
        final mechanism = client.serverInfo.supportsAuth(AuthMechanism.plain) ||
                !client.serverInfo.supportsAuth(AuthMechanism.login)
            ? AuthMechanism.plain
            : AuthMechanism.login;
        try {
          await client.authenticate(settings.effectiveSmtpUsername, password, mechanism);
        } on SmtpException catch (e) {
          throw MailAuthException(e.message ?? 'authentication failed');
        }
      }
      return client;
    } catch (_) {
      await _close(client);
      rethrow;
    }
  }

  Future<void> _close(SmtpClient client) async {
    try {
      await client.quit().timeout(const Duration(seconds: 5));
    } catch (_) {
      try {
        await client.disconnect();
      } catch (_) {}
    }
  }

  @override
  Future<void> send(PreparedMail mail) async {
    final from = MailAddress(null, settings.mainAddress);
    final recipients = mail.recipients.map((a) => MailAddress(null, a)).toList();
    for (var attempt = 1;; attempt++) {
      try {
        final client = await _open();
        try {
          // The Bcc header is stripped from the transmitted copy by the library.
          if (mail.mime != null) {
            await client.sendMessage(mail.mime!, from: from, recipients: recipients);
          } else {
            await client.sendMessageText(mail.raw, from, recipients);
          }
        } finally {
          await _close(client);
        }
        return;
      } catch (e) {
        final transient = e is SocketException || e is TimeoutException;
        if (!transient || attempt >= maxAttempts) rethrow;
        await Future<void>.delayed(baseDelay * (1 << (attempt - 1)));
      }
    }
  }

  @override
  Future<String> testConnection() async {
    final client = await _open();
    await _close(client);
    return 'SMTP OK - ${settings.smtpHost}:${settings.smtpPort} (${settings.smtpSecurity.name})';
  }
}
