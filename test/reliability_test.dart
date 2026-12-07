import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:echowp_mail/app_state.dart';
import 'package:echowp_mail/attachment_open.dart';
import 'package:echowp_mail/mail_service.dart';
import 'package:echowp_mail/models.dart';
import 'package:echowp_mail/screens/message_screen.dart';
import 'package:echowp_mail/security_check.dart';
import 'package:echowp_mail/widgets/folder_pane.dart';
import 'package:enough_mail/enough_mail.dart' as em;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

EchoAccount _acc({String host = 'imap.web.de', int port = 993}) => EchoAccount(
      id: 'a1',
      name: 'WEB.DE',
      email: 'jan@web.de',
      imapHost: host,
      imapPort: port,
      smtpHost: 'smtp.web.de',
      color: 0xFF0288D1,
    );

const _folders = [
  FolderInfo(path: 'INBOX', name: 'INBOX', role: 'inbox', selectable: true, depth: 0),
  FolderInfo(path: 'Unerwünscht', name: 'Unerwünscht', role: 'junk', selectable: true, depth: 0),
];

MailItem _mail(int uid, String path) => MailItem(
      accountId: 'a1',
      folderPath: path,
      uid: uid,
      subject: 'Mail $uid',
      fromName: 'Absender',
      fromEmail: 'a@b.de',
      date: DateTime(2026, 12, 7, 10, uid),
      seen: false,
      flagged: false,
      hasAttachments: false,
    );

/// Server, dessen Ordnerliste erst nach [failFolders] Versuchen klappt; zählt Abrufe je Ordner.
class _Conn extends AccountConnection {
  int failFolders;
  int folderCalls = 0;
  final Map<String, List<MailItem>> server;
  final fetched = <String>[];
  final counted = <List<String>>[];
  String raw;
  _Conn(super.account, {this.failFolders = 0, this.server = const {}, this.raw = ''});

  @override
  Future<List<FolderInfo>> listFolders() async {
    folderCalls++;
    if (folderCalls <= failFolders) throw TimeoutException('hängt');
    return _folders;
  }

  @override
  Future<PageResult> fetchList(String path, {int? beforeSeq, int count = 40}) async {
    fetched.add(path);
    return PageResult(server[path] ?? const [], 1);
  }

  @override
  Future<List<MailItem>> fetchUnseen(String path, {int limit = 150}) async => server[path] ?? const [];

  @override
  Future<Map<String, int>> unreadCounts(List<String> paths) async {
    counted.add(paths);
    return {for (final p in paths) p: (server[p] ?? const []).where((m) => !m.seen).length};
  }

  @override
  Future<MailDetail> fetchDetail(MailItem item, {bool markSeen = true}) async =>
      MailDetail.fromMime(item, em.MimeMessage.parseFromText(raw));
}

Future<void> _drain(WidgetTester tester) async {
  for (var i = 0; i < 70; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 61));
}

Widget _wrap(AppState s, Widget child) => ChangeNotifierProvider<AppState>.value(
      value: s,
      child: MaterialApp(scaffoldMessengerKey: s.messengerKey, home: Scaffold(body: child)),
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  group('Verbindung: kein Stau bei totem Server', () {
    test('Wartezeiten steigen bis höchstens 30 Sekunden', () {
      expect([1, 2, 3, 4, 9].map((f) => AccountConnection.backoffFor(f).inSeconds), [5, 10, 20, 30, 30]);
      expect([1, 2, 3, 4, 8].map((f) => AppState.folderRetryDelay(f).inSeconds), [5, 15, 30, 60, 60]);
    });

    test('nach einem Verbindungsfehler scheitern weitere Aufträge sofort, „Erneut versuchen“ hebt das auf',
        () async {
      // Port ohne Server: Verbindungsaufbau scheitert sofort
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = server.port;
      await server.close();
      final c = AccountConnection(_acc(host: '127.0.0.1', port: port));
      await expectLater(c.listFolders(), throwsA(isA<ConnectFailed>()));
      expect(c.unreachable, isTrue);
      final sw = Stopwatch()..start();
      await expectLater(c.listFolders(), throwsA(isA<ServerUnreachable>()));
      await expectLater(c.fetchList('INBOX'), throwsA(isA<ServerUnreachable>()));
      expect(sw.elapsed, lessThan(const Duration(seconds: 1)));
      c.retryNow();
      expect(c.unreachable, isFalse);
      await expectLater(c.listFolders(), throwsA(isA<ConnectFailed>()));
      expect(AppState.errText(const ServerUnreachable()), contains('gleich erneut'));
    });
  });

  group('Ordnerliste', () {
    testWidgets('gescheitertes Laden wird angezeigt und automatisch wiederholt', (tester) async {
      final conn = _Conn(_acc(), failFolders: 2);
      final s = AppState()..accounts = [_acc()];
      s.mail.put('a1', conn);
      await tester.pumpWidget(_wrap(s, const FolderPane()));
      unawaited(s.loadFolders('a1'));
      await tester.pump();
      await tester.pump();
      expect(s.folderErrors['a1'], contains('Zeitüberschreitung'));
      expect(find.byKey(const ValueKey('folders-retry-a1')), findsOneWidget);
      expect(find.text('Ordner werden geladen …'), findsNothing);
      // 2. Versuch nach 5 s (scheitert), 3. nach weiteren 15 s (klappt)
      await tester.pump(const Duration(seconds: 6));
      expect(conn.folderCalls, 2);
      await tester.pump(const Duration(seconds: 16));
      await tester.pump();
      expect(conn.folderCalls, 3);
      expect(s.folderErrors['a1'], isNull);
      expect(find.text('Unerwünscht'), findsOneWidget);
      await _drain(tester);
    });

    testWidgets('„Erneut versuchen“ lädt sofort', (tester) async {
      final conn = _Conn(_acc(), failFolders: 1);
      final s = AppState()..accounts = [_acc()];
      s.mail.put('a1', conn);
      await tester.pumpWidget(_wrap(s, const FolderPane()));
      unawaited(s.loadFolders('a1'));
      await tester.pump();
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('folders-retry-a1')));
      await tester.pump();
      await tester.pump();
      expect(conn.folderCalls, 2);
      expect(find.text('Unerwünscht'), findsOneWidget);
      await _drain(tester);
    });

    testWidgets('zuletzt bekannte Ordner werden gespeichert und beim Start gezeigt', (tester) async {
      final s = AppState()..accounts = [_acc()];
      s.mail.put('a1', _Conn(_acc()));
      await s.loadFolders('a1');
      await tester.pump(const Duration(seconds: 1));
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('folders_a1');
      expect(raw, isNotNull);
      final back = [for (final j in jsonDecode(raw!) as List) FolderInfo.fromJson(Map<String, dynamic>.from(j as Map))];
      expect(back.map((f) => '${f.path}/${f.role}'), ['INBOX/inbox', 'Unerwünscht/junk']);
      await _drain(tester);
    });
  });

  testWidgets('Spam/Unerwünscht: beim Öffnen frisch abgerufen und gezählt, sonst nicht', (tester) async {
    final conn = _Conn(_acc(), server: {
      'INBOX': [_mail(1, 'INBOX')],
      'Unerwünscht': [_mail(7, 'Unerwünscht'), _mail(8, 'Unerwünscht')],
    });
    final s = AppState()
      ..accounts = [_acc()]
      ..folders['a1'] = _folders;
    s.mail.put('a1', conn);
    await tester.pumpWidget(_wrap(s, const SizedBox()));
    await s.loadUnread('a1');
    expect(conn.counted.last, isNot(contains('Unerwünscht')));
    s.setView('a1', 'Unerwünscht');
    await tester.pump(const Duration(seconds: 1));
    expect(conn.fetched, ['Unerwünscht']);
    expect(s.items.map((i) => i.uid), [8, 7]);
    expect(conn.counted.last, contains('Unerwünscht'));
    expect(s.unreadFor('a1', 'Unerwünscht'), 2);
    await _drain(tester);
  });

  group('Anhänge öffnen', () {
    test('gefährliche Dateitypen werden nicht direkt geöffnet', () {
      for (final n in ['Rechnung.pdf', 'Foto.JPG', 'Liste.xlsx', 'Brief.docx', 'archiv.zip', 'ohne_endung']) {
        expect(attachmentOpenable(n), isTrue, reason: n);
      }
      for (final n in ['Rechnung.pdf.exe', 'setup.msi', 'x.bat', 'Bestellung.iso', 'Liste.xlsm', 'login.html', 'a.js']) {
        expect(attachmentOpenable(n), isFalse, reason: n);
      }
    });

    test('passender Dateityp für Android', () {
      expect(mimeTypeFor('Rechnung.PDF'), 'application/pdf');
      expect(mimeTypeFor('bild.jpeg'), 'image/jpeg');
      expect(mimeTypeFor('x.unbekannt'), '*/*');
    });

    test('Zwischendatei landet sicher benannt im eigenen Ordner', () async {
      final tmp = await Directory.systemTemp.createTemp('echowp_att');
      addTearDown(() => tmp.delete(recursive: true));
      AttachmentOpener.baseDir = () async => tmp;
      final f = await AttachmentOpener.writeTemp('../../böse/Rechnung.pdf', utf8.encode('%PDF'));
      expect(f.path.startsWith(tmp.path), isTrue);
      expect(f.path.endsWith('Rechnung.pdf'), isTrue);
      expect(f.parent.parent.path, tmp.path); // kein Ausbruch aus dem Zwischenordner
      expect(await f.readAsString(), '%PDF');
      // gleicher Name aus einer anderen Mail überschreibt nicht
      final g = await AttachmentOpener.writeTemp('Rechnung.pdf', utf8.encode('zwei'));
      expect(g.path, isNot(f.path));
      expect(await f.readAsString(), '%PDF');
    });

    testWidgets('Anhang antippen öffnet, Pfeil speichert, .exe nur mit Hinweis', (tester) async {
      tester.view.physicalSize = const Size(900, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const raw = 'From: A <a@b.de>\r\nTo: jan@web.de\r\nSubject: Rechnung\r\nMIME-Version: 1.0\r\n'
          'Content-Type: multipart/mixed; boundary="xx"\r\n\r\n'
          '--xx\r\nContent-Type: text/plain; charset=utf-8\r\n\r\nAnbei.\r\n'
          '--xx\r\nContent-Type: application/octet-stream; name="tool.exe"\r\n'
          'Content-Disposition: attachment; filename="tool.exe"\r\nContent-Transfer-Encoding: base64\r\n\r\nTVo=\r\n'
          '--xx--\r\n';
      final item = _mail(3, 'INBOX');
      final s = AppState()
        ..accounts = [_acc()]
        ..items = [item];
      s.mail.put('a1', _Conn(_acc(), raw: raw));
      await tester.pumpWidget(_wrap(s, MessageView(item: item, embedded: true)));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('attachment-tool.exe')), findsOneWidget);
      expect(find.byKey(const ValueKey('attachment-save-tool.exe')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('attachment-tool.exe')));
      await tester.pumpAndSettle();
      expect(find.text('Anhang nicht direkt öffnen'), findsOneWidget);
      await tester.tap(find.text('Abbrechen'));
      await tester.pumpAndSettle();
      expect(find.text('Anhang nicht direkt öffnen'), findsNothing);
      await _drain(tester);
    });
  });
}
