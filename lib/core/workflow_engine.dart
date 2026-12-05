import 'database.dart';
import 'mail_reader.dart';
import 'mail_sender.dart';
import 'models.dart';
import 'request_parser.dart';
import 'templates.dart';

class WorkflowException implements Exception {
  WorkflowException(this.message);
  final String message;
  @override
  String toString() => message;
}

typedef ReaderFactory = MailReader Function(MailSettings settings, ReaderState state);
typedef SenderFactory = MailSender Function(MailSettings settings);

/// Ingestion, request detection, approvals and forwarding.
class WorkflowEngine {
  WorkflowEngine(
    this.settings,
    this.db, {
    ReaderFactory? readerFactory,
    SenderFactory? senderFactory,
  })  : _readerFactory = readerFactory ?? createReader,
        _senderFactory = senderFactory ?? SmtpMailSender.new;

  MailSettings settings;
  final AppDatabase db;
  final ReaderFactory _readerFactory;
  final SenderFactory _senderFactory;
  bool _running = false;

  static const pausedKey = 'poll:paused_for';
  static const lastCheckKey = 'poll:last_check';
  static const lastErrorKey = 'poll:last_error';

  String get _main => settings.mainAddress.toLowerCase();

  // ------------------------------------------------------------ the cycle
  /// One mailbox check: fetch, store, detect requests, forward.
  Future<CycleResult> pollOnce() async {
    final result = CycleResult();
    if (_running || !settings.isConfigured) {
      result.skipped = true;
      return result;
    }
    _running = true;
    try {
      if (await db.getState(pausedKey) == settings.credentialFingerprint) {
        // The server rejected this login; retrying every cycle gets the device blocked.
        result
          ..paused = true
          ..error = 'Mail checks are paused: the server rejected the login. Update the mail account to resume.';
        return result;
      }
      final reader = _readerFactory(settings, db);
      final emails = await reader.fetchNew();
      result.fetched = emails.length;
      for (final email in emails) {
        await _ingest(email, result);
      }
      await reader.ack();
      await _backfill(reader);
      await db.setState(pausedKey, null);
      if ((await db.getState(lastErrorKey) ?? '').isNotEmpty) await db.audit('Mail checks recovered');
      await db.setState(lastErrorKey, '');
    } catch (e) {
      result.error = describeError(e);
      if (e is MailAuthException) {
        result.paused = true;
        await db.setState(pausedKey, settings.credentialFingerprint);
      }
      if (await db.getState(lastErrorKey) != result.error) {
        await db.audit('Mail check failed', result.error); // log state changes, not every repeat
      }
      await db.setState(lastErrorKey, result.error);
    } finally {
      await db.setState(lastCheckKey, nowIso());
      _running = false;
    }
    return result;
  }

  /// One-time re-download of the newest emails after an app upgrade, so older
  /// list entries get their full content. Never runs the workflow on them.
  Future<void> _backfill(MailReader reader) async {
    if (await db.getState(AppDatabase.backfillKey) != '1') return;
    try {
      for (final email in await reader.fetchRecent(settings.maxEmails)) {
        if (email.sender == _main || email.loopHeader.isNotEmpty) continue;
        await db.backfillEmail(email, settings.maxEmails);
      }
      await db.setState(AppDatabase.backfillKey, null);
    } catch (_) {
      // Not essential: tried again on the next check.
    }
  }

  Future<bool> isPaused() async => await db.getState(pausedKey) == settings.credentialFingerprint;

  Future<void> _ingest(IncomingEmail email, CycleResult result) async {
    // Loop prevention: our own output and BCC self-copies are never processed.
    if (email.sender == _main || email.loopHeader.isNotEmpty) {
      await db.markProcessed(email.messageId);
      result.ignored++;
      return;
    }
    if (!await db.addEmail(email, settings.maxEmails)) {
      result.duplicates++;
      return;
    }
    result.stored++;
    final notes = <String>[];
    final payload = RequestParser(settings.commandPrefix)
        .parse(sender: email.sender, subject: email.subject, body: email.bodyText);
    if (payload != null) {
      final request = await _handleRequest(payload, email);
      if (request != null) {
        result.newRequests++;
        notes.add('request #${request.id}');
      } else {
        notes.add('duplicate request');
      }
    }
    final forwarded = await forwardIfMatched(email);
    result.forwarded += forwarded;
    if (forwarded > 0) notes.add('forwarded to $forwarded');
    final status = payload != null ? 'REQUEST' : (forwarded > 0 ? 'FORWARDED' : 'STORED');
    await db.setEmailStatus(email.messageId, status, notes.join('; '));
    if (payload == null) result.newMailIds.add(email.messageId);
  }

  // ------------------------------------------------------------- requests
  Future<ForwardRequest?> _handleRequest(RequestPayload p, IncomingEmail email) async {
    final existing = await db.findOpenRequest(p.source, p.requestor);
    if (existing != null) {
      await db.audit('Duplicate request ignored', '${p.source} -> ${p.requestor} (already #${existing.id})');
      return null;
    }
    final request = await db.createRequest(
      requestor: p.requestor,
      source: p.source,
      sender: p.sender,
      messageId: email.messageId,
      subject: email.subject,
      excerpt: email.bodyText,
    );
    await db.audit('Request received', '#${request.id}: ${request.sourceEmail} -> ${request.requestorEmail}');
    if (settings.sendPendingReply) await _sendPendingReply(request);
    return request;
  }

  Future<bool> _sendPendingReply(ForwardRequest r) async {
    final to = <String>{r.requestorEmail, if (r.senderEmail.isNotEmpty) r.senderEmail}..remove(_main);
    if (to.isEmpty) return false;
    final body = pendingStatusMail(r, settings.mainAddress, message: settings.pendingMessage);
    final subject = r.subject.isEmpty ? 'Forwarding request' : r.subject;
    return _dispatch(
      OutgoingMail(
        to: to.toList(),
        subject: '${subject.toLowerCase().startsWith('re:') ? '' : 'Re: '}$subject [Pending Admin Approval]',
        text: body.text,
        html: body.html,
        inReplyTo: r.messageId,
      ),
      'Pending status reply',
      r.id,
    );
  }

  /// Checks a stored email for a forwarding request again, for a mail that
  /// was not recognised when it arrived. Returns what happened, or null when
  /// the text still holds no request.
  Future<String?> processAsRequest(StoredEmail e) async {
    final payload = RequestParser(settings.commandPrefix).parse(sender: e.sender, subject: e.subject, body: e.bodyText);
    if (payload == null) return null;
    final request = await _handleRequest(
      payload,
      IncomingEmail(messageId: e.messageId, sender: e.sender, subject: e.subject, bodyText: e.bodyText, date: e.date),
    );
    await db.setEmailStatus(e.messageId, 'REQUEST', request == null ? 'duplicate request' : 'request #${request.id}');
    return request == null
        ? 'This request already exists (pending or approved).'
        : 'Request #${request.id} created: ${request.sourceEmail} to ${request.requestorEmail}.';
  }

  // ------------------------------------------------------------ approvals
  /// Approves a request and activates its rule. Returns true when the
  /// confirmation email was sent.
  Future<bool> approve(int requestId, {required bool sendConfirmation}) async {
    final r = await _require(requestId);
    if (r.status == RequestStatus.approved) throw WorkflowException('This request is already approved.');
    await db.setRequestStatus(requestId, RequestStatus.approved);
    final rules = await db.rulesForRequest(requestId);
    if (rules.isEmpty) {
      await db.createRule(r.sourceEmail, r.requestorEmail, requestId: requestId);
    } else {
      for (final rule in rules) {
        await db.setRuleActive(rule.id, true);
      }
    }
    await db.audit('Request approved', '#$requestId: ${r.sourceEmail} -> ${r.requestorEmail}');
    if (!sendConfirmation || r.requestorEmail == _main) return false;
    final body = approvalConfirmedMail(r, settings.mainAddress, message: settings.approvedMessage);
    return _dispatch(
      OutgoingMail(
        to: [r.requestorEmail],
        subject: 'Approved: forwarding of emails from ${r.sourceEmail}',
        text: body.text,
        html: body.html,
        inReplyTo: r.messageId,
      ),
      'Approval confirmation',
      requestId,
    );
  }

  Future<void> deny(int requestId) async {
    final r = await _require(requestId);
    if (r.status == RequestStatus.denied) throw WorkflowException('This request is already denied.');
    await _close(requestId, RequestStatus.denied);
    await db.audit('Request denied', '#$requestId: ${r.sourceEmail} -> ${r.requestorEmail}');
    if (!settings.sendDeniedReply || r.requestorEmail == _main) return;
    final body = deniedMail(r, settings.mainAddress, message: settings.deniedMessage);
    await _dispatch(
      OutgoingMail(
        to: [r.requestorEmail],
        subject: 'Not approved: forwarding of emails from ${r.sourceEmail}',
        text: body.text,
        html: body.html,
        inReplyTo: r.messageId,
      ),
      'Denied reply',
      requestId,
    );
  }

  Future<void> revoke(int requestId) async {
    final r = await _require(requestId);
    if (r.status != RequestStatus.approved) throw WorkflowException('Only approved requests can be revoked.');
    await _close(requestId, RequestStatus.revoked);
    await db.audit('Approval revoked', '#$requestId: ${r.sourceEmail} -> ${r.requestorEmail}');
  }

  /// Deletes a request in any state. Forwarding it had enabled stops.
  Future<void> deleteRequest(int requestId) async {
    final r = await _require(requestId);
    await db.deleteRequest(requestId);
    await db.audit('Request deleted', '#$requestId (${r.status.name}): ${r.sourceEmail} -> ${r.requestorEmail}');
  }

  Future<ForwardRequest> _require(int id) async =>
      await db.request(id) ?? (throw WorkflowException('Request #$id was not found.'));

  Future<void> _close(int requestId, RequestStatus status) async {
    await db.setRequestStatus(requestId, status);
    for (final rule in await db.rulesForRequest(requestId)) {
      await db.setRuleActive(rule.id, false);
    }
  }

  // ---------------------------------------------------------------- rules
  Future<void> addRule(String source, String requestor) async {
    final src = normalizeSource(source);
    final target = requestor.trim().toLowerCase();
    if (src.startsWith('@') ? !src.contains('.') : !isValidEmail(src)) {
      throw WorkflowException('Enter a valid source address or @domain.');
    }
    if (!isValidEmail(target)) throw WorkflowException('Enter a valid address to forward to.');
    if (target == _main) throw WorkflowException('The primary address cannot be a forwarding target.');
    for (final rule in await db.rules(activeOnly: true)) {
      if (rule.sourceEmail == src && rule.requestorEmail == target) {
        throw WorkflowException('An identical active rule already exists.');
      }
    }
    await db.createRule(src, target);
    await db.audit('Rule added', '$src -> $target');
  }

  /// Enabling/disabling a rule keeps the request it came from in step.
  Future<void> setRuleActive(int ruleId, bool active) async {
    final rule = await db.rule(ruleId);
    if (rule == null) return;
    await db.setRuleActive(ruleId, active);
    if (rule.requestId != null) {
      final request = await db.request(rule.requestId!);
      if (request != null) {
        if (active && request.status != RequestStatus.approved) {
          await db.setRequestStatus(request.id, RequestStatus.approved);
        } else if (!active && request.status == RequestStatus.approved) {
          await db.setRequestStatus(request.id, RequestStatus.revoked);
        }
      }
    }
    await db.audit(active ? 'Rule enabled' : 'Rule disabled', '${rule.sourceEmail} -> ${rule.requestorEmail}');
  }

  Future<void> deleteRule(int ruleId) async {
    final rule = await db.rule(ruleId);
    if (rule == null) return;
    if (rule.active) await setRuleActive(ruleId, false);
    await db.deleteRule(ruleId);
    await db.audit('Rule deleted', '${rule.sourceEmail} -> ${rule.requestorEmail}');
  }

  // ----------------------------------------------------------- forwarding
  /// Forwards [email] once to everyone with an active matching rule: all of
  /// them in To, the primary address in Cc. Returns the number of people.
  Future<int> forwardIfMatched(IncomingEmail email) async {
    final targets = <String>[];
    final matched = <ForwardRule>[];
    for (final rule in await db.rules(activeOnly: true)) {
      if (!sourceMatches(rule.sourceEmail, email.sender)) continue;
      final target = rule.requestorEmail;
      if (target == email.sender || target == _main) continue;
      matched.add(rule);
      if (!targets.contains(target)) targets.add(target);
    }
    if (targets.isEmpty) return 0;
    final body = forwardWrapperMail(email, targets);
    final sent = await _dispatch(
      OutgoingMail(
        to: targets,
        subject: 'Fwd: ${email.subject.isEmpty ? '(no subject)' : email.subject}',
        text: body.text,
        html: body.html,
        replyTo: email.sender,
        attachments: email.fileAttachments,
        extraHeaders: {'X-Original-From': email.sender, 'X-Original-Message-ID': email.messageId},
        selfCopyAsCc: true,
      ),
      'Forward',
      matched.first.id,
    );
    if (!sent) return 0;
    for (final rule in matched) {
      await db.recordForward(rule.id);
    }
    await db.audit('Email forwarded', '"${email.subject}" from ${email.sender} to ${targets.join(', ')}');
    return targets.length;
  }

  /// Sends with retries; on final failure keeps the message for manual retry.
  Future<bool> _dispatch(OutgoingMail mail, String kind, int relatedId) async {
    final sender = _senderFactory(settings);
    PreparedMail? prepared;
    try {
      prepared = sender.prepare(mail);
      await sender.send(prepared);
      return true;
    } catch (e) {
      final error = describeError(e);
      await db.addFailed(
        kind: kind,
        recipients: prepared?.recipients ?? mail.to,
        subject: mail.subject,
        raw: prepared?.raw ?? '',
        error: error,
        relatedId: relatedId,
      );
      await db.audit('Sending failed', '$kind to ${mail.to.join(', ')}: $error');
      return false;
    }
  }

  // ----------------------------------------------------- failed dispatches
  Future<bool> retryFailed(int id) async {
    final f = await db.failedById(id);
    if (f == null || f.raw.isEmpty) throw WorkflowException('This message can no longer be retried.');
    try {
      await _senderFactory(settings).send(PreparedMail(f.raw, f.recipients, f.subject));
    } catch (e) {
      await db.updateFailed(id, 'FAILED', error: describeError(e));
      return false;
    }
    await db.updateFailed(id, 'SENT');
    if (f.kind == 'Forward' && f.relatedId != null) await db.recordForward(f.relatedId!);
    await db.audit('Failed message re-sent', '${f.kind} to ${f.recipients.join(', ')}');
    return true;
  }

  Future<void> discardFailed(int id) async {
    await db.updateFailed(id, 'DISCARDED');
    await db.audit('Failed message discarded', '#$id');
  }

  // ----------------------------------------------------------- connection
  /// Tests both servers with [candidate] (or the saved settings).
  Future<({String incoming, bool incomingOk, String outgoing, bool outgoingOk})> testConnection(
      [MailSettings? candidate]) async {
    final s = candidate ?? settings;
    String incoming, outgoing;
    var inOk = false, outOk = false;
    try {
      incoming = await _readerFactory(s, db).testConnection();
      inOk = true;
    } catch (e) {
      incoming = describeError(e);
    }
    try {
      outgoing = await _senderFactory(s).testConnection();
      outOk = true;
    } catch (e) {
      outgoing = describeError(e);
    }
    return (incoming: incoming, incomingOk: inOk, outgoing: outgoing, outgoingOk: outOk);
  }
}
