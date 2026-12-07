import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:echowp_mail/app_state.dart';
import 'package:echowp_mail/mail_service.dart';
import 'package:echowp_mail/models.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Minimaler IMAP-Server für Verbindungstests. mode: 'ok', 'silentAfterLogin', 'slowFetch', 'slowStatus'
class FakeImap {
  late ServerSocket server;
  String mode;
  final log = <String>[];
  FakeImap(this.mode);
  int get port => server.port;
  Future<void> start() async {
    server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((s) {
      s.write('* OK IMAP4rev1 ready\r\n');
      var buf = '';
      var loggedIn = false;
      s.cast<List<int>>().transform(utf8.decoder).listen((data) async {
        buf += data;
        while (buf.contains('\r\n')) {
          final i = buf.indexOf('\r\n');
          final line = buf.substring(0, i);
          buf = buf.substring(i + 2);
          log.add(line);
          final sp = line.indexOf(' ');
          if (sp < 0) continue;
          final tag = line.substring(0, sp);
          final cmd = line.substring(sp + 1).toUpperCase();
          if (loggedIn && mode == 'silentAfterLogin') continue;
          if (cmd.startsWith('CAPABILITY')) {
            s.write('* CAPABILITY IMAP4rev1 IDLE MOVE\r\n$tag OK done\r\n');
          } else if (cmd.startsWith('LOGIN')) {
            loggedIn = true;
            s.write('$tag OK [CAPABILITY IMAP4rev1 IDLE MOVE] logged in\r\n');
          } else if (cmd.startsWith('LIST')) {
            s.write('* LIST (\\HasNoChildren) "/" "INBOX"\r\n* LIST (\\HasNoChildren \\Junk) "/" "Spam"\r\n$tag OK list\r\n');
          } else if (cmd.startsWith('SELECT')) {
            s.write('* 2 EXISTS\r\n* 0 RECENT\r\n* OK [UIDVALIDITY 1] x\r\n* OK [UIDNEXT 3] x\r\n$tag OK [READ-WRITE] selected\r\n');
          } else if (cmd.startsWith('UID SEARCH')) {
            s.write('* SEARCH 1 2\r\n$tag OK search\r\n');
          } else if (cmd.startsWith('UID FETCH') || cmd.startsWith('FETCH')) {
            if (mode == 'slowFetch') await Future.delayed(const Duration(seconds: 8));
            s.write('* 1 FETCH (UID 1 FLAGS () ENVELOPE ("Mon, 7 Dec 2026 10:00:00 +0100" "Hallo" (("A" NIL "a" "b.de")) NIL NIL NIL NIL NIL NIL "<1@b>"))\r\n');
            s.write('* 2 FETCH (UID 2 FLAGS () ENVELOPE ("Mon, 7 Dec 2026 11:00:00 +0100" "Zwei" (("A" NIL "a" "b.de")) NIL NIL NIL NIL NIL NIL "<2@b>"))\r\n');
            s.write('$tag OK fetch\r\n');
          } else if (cmd.startsWith('STATUS')) {
            if (mode == 'slowStatus') await Future.delayed(const Duration(milliseconds: 600));
            final m = RegExp(r'STATUS "?([^" ]+)"?').firstMatch(line.substring(sp + 1));
            s.write('* STATUS ${m?.group(1)} (UNSEEN 2)\r\n$tag OK status\r\n');
          } else if (cmd.startsWith('NOOP')) {
            s.write('$tag OK noop\r\n');
          } else if (cmd.startsWith('LOGOUT')) {
            s.write('* BYE\r\n$tag OK bye\r\n');
            await s.close();
          } else {
            s.write('$tag OK whatever\r\n');
          }
        }
      }, onError: (_) {}, onDone: () {});
    });
  }
}

EchoAccount acc(int port) => EchoAccount(
      id: 'a1', name: 'T', email: 't@x.de', imapHost: '127.0.0.1', imapPort: port,
      imapSecurity: SecurityType.none, smtpHost: 'x', color: 0xFF000000, password: 'pw');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    AccountConnection.opTimeout = const Duration(seconds: 3);
    AccountConnection.connectTimeout = const Duration(seconds: 3);
  });
  tearDown(() {
    AccountConnection.opTimeout = const Duration(seconds: 45);
    AccountConnection.connectTimeout = const Duration(seconds: 20);
  });

  Future<AppState> start(FakeImap srv) async {
    await srv.start();
    final s = AppState()..accounts = [acc(srv.port)];
    s.mail.register(s.accounts.first);
    return s;
  }

  Future<void> settle(AppState s) async {
    final sw = Stopwatch()..start();
    while ((s.stillLoading || s.loading) && sw.elapsed < const Duration(seconds: 20)) {
      await Future.delayed(const Duration(milliseconds: 100));
    }
  }

  test('echter IMAP-Ablauf: „Aktuell“ zeigt die Mails', () async {
    final srv = FakeImap('ok');
    final s = await start(srv);
    unawaited(s.loadFolders('a1'));
    await s.refresh(limit: const Duration(seconds: 1));
    await settle(s);
    expect(s.items.map((i) => i.subject).toSet(), {'Hallo', 'Zwei'});
    expect(s.error, isNull);
    expect(s.folders['a1']?.map((f) => f.path), ['INBOX', 'Spam']);
  });

  for (final mode in ['slowFetch', 'silentAfterLogin']) {
    test('hängender Server ($mode): Anzeige endet mit Fehlermeldung statt dauerhaft zu warten', () async {
      final srv = FakeImap(mode);
      final s = await start(srv);
      unawaited(s.loadFolders('a1').catchError((_) {}));
      await s.refresh(limit: const Duration(seconds: 1));
      await settle(s);
      expect(s.stillLoading, isFalse);
      expect(s.loading, isFalse);
      expect(s.error, isNotNull);
    }, timeout: const Timeout(Duration(seconds: 40)));
  }

  test('Abruf der Liste kommt vor wartender Hintergrundarbeit (Zähler)', () async {
    final srv = FakeImap('slowStatus');
    final s = await start(srv);
    await s.loadFolders('a1');
    final conn = s.mail.conn('a1');
    // drei Zähler-Abfragen in der Warteschlange, danach der sichtbare Abruf
    final bg = [for (var i = 0; i < 3; i++) conn.unreadCounts(['INBOX'])];
    final list = conn.fetchUnseen('INBOX');
    await Future.wait([...bg, list]);
    final cmds = srv.log.map((l) => l.split(' ').skip(1).take(2).join(' ')).toList();
    final firstFetch = cmds.indexWhere((c) => c.startsWith('UID SEARCH'));
    final statuses = [for (var i = 0; i < cmds.length; i++) if (cmds[i].startsWith('STATUS')) i];
    expect(statuses.length, 3);
    expect(firstFetch, lessThan(statuses[1]), reason: 'Liste nach der laufenden, aber vor den wartenden Zählern');
  });
}
