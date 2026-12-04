import 'dart:convert';

import 'models.dart';

const _esc = HtmlEscape();
String _e(String s) => _esc.convert(s);

String _wrap(String body, String main) => '''<!DOCTYPE html>
<html><body style="font-family: Arial, Helvetica, sans-serif; font-size: 14px; color: #222; line-height: 1.5;">
$body
<hr style="border: none; border-top: 1px solid #ddd; margin-top: 24px;">
<p style="font-size: 12px; color: #777;">This is an automated message sent by the mail workflow of ${_e(main)}.</p>
</body></html>''';

String _footer(String main) => '\n--\nThis is an automated message sent by the mail workflow of $main.\n';

String _ref(ForwardRequest r) => 'REQ-${r.id.toString().padLeft(4, '0')}';

String _utc(DateTime d) {
  final u = d.toUtc();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${u.year}-${two(u.month)}-${two(u.day)} ${two(u.hour)}:${two(u.minute)} UTC';
}

class RenderedMail {
  RenderedMail(this.text, this.html);
  final String text;
  final String html;
}

const defaultPendingMessage = 'We have received your forwarding request and it is now pending admin approval. '
    'You will be notified once the administrator has reviewed it.';
const defaultApprovedMessage =
    'Your request has been approved. Incoming emails from the source below will now be forwarded to you.';
const defaultDeniedMessage = 'Your forwarding request was reviewed and has not been approved. No emails will be forwarded.';

/// The user's own wording as HTML paragraphs.
String _custom(String message) =>
    message.split(RegExp(r'\n\s*\n')).map((p) => '<p>${_e(p.trim()).replaceAll('\n', '<br>')}</p>').join('\n');

/// Reply for a denied request; [message] is the user's wording or empty.
RenderedMail deniedMail(ForwardRequest r, String main, {String message = ''}) {
  final words = message.trim().isEmpty ? defaultDeniedMessage : message.trim();
  final text = '''Hello,

$words

  Reference:           ${_ref(r)}
  Forward emails from: ${r.sourceEmail}
  Forward to:          ${r.requestorEmail}
${_footer(main)}''';
  String row(String k, String v) =>
      '<tr><td style="padding: 2px 12px 2px 0; color: #555;">$k</td><td>${_e(v)}</td></tr>';
  final html = _wrap('''<p>Hello,</p>
${_custom(words)}
<table style="border-collapse: collapse;">
${row('Reference', _ref(r))}
${row('Forward emails from', r.sourceEmail)}
${row('Forward to', r.requestorEmail)}
</table>''', main);
  return RenderedMail(text, html);
}

RenderedMail pendingStatusMail(ForwardRequest r, String main, {String message = ''}) {
  final own = message.trim();
  final other = r.senderEmail.isNotEmpty && r.senderEmail != r.requestorEmail;
  final text = '''Hello,

${own.isEmpty ? 'We have received your forwarding request and it is now PENDING ADMIN APPROVAL.' : own}

  Reference:           ${_ref(r)}
  Forward emails from: ${r.sourceEmail}
  Forward to:          ${r.requestorEmail}
${other ? '  Requested by:        ${r.senderEmail}\n' : ''}  Received:            ${_utc(r.createdAt)}

${own.isEmpty ? 'You will be notified once the administrator has reviewed it.\n' : ''}${_footer(main)}''';
  String row(String k, String v) =>
      '<tr><td style="padding: 2px 12px 2px 0; color: #555;">$k</td><td>${_e(v)}</td></tr>';
  final html = _wrap('''<p>Hello,</p>
${own.isEmpty ? '<p>We have received your forwarding request and it is now <strong>Pending Admin Approval</strong>.</p>' : _custom(own)}
<table style="border-collapse: collapse;">
${row('Reference', _ref(r))}
${row('Forward emails from', r.sourceEmail)}
${row('Forward to', r.requestorEmail)}
${other ? row('Requested by', r.senderEmail) : ''}
${row('Received', _utc(r.createdAt))}
</table>
${own.isEmpty ? '<p>You will be notified once the administrator has reviewed it.</p>' : ''}''', main);
  return RenderedMail(text, html);
}

RenderedMail approvalConfirmedMail(ForwardRequest r, String main, {String message = ''}) {
  final own = message.trim();
  if (own.isNotEmpty) {
    final text = '''Hello,

$own

  Reference:           ${_ref(r)}
  Forward emails from: ${r.sourceEmail}
  Forward to:          ${r.requestorEmail}
${_footer(main)}''';
    String row(String k, String v) =>
        '<tr><td style="padding: 2px 12px 2px 0; color: #555;">$k</td><td>${_e(v)}</td></tr>';
    final html = _wrap('''<p>Hello,</p>
${_custom(own)}
<table style="border-collapse: collapse;">
${row('Reference', _ref(r))}
${row('Forward emails from', r.sourceEmail)}
${row('Forward to', r.requestorEmail)}
</table>''', main);
    return RenderedMail(text, html);
  }
  final text = '''Hello,

Your request has been approved. Incoming emails from ${r.sourceEmail} will now be forwarded to you (${r.requestorEmail}).

Reference: ${_ref(r)}
${_footer(main)}''';
  final html = _wrap('''<p>Hello,</p>
<p><strong>Your request has been approved.</strong> Incoming emails from <strong>${_e(r.sourceEmail)}</strong> will now be forwarded to you (${_e(r.requestorEmail)}).</p>
<p style="color: #555;">Reference: ${_ref(r)}</p>''', main);
  return RenderedMail(text, html);
}

/// [recipients] are all the people this one forwarded copy goes to.
RenderedMail forwardWrapperMail(IncomingEmail e, List<String> recipients) {
  final sentTo = recipients.join(', ');
  final names = e.fileAttachments.map((a) => a.filename).join(', ');
  final text = '''---------- Forwarded message ----------
From: ${e.displayFrom}
Date: ${_utc(e.date)}
Subject: ${e.subject}
To: ${e.to.join(', ')}
${names.isEmpty ? '' : 'Attachments: $names\n'}(auto-forwarded on approved request to $sentTo)

${e.bodyText}
''';
  final body = e.bodyHtml.trim().isNotEmpty
      ? e.bodyHtml
      : '<pre style="white-space: pre-wrap; font-family: inherit;">${_e(e.bodyText)}</pre>';
  final html = '''<!DOCTYPE html>
<html><body style="font-family: Arial, Helvetica, sans-serif; font-size: 14px; color: #222;">
<div style="border-left: 3px solid #4a7bd0; padding: 6px 12px; margin-bottom: 16px; background: #f5f8fd; font-size: 13px;">
<div><strong>---------- Forwarded message ----------</strong></div>
<div>From: ${_e(e.displayFrom)}</div>
<div>Date: ${_utc(e.date)}</div>
<div>Subject: ${_e(e.subject)}</div>
<div>To: ${_e(e.to.join(', '))}</div>
${names.isEmpty ? '' : '<div>Attachments: ${_e(names)}</div>'}
<div style="color: #777; margin-top: 4px;">Auto-forwarded on approved request to ${_e(sentTo)}</div>
</div>
$body
</body></html>''';
  return RenderedMail(text, html);
}
