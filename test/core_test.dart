import 'package:flutter_test/flutter_test.dart';
import 'package:mail_workflow/core/database.dart';
import 'package:mail_workflow/core/models.dart';
import 'package:mail_workflow/core/request_parser.dart';
import 'package:mail_workflow/core/workflow_engine.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fake_mail_server.dart';

const owner = 'me@example.com';

void main() {
  group('RequestParser', () {
    final p = RequestParser('Hi Sundar');
    RequestPayload? parse(String body, {String subject = 'Hi Sundar — Forwarding Request'}) =>
        p.parse(sender: 'Asker@Example.com', subject: subject, body: body);

    test('full form', () {
      final r = parse('Hi Sundar, please forward emails from billing@vendor.com to colleague@example.com\n\nThanks')!;
      expect([r.source, r.requestor, r.sender], ['billing@vendor.com', 'colleague@example.com', 'asker@example.com']);
    });
    test('missing "to" uses the sender', () {
      final r = parse('Hi Sundar, please forward emails from billing@vendor.com.\nThanks')!;
      expect([r.source, r.requestor], ['billing@vendor.com', 'asker@example.com']);
    });
    test('short form and domain', () {
      expect(parse('Hi Sundar, billing@vendor.com')!.requestor, 'asker@example.com');
      final r = parse('hi   SUNDAR:\nplease forward all mails from @vendor.com to <me@corp.com>')!;
      expect([r.source, r.requestor], ['@vendor.com', 'me@corp.com']);
    });
    test('non-requests', () {
      expect(parse('please forward emails from a@b.com to c@d.com'), isNull);
      expect(parse('Hi Sundar, thanks for yesterday!'), isNull);
      expect(parse('Thanks!\n> Hi Sundar, please forward emails from a@b.com to c@d.com'), isNull);
      expect(parse('Hi Sundar, please forward emails from a@b.com to a@b.com'), isNull);
    });
    test('link wrappers added by mail programs are ignored', () {
      // Outlook: the link target comes first, the visible text on the next line.
      var r = parse('Hi Sundar, please forward emails from <http://mail.vendor.com/>\r\nmail.vendor.com')!;
      expect([r.source, r.requestor], ['mail.vendor.com', 'asker@example.com']);
      r = parse('Hi Sundar, please forward emails from billing@vendor.com<mailto:billing@vendor.com> '
          'to colleague@example.com<mailto:colleague@example.com>')!;
      expect([r.source, r.requestor], ['billing@vendor.com', 'colleague@example.com']);
      r = parse('Hi Sundar, please forward emails from https://www.vendor.com/ to me@corp.com')!;
      expect([r.source, r.requestor], ['vendor.com', 'me@corp.com']);
    });

    test('subject fallback', () {
      final r = parse('', subject: 'Hi Sundar, please forward emails from a@b.com to c@d.com')!;
      expect([r.source, r.requestor], ['a@b.com', 'c@d.com']);
    });
  });

  test('source matching', () {
    expect(sourceMatches('billing@vendor.com', 'Billing@Vendor.com'), isTrue);
    expect(sourceMatches('billing@vendor.com', 'sales@vendor.com'), isFalse);
    expect(sourceMatches('@vendor.com', 'x@mail.vendor.com'), isTrue);
    expect(sourceMatches('@vendor.com', 'x@notvendor.com'), isFalse);
  });

  group('workflow over real POP3/SMTP sockets', () {
    late FakeMailServer server;
    late AppDatabase db;
    late WorkflowEngine engine;

    setUp(() async {
      sqfliteFfiInit();
      server = FakeMailServer(owner);
      await server.start();
      db = await AppDatabase.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
      engine = WorkflowEngine(
        MailSettings(
          mainAddress: owner,
          protocol: IncomingProtocol.pop3,
          incomingHost: '127.0.0.1',
          incomingPort: server.popPort,
          incomingSsl: false,
          smtpHost: '127.0.0.1',
          smtpPort: server.smtpPort,
          smtpSecurity: SmtpSecurity.none,
          password: 'pw',
          sendPendingReply: true,
        ),
        db,
      );
    });

    tearDown(() async {
      await db.close();
      await server.stop();
    });

    test('request -> pending reply -> approve -> forward, with BCC self-copy', () async {
      expect((await engine.pollOnce()).ok, isTrue); // empty mailbox bootstrap

      server.deliver(rawMail(
          from: 'Asker <asker@corp.com>',
          to: owner,
          subject: 'Hi Sundar - Forwarding Request',
          body: 'Hi Sundar, please forward emails from billing@vendor.com to colleague@corp.com'));
      var r = await engine.pollOnce();
      expect(r.error, '');
      expect([r.fetched, r.stored, r.newRequests], [1, 1, 1]);
      final pending = await db.requests(status: RequestStatus.pending);
      expect(pending.single.sourceEmail, 'billing@vendor.com');

      // pending status reply: requestor + sender + BCC self, no Bcc header on the wire
      var d = server.deliveries.single;
      expect(d.rcpts.toSet(), {'colleague@corp.com', 'asker@corp.com', owner});
      expect(d.raw, contains('Pending Admin Approval'));
      expect(d.raw.toLowerCase(), isNot(contains('\nbcc:')));
      expect(d.raw, contains('X-Auto-Forwarded-By: PyMailWorkflow'));

      // the self-copy comes back into the inbox and is ignored
      r = await engine.pollOnce();
      expect([r.fetched, r.ignored, r.newRequests], [1, 1, 0]);

      // mail from the source before approval is not forwarded
      server.deliver(rawMail(from: 'billing@vendor.com', to: owner, subject: 'Invoice 1', body: 'pay'));
      r = await engine.pollOnce();
      expect(r.forwarded, 0);

      expect(await engine.approve(pending.single.id, sendConfirmation: true), isTrue);
      d = server.deliveries.last;
      expect(d.rcpts, ['colleague@corp.com', owner]);
      expect(d.raw, contains('Your request has been approved. Incoming emails from billing@vendor.com'));
      expect((await db.rules(activeOnly: true)).length, 1);

      server.deliver(
          rawMail(from: 'Billing <billing@vendor.com>', to: owner, subject: 'Invoice 2', body: 'see\n.dot line'));
      r = await engine.pollOnce();
      expect(r.error, '');
      expect(r.forwarded, 1);
      d = server.deliveries.last;
      expect(d.rcpts, ['colleague@corp.com', owner]);
      expect(d.raw, contains('Subject: Fwd: Invoice 2'));
      expect(d.raw, contains('Reply-To: billing@vendor.com'));
      expect(d.raw, contains('Forwarded message'));
      expect((await db.rules()).single.forwardCount, 1);

      // revoke stops forwarding; nothing was ever deleted from the server
      await engine.revoke(pending.single.id);
      final before = server.deliveries.length;
      server.deliver(rawMail(from: 'billing@vendor.com', to: owner, subject: 'Invoice 3', body: 'x'));
      await engine.pollOnce();
      expect(server.deliveries.length, before);
      expect(server.deleCalls, 0);
      expect((await db.emails()).map((e) => e.status), containsAll(['REQUEST', 'FORWARDED', 'STORED']));

      // deleting removes the request and its rule
      await engine.deleteRequest(pending.single.id);
      expect(await db.requests(), isEmpty);
      expect(await db.rules(), isEmpty);
    });

    test('one combined forward: all requesters in To, owner in Cc; new mail is reported', () async {
      await engine.pollOnce();
      await engine.addRule('billing@vendor.com', 'one@corp.com');
      await engine.addRule('@vendor.com', 'two@corp.com');
      server.deliver(rawMail(from: 'billing@vendor.com', to: owner, subject: 'Statement', body: 'attached'));
      final r = await engine.pollOnce();
      expect(r.forwarded, 2);
      expect(r.newMailIds.length, 1);
      final d = server.deliveries.single; // one mail, not one per requester
      expect(d.rcpts.toSet(), {'one@corp.com', 'two@corp.com', owner});
      final headers = d.raw.split('\r\n\r\n').first.toLowerCase();
      expect(headers, contains('one@corp.com'));
      expect(headers, contains('two@corp.com'));
      expect(headers, contains('\ncc: '));
      expect(headers.split('\ncc: ').last, contains(owner));
      expect((await db.rules()).map((x) => x.forwardCount), [1, 1]);
      final stored = (await db.emails()).first;
      expect(stored.subject, 'Statement');
      expect(stored.date.toUtc(), DateTime.utc(2026, 12, 2, 10));
    });

    test('replies are configurable: off, own wording, reply on deny; new mail is unread', () async {
      await engine.pollOnce();
      engine.settings
        ..sendPendingReply = false
        ..sendDeniedReply = true
        ..deniedMessage = 'Sorry, this is not possible.\nAsk your manager.';
      server.deliver(rawMail(
          from: 'asker@corp.com',
          to: owner,
          subject: 'Hi Sundar - Forwarding Request',
          body: 'Hi Sundar, please forward emails from billing@vendor.com'));
      final r = await engine.pollOnce();
      expect(r.newRequests, 1);
      expect(server.deliveries, isEmpty); // no "pending" reply
      final stored = (await db.emails()).single;
      expect(stored.isRead, isFalse);
      await db.markEmailRead(stored.id);
      expect((await db.emails()).single.isRead, isTrue);

      final request = (await db.requests()).single;
      await engine.deny(request.id);
      var d = server.deliveries.single;
      expect(d.rcpts, ['asker@corp.com', owner]);
      expect(d.raw, contains('Sorry, this is not possible.'));
      expect(d.raw, contains('Subject: Not approved'));

      engine.settings.approvedMessage = 'All set, mails are on the way.';
      expect(await engine.approve(request.id, sendConfirmation: true), isTrue);
      d = server.deliveries.last;
      expect(d.raw, contains('All set, mails are on the way.'));
      expect(d.raw, isNot(contains('Your request has been approved.')));
    });

    test('replies are off by default, also for settings saved by an older version', () {
      final fresh = MailSettings();
      expect([fresh.sendPendingReply, fresh.sendConfirmationByDefault, fresh.sendDeniedReply], [false, false, false]);
      final old = MailSettings.fromJson({'sendConfirmationByDefault': true});
      expect(old.sendConfirmationByDefault, isFalse);
      final chosen = MailSettings.fromJson((MailSettings()..sendConfirmationByDefault = true).toJson());
      expect(chosen.sendConfirmationByDefault, isTrue);
    });

    test('a rule can be added by hand for a bare domain', () async {
      await engine.addRule('mail.sundar.com', 'sundaresun.aks@gmail.com');
      await engine.addRule(' Mail.Other.com ', ' Someone@Gmail.com ');
      await engine.addRule('https://www.vendor.com/', 'x@y.com');
      final rules = await db.rules();
      expect(rules.map((r) => r.sourceEmail), ['@vendor.com', '@mail.other.com', '@mail.sundar.com']);
      server.deliver(rawMail(from: 'news@mail.sundar.com', to: owner, subject: 'Hello', body: 'b'));
      final r = await engine.pollOnce();
      expect(r.forwarded, 1);
    });

    test('rejected login pauses checks until credentials change', () async {
      server.rejectLogin = true;
      var r = await engine.pollOnce();
      expect(r.paused, isTrue);
      expect(r.error, contains('rejected'));
      r = await engine.pollOnce();
      expect(r.paused, isTrue);
      expect(server.popLogins, 1); // no second attempt with the same login

      server.rejectLogin = false;
      engine.settings = engine.settings.copy()..password = 'new';
      r = await engine.pollOnce();
      expect(r.error, '');
      expect(server.popLogins, 2);
    });

    test('send failure is kept for retry; rolling store keeps 50; duplicate rule rejected', () async {
      await engine.pollOnce();
      await engine.addRule('@vendor.com', 'me2@corp.com');
      final good = engine.settings.smtpPort;
      engine.settings.smtpPort = 1; // closed port: SMTP unreachable
      server.deliver(rawMail(from: 'a@vendor.com', to: owner, subject: 'S0', body: 'b'));
      await engine.pollOnce();
      final failed = await db.failed();
      expect(failed.single.kind, 'Forward');
      expect(failed.single.recipients, ['me2@corp.com', owner]);
      engine.settings.smtpPort = good;
      expect(await engine.retryFailed(failed.single.id), isTrue);
      expect(await db.failed(), isEmpty);
      expect(server.deliveries.last.rcpts, ['me2@corp.com', owner]);

      for (var i = 1; i <= 55; i++) {
        server.deliver(rawMail(from: 'x$i@other.com', to: owner, subject: 'M$i', body: 'b'));
      }
      await engine.pollOnce();
      await engine.pollOnce(); // one check takes 50 messages at the most
      final emails = await db.emails();
      expect(emails.length, 50);
      expect(emails.first.subject, 'M55');
      await expectLater(engine.addRule('@vendor.com', 'me2@corp.com'), throwsA(isA<WorkflowException>()));
    }, timeout: const Timeout(Duration(seconds: 120)));
  });
}
