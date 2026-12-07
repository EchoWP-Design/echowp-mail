import 'dart:convert';

import 'package:echowp_mail/calendar/caldav.dart';
import 'package:echowp_mail/calendar/calendar_models.dart';
import 'package:echowp_mail/calendar/calendar_service.dart';
import 'package:echowp_mail/calendar/ical.dart';
import 'package:echowp_mail/models.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _invite = '''BEGIN:VCALENDAR
PRODID:-//Microsoft Corporation//Outlook 16.0 MIMEDIR//EN
VERSION:2.0
METHOD:REQUEST
BEGIN:VTIMEZONE
TZID:W. Europe Standard Time
BEGIN:STANDARD
DTSTART:16011028T030000
RRULE:FREQ=YEARLY;BYDAY=-1SU;BYMONTH=10
TZOFFSETFROM:+0200
TZOFFSETTO:+0100
END:STANDARD
BEGIN:DAYLIGHT
DTSTART:16010325T020000
RRULE:FREQ=YEARLY;BYDAY=-1SU;BYMONTH=3
TZOFFSETFROM:+0100
TZOFFSETTO:+0200
END:DAYLIGHT
END:VTIMEZONE
BEGIN:VEVENT
ORGANIZER;CN="Chefin":mailto:chefin@example.org
ATTENDEE;ROLE=REQ-PARTICIPANT;PARTSTAT=NEEDS-ACTION;RSVP=TRUE:mailto:jan@example.org
DESCRIPTION:Bitte Unterlagen mitbringen\\, danke.\\nZweite Zeile
UID:040000008200E00074C5B7101A82E008
SUMMARY;LANGUAGE=de-DE:Teambesprechung
DTSTART;TZID=W. Europe Standard Time:20260714T100000
DTEND;TZID=W. Europe Standard Time:20260714T113000
LOCATION:Raum 3
BEGIN:VALARM
ACTION:DISPLAY
TRIGGER:-PT15M
END:VALARM
END:VEVENT
END:VCALENDAR''';

void main() {
  test('Einladung (Outlook) wird mit Zeitzone und Extras gelesen', () {
    expect(icsMethod(_invite), 'REQUEST');
    final ev = eventsFromIcs(_invite, 'c1');
    expect(ev, hasLength(1));
    final e = ev.single;
    expect(e.summary, 'Teambesprechung');
    expect(e.location, 'Raum 3');
    expect(e.description, 'Bitte Unterlagen mitbringen, danke.\nZweite Zeile');
    // 10:00 Sommerzeit Berlin = 08:00 UTC
    expect(e.start.toUtc(), DateTime.utc(2026, 7, 14, 8));
    expect(e.end.toUtc(), DateTime.utc(2026, 7, 14, 9, 30));
    expect(e.organizer, 'chefin@example.org');
    expect(e.attendees, ['jan@example.org']);
    expect(e.extra.any((l) => l.startsWith('BEGIN:VALARM')), isTrue);
    expect(e.extra.any((l) => l.startsWith('ORGANIZER')), isTrue);
  });

  test('Winterzeit und eingebaute Zone ohne VTIMEZONE', () {
    final t = parseIcsTimeValue('20261215T100000', null, 'Europe/Berlin', const {})!;
    expect(t.local.toUtc(), DateTime.utc(2026, 12, 15, 9));
    final s = parseIcsTimeValue('20260715T100000', null, 'Europe/Berlin', const {})!;
    expect(s.local.toUtc(), DateTime.utc(2026, 7, 15, 8));
    final u = parseIcsTimeValue('20260715T100000Z', null, null, const {})!;
    expect(u.local.toUtc(), DateTime.utc(2026, 7, 15, 10));
    final d = parseIcsTimeValue('20260715', 'DATE', null, const {})!;
    expect(d.allDay, isTrue);
    expect(d.local, DateTime(2026, 7, 15));
  });

  test('Schreiben und wieder Lesen ergibt denselben Termin', () {
    final e = CalEvent(
      calendarId: 'c',
      summary: 'Zahnarzt; Kontrolle, jährlich',
      location: 'Praxis',
      description: 'Zeile 1\nZeile 2 mit Umlauten äöü – und einem sehr langen Text, der sicher über fünfundsiebzig Zeichen hinausgeht.',
      start: DateTime(2026, 3, 2, 14, 30),
      end: DateTime(2026, 3, 2, 15),
      rrule: 'FREQ=WEEKLY;COUNT=3',
      exdates: [DateTime(2026, 3, 9, 14, 30)],
      extra: ['BEGIN:VALARM', 'ACTION:DISPLAY', 'TRIGGER:-PT10M', 'END:VALARM'],
    );
    final ics = eventsToIcs([e]);
    for (final line in ics.split('\r\n')) {
      expect(utf8.encode(line).length, lessThanOrEqualTo(75));
    }
    final back = eventsFromIcs(ics, 'c').single;
    expect(back.uid, e.uid);
    expect(back.summary, e.summary);
    expect(back.description, e.description);
    expect(back.start, e.start);
    expect(back.end, e.end);
    expect(back.rrule, e.rrule);
    expect(back.exdates, e.exdates);
    expect(back.extra, e.extra);
    final occ = expandEvents([back], DateTime(2026, 1, 1), DateTime(2027, 1, 1));
    expect(occ.map((o) => o.start.day), [2, 16]);
  });

  test('Ganztägig: Ende exklusiv, über mehrere Tage', () {
    final ev = eventsFromIcs(
        'BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:x\nDTSTART;VALUE=DATE:20261224\nDTEND;VALUE=DATE:20261227\nSUMMARY:Weihnachten\nEND:VEVENT\nEND:VCALENDAR',
        'c');
    final o = expandEvents(ev, DateTime(2026, 12, 1), DateTime(2027, 1, 1)).single;
    expect(o.onDay(DateTime(2026, 12, 24)), isTrue);
    expect(o.onDay(DateTime(2026, 12, 26)), isTrue);
    expect(o.onDay(DateTime(2026, 12, 27)), isFalse);
  });

  group('Wiederholungen', () {
    List<DateTime> run(String rule, DateTime start, [DateTime? to]) =>
        RecurrenceRule.parse(rule)!.starts(start, to ?? DateTime(2027, 12, 31)).toList();

    test('wöchentlich an mehreren Tagen mit COUNT', () {
      final r = run('FREQ=WEEKLY;BYDAY=MO,WE;COUNT=5', DateTime(2026, 6, 1, 9));
      expect(r.map((d) => '${d.month}-${d.day}'), ['6-1', '6-3', '6-8', '6-10', '6-15']);
      expect(r.every((d) => d.hour == 9), isTrue);
    });

    test('monatlich am zweiten Dienstag bis UNTIL', () {
      final r = run('FREQ=MONTHLY;BYDAY=2TU;UNTIL=20260930T235959Z', DateTime(2026, 6, 9, 18));
      expect(r.map((d) => '${d.month}-${d.day}'), ['6-9', '7-14', '8-11', '9-8']);
    });

    test('monatlich am letzten Tag, am 31. überspringt kurze Monate', () {
      expect(run('FREQ=MONTHLY;BYMONTHDAY=-1;COUNT=3', DateTime(2026, 1, 31)).map((d) => d.day), [31, 28, 31]);
      expect(run('FREQ=MONTHLY;COUNT=3', DateTime(2026, 1, 31)).map((d) => d.month), [1, 3, 5]);
    });

    test('jährlich (Geburtstag) und alle 2 Tage', () {
      expect(run('FREQ=YEARLY', DateTime(2020, 2, 29), DateTime(2028, 12, 31)).map((d) => d.year), [2020, 2024, 2028]);
      expect(run('FREQ=DAILY;INTERVAL=2;COUNT=3', DateTime(2026, 3, 28, 10)).map((d) => d.day), [28, 30, 1]);
    });

    test('Ausnahmen (EXDATE, geänderter Einzeltermin) werden ausgelassen', () {
      final master = CalEvent(
          uid: 'u', calendarId: 'c', start: DateTime(2026, 5, 4, 10), end: DateTime(2026, 5, 4, 11),
          rrule: 'FREQ=DAILY;COUNT=4', exdates: [DateTime(2026, 5, 5, 10)]);
      final moved = CalEvent(
          uid: 'u', calendarId: 'c', start: DateTime(2026, 5, 6, 15), end: DateTime(2026, 5, 6, 16),
          recurrenceId: DateTime(2026, 5, 6, 10));
      final o = expandEvents([master, moved], DateTime(2026, 5, 1), DateTime(2026, 6, 1));
      expect(o.map((x) => '${x.start.day}/${x.start.hour}'), ['4/10', '6/15', '7/10']);
    });
  });

  group('CalDAV', () {
    const home = '''<?xml version="1.0"?>
<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav" xmlns:a="http://apple.com/ns/ical/">
 <d:response><d:href>/dav/jan/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
 <d:response><d:href>/dav/jan/privat/</d:href><d:propstat><d:prop>
   <d:resourcetype><d:collection/><c:calendar/></d:resourcetype><d:displayname>Privat</d:displayname>
   <a:calendar-color>#FF8800FF</a:calendar-color>
   <c:supported-calendar-component-set><c:comp name="VEVENT"/></c:supported-calendar-component-set>
 </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
 <d:response><d:href>/dav/jan/aufgaben/</d:href><d:propstat><d:prop>
   <d:resourcetype><d:collection/><c:calendar/></d:resourcetype><d:displayname>Aufgaben</d:displayname>
   <c:supported-calendar-component-set><c:comp name="VTODO"/></c:supported-calendar-component-set>
 </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
</d:multistatus>''';

    test('Erkennung über current-user-principal und calendar-home-set', () async {
      final calls = <String>[];
      final client = MockClient((req) async {
        calls.add('${req.method} ${req.url.path} ${req.headers['Depth']}');
        // Kalendersuche: Passwort erst, wenn der Server danach fragt
        if (req.headers['Authorization'] == null) return http.Response('', 401);
        expect(req.headers['Authorization'], 'Basic ${base64Encode(utf8.encode('jan@x.de:geheim'))}');
        if (req.url.path == '/.well-known/caldav') {
          return http.Response('', 301, headers: {'location': '/dav/'});
        }
        if (req.url.path == '/dav/') {
          return http.Response(
              '<d:multistatus xmlns:d="DAV:"><d:response><d:href>/dav/</d:href><d:propstat><d:prop><d:current-user-principal><d:href>/dav/principals/jan/</d:href></d:current-user-principal></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>',
              207);
        }
        if (req.url.path == '/dav/principals/jan/') {
          return http.Response(
              '<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav"><d:response><d:href>/dav/principals/jan/</d:href><d:propstat><d:prop><c:calendar-home-set><d:href>/dav/jan/</d:href></c:calendar-home-set></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>',
              207);
        }
        if (req.url.path == '/dav/jan/') return http.Response(home, 207);
        return http.Response('', 404);
      });
      final found = await CalDavClient(client, 'jan@x.de', 'geheim').discover(['https://x.de/.well-known/caldav']);
      expect(found.map((c) => c.name), ['Privat']);
      expect(found.single.url, 'https://x.de/dav/jan/privat/');
      expect(found.single.color, 0xFFFF8800);
      expect(calls.first, startsWith('PROPFIND /.well-known/caldav'));
    });

    group('Passwort nur an den richtigen Server', () {
      final auth = 'Basic ${base64Encode(utf8.encode('jan@x.de:geheim'))}';
      const ok207 =
          '<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav"><d:response><d:href>/k/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/><c:calendar/></d:resourcetype><d:displayname>K</d:displayname></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>';

      test('geratene Adresse ohne Anmeldung bekommt kein Passwort', () async {
        final seen = <String?>[];
        final client = MockClient((req) async {
          seen.add(req.headers['Authorization']);
          return http.Response('', 404);
        });
        await CalDavClient(client, 'jan@x.de', 'geheim')
            .discover(['https://x.de/.well-known/caldav'])
            .catchError((_) => <CalDavCalendar>[]);
        expect(seen, isNotEmpty);
        expect(seen.every((h) => h == null), isTrue);
      });

      test('Weiterleitung zu fremdem Server: kein Passwort, verständlicher Fehler', () async {
        final hosts = <String, String?>{};
        final client = MockClient((req) async {
          hosts['${req.url.scheme}://${req.url.host}${req.url.path}'] = req.headers['Authorization'];
          if (req.url.host == 'x.de') return http.Response('', 301, headers: {'location': 'https://boese.example/dav/'});
          return http.Response('', 401, headers: {'www-authenticate': 'Basic realm="x"'});
        });
        await expectLater(CalDavClient(client, 'jan@x.de', 'geheim').discover(['https://x.de/.well-known/caldav']),
            throwsA(isA<CalDavException>()));
        expect(hosts['https://boese.example/dav/'], isNull);
        expect(hosts.values.every((h) => h == null), isTrue);
      });

      test('Weiterleitung auf http: kein Passwort', () async {
        final seen = <String, String?>{};
        final client = MockClient((req) async {
          seen['${req.url.scheme}://${req.url.host}${req.url.path}'] = req.headers['Authorization'];
          if (req.url.scheme == 'https') return http.Response('', 302, headers: {'location': 'http://x.de/dav/'});
          return http.Response('', 401);
        });
        await expectLater(
            sendWithCredentials(client, 'GET', Uri.parse('https://x.de/kal.ics'), username: 'jan@x.de', password: 'geheim'),
            throwsA(isA<CalDavException>()));
        expect(seen['https://x.de/kal.ics'], auth); // bekannter Kalender: gleich mit Anmeldung
        expect(seen['http://x.de/dav/'], isNull);
      });

      test('http-Adresse bekommt nie ein Passwort', () async {
        final seen = <String?>[];
        final client = MockClient((req) async {
          seen.add(req.headers['Authorization']);
          return http.Response('', 401);
        });
        await expectLater(
            sendWithCredentials(client, 'GET', Uri.parse('http://x.de/kal.ics'), username: 'a', password: 'b'),
            throwsA(isA<CalDavException>()));
        expect(seen, [null]);
      });

      test('gleiche Domain (iCloud-Muster) bekommt das Passwort nach Rückfrage', () async {
        final seen = <String, String?>{};
        final client = MockClient((req) async {
          seen[req.url.host] = req.headers['Authorization'];
          if (req.url.host == 'caldav.icloud.com') {
            if (req.headers['Authorization'] == null) return http.Response('', 401);
            return http.Response('', 301, headers: {'location': 'https://p12-caldav.icloud.com/k/'});
          }
          return http.Response(ok207, 207);
        });
        final found = await CalDavClient(client, 'jan@x.de', 'geheim').discover(['https://caldav.icloud.com/']);
        expect(found.map((c) => c.name), ['K']);
        expect(seen['caldav.icloud.com'], auth);
        expect(seen['p12-caldav.icloud.com'], auth);
      });

      test('Regel: nur https und gleiche Domain', () {
        final o = Uri.parse('https://caldav.web.de/begenda/');
        expect(credentialsAllowed(o, Uri.parse('https://caldav.web.de/x')), isTrue);
        expect(credentialsAllowed(o, Uri.parse('https://web.de/x')), isTrue);
        expect(credentialsAllowed(o, Uri.parse('http://caldav.web.de/x')), isFalse);
        expect(credentialsAllowed(o, Uri.parse('https://web.de.boese.example/x')), isFalse);
        expect(credentialsAllowed(o, Uri.parse('https://boese-web.de/x')), isFalse);
      });
    });

    test('Anmeldung abgelehnt wird gemeldet', () async {
      final client = MockClient((req) async => http.Response('', 401));
      expect(() => CalDavClient(client, 'a', 'b').discover(['https://x.de/dav/']), throwsA(isA<CalDavException>()));
    });

    test('Anbieter-Adressen', () {
      expect(calDavCandidates('jan@web.de').first, 'https://caldav.web.de/begenda/dav/jan@web.de/calendar');
      expect(calDavCandidates('jan@gmx.de').first, startsWith('https://caldav.gmx.net/'));
      expect(calDavCandidates('jan@firma.de', imapHost: 'imap.firma.de'), contains('https://firma.de/.well-known/caldav'));
      expect(isGoogleMail('x@gmail.com', ''), isTrue);
      expect(appPasswordHelp('jan@web.de')?.$1, 'WEB.DE');
      expect(appPasswordHelp('jan@gmx.de')?.$1, 'GMX');
      expect(appPasswordHelp('jan@firma.de'), isNull);
    });

    test('Postfach-Kalender mit eigenem App-Passwort (WEB.DE lehnt das Postfach-Passwort ab)', () async {
      String? seen;
      final cal = CalendarService()
        ..httpClient = () => MockClient((req) async {
              seen = req.headers['Authorization'];
              final ok = seen == 'Basic ${base64Encode(utf8.encode('jan@web.de:app-pw'))}';
              if (!ok) return http.Response('', 401);
              return http.Response(
                  '<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav"><d:response><d:href>${req.url.path}</d:href><d:propstat><d:prop><d:resourcetype><d:collection/><c:calendar/></d:resourcetype><d:displayname>Kalender</d:displayname></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>',
                  207);
            });
      final acc = EchoAccount(
          id: 'w', name: 'Jan', email: 'jan@web.de', imapHost: 'imap.web.de', smtpHost: 'smtp.web.de', color: 0)
        ..password = 'postfach-pw';
      await expectLater(cal.discoverForAccount(acc), throwsA(isA<CalDavException>().having((e) => e.status, 'status', 401)));
      final found = await cal.discoverForAccount(acc, user: 'jan@web.de', password: 'app-pw');
      expect(found.map((c) => c.name), ['Kalender']);
      expect(found.single.url, startsWith('https://caldav.web.de/begenda/dav/jan@web.de/calendar'));
    });
  });

  group('CalendarService', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
    });

    test('Erster Start legt einen lokalen Kalender an; Termine landen im gewählten Kalender', () async {
      final cal = CalendarService();
      await cal.load();
      expect(cal.sources, hasLength(1));
      expect(cal.sources.single.enabled, isTrue);
      final work = await cal.addSource(CalendarSource(name: 'Arbeit', enabled: true), syncNow: false);
      final hidden = await cal.addSource(CalendarSource(name: 'Aus', enabled: false), syncNow: false);
      expect(cal.targets.map((s) => s.name), ['Mein Kalender', 'Arbeit']);
      expect(cal.targets.contains(hidden), isFalse);

      final e = CalEvent(calendarId: work.id, summary: 'Termin', start: DateTime(2026, 4, 1, 9), end: DateTime(2026, 4, 1, 10));
      await cal.saveEvent(e);
      expect(cal.events[work.id], hasLength(1));
      expect(cal.defaultTarget?.id, work.id);

      // In anderen Kalender verschieben
      final moved = e.copy()..calendarId = cal.sources.first.id;
      await cal.saveEvent(moved, previous: e);
      expect(cal.events[work.id], isEmpty);
      expect(cal.events[cal.sources.first.id], hasLength(1));

      // Abgewählte Kalender zeigen nichts an
      await cal.setEnabled(cal.sources.first.id, false);
      expect(cal.occurrences(DateTime(2026), DateTime(2027)), isEmpty);

      // Neu laden: alles gespeichert
      final again = CalendarService();
      await again.load();
      expect(again.sources.map((s) => s.name), ['Mein Kalender', 'Arbeit', 'Aus']);
      expect(again.sources.first.enabled, isFalse);
      expect(again.events[again.sources.first.id], hasLength(1));
    });

    test('CalDAV-Kalender: Abgleich und Speichern per PUT', () async {
      final puts = <String>[];
      final cal = CalendarService()
        ..httpClient = () => MockClient((req) async {
              if (req.method == 'REPORT') {
                return http.Response(
                    '<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav"><d:response><d:href>/cal/a.ics</d:href><d:propstat><d:prop><d:getetag>"1"</d:getetag><c:calendar-data>BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:a\nDTSTART:20260601T080000Z\nDTEND:20260601T090000Z\nSUMMARY:Vom Server\nEND:VEVENT\nEND:VCALENDAR</c:calendar-data></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>',
                    207);
              }
              if (req.method == 'PUT') {
                puts.add('${req.url} ${req.headers['If-None-Match']} ${req.body.contains('SUMMARY:Neu')}');
                return http.Response('', 201, headers: {'etag': '"2"'});
              }
              return http.Response('', 404);
            });
      await cal.load();
      final dav = await cal.addSource(
          CalendarSource(name: 'Server', kind: CalKind.caldav, url: 'https://x.de/cal/', username: 'u', password: 'p'));
      expect(dav.error, isNull);
      expect(cal.events[dav.id]!.single.summary, 'Vom Server');
      expect(cal.events[dav.id]!.single.etag, '"1"');

      final e = CalEvent(uid: 'neu-1', calendarId: dav.id, summary: 'Neu', start: DateTime(2026, 6, 2, 9), end: DateTime(2026, 6, 2, 10));
      await cal.saveEvent(e);
      expect(puts, ['https://x.de/cal/neu-1.ics * true']);
      expect(e.etag, '"2"');
    });

    test('Drive-Abgleich überträgt Kalender und lokale Termine', () async {
      final a = CalendarService();
      await a.load();
      await a.saveEvent(CalEvent(calendarId: a.sources.first.id, summary: 'X', start: DateTime(2026, 1, 1, 8), end: DateTime(2026, 1, 1, 9)));
      final payload = jsonDecode(jsonEncode(a.toPayload())) as Map<String, dynamic>;
      SharedPreferences.setMockInitialValues({});
      final b = CalendarService();
      await b.load();
      await b.applyPayload(payload);
      expect(b.sources.single.id, a.sources.single.id);
      expect(b.events[b.sources.single.id]!.single.summary, 'X');
    });
  });
}
