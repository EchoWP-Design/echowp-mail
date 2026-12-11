import 'dart:convert';

import 'package:echowp_mail/app_state.dart';
import 'package:echowp_mail/mail_service.dart';
import 'package:echowp_mail/mail_window.dart';
import 'package:echowp_mail/models.dart';
import 'package:echowp_mail/screens/mail_window_screen.dart';
import 'package:enough_mail/enough_mail.dart' as em;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:intl/date_symbol_data_local.dart';

MailDetail _detail() {
  final b = em.MessageBuilder.prepareMultipartAlternativeMessage(
    plainText: 'Hallo,\nPIN: 887177',
    htmlText: '<p style="color:#zzz">Hallo,</p><p>PIN: 887177</p><a href="mailto:hilfe@example.de">Hilfe</a>',
  )
    ..from = [const em.MailAddress('UPS', 'accountconfirm@ups.com')]
    ..to = [const em.MailAddress('Jan', 'jan@example.de')]
    ..subject = 'UPS Identitätsbestätigung';
  final mime = em.MimeMessage.parseFromText(b.buildMimeMessage().renderMessage());
  final item = MailItem(
    accountId: 'a1',
    folderPath: 'INBOX',
    uid: 7,
    subject: 'UPS Identitätsbestätigung',
    fromName: 'UPS',
    fromEmail: 'accountconfirm@ups.com',
    date: DateTime(2026, 12, 11, 7, 24),
    seen: true,
    flagged: false,
    hasAttachments: false,
  );
  return MailDetail.fromMime(item, mime);
}

void main() {
  setUpAll(() => initializeDateFormatting('de_DE'));

  group('Mail im eigenen Fenster', () {
    test('Argumente überstehen den Weg ins Fenster', () {
      final a = MailWindowArgs.fromDetail(_detail(), ThemeMode.dark);
      final back = MailWindowArgs.decode(a.encode())!;
      expect(back.accountId, 'a1');
      expect(back.folderPath, 'INBOX');
      expect(back.uid, 7);
      expect(back.theme, ThemeMode.dark);
      expect(back.date, DateTime(2026, 12, 11, 7, 24));
      final d = back.detail();
      expect(d.subject, 'UPS Identitätsbestätigung');
      expect(d.html, contains('887177'));
      expect(d.to, contains('jan@example.de'));
      // Hauptfenster hat keine Mail-Argumente
      expect(MailWindowArgs.decode(''), isNull);
      expect(MailWindowArgs.decode('{"type":"anders"}'), isNull);
    });

    testWidgets('Fenster zeigt die Mail, Aktionen gehen ans Hauptfenster', (t) async {
      final calls = <(String, MailWindowArgs, Map<String, dynamic>)>[];
      var closed = 0;
      final args = MailWindowArgs.fromDetail(_detail(), ThemeMode.light);
      await t.pumpWidget(MaterialApp(
        home: MailWindowScreen(
          args: args,
          sendToMain: (m, w, [extra = const {}]) async {
            calls.add((m, w, extra));
            return true;
          },
          onClose: () => closed++,
        ),
      ));
      await t.pumpAndSettle();
      expect(find.text('UPS Identitätsbestätigung'), findsOneWidget);
      expect(find.textContaining('887177', findRichText: true), findsOneWidget);
      await t.tap(find.byTooltip('Antworten'));
      await t.tap(find.byTooltip('Löschen'));
      await t.pump();
      expect(calls.map((c) => c.$1), ['reply', 'delete']);
      expect(calls.every((c) => c.$2.uid == 7), isTrue);
      // nach dem Löschen schließt das Fenster, nach Antworten nicht
      expect(closed, 1);
    });

    test('Auftrag ans Hauptfenster ohne Mailtext, erkennbar an der Kennung', () {
      final a = MailWindowArgs.fromDetail(_detail(), ThemeMode.light);
      final m = a.toMap(withRaw: false);
      expect(m.containsKey('raw'), isFalse);
      final back = MailWindowArgs.decodeMap(m)!;
      expect(back.item.key, 'a1|INBOX|7');
      expect(mailWindowCommand, startsWith('echowp-'));
    });

    testWidgets('Hauptfenster erledigt „Löschen“ aus dem Mail-Fenster', (t) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final d = _detail();
      final s = AppState()
        ..accounts = [EchoAccount(id: 'a1', name: 'K', email: 'k@example.de', imapHost: 'i', smtpHost: 's', color: 0)]
        ..items = [d.item];
      await t.pumpWidget(ChangeNotifierProvider.value(
          value: s, child: MaterialApp(scaffoldMessengerKey: s.messengerKey, home: const Scaffold())));
      final a = MailWindowArgs.fromDetail(d, ThemeMode.light);
      expect(MailWindows.handleCommand(s, ['mailto:x@example.de']), isFalse);
      expect(MailWindows.handleCommand(s, ['${mailWindowCommand}delete', jsonEncode(a.toMap(withRaw: false))]), isTrue);
      await t.pump();
      expect(s.items, isEmpty);
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(seconds: 1));
      }
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
    });
  });
}
