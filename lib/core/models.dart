import 'dart:convert';
import 'dart:typed_data';

final RegExp _emailRe = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

bool isValidEmail(String value) => _emailRe.hasMatch(value.trim());

/// Lower-case; a bare domain becomes `@domain` (domain-wide rule).
String normalizeSource(String source) {
  final s = source.trim().toLowerCase();
  return s.contains('@') ? s : '@$s';
}

bool sourceMatches(String ruleSource, String sender) {
  final rule = normalizeSource(ruleSource);
  final from = sender.trim().toLowerCase();
  if (rule.startsWith('@')) {
    final domain = from.substring(from.lastIndexOf('@') + 1);
    final target = rule.substring(1);
    return domain == target || domain.endsWith('.$target');
  }
  return from == rule;
}

String nowIso() => DateTime.now().toUtc().toIso8601String();

enum IncomingProtocol { imap, pop3 }

enum SmtpSecurity { ssl, starttls, none }

/// Mail account + workflow preferences. Passwords live in secure storage.
class MailSettings {
  MailSettings({
    this.mainAddress = '',
    this.protocol = IncomingProtocol.imap,
    this.incomingHost = '',
    this.incomingPort = 993,
    this.incomingSsl = true,
    this.username = '',
    this.imapFolder = 'INBOX',
    this.smtpHost = '',
    this.smtpPort = 465,
    this.smtpSecurity = SmtpSecurity.ssl,
    this.smtpUsername = '',
    this.password = '',
    this.smtpPassword = '',
    this.commandPrefix = 'Hi Sundar',
    this.pollSeconds = 60,
    this.backgroundChecks = true,
    this.backgroundMinutes = 15,
    this.sendConfirmationByDefault = false,
    this.sendPendingReply = false,
    this.sendDeniedReply = false,
    this.pendingMessage = '',
    this.approvedMessage = '',
    this.deniedMessage = '',
    this.notifyNewRequests = true,
    this.notifyNewMail = true,
    this.biometricLock = false,
    this.maxEmails = 50,
    this.themeMode = 'system',
  });

  String mainAddress;
  IncomingProtocol protocol;
  String incomingHost;
  int incomingPort;
  bool incomingSsl;

  /// Blank = [mainAddress].
  String username;
  String imapFolder;
  String smtpHost;
  int smtpPort;
  SmtpSecurity smtpSecurity;

  /// Blank = [effectiveUsername].
  String smtpUsername;
  String password;

  /// Blank = [password].
  String smtpPassword;

  String commandPrefix;
  int pollSeconds;
  bool backgroundChecks;

  /// Interval of the background check while the app is closed: 1, 2, 5, 10 or 15 minutes.
  int backgroundMinutes;
  bool sendConfirmationByDefault;
  /// Reply to the requester when a request arrives / is denied. (The reply on
  /// approval is [sendConfirmationByDefault].)
  bool sendPendingReply;
  bool sendDeniedReply;

  /// Own wording for the replies; empty means the standard message.
  String pendingMessage;
  String approvedMessage;
  String deniedMessage;
  bool notifyNewRequests;
  bool notifyNewMail;

  /// Ask for fingerprint, face or the screen lock before showing the app.
  bool biometricLock;
  int maxEmails;
  String themeMode;

  String get effectiveUsername => username.trim().isEmpty ? mainAddress : username.trim();
  String get effectiveSmtpUsername => smtpUsername.trim().isEmpty ? effectiveUsername : smtpUsername.trim();
  String get effectiveSmtpPassword => smtpPassword.isEmpty ? password : smtpPassword;

  bool get isConfigured =>
      isValidEmail(mainAddress) && incomingHost.trim().isNotEmpty && smtpHost.trim().isNotEmpty && password.isNotEmpty;

  /// Identifies the login; polling pauses while a rejected login is unchanged.
  String get credentialFingerprint => [
        mainAddress,
        protocol.name,
        incomingHost,
        incomingPort,
        incomingSsl,
        effectiveUsername,
        password.hashCode,
      ].join('|');

  Map<String, dynamic> toJson() => {
        'mainAddress': mainAddress,
        'protocol': protocol.name,
        'incomingHost': incomingHost,
        'incomingPort': incomingPort,
        'incomingSsl': incomingSsl,
        'username': username,
        'imapFolder': imapFolder,
        'smtpHost': smtpHost,
        'smtpPort': smtpPort,
        'smtpSecurity': smtpSecurity.name,
        'smtpUsername': smtpUsername,
        'commandPrefix': commandPrefix,
        'pollSeconds': pollSeconds,
        'backgroundChecks': backgroundChecks,
        'backgroundMinutes': backgroundMinutes,
        'repliesVersion': 2,
        'sendConfirmationByDefault': sendConfirmationByDefault,
        'sendPendingReply': sendPendingReply,
        'sendDeniedReply': sendDeniedReply,
        'pendingMessage': pendingMessage,
        'approvedMessage': approvedMessage,
        'deniedMessage': deniedMessage,
        'notifyNewRequests': notifyNewRequests,
        'notifyNewMail': notifyNewMail,
        'biometricLock': biometricLock,
        'maxEmails': maxEmails,
        'themeMode': themeMode,
      };

  factory MailSettings.fromJson(Map<String, dynamic> j, {String password = '', String smtpPassword = ''}) {
    final d = MailSettings();
    return MailSettings(
      mainAddress: j['mainAddress'] as String? ?? d.mainAddress,
      protocol: IncomingProtocol.values.asNameMap()[j['protocol']] ?? d.protocol,
      incomingHost: j['incomingHost'] as String? ?? d.incomingHost,
      incomingPort: j['incomingPort'] as int? ?? d.incomingPort,
      incomingSsl: j['incomingSsl'] as bool? ?? d.incomingSsl,
      username: j['username'] as String? ?? d.username,
      imapFolder: j['imapFolder'] as String? ?? d.imapFolder,
      smtpHost: j['smtpHost'] as String? ?? d.smtpHost,
      smtpPort: j['smtpPort'] as int? ?? d.smtpPort,
      smtpSecurity: SmtpSecurity.values.asNameMap()[j['smtpSecurity']] ?? d.smtpSecurity,
      smtpUsername: j['smtpUsername'] as String? ?? d.smtpUsername,
      password: password,
      smtpPassword: smtpPassword,
      commandPrefix: j['commandPrefix'] as String? ?? d.commandPrefix,
      pollSeconds: j['pollSeconds'] as int? ?? d.pollSeconds,
      backgroundChecks: j['backgroundChecks'] as bool? ?? d.backgroundChecks,
      backgroundMinutes: (j['backgroundMinutes'] as int? ?? d.backgroundMinutes).clamp(1, 15),
      // Replies are off unless switched on; a value saved before that became
      // the default (no repliesVersion) was never a choice of the user.
      sendConfirmationByDefault:
          j['repliesVersion'] == null ? d.sendConfirmationByDefault : j['sendConfirmationByDefault'] as bool? ?? d.sendConfirmationByDefault,
      sendPendingReply: j['sendPendingReply'] as bool? ?? d.sendPendingReply,
      sendDeniedReply: j['sendDeniedReply'] as bool? ?? d.sendDeniedReply,
      pendingMessage: j['pendingMessage'] as String? ?? '',
      approvedMessage: j['approvedMessage'] as String? ?? '',
      deniedMessage: j['deniedMessage'] as String? ?? '',
      notifyNewRequests: j['notifyNewRequests'] as bool? ?? d.notifyNewRequests,
      notifyNewMail: j['notifyNewMail'] as bool? ?? d.notifyNewMail,
      biometricLock: j['biometricLock'] as bool? ?? d.biometricLock,
      maxEmails: d.maxEmails, // fixed; not user-configurable
      themeMode: j['themeMode'] as String? ?? d.themeMode,
    );
  }

  MailSettings copy() => MailSettings.fromJson(toJson(), password: password, smtpPassword: smtpPassword);
}

class AttachmentData {
  AttachmentData({
    required this.filename,
    required this.contentType,
    required this.data,
    this.contentId = '',
    this.inline = false,
  });
  final String filename;
  final String contentType;
  final Uint8List data;

  /// Content-ID (without angle brackets) of an image referenced from the HTML body.
  final String contentId;
  final bool inline;
}

/// A normalized incoming message.
class IncomingEmail {
  IncomingEmail({
    required this.messageId,
    required this.sender,
    this.senderName = '',
    this.to = const [],
    this.cc = const [],
    this.subject = '',
    DateTime? date,
    this.bodyText = '',
    this.bodyHtml = '',
    this.attachments = const [],
    this.loopHeader = '',
    this.serverUid = '',
  }) : date = date ?? DateTime.now().toUtc();

  final String messageId;
  final String sender;
  final String senderName;
  final List<String> to;
  final List<String> cc;
  final String subject;
  final DateTime date;
  final String bodyText;
  final String bodyHtml;
  final List<AttachmentData> attachments;

  /// Attachments the sender meant as files, without images embedded in the body.
  List<AttachmentData> get fileAttachments => attachments.where((a) => !a.inline).toList();

  /// Value of the X-Auto-Forwarded-By header, if present.
  final String loopHeader;
  final String serverUid;

  String get displayFrom => senderName.isEmpty ? sender : '$senderName <$sender>';
}

/// An attachment kept on the device. [file] is empty for emails stored by
/// older versions of the app, which kept the name only.
class StoredAttachment {
  StoredAttachment({required this.name, this.type = '', this.size = 0, this.file = '', this.cid = '', this.inline = false});

  factory StoredAttachment.fromJson(Object? j) => j is Map
      ? StoredAttachment(
          name: j['name'] as String? ?? 'attachment',
          type: j['type'] as String? ?? '',
          size: j['size'] as int? ?? 0,
          file: j['file'] as String? ?? '',
          cid: j['cid'] as String? ?? '',
          inline: j['inline'] as bool? ?? false,
        )
      : StoredAttachment(name: j.toString());

  final String name;
  final String type;
  final int size;
  final String file;
  final String cid;
  final bool inline;

  bool get available => file.isNotEmpty;

  Map<String, Object?> toJson() => {'name': name, 'type': type, 'size': size, 'file': file, 'cid': cid, 'inline': inline};
}

/// Row of the rolling "recent emails" store.
class StoredEmail {
  StoredEmail.fromRow(Map<String, Object?> r)
      : id = r['id'] as int,
        messageId = r['message_id'] as String,
        sender = r['sender'] as String,
        senderName = r['sender_name'] as String? ?? '',
        to = (jsonDecode(r['recipients'] as String? ?? '[]') as List).cast<String>(),
        cc = (jsonDecode(r['cc'] as String? ?? '[]') as List).cast<String>(),
        bodyHtml = r['body_html'] as String? ?? '',
        subject = r['subject'] as String? ?? '',
        date = DateTime.tryParse(r['date'] as String? ?? '') ?? DateTime.now(),
        bodyText = r['body_text'] as String? ?? '',
        attachments = (jsonDecode(r['attachments'] as String? ?? '[]') as List).map(StoredAttachment.fromJson).toList(),
        receivedAt = DateTime.parse(r['received_at'] as String),
        status = r['status'] as String? ?? 'STORED',
        note = r['note'] as String? ?? '',
        isRead = (r['is_read'] as int? ?? 1) == 1;

  final int id;
  final String messageId;
  final String sender;
  final String senderName;
  final List<String> to;
  final String subject;
  final DateTime date;
  final String bodyText;
  final String bodyHtml;
  final List<String> cc;
  final List<StoredAttachment> attachments;
  final DateTime receivedAt;

  /// Files shown in the attachment list (images embedded in the body are left out).
  List<StoredAttachment> get fileAttachments => attachments.where((a) => !a.inline).toList();
  final String status;
  final String note;

  /// Read on this phone. The mailbox on the server is never changed.
  final bool isRead;
}

enum RequestStatus { pending, approved, denied, revoked }

class ForwardRequest {
  ForwardRequest.fromRow(Map<String, Object?> r)
      : id = r['id'] as int,
        requestorEmail = r['requestor_email'] as String,
        sourceEmail = r['source_email'] as String,
        senderEmail = r['sender_email'] as String? ?? '',
        messageId = r['message_id'] as String? ?? '',
        subject = r['subject'] as String? ?? '',
        excerpt = r['excerpt'] as String? ?? '',
        status = RequestStatus.values.byName(r['status'] as String),
        createdAt = DateTime.parse(r['created_at'] as String),
        decidedAt = DateTime.tryParse(r['decided_at'] as String? ?? '');

  final int id;
  final String requestorEmail;
  final String sourceEmail;
  final String senderEmail;
  final String messageId;
  final String subject;
  final String excerpt;
  final RequestStatus status;
  final DateTime createdAt;
  final DateTime? decidedAt;
}

class ForwardRule {
  ForwardRule.fromRow(Map<String, Object?> r)
      : id = r['id'] as int,
        sourceEmail = r['source_email'] as String,
        requestorEmail = r['requestor_email'] as String,
        requestId = r['request_id'] as int?,
        active = (r['active'] as int) == 1,
        createdAt = DateTime.parse(r['created_at'] as String),
        forwardCount = r['forward_count'] as int? ?? 0,
        lastForwardedAt = DateTime.tryParse(r['last_forwarded_at'] as String? ?? '');

  final int id;
  final String sourceEmail;
  final String requestorEmail;
  final int? requestId;
  final bool active;
  final DateTime createdAt;
  final int forwardCount;
  final DateTime? lastForwardedAt;
}

class AuditEntry {
  AuditEntry.fromRow(Map<String, Object?> r)
      : id = r['id'] as int,
        ts = DateTime.parse(r['ts'] as String),
        event = r['event'] as String,
        details = r['details'] as String? ?? '';

  final int id;
  final DateTime ts;
  final String event;
  final String details;
}

class FailedDispatch {
  FailedDispatch.fromRow(Map<String, Object?> r)
      : id = r['id'] as int,
        createdAt = DateTime.parse(r['created_at'] as String),
        kind = r['kind'] as String,
        recipients = (jsonDecode(r['recipients'] as String? ?? '[]') as List).cast<String>(),
        subject = r['subject'] as String? ?? '',
        raw = r['raw'] as String? ?? '',
        error = r['error'] as String? ?? '',
        attempts = r['attempts'] as int? ?? 1,
        relatedId = r['related_id'] as int?;

  final int id;
  final DateTime createdAt;
  final String kind;
  final List<String> recipients;
  final String subject;
  final String raw;
  final String error;
  final int attempts;
  final int? relatedId;
}

/// Outcome of one mailbox check.
class CycleResult {
  int fetched = 0;
  int stored = 0;
  int ignored = 0;
  int duplicates = 0;
  int newRequests = 0;
  int forwarded = 0;

  /// Message-IDs of ordinary new emails (forwarding requests are reported separately).
  final List<String> newMailIds = [];
  String error = '';
  bool skipped = false;
  bool paused = false;

  bool get ok => error.isEmpty;
}
