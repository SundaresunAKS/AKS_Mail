import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'mail_reader.dart' show ReaderState;
import 'models.dart';

/// SQLite persistence: rolling email store, requests, rules, audit log,
/// failed dispatches and small key/value state.
class AppDatabase implements ReaderState {
  AppDatabase._(this.db, this.filesRoot);

  final Database db;

  /// Folder holding the attachment files, one sub-folder per stored email.
  final String filesRoot;

  /// Set after an upgrade: the email list must be re-downloaded once to get
  /// the full content (HTML and attachment files) of older entries.
  static const backfillKey = 'emails:backfill';

  static Future<AppDatabase>? _shared;

  /// One connection per isolate, shared by the UI and the background worker.
  static Future<AppDatabase> shared() => _shared ??= open();

  static Future<AppDatabase> open({DatabaseFactory? factory, String? path}) async {
    final f = factory ?? databaseFactory;
    final dbPath = path ?? p.join(await f.getDatabasesPath(), 'mailflow.db');
    final db = await f.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 3,
        onCreate: (db, _) async {
          final batch = db.batch();
          for (final sql in _schema) {
            batch.execute(sql);
          }
          await batch.commit(noResult: true);
        },
        onUpgrade: (db, from, _) async {
          if (from < 2) {
            await db.execute('ALTER TABLE emails ADD COLUMN body_html TEXT');
            await db.execute('ALTER TABLE emails ADD COLUMN cc TEXT');
            await db.insert('kv', {'key': backfillKey, 'value': '1'}, conflictAlgorithm: ConflictAlgorithm.replace);
          }
          if (from < 3) {
            // Emails already in the list count as read.
            await db.execute('ALTER TABLE emails ADD COLUMN is_read INTEGER NOT NULL DEFAULT 1');
          }
        },
      ),
    );
    // On Android the databases folder is <app data>/databases; attachments go
    // to <app data>/files/mail_files, which the app's FileProvider can share.
    final root = dbPath == inMemoryDatabasePath
        ? Directory.systemTemp.createTempSync('mail_files').path
        : p.join(p.dirname(p.dirname(dbPath)), 'files', 'mail_files');
    return AppDatabase._(db, root);
  }

  static const _schema = [
    'CREATE TABLE kv (key TEXT PRIMARY KEY, value TEXT)',
    '''CREATE TABLE emails (
      id INTEGER PRIMARY KEY AUTOINCREMENT, message_id TEXT NOT NULL UNIQUE, sender TEXT NOT NULL,
      sender_name TEXT, recipients TEXT, cc TEXT, subject TEXT, date TEXT, body_text TEXT, body_html TEXT, attachments TEXT,
      received_at TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'STORED', note TEXT,
      is_read INTEGER NOT NULL DEFAULT 1)''',
    'CREATE TABLE processed (message_id TEXT PRIMARY KEY, processed_at TEXT NOT NULL)',
    '''CREATE TABLE requests (
      id INTEGER PRIMARY KEY AUTOINCREMENT, requestor_email TEXT NOT NULL, source_email TEXT NOT NULL,
      sender_email TEXT, message_id TEXT, subject TEXT, excerpt TEXT, status TEXT NOT NULL,
      created_at TEXT NOT NULL, decided_at TEXT)''',
    '''CREATE TABLE rules (
      id INTEGER PRIMARY KEY AUTOINCREMENT, source_email TEXT NOT NULL, requestor_email TEXT NOT NULL,
      request_id INTEGER, active INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL,
      forward_count INTEGER NOT NULL DEFAULT 0, last_forwarded_at TEXT)''',
    'CREATE TABLE audit (id INTEGER PRIMARY KEY AUTOINCREMENT, ts TEXT NOT NULL, event TEXT NOT NULL, details TEXT)',
    '''CREATE TABLE failed (
      id INTEGER PRIMARY KEY AUTOINCREMENT, created_at TEXT NOT NULL, kind TEXT NOT NULL, recipients TEXT,
      subject TEXT, raw TEXT NOT NULL, error TEXT, attempts INTEGER NOT NULL DEFAULT 1,
      status TEXT NOT NULL DEFAULT 'FAILED', related_id INTEGER)''',
  ];

  Future<void> close() => db.close();

  // ------------------------------------------------------------ key/value
  @override
  Future<String?> getState(String key) async {
    final rows = await db.query('kv', where: 'key=?', whereArgs: [key]);
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  @override
  Future<void> setState(String key, String? value) =>
      db.insert('kv', {'key': key, 'value': value}, conflictAlgorithm: ConflictAlgorithm.replace);

  // --------------------------------------------------------------- emails
  /// Marks the Message-ID as seen. Returns false if it was already processed.
  Future<bool> markProcessed(String messageId) => db.transaction((txn) async {
        final seen = await txn.query('processed', where: 'message_id=?', whereArgs: [messageId], limit: 1);
        if (seen.isNotEmpty) return false;
        await txn.insert('processed', {'message_id': messageId, 'processed_at': nowIso()});
        return true;
      });

  /// Adds to the rolling store, evicting the oldest beyond [maxEmails].
  /// Returns false when the Message-ID is a duplicate.
  Future<bool> addEmail(IncomingEmail e, int maxEmails) async {
    if (!await markProcessed(e.messageId)) return false;
    await _store(e, maxEmails, unread: true);
    return true;
  }

  /// Stores or refreshes the content of [e] without marking it processed, so
  /// it never counts as handled by the workflow. Used for the one-time
  /// re-download of the email list.
  Future<void> backfillEmail(IncomingEmail e, int maxEmails) => _store(e, maxEmails);

  Future<void> _store(IncomingEmail e, int maxEmails, {bool unread = false}) async {
    final content = {
      'sender': e.sender,
      'sender_name': e.senderName,
      'recipients': jsonEncode(e.to),
      'cc': jsonEncode(e.cc),
      'subject': e.subject,
      'date': e.date.toUtc().toIso8601String(),
      'body_text': e.bodyText,
      'body_html': e.bodyHtml,
    };
    final existing = await db.query('emails', columns: ['id'], where: 'message_id=?', whereArgs: [e.messageId]);
    final int id;
    if (existing.isEmpty) {
      id = await db.insert('emails', {
        ...content,
        'message_id': e.messageId,
        'attachments': '[]',
        'received_at': nowIso(),
        'is_read': unread ? 0 : 1,
      });
    } else {
      id = existing.first['id'] as int;
      // A new mail may already be listed (re-download ran first): it is still unread.
      await db.update('emails', {...content, if (unread) 'is_read': 0}, where: 'id=?', whereArgs: [id]);
    }
    final files = await _writeAttachments(id, e.attachments);
    await db.update('emails', {'attachments': jsonEncode(files)}, where: 'id=?', whereArgs: [id]);

    // Keep the newest [maxEmails] by the time of the mail itself.
    final evicted = await db.rawQuery(
        'SELECT id FROM emails WHERE id NOT IN (SELECT id FROM emails ORDER BY date DESC, id DESC LIMIT ?)', [maxEmails]);
    for (final row in evicted) {
      await db.delete('emails', where: 'id=?', whereArgs: [row['id']]);
      await _deleteFiles(row['id'] as int);
    }
  }

  Directory _emailDir(int id) => Directory(p.join(filesRoot, '$id'));

  Future<void> _deleteFiles(int id) async {
    try {
      final dir = _emailDir(id);
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
  }

  /// Saves the attachment files of an email. A file that cannot be written is
  /// still listed, by name only.
  Future<List<Map<String, Object?>>> _writeAttachments(int id, List<AttachmentData> attachments) async {
    await _deleteFiles(id);
    final out = <Map<String, Object?>>[];
    for (var i = 0; i < attachments.length; i++) {
      final a = attachments[i];
      var path = '';
      try {
        final dir = _emailDir(id);
        await dir.create(recursive: true);
        var safe = a.filename.replaceAll(RegExp(r'[^A-Za-z0-9._() -]'), '_').trim();
        if (safe.isEmpty) safe = 'attachment';
        if (safe.length > 80) safe = safe.substring(safe.length - 80);
        final file = File(p.join(dir.path, '${i}_$safe'));
        await file.writeAsBytes(a.data, flush: true);
        path = file.path;
      } catch (_) {}
      out.add(StoredAttachment(
        name: a.filename,
        type: a.contentType,
        size: a.data.length,
        file: path,
        cid: a.contentId,
        inline: a.inline,
      ).toJson());
    }
    return out;
  }

  Future<void> markEmailRead(int id) => db.update('emails', {'is_read': 1}, where: 'id=?', whereArgs: [id]);

  Future<void> setEmailStatus(String messageId, String status, String note) =>
      db.update('emails', {'status': status, 'note': note}, where: 'message_id=?', whereArgs: [messageId]);

  Future<List<StoredEmail>> emails() async =>
      (await db.query('emails', orderBy: 'date DESC, id DESC')).map(StoredEmail.fromRow).toList();

  // ------------------------------------------------------------- requests
  Future<ForwardRequest> createRequest({
    required String requestor,
    required String source,
    required String sender,
    required String messageId,
    required String subject,
    required String excerpt,
  }) async {
    final id = await db.insert('requests', {
      'requestor_email': requestor.toLowerCase(),
      'source_email': normalizeSource(source),
      'sender_email': sender.toLowerCase(),
      'message_id': messageId,
      'subject': subject,
      'excerpt': excerpt.length > 2000 ? excerpt.substring(0, 2000) : excerpt,
      'status': RequestStatus.pending.name,
      'created_at': nowIso(),
    });
    return (await request(id))!;
  }

  Future<ForwardRequest?> request(int id) async {
    final rows = await db.query('requests', where: 'id=?', whereArgs: [id]);
    return rows.isEmpty ? null : ForwardRequest.fromRow(rows.first);
  }

  Future<List<ForwardRequest>> requests({RequestStatus? status}) async {
    final rows = await db.query(
      'requests',
      where: status == null ? null : 'status=?',
      whereArgs: status == null ? null : [status.name],
      orderBy: 'id DESC',
    );
    return rows.map(ForwardRequest.fromRow).toList();
  }

  /// An existing pending or approved request for the same pair.
  Future<ForwardRequest?> findOpenRequest(String source, String requestor) async {
    final rows = await db.query(
      'requests',
      where: "source_email=? AND requestor_email=? AND status IN ('pending','approved')",
      whereArgs: [normalizeSource(source), requestor.toLowerCase()],
      limit: 1,
    );
    return rows.isEmpty ? null : ForwardRequest.fromRow(rows.first);
  }

  Future<void> setRequestStatus(int id, RequestStatus status) =>
      db.update('requests', {'status': status.name, 'decided_at': nowIso()}, where: 'id=?', whereArgs: [id]);

  Future<int> pendingCount() async =>
      Sqflite.firstIntValue(await db.rawQuery("SELECT COUNT(*) FROM requests WHERE status='pending'")) ?? 0;

  // ---------------------------------------------------------------- rules
  Future<int> createRule(String source, String requestor, {int? requestId}) => db.insert('rules', {
        'source_email': normalizeSource(source),
        'requestor_email': requestor.trim().toLowerCase(),
        'request_id': requestId,
        'active': 1,
        'created_at': nowIso(),
      });

  Future<List<ForwardRule>> rules({bool activeOnly = false}) async =>
      (await db.query('rules', where: activeOnly ? 'active=1' : null, orderBy: 'id DESC'))
          .map(ForwardRule.fromRow)
          .toList();

  Future<ForwardRule?> rule(int id) async {
    final rows = await db.query('rules', where: 'id=?', whereArgs: [id]);
    return rows.isEmpty ? null : ForwardRule.fromRow(rows.first);
  }

  Future<List<ForwardRule>> rulesForRequest(int requestId) async =>
      (await db.query('rules', where: 'request_id=?', whereArgs: [requestId])).map(ForwardRule.fromRow).toList();

  Future<void> setRuleActive(int id, bool active) =>
      db.update('rules', {'active': active ? 1 : 0}, where: 'id=?', whereArgs: [id]);

  Future<void> deleteRule(int id) => db.delete('rules', where: 'id=?', whereArgs: [id]);

  /// Removes a request together with the forwarding rules it created.
  Future<void> deleteRequest(int id) => db.transaction((txn) async {
        await txn.delete('rules', where: 'request_id=?', whereArgs: [id]);
        await txn.delete('requests', where: 'id=?', whereArgs: [id]);
      });

  Future<void> recordForward(int ruleId) => db.rawUpdate(
      'UPDATE rules SET forward_count=forward_count+1, last_forwarded_at=? WHERE id=?', [nowIso(), ruleId]);

  // ---------------------------------------------------------------- audit
  Future<void> audit(String event, [String details = '']) async {
    await db.insert('audit', {'ts': nowIso(), 'event': event, 'details': details});
    await db.rawDelete('DELETE FROM audit WHERE id NOT IN (SELECT id FROM audit ORDER BY id DESC LIMIT 500)');
  }

  Future<List<AuditEntry>> auditLog({int limit = 200}) async =>
      (await db.query('audit', orderBy: 'id DESC', limit: limit)).map(AuditEntry.fromRow).toList();

  // --------------------------------------------------------------- failed
  Future<void> addFailed({
    required String kind,
    required List<String> recipients,
    required String subject,
    required String raw,
    required String error,
    int? relatedId,
  }) =>
      db.insert('failed', {
        'created_at': nowIso(),
        'kind': kind,
        'recipients': jsonEncode(recipients),
        'subject': subject,
        'raw': raw,
        'error': error,
        'related_id': relatedId,
      });

  Future<List<FailedDispatch>> failed() async =>
      (await db.query('failed', where: "status='FAILED'", orderBy: 'id DESC')).map(FailedDispatch.fromRow).toList();

  Future<FailedDispatch?> failedById(int id) async {
    final rows = await db.query('failed', where: 'id=?', whereArgs: [id]);
    return rows.isEmpty ? null : FailedDispatch.fromRow(rows.first);
  }

  Future<void> updateFailed(int id, String status, {String? error}) => db.rawUpdate(
      'UPDATE failed SET status=?, error=COALESCE(?, error), attempts=attempts+1 WHERE id=?', [status, error, id]);
}
