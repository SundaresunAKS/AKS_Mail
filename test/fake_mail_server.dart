import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Minimal plain-text POP3 + SMTP server for tests. Mail sent to [owner]
/// lands in the POP3 mailbox; every SMTP delivery is recorded.
class FakeMailServer {
  FakeMailServer(this.owner);
  final String owner;
  final mailbox = <String>[];
  final deliveries = <({String from, List<String> rcpts, String raw})>[];
  var deleCalls = 0;
  var rejectLogin = false;
  var popLogins = 0;
  late ServerSocket _smtp, _pop;

  int get smtpPort => _smtp.port;
  int get popPort => _pop.port;

  Future<void> start() async {
    _smtp = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _pop = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _smtp.listen(_handleSmtp);
    _pop.listen(_handlePop);
  }

  Future<void> stop() async {
    await _smtp.close();
    await _pop.close();
  }

  /// Simulates an external sender delivering [raw] to the owner's inbox.
  void deliver(String raw) => mailbox.add(raw.replaceAll('\r\n', '\n').replaceAll('\n', '\r\n'));

  void _handleSmtp(Socket s) {
    void send(String l) => s.write('$l\r\n');
    send('220 fake smtp');
    var from = '';
    var rcpts = <String>[];
    StringBuffer? data;
    utf8.decoder.bind(s).transform(const LineSplitter()).listen((line) {
      if (data != null) {
        if (line == '.') {
          final raw = data.toString();
          deliveries.add((from: from, rcpts: rcpts, raw: raw));
          if (rcpts.contains(owner)) mailbox.add(raw);
          data = null;
          send('250 queued');
        } else {
          data!.write('${line.startsWith('..') ? line.substring(1) : line}\r\n');
        }
        return;
      }
      final up = line.toUpperCase();
      String addr() => RegExp(r'<([^>]*)>').firstMatch(line)?.group(1)?.toLowerCase() ?? '';
      if (up.startsWith('EHLO') || up.startsWith('HELO')) {
        s.write('250-fake\r\n250-AUTH PLAIN LOGIN\r\n250 OK\r\n');
      } else if (up.startsWith('AUTH')) {
        send(rejectLogin ? '535 5.7.8 authentication failed' : '235 ok');
      } else if (up.startsWith('MAIL FROM')) {
        from = addr();
        rcpts = [];
        send('250 ok');
      } else if (up.startsWith('RCPT TO')) {
        rcpts.add(addr());
        send('250 ok');
      } else if (up == 'DATA') {
        data = StringBuffer();
        send('354 go');
      } else if (up == 'QUIT') {
        send('221 bye');
        s.close();
      } else {
        send('250 ok');
      }
    }, onError: (_) {});
  }

  void _handlePop(Socket s) {
    void send(String l) => s.write('$l\r\n');
    send('+OK fake pop3');
    utf8.decoder.bind(s).transform(const LineSplitter()).listen((line) {
      final parts = line.trim().split(RegExp(r'\s+'));
      final cmd = parts.first.toUpperCase();
      switch (cmd) {
        case 'USER':
          send('+OK');
        case 'PASS':
          popLogins++;
          send(rejectLogin ? '-ERR [AUTH] Authentication failed.' : '+OK');
        case 'STLS':
          send('-ERR not supported');
        case 'STAT':
          send('+OK ${mailbox.length} ${mailbox.fold<int>(0, (a, m) => a + m.length)}');
        case 'UIDL':
          send('+OK');
          for (var i = 0; i < mailbox.length; i++) {
            send('${i + 1} U${i + 1}');
          }
          send('.');
        case 'RETR':
          send('+OK');
          for (final l in const LineSplitter().convert(mailbox[int.parse(parts[1]) - 1])) {
            send(l.startsWith('.') ? '.$l' : l);
          }
          send('.');
        case 'DELE':
          deleCalls++;
          send('+OK');
        case 'QUIT':
          send('+OK bye');
          s.close();
        default:
          send('-ERR unknown');
      }
    }, onError: (_) {});
  }
}

String rawMail({
  required String from,
  required String to,
  required String subject,
  required String body,
}) =>
    'From: $from\r\nTo: $to\r\nSubject: $subject\r\nDate: Wed, 02 Dec 2026 10:00:00 +0000\r\n'
    'Message-ID: <${subject.hashCode}-${body.hashCode}@test.local>\r\n'
    'MIME-Version: 1.0\r\nContent-Type: text/plain; charset=utf-8\r\n\r\n$body\r\n';
