import 'package:echowp_mail/app_state.dart';
import 'package:echowp_mail/html_prepare.dart';
import 'package:echowp_mail/mail_service.dart';
import 'package:echowp_mail/models.dart';
import 'package:echowp_mail/screens/message_screen.dart';
import 'package:enough_mail/enough_mail.dart' as em;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

EchoAccount _acc() => EchoAccount(
      id: 'a1',
      name: 'WEB.DE',
      email: 'jan@web.de',
      imapHost: 'imap.web.de',
      smtpHost: 'smtp.web.de',
      color: 0xFF0288D1,
    );

MailItem _mail(int uid) => MailItem(
      accountId: 'a1',
      folderPath: 'INBOX',
      uid: uid,
      subject: 'Deine Bestellung $uid',
      fromName: 'VANS',
      fromEmail: 'noreply@news.vans.com',
      date: DateTime(2026, 11, 30, 23, uid),
      seen: true,
      flagged: false,
      hasAttachments: false,
    );

/// Bestellbestätigung wie von Newsletter-Systemen: Layout-Tabellen viele Ebenen tief, ohne feste Breiten.
String _nested(int depth) {
  var s = '<p>Kern der Bestellung</p>';
  for (var i = 0; i < depth; i++) {
    s = '<table cellpadding="0" cellspacing="0" border="0" role="presentation"><tr>'
        '<td valign="top" bgcolor="#eeeeee" style="padding:10px;width:300px;font-size:14px">Spalte $i mit etwas Text, der umbrechen muss</td>'
        '<td valign="top">$s</td></tr></table>';
  }
  return '<html><head><style>.x{color:red}</style></head><body>'
      '<div style="display:none;max-height:0">Vorschautext &zwnj;&nbsp;&zwnj;&nbsp;</div>'
      '<!--[if mso]><table><tr><td><![endif]-->'
      '<img src="https://click.news.vans.com/open.aspx?x=1" width="1" height="1">'
      '<img src="https://img.vans.com/oldskool.jpg" alt="Old Skool" width="200">'
      '$s<script>alert(1)</script></body></html>';
}

int _tableDepth(String html) {
  int depth(dynamic e) {
    var d = 0;
    for (final c in e.children) {
      final x = depth(c);
      if (x > d) d = x;
    }
    return e.localName == 'table' ? d + 1 : d;
  }

  return depth(html_parser.parse(html).body!);
}

class _Conn extends AccountConnection {
  final String raw;
  final List<MailItem> server;
  final deleted = <int>[];
  _Conn(super.account, {this.raw = '', this.server = const []});

  @override
  Future<MailDetail> fetchDetail(MailItem item, {bool markSeen = true}) async =>
      MailDetail.fromMime(item, em.MimeMessage.parseFromText(raw));

  @override
  Future<PageResult> fetchList(String path, {int? beforeSeq, int count = 40}) async =>
      PageResult(server.where((m) => !deleted.contains(m.uid)).toList(), 1);

  @override
  Future<Map<String, int>> unreadCounts(List<String> paths) async => {for (final p in paths) p: 0};

  @override
  Future<void> delete(String path, List<int> uids, String? trashPath) async => deleted.addAll(uids);
}

const _folders = [
  FolderInfo(path: 'INBOX', name: 'INBOX', role: 'inbox', selectable: true, depth: 0),
  FolderInfo(path: 'Papierkorb', name: 'Papierkorb', role: 'trash', selectable: true, depth: 0),
];

Future<void> _drain(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  group('HTML-Aufbereitung', () {
    test('tief verschachtelte Layout-Tabellen werden abgeflacht', () {
      final raw = _nested(14);
      expect(_tableDepth(raw), greaterThanOrEqualTo(14));
      final p = prepareMailHtml(raw, loadImages: false);
      expect(_tableDepth(p.html), lessThanOrEqualTo(maxTableNesting));
      expect(p.html, contains('Kern der Bestellung'));
      expect(p.html, contains('Spalte 0 mit'));
      expect(p.html, contains('Spalte 13 mit'));
      expect(p.html, contains('background-color:#eeeeee'));
      expect(p.html, contains('<div style="background-color:#eeeeee;padding:10px;font-size:14px">Spalte 13'));
    });

    test('flache Tabellen (z. B. Preisliste) bleiben Tabellen', () {
      const raw = '<table><tr><td>Old Skool</td><td>79,99 €</td></tr></table>';
      expect(prepareMailHtml(raw, loadImages: true).html, contains('<td>79,99 €</td>'));
    });

    test('Skripte, Stile, Kommentare und Verstecktes fliegen raus', () {
      final p = prepareMailHtml(_nested(3), loadImages: true);
      expect(p.html, isNot(contains('<script')));
      expect(p.html, isNot(contains('.x{color')));
      expect(p.html, isNot(contains('[if mso]')));
      expect(p.html, isNot(contains('Vorschautext')));
    });

    test('externe Bilder blockiert, Zählpixel entfernt, Freigabe lädt sie', () {
      final blocked = prepareMailHtml(_nested(3), loadImages: false);
      expect(blocked.hasRemote, isTrue);
      expect(blocked.html, isNot(contains('https://')));
      expect(blocked.html, contains('[Bild: Old Skool]'));
      final open = prepareMailHtml(_nested(3), loadImages: true);
      expect(open.hasRemote, isTrue);
      expect(open.html, contains('https://img.vans.com/oldskool.jpg'));
      expect(prepareMailHtml('<p>Hallo</p>', loadImages: false).hasRemote, isFalse);
      final css = prepareMailHtml('<div style="background:url(https://x.de/a.png)">x</div>', loadImages: false);
      expect(css.hasRemote, isTrue);
      expect(css.html, isNot(contains('x.de')));
    });

    test('große Mails werden im Hintergrund aufbereitet', () async {
      final big = _nested(14) + ('<p>Füllzeile mit Text</p>' * 2000);
      expect(big.length, greaterThan(prepareAsyncFrom));
      final p = await prepareMailHtmlAsync(big, loadImages: false);
      expect(_tableDepth(p.html), lessThanOrEqualTo(maxTableNesting));
    });
  });

  testWidgets('Mail mit tief verschachtelten Tabellen öffnet ohne Hänger', (tester) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final item = _mail(1);
    final raw = 'From: VANS <noreply@news.vans.com>\r\nTo: jan@web.de\r\nSubject: Deine Bestellung\r\n'
        'MIME-Version: 1.0\r\nContent-Type: text/html; charset=utf-8\r\n\r\n${_nested(16)}\r\n';
    final s = AppState()
      ..accounts = [_acc()]
      ..items = [item];
    s.mail.put('a1', _Conn(_acc(), raw: raw));
    final sw = Stopwatch()..start();
    await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: s,
      child: MaterialApp(home: Scaffold(body: MessageView(item: item, embedded: true))),
    ));
    await tester.pump();
    await tester.pump();
    expect(find.byType(HtmlWidget), findsOneWidget);
    expect(find.textContaining('Externe Bilder blockiert'), findsOneWidget);
    // Ohne Abflachen dauerte das Layout hier (16 Ebenen) mehrere Minuten
    expect(sw.elapsed, lessThan(const Duration(seconds: 20)));
    // Weitere Änderungen am App-Zustand bauen die Mail nicht neu auf
    s.refreshUi();
    await tester.pump();
    expect(find.byType(HtmlWidget), findsOneWidget);
    await _drain(tester);
  });

  testWidgets('gelöschte Mail kommt durch einen Abruf nicht zurück', (tester) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final m1 = _mail(1), m2 = _mail(2);
    final conn = _Conn(_acc(), server: [m1, m2]);
    final s = AppState()
      ..accounts = [_acc()]
      ..folders['a1'] = _folders
      ..viewAccountId = 'a1'
      ..viewPath = 'INBOX'
      ..items = [m2, m1];
    s.mail.put('a1', conn);
    await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: s,
      child: MaterialApp(scaffoldMessengerKey: s.messengerKey, home: const Scaffold(body: SizedBox())),
    ));
    s.removeWithUndo([m2], SwipeAction.delete);
    expect(s.items.map((i) => i.uid), [1]);
    // Push/Abruf während der Rückgängig-Frist: Server hat die Mail noch
    await s.refresh();
    expect(s.items.map((i) => i.uid), [1]);
    expect(conn.deleted, isEmpty);
    await tester.pump(const Duration(seconds: 5));
    expect(conn.deleted, [2]);
    await s.refresh();
    expect(s.items.map((i) => i.uid), [1]);
    await _drain(tester);
  });

  testWidgets('beim Verlassen der App wird sofort gelöscht', (tester) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final m1 = _mail(1);
    final conn = _Conn(_acc(), server: [m1]);
    final s = AppState()
      ..accounts = [_acc()]
      ..folders['a1'] = _folders
      ..items = [m1];
    s.mail.put('a1', conn);
    await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: s,
      child: MaterialApp(scaffoldMessengerKey: s.messengerKey, home: const Scaffold(body: SizedBox())),
    ));
    s.removeWithUndo([m1], SwipeAction.delete);
    await s.flushPendingRemovals();
    expect(conn.deleted, [1]);
    await tester.pump(const Duration(seconds: 5));
    expect(conn.deleted, [1]); // nicht doppelt
    await _drain(tester);
  });
}
