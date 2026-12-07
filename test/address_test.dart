import 'package:echowp_mail/contacts.dart';
import 'package:echowp_mail/mail_service.dart';
import 'package:enough_mail/enough_mail.dart' as em;
import 'package:flutter_test/flutter_test.dart';

String _p(String s) => parseAddresses(s).map((a) => '${a.personalName ?? ''}|${a.email}').join(' ; ');

/// Wie eine Antwort entsteht: Kopfzeile lesen → ins Feld schreiben → beim Senden wieder lesen.
String _roundTrip(String fromHeader) {
  final m = em.MimeMessage.parseFromText('From: $fromHeader\r\nSubject: x\r\n\r\nt\r\n');
  return _p(m.from!.map(formatAddress).join(', '));
}

void main() {
  group('parseAddresses', () {
    test('übliche Schreibweisen', () {
      expect(_p('max@x.de'), '|max@x.de');
      expect(_p('Max Muster <max@x.de>'), 'Max Muster|max@x.de');
      expect(_p('"Max Muster" <max@x.de>'), 'Max Muster|max@x.de');
      expect(_p('Max <max@x.de>, anna@y.de; Bob <bob@z.org>'), 'Max|max@x.de ; |anna@y.de ; Bob|bob@z.org');
    });
    test('Name mit Komma', () {
      expect(_p('"Muster, Max" <max@x.de>, anna@y.de'), 'Muster, Max|max@x.de ; |anna@y.de');
      expect(_p('Muster, Max <max@x.de>'), 'Muster, Max|max@x.de');
    });
    test('Name und Adresse ohne korrekte Klammern', () {
      expect(_p('Vorname Nachname xxxx@yyy.zz'), 'Vorname Nachname|xxxx@yyy.zz');
      expect(_p('<Vorname Nachname xxxx@yyy.zz>'), 'Vorname Nachname|xxxx@yyy.zz');
      expect(_p('Vorname Nachname xxxx@yyy.zz <xxxx@yyy.zz>'), 'Vorname Nachname|xxxx@yyy.zz');
      expect(_p('xxxx@yyy.zz (Vorname Nachname)'), 'Vorname Nachname|xxxx@yyy.zz');
      expect(_p('<mailto:xxxx@yyy.zz>'), '|xxxx@yyy.zz');
    });
    test('Ungültiges bleibt ungültig', () {
      expect(() => parseAddresses('Max Muster'), throwsFormatException);
      expect(() => parseAddresses('max@'), throwsFormatException);
      expect(() => parseAddresses('a@x.de b@y.de'), throwsFormatException);
    });
  });

  group('Antworten an bekannte Absender', () {
    test('Absender aus der Mail lässt sich wieder senden', () {
      expect(_roundTrip('Max Muster <max@x.de>'), 'Max Muster|max@x.de');
      expect(_roundTrip('"Muster, Max" <max@x.de>'), 'Muster, Max|max@x.de');
      expect(_roundTrip('=?UTF-8?Q?M=C3=BCller=2C_J=C3=BCrgen?= <jm@x.de>'), 'Müller, Jürgen|jm@x.de');
      expect(_roundTrip('"Vorname Nachname xxxx@yyy.zz" <xxxx@yyy.zz>'), 'Vorname Nachname|xxxx@yyy.zz');
      expect(_roundTrip('<Vorname Nachname xxxx@yyy.zz>'), 'Vorname Nachname|xxxx@yyy.zz');
      expect(_roundTrip('"Max \\"M\\" <Muster>" <max@x.de>'), 'Max M Muster|max@x.de');
    });
    test('kaputte Adresse wird repariert', () {
      final a = cleanAddress(const em.MailAddress(null, 'Vorname Nachname xxxx@yyy.zz'));
      expect(a.email, 'xxxx@yyy.zz');
      expect(a.personalName, 'Vorname Nachname');
      expect(formatAddress(a), 'Vorname Nachname <xxxx@yyy.zz>');
      expect(formatAddress(const em.MailAddress('Muster, Max', 'max@x.de')), '"Muster, Max" <max@x.de>');
      expect(formatAddress(const em.MailAddress('max@x.de', 'max@x.de')), 'max@x.de');
    });
    test('Vorschlag aus Kontakten/Gedächtnis', () {
      for (final (n, e) in [('Muster, Max', 'max@x.de'), ('Vorname Nachname xxxx@yyy.zz', 'xxxx@yyy.zz'), ('', 'a@b.de')]) {
        final f = AddressSuggestion(n, e).formatted;
        expect(parseAddresses(f).single.email, e, reason: f);
      }
      expect(AddressSuggestion('Muster, Max', 'max@x.de').formatted, '"Muster, Max" <max@x.de>');
    });
    test('gesendete Kopfzeile ist sauber', () {
      final b = em.MessageBuilder()
        ..from = [const em.MailAddress(null, 'me@y.de')]
        ..to = parseAddresses('"Muster, Max" <max@x.de>, Vorname Nachname xxxx@yyy.zz')
        ..subject = 's'
        ..text = 't';
      final back = em.MimeMessage.parseFromText(b.buildMimeMessage().renderMessage()).to!;
      expect(back.map((a) => '${a.personalName}|${a.email}').toList(),
          ['Muster, Max|max@x.de', 'Vorname Nachname|xxxx@yyy.zz']);
    });
  });
}
