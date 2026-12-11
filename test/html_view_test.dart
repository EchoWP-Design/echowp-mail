import 'package:echowp_mail/html_prepare.dart';
import 'package:echowp_mail/widgets/mail_html_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Nachbau der UPS-Mail aus Jans Screenshot (EchoWP-Mail zeigte nur ein rotes ❌).
const upsLike = '''<html><head><style>p{margin:0}</style></head><body bgcolor="#FFFFFF">
<table width="600" align="center" cellpadding="0" cellspacing="0" border="0"><tr><td style="font-family:Tahoma;color:#">
<font face="Tahoma" color="#zzz" size="2"><b>Hallo,</b><br>
Hier ist die PIN (Persönliche Identifizierungsnummer), mit der Sie Ihre Identität bestätigen können.<br>
PIN: 887177</font>
<hr size="1" noshade><span style="color:# 333;font-size:-1px">© UPS</span>
<img src="https://www.ups.com/logo.gif" alt="UPS"></td></tr></table></body></html>''';

Future<void> _show(WidgetTester t, Widget child) async {
  await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child))));
  await t.pumpAndSettle();
}

void main() {
  group('HTML-Mails mit fehlerhaften Farbangaben', () {
    test('ungültige Farben und negative Schriftgröße werden entfernt', () {
      expect(badColor('#zzz'), isTrue);
      expect(badColor('#'), isTrue);
      expect(badColor('# 333'), isTrue);
      expect(badColor('#333'), isFalse);
      expect(badColor('#A1B2C3'), isFalse);
      expect(badColor('red'), isFalse);
      expect(sanitizeStyle('color:#zzz;font-weight:bold'), 'font-weight:bold');
      expect(sanitizeStyle('font-size:-1px;color:#333'), 'color:#333');
      final p = prepareMailHtml(upsLike, loadImages: false);
      expect(p.html, isNot(contains('#zzz')));
      expect(p.html, isNot(contains('color:#"')));
      expect(p.html, isNot(contains('color:# ')));
      expect(p.html, contains('887177'));
      expect(p.hasRemote, isTrue);
    });

    testWidgets('UPS-Mail wird mit Text angezeigt statt ❌', (t) async {
      final p = prepareMailHtml(upsLike, loadImages: false);
      await _show(t, MailHtmlView(prepared: p, source: upsLike, loadImages: false, fallbackText: ''));
      expect(find.textContaining('887177', findRichText: true), findsOneWidget);
      expect(find.textContaining('❌', findRichText: true), findsNothing);
      final st = t.state<MailHtmlViewState>(find.byType(MailHtmlView));
      expect(st.stage, MailHtmlStage.html);
    });

    testWidgets('scheitert das HTML, folgt die vereinfachte Darstellung', (t) async {
      // An der Aufbereitung vorbei: so käme ein noch unbekannter Fehler in den HTML-Baustein
      const broken = '<p><span style="color:#zzz">PIN: 887177</span></p>';
      await _show(t,
          const MailHtmlView(prepared: PreparedHtml(broken, false), source: broken, loadImages: false, fallbackText: 'PIN: 887177'));
      final st = t.state<MailHtmlViewState>(find.byType(MailHtmlView));
      expect(st.stage, MailHtmlStage.simple);
      expect(find.textContaining('Vereinfachte Darstellung'), findsOneWidget);
      expect(find.textContaining('887177', findRichText: true), findsOneWidget);
    });

    test('vereinfachte Fassung ohne Stil, Farben und Tabellen', () {
      final p = prepareMailHtml(upsLike, loadImages: false, safe: true);
      expect(p.html, isNot(contains('<table')));
      expect(p.html, isNot(contains('style=')));
      expect(p.html, isNot(contains('color=')));
      expect(p.html, contains('887177'));
    });
  });
}
