import 'package:echowp_mail/mail_service.dart';
import 'package:echowp_mail/mail_window.dart';
import 'package:echowp_mail/models.dart';
import 'package:echowp_mail/screens/mail_window_screen.dart';
import 'package:enough_mail/enough_mail.dart' as em;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
      final calls = <(String, String, Map<String, dynamic>)>[];
      final args = MailWindowArgs.fromDetail(_detail(), ThemeMode.light).withWindow('w1');
      await t.pumpWidget(MaterialApp(
        home: MailWindowScreen(
          args: args,
          sendToMain: (m, w, [extra = const {}]) async {
            calls.add((m, w, extra));
            return true;
          },
        ),
      ));
      await t.pumpAndSettle();
      expect(find.text('UPS Identitätsbestätigung'), findsOneWidget);
      expect(find.textContaining('887177', findRichText: true), findsOneWidget);
      await t.tap(find.byTooltip('Antworten'));
      await t.tap(find.byTooltip('Löschen'));
      await t.pump();
      expect(calls.map((c) => c.$1), ['reply', 'delete']);
      expect(calls.every((c) => c.$2 == 'w1'), isTrue);
    });
  });
}
