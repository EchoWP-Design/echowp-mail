import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:echowp_mail/app_state.dart';
import 'package:echowp_mail/calendar/calendar_models.dart';
import 'package:echowp_mail/calendar/invites.dart';
import 'package:echowp_mail/default_app.dart';
import 'package:echowp_mail/external_open.dart';
import 'package:echowp_mail/local_mail.dart';
import 'package:echowp_mail/mail_service.dart';
import 'package:echowp_mail/models.dart';
import 'package:echowp_mail/msg_reader.dart';
import 'package:echowp_mail/screens/calendar_screen.dart';
import 'package:echowp_mail/screens/calendars_screen.dart';
import 'package:echowp_mail/screens/local_mail_screen.dart';
import 'package:echowp_mail/screens/message_screen.dart';
import 'package:echowp_mail/screens/settings_screen.dart';
import 'package:enough_mail/enough_mail.dart' as em;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'msg_builder.dart';

EchoAccount _acc() => EchoAccount(
      id: 'a1',
      name: 'Jan',
      email: 'jan@example.org',
      imapHost: 'imap.example.org',
      smtpHost: 'smtp.example.org',
    );

Widget _wrap(AppState s, Widget child) => ChangeNotifierProvider<AppState>.value(
      value: s,
      child: MaterialApp(scaffoldMessengerKey: s.messengerKey, navigatorKey: s.navigatorKey, home: child),
    );

Future<void> _drain(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

Future<AppState> _state() async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  final s = AppState()..accounts = [_acc()];
  await s.calendar.load();
  return s;
}

class _RawConn extends AccountConnection {
  final String raw;
  _RawConn(super.account, this.raw);

  @override
  Future<MailDetail> fetchDetail(MailItem item, {bool markSeen = true}) async =>
      MailDetail.fromMime(item, em.MimeMessage.parseFromText(raw));
}

const _inviteIcs = 'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nMETHOD:REQUEST\r\nBEGIN:VEVENT\r\nUID:inv-42@example.org\r\n'
    'DTSTART:20261203T090000Z\r\nDTEND:20261203T100000Z\r\nSUMMARY:Projekttreffen\r\nLOCATION:Büro\r\n'
    'ORGANIZER;CN=Chefin:mailto:chefin@example.org\r\nATTENDEE;PARTSTAT=NEEDS-ACTION:mailto:jan@example.org\r\n'
    'SEQUENCE:2\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n';

final _inviteMail = 'From: Chefin <chefin@example.org>\r\nTo: jan@example.org\r\nSubject: Einladung: Projekttreffen\r\n'
    'Date: Mon, 30 Nov 2026 10:00:00 +0100\r\nMIME-Version: 1.0\r\n'
    'Content-Type: multipart/alternative; boundary="b1"\r\n\r\n'
    '--b1\r\nContent-Type: text/plain; charset=utf-8\r\n\r\nBitte kommen.\r\n'
    '--b1\r\nContent-Type: text/calendar; charset=utf-8; method=REQUEST\r\nContent-Transfer-Encoding: base64\r\n\r\n'
    '${base64.encode(utf8.encode(_inviteIcs))}\r\n--b1--\r\n';

void main() {
  setUpAll(() async => initializeDateFormatting('de_DE'));

  group('Öffnen von außen', () {
    test('mailto mit mehreren Empfängern, cc, Betreff und Text', () {
      final r = parseMailto('mailto:a@x.de,b@x.de?cc=c@x.de&subject=Hallo%20Welt&body=Zeile%201%0D%0AZeile+2&bcc=d@x.de');
      expect(r.to, 'a@x.de, b@x.de');
      expect(r.cc, 'c@x.de');
      expect(r.bcc, 'd@x.de');
      expect(r.subject, 'Hallo Welt');
      expect(r.body, 'Zeile 1\nZeile+2');
      expect(r.isCompose, isTrue);
      expect(parseMailto('MAILTO:info@firma.de').to, 'info@firma.de');
    });

    test('Android: mailto, Teilen mit Dateien, webcal, geöffnete Datei', () {
      final m = requestFromAndroid({
        'action': 'android.intent.action.SENDTO',
        'data': 'mailto:x@y.de?subject=Test',
        'to': ['z@y.de'],
      })!;
      expect(m.to, 'x@y.de, z@y.de');
      expect(m.subject, 'Test');
      final share = requestFromAndroid({
        'action': 'android.intent.action.SEND',
        'subject': 'Foto',
        'text': 'Schau mal',
        'files': [
          {'name': 'bild.jpg', 'bytes': Uint8List.fromList([1, 2, 3])}
        ],
      })!;
      expect(share.share, isTrue);
      expect(share.files.single.$1, 'bild.jpg');
      expect(share.body, 'Schau mal');
      expect(requestFromAndroid({'action': 'android.intent.action.VIEW', 'data': 'webcal://x.de/k.ics'})!.webcal,
          'webcal://x.de/k.ics');
      final view = requestFromAndroid({
        'action': 'android.intent.action.VIEW',
        'data': 'content://x/1',
        'files': [
          {'name': 'termin.ics', 'bytes': Uint8List.fromList(utf8.encode(_inviteIcs))}
        ],
      })!;
      expect(view.isCompose, isFalse);
      expect(view.files, hasLength(1));
      expect(requestFromAndroid({'action': 'android.intent.action.MAIN'}), isNull);
    });

    test('Windows-Startparameter: mailto, webcal und Dateien', () async {
      final dir = await Directory.systemTemp.createTemp('echowp');
      final f = File('${dir.path}/a.eml')..writeAsStringSync('Subject: Hi\r\n\r\nText');
      final r = await requestsFromArgs(['mailto:a@b.de', 'webcal://x.de/c.ics', f.path, 'C:/gibt/es/nicht.eml']);
      expect(r, hasLength(3));
      expect(r[0].to, 'a@b.de');
      expect(r[1].webcal, 'webcal://x.de/c.ics');
      expect(r[2].files.single.$1, 'a.eml');
      await dir.delete(recursive: true);
    });

    test('Dateiart wird an Endung oder Inhalt erkannt', () {
      Uint8List b(String s) => Uint8List.fromList(utf8.encode(s));
      expect(fileKind('x.eml', b('')), FileKind.mail);
      expect(fileKind('x.MSG', b('')), FileKind.mail);
      expect(fileKind('x.ics', b('')), FileKind.calendar);
      expect(fileKind('x.vcf', b('')), FileKind.contacts);
      expect(fileKind('1234', b('BEGIN:VCALENDAR')), FileKind.calendar);
      expect(fileKind('1234', b('Return-Path: <a@b.de>\r\nSubject: x')), FileKind.mail);
      expect(fileKind('rechnung.pdf', b('%PDF-1.4')), FileKind.other);
    });

    test('Windows-Anmeldung (.reg) enthält Protokolle, Dateitypen und Fähigkeiten', () {
      final reg = windowsRegistration(r'C:\Programme\EchoWP-Mail\echowp_mail.exe');
      expect(reg, startsWith('Windows Registry Editor Version 5.00'));
      expect(reg, contains(r'[HKEY_CURRENT_USER\Software\Classes\EchoWP.Mail.mailto\shell\open\command]'));
      expect(reg, contains(r'@="\"C:\\Programme\\EchoWP-Mail\\echowp_mail.exe\" \"%1\""'));
      expect(reg, contains('"URL Protocol"=""'));
      for (final ext in ['.eml', '.msg', '.mbox', '.ics', '.vcf']) {
        expect(reg, contains('"$ext"="EchoWP.Mail$ext"'));
        expect(reg, contains('[HKEY_CURRENT_USER\\Software\\Classes\\$ext\\OpenWithProgids]'));
      }
      expect(reg, contains(r'"EchoWP-Mail"="Software\\Clients\\Mail\\EchoWP-Mail\\Capabilities"'));
      expect(reg, contains('"mailto"="EchoWP.Mail.mailto"'));
    });
  });

  group('Mail-Dateien', () {
    test('.eml mit Anhang und Einladung', () {
      final mails = parseMailFile('einladung.eml', Uint8List.fromList(utf8.encode(_inviteMail)));
      expect(mails, hasLength(1));
      final m = mails.single;
      expect(m.subject, 'Einladung: Projekttreffen');
      expect(m.fromEmail, 'chefin@example.org');
      expect(m.text.trim(), 'Bitte kommen.');
      expect(m.calendars.single, contains('Projekttreffen'));
      expect(m.toMime().decodeSubject(), 'Einladung: Projekttreffen');
    });

    test('.mbox wird in Nachrichten zerlegt (>From wird zurückverwandelt)', () {
      const mbox = 'From a@b.de Mon Jan  1 00:00:00 2026\nSubject: Eins\n\nHallo\n>From der Zeile\n\n'
          'From c@d.de Mon Jan  1 00:00:00 2026\nSubject: Zwei\n\nWelt\n';
      final mails = parseMailFile('archiv.mbox', Uint8List.fromList(utf8.encode(mbox)));
      expect(mails.map((m) => m.subject), ['Eins', 'Zwei']);
      expect(mails.first.text, contains('From der Zeile'));
      expect(mails.first.text, isNot(contains('>From')));
    });

    test('Outlook .msg wird gelesen (Mini-Stream, Anhang in eigenen Sektoren)', () {
      final att = Uint8List.fromList(List.generate(5000, (i) => i % 251));
      final bytes = buildTestMsg(
        subject: 'Angebot Nr. 7 – Übersicht',
        body: 'Hallo Jan,\r\nanbei das Angebot.',
        fromName: 'Anna Beispiel',
        fromEmail: 'anna@firma.de',
        to: 'Jan',
        sent: DateTime.utc(2026, 3, 4, 12, 30),
        attachmentName: 'angebot.pdf',
        attachment: att,
      );
      expect(MsgFile.looksLikeMsg(bytes), isTrue);
      final m = parseMailFile('x.msg', bytes).single;
      expect(m.subject, 'Angebot Nr. 7 – Übersicht');
      expect(m.fromName, 'Anna Beispiel');
      expect(m.fromEmail, 'anna@firma.de');
      expect(m.to, 'Jan');
      expect(m.text, startsWith('Hallo Jan'));
      expect(m.date!.toUtc(), DateTime.utc(2026, 3, 4, 12, 30));
      expect(m.attachments.single.$1, 'angebot.pdf');
      expect(m.attachments.single.$2, att);
      // Ohne Original wird für das Einsortieren eine neue Nachricht gebaut
      expect(m.raw, isNull);
      final mime = m.toMime();
      expect(mime.decodeSubject(), 'Angebot Nr. 7 – Übersicht');
      expect(mime.from!.single.email, 'anna@firma.de');
    });

    test('vCard 3.0 und 2.1 (Quoted-Printable)', () {
      const vcf = 'BEGIN:VCARD\r\nVERSION:3.0\r\nFN:Max Muster\r\nN:Muster;Max;;;\r\nORG:Firma GmbH;Vertrieb\r\n'
          'EMAIL;TYPE=INTERNET,WORK:max@firma.de\r\nEMAIL:max@privat.de\r\nTEL;TYPE=CELL:+49 170 1\r\nTEL;TYPE=WORK:+49 711 2\r\n'
          'ADR;TYPE=WORK:;;Hauptstr. 1;Stuttgart;BW;70173;Deutschland\r\nBDAY:1980-05-17\r\nNOTE:Erste Zeile\\nZweite\r\nEND:VCARD\r\n'
          'BEGIN:VCARD\r\nVERSION:2.1\r\nN;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:M=C3=BCller;J=C3=BCrgen\r\n'
          'EMAIL;INTERNET:j@m.de\r\nEND:VCARD\r\n';
      final c = parseVcf(vcf);
      expect(c, hasLength(2));
      expect(c[0].name, 'Max Muster');
      expect(c[0].company, 'Firma GmbH, Vertrieb');
      expect(c[0].emails, ['max@firma.de', 'max@privat.de']);
      expect(c[0].mobile, '+49 170 1');
      expect(c[0].phone, '+49 711 2');
      expect(c[0].address, 'Hauptstr. 1\n70173 Stuttgart\nBW\nDeutschland');
      expect(c[0].birthday, '17.05.1980');
      expect(c[0].notes, 'Erste Zeile\nZweite');
      expect(c[1].name, 'Jürgen Müller');
    });
  });

  test('Antwort auf Einladung (iTIP REPLY)', () {
    final e = eventsFromIcs(_inviteIcs, 'c').single;
    final reply = buildInviteReply(e, 'jan@example.org', 'ACCEPTED');
    expect(reply, contains('METHOD:REPLY'));
    expect(reply, contains('UID:inv-42@example.org'));
    expect(reply, contains('ATTENDEE;PARTSTAT=ACCEPTED:mailto:jan@example.org'));
    expect(reply, contains('ORGANIZER;CN=Chefin:mailto:chefin@example.org'));
    expect(reply, contains('SEQUENCE:2'));
    expect(reply, isNot(contains('NEEDS-ACTION')));
  });

  group('Oberfläche', () {
    testWidgets('Einstellungen: Knopf „Als Standard-Mail-Programm festlegen“ und Kalender', (tester) async {
      tester.view.physicalSize = const Size(420, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final s = await _state();
      await tester.pumpWidget(_wrap(s, const SettingsScreen()));
      await tester.pump();
      // Tests laufen unter Linux: Knopf nur unter Windows/Android
      expect(find.byKey(const ValueKey('settings-default-app')), DefaultMailApp.supported ? findsOneWidget : findsNothing);
      expect(find.byKey(const ValueKey('settings-calendars')), findsOneWidget);
      expect(find.text('1 von 1 Kalendern angehakt'), findsOneWidget);
      await _drain(tester);
    });

    testWidgets('Termin anlegen: Zielkalender wählen, abgewählte Kalender sind keine Ziele', (tester) async {
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final s = await _state();
      final work = await s.calendar.addSource(CalendarSource(name: 'Arbeit', color: 0xFF43A047, enabled: true), syncNow: false);
      await s.calendar.addSource(CalendarSource(name: 'Urlaub (aus)', enabled: false), syncNow: false);
      await tester.pumpWidget(_wrap(s, const CalendarScreen()));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('calendar-new-event')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('event-title')), 'Zahnarzt');
      await tester.tap(find.byKey(const ValueKey('event-calendar')));
      await tester.pumpAndSettle();
      expect(find.text('Urlaub (aus)'), findsNothing);
      await tester.tap(find.text('Arbeit').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('event-save')));
      await tester.pumpAndSettle();
      expect(s.calendar.events[work.id]!.single.summary, 'Zahnarzt');
      expect(find.text('Zahnarzt'), findsOneWidget); // in der Tagesliste
      expect(find.textContaining('gespeichert in „Arbeit“'), findsOneWidget);

      // Kalender abwählen → Termin verschwindet aus der Ansicht
      await tester.tap(find.byKey(const ValueKey('calendar-choose')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('cal-toggle-${work.id}')));
      await tester.pumpAndSettle();
      expect(s.calendar.source(work.id)!.enabled, isFalse);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.text('Zahnarzt'), findsNothing);
      await _drain(tester);
    });

    testWidgets('Breites Fenster: Kalenderliste links, Monat mit Titeln, Listenansicht', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final s = await _state();
      final now = DateTime.now();
      final day = DateTime(now.year, now.month, now.day);
      final id = s.calendar.sources.first.id;
      for (var i = 0; i < 5; i++) {
        await s.calendar.saveEvent(CalEvent(
            calendarId: id, summary: 'Termin $i mit einem recht langen Titel', start: day.add(Duration(hours: 8 + i)), end: day.add(Duration(hours: 9 + i))));
      }
      await s.calendar.saveEvent(CalEvent(
          calendarId: id, summary: 'Urlaub', allDay: true, start: day, end: day.add(const Duration(days: 3)), rrule: ''));
      await tester.pumpWidget(_wrap(s, const CalendarScreen()));
      await tester.pump();
      expect(find.byKey(ValueKey('cal-toggle-$id')), findsOneWidget);
      expect(find.text('+3'), findsOneWidget); // 6 Termine heute, 3 sichtbar
      await tester.tap(find.byKey(const ValueKey('calendar-view-toggle')));
      await tester.pump();
      expect(find.text('Termin 4 mit einem recht langen Titel'), findsOneWidget);
      await _drain(tester);
    });

    testWidgets('Kalender verwalten: lokalen Kalender hinzufügen', (tester) async {
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final s = await _state();
      await tester.pumpWidget(_wrap(s, const CalendarsScreen()));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('calendar-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('calendar-add-local')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Familie');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(s.calendar.sources.map((x) => x.name), ['Mein Kalender', 'Familie']);
      expect(s.calendar.sources.last.enabled, isTrue);
      expect(find.text('Familie'), findsOneWidget);
      await _drain(tester);
    });

    testWidgets('Einladung in einer Mail: anzeigen und in gewählten Kalender übernehmen', (tester) async {
      tester.view.physicalSize = const Size(420, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final s = await _state();
      final item = MailItem(
        accountId: 'a1',
        folderPath: 'INBOX',
        uid: 9,
        subject: 'Einladung: Projekttreffen',
        fromName: 'Chefin',
        fromEmail: 'chefin@example.org',
        date: DateTime(2026, 11, 30, 10),
        seen: true,
        flagged: false,
        hasAttachments: false,
      );
      s.items = [item];
      s.mail.put('a1', _RawConn(_acc(), _inviteMail));
      await tester.pumpWidget(_wrap(s, Scaffold(body: MessageView(item: item, embedded: true))));
      await tester.pump();
      await tester.pump();
      expect(find.text('Einladung: Projekttreffen'), findsWidgets);
      expect(find.text('Organisator: chefin@example.org'), findsOneWidget);
      expect(find.byKey(const ValueKey('invite-accept')), findsOneWidget);
      final imp = find.byKey(const ValueKey('invite-import'));
      await tester.ensureVisible(imp);
      await tester.tap(imp);
      await tester.pumpAndSettle();
      expect(find.text('Neuer Termin'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('event-save')));
      await tester.pumpAndSettle();
      final ev = s.calendar.events[s.calendar.sources.first.id]!.single;
      expect(ev.uid, 'inv-42@example.org');
      expect(ev.summary, 'Projekttreffen');
      expect(ev.location, 'Büro');
      expect(find.text('Steht bereits in: Mein Kalender'), findsOneWidget);
      await _drain(tester);
    });

    testWidgets('Geöffnete .eml-Datei wird angezeigt', (tester) async {
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final s = await _state();
      final mails = parseMailFile('einladung.eml', Uint8List.fromList(utf8.encode(_inviteMail)));
      await tester.pumpWidget(_wrap(s, LocalMailScreen(mails: mails, title: 'einladung.eml')));
      await tester.pump();
      expect(find.text('einladung.eml'), findsOneWidget);
      expect(find.text('Chefin'), findsOneWidget);
      expect(find.text('Bitte kommen.'), findsOneWidget);
      expect(find.byKey(const ValueKey('local-import-events')), findsOneWidget);
      await _drain(tester);
    });
  });
}
