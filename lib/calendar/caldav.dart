import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import '../security_check.dart' show baseDomain;
import 'ical.dart';

/// Gefundener Kalender auf einem CalDAV-Server.
class CalDavCalendar {
  final String url;
  final String name;
  final int? color;
  final bool readOnly;
  const CalDavCalendar(this.url, this.name, {this.color, this.readOnly = false});
}

/// Eine .ics-Datei auf dem Server.
class CalDavResource {
  final String href;
  final String? etag;
  final String ics;
  const CalDavResource(this.href, this.etag, this.ics);
}

class CalDavException implements Exception {
  final String message;
  final int? status;
  const CalDavException(this.message, {this.status});
  @override
  String toString() => message;
}

/// Bekannte CalDAV-Adressen der Mail-Anbieter ({email}, {local}, {domain} werden ersetzt).
List<String> calDavCandidates(String email, {String imapHost = ''}) {
  final at = email.indexOf('@');
  final local = at > 0 ? email.substring(0, at) : email;
  final domain = at > 0 ? email.substring(at + 1).toLowerCase() : '';
  // Wie in der Anbieter-Hilfe: „@“ bleibt im Pfad stehen
  final e = Uri.encodeComponent(email).replaceAll('%40', '@');
  final out = <String>[];
  bool d(List<String> l) => l.any((x) => domain == x || domain.endsWith('.$x'));
  if (d(['gmx.net', 'gmx.de', 'gmx.at', 'gmx.ch', 'gmx.com'])) {
    out.addAll(['https://caldav.gmx.net/begenda/dav/$e/calendar', 'https://caldav.gmx.net/begenda/dav/$e/']);
  } else if (d(['web.de'])) {
    out.addAll(['https://caldav.web.de/begenda/dav/$e/calendar', 'https://caldav.web.de/begenda/dav/$e/']);
  } else if (d(['icloud.com', 'me.com', 'mac.com'])) {
    out.add('https://caldav.icloud.com/');
  } else if (d(['mailbox.org'])) {
    out.add('https://dav.mailbox.org/caldav/');
  } else if (d(['posteo.de', 'posteo.net'])) {
    out.addAll(['https://posteo.de:8443/calendars/${Uri.encodeComponent(local)}/', 'https://posteo.de:8443/']);
  } else if (d(['yahoo.com', 'yahoo.de'])) {
    out.add('https://caldav.calendar.yahoo.com/');
  } else if (d(['fastmail.com', 'fastmail.fm'])) {
    out.add('https://caldav.fastmail.com/');
  }
  if (domain.isNotEmpty) {
    out.addAll(['https://$domain/.well-known/caldav', 'https://caldav.$domain/', 'https://dav.$domain/']);
  }
  // Server des Postfachs (z. B. eigener Webspace mit Nextcloud/SOGo)
  final host = imapHost.trim().toLowerCase();
  if (host.isNotEmpty) {
    final base = host.replaceFirst(RegExp(r'^(imap|mail|secureimap)\.'), '');
    out.add('https://$host/.well-known/caldav');
    if (base != domain) out.add('https://$base/.well-known/caldav');
  }
  return out.toSet().toList();
}

/// Hilfeseite für ein App-Passwort, falls der Anbieter für den Kalender eines verlangt (Name, Adresse).
(String, String)? appPasswordHelp(String email) {
  final domain = email.contains('@') ? email.split('@').last.toLowerCase() : '';
  bool d(List<String> l) => l.any((x) => domain == x || domain.endsWith('.$x'));
  if (d(['web.de'])) return ('WEB.DE', 'https://hilfe.web.de/sicherheit/2fa/anwendungsspezifisches-passwort.html');
  if (d(['gmx.net', 'gmx.de', 'gmx.at', 'gmx.ch', 'gmx.com'])) {
    return ('GMX', 'https://hilfe.gmx.net/sicherheit/2fa/anwendungsspezifisches-passwort.html');
  }
  if (d(['icloud.com', 'me.com', 'mac.com'])) return ('iCloud', 'https://support.apple.com/de-de/102654');
  if (d(['yahoo.com', 'yahoo.de'])) return ('Yahoo', 'https://help.yahoo.com/kb/SLN15241.html');
  return null;
}

bool isGoogleMail(String email, String imapHost) =>
    RegExp(r'@(gmail|googlemail)\.com$', caseSensitive: false).hasMatch(email.trim()) ||
    imapHost.toLowerCase().contains('gmail');

/// Darf das Passwort an [target] gehen, wenn die Anfrage bei [origin] begonnen hat?
/// Nur über HTTPS und nur an denselben Server bzw. dieselbe Domain (z. B. caldav.icloud.com →
/// p12-caldav.icloud.com). Eine Weiterleitung zu einem fremden Server oder auf unverschlüsseltes
/// http bekommt die Zugangsdaten nie.
bool credentialsAllowed(Uri origin, Uri target) {
  if (target.scheme.toLowerCase() != 'https') return false;
  final a = origin.host.toLowerCase(), b = target.host.toLowerCase();
  if (a.isEmpty || b.isEmpty) return false;
  return a == b || baseDomain(a) == baseDomain(b);
}

/// HTTP-Anfrage mit Basic-Anmeldung und eigener Weiterleitungsbehandlung (auch für PROPFIND/REPORT).
///
/// [askFirst]: Zugangsdaten erst schicken, wenn der Server mit 401 danach fragt (für geratene
/// Adressen bei der Kalendersuche). Sonst gleich mit der ersten Anfrage (bekannte Kalender).
/// In beiden Fällen nur, solange [credentialsAllowed] gilt. Liefert Antwort und endgültige Adresse.
Future<(http.Response, Uri)> sendWithCredentials(
  http.Client client,
  String method,
  Uri uri, {
  required String username,
  required String password,
  String? body,
  Map<String, String> headers = const {},
  bool askFirst = false,
  Duration timeout = const Duration(seconds: 30),
}) async {
  final origin = uri;
  final hasCredentials = username.isNotEmpty || password.isNotEmpty;
  var u = uri;
  var withAuth = !askFirst;
  var retriedWithAuth = false;
  for (var i = 0; i < 8; i++) {
    final sendAuth = hasCredentials && withAuth && credentialsAllowed(origin, u);
    final req = http.Request(method, u)
      ..followRedirects = false
      ..headers['User-Agent'] = 'EchoWP-Mail'
      ..headers.addAll(headers);
    if (sendAuth) req.headers['Authorization'] = 'Basic ${base64Encode(utf8.encode('$username:$password'))}';
    if (body != null) {
      req.headers['Content-Type'] ??= 'application/xml; charset=utf-8';
      req.bodyBytes = utf8.encode(body);
    }
    final res = await http.Response.fromStream(await client.send(req).timeout(timeout));
    if (res.statusCode == 401 && hasCredentials && !sendAuth && !retriedWithAuth && credentialsAllowed(origin, u)) {
      // Server fragt nach der Anmeldung → jetzt (und für die weiteren Schritte) mitschicken
      withAuth = true;
      retriedWithAuth = true;
      continue;
    }
    if (res.statusCode == 401 && hasCredentials && !credentialsAllowed(origin, u)) {
      throw CalDavException(
          u.scheme.toLowerCase() != 'https'
              ? 'Anmeldung nur über eine verschlüsselte Verbindung (https) möglich – Adresse prüfen.'
              : 'Der Server hat auf ${u.host} weitergeleitet – dorthin wird das Passwort aus Sicherheitsgründen nicht geschickt.',
          status: 401);
    }
    if (const {301, 302, 303, 307, 308}.contains(res.statusCode) && res.headers['location'] != null) {
      u = u.resolve(res.headers['location']!);
      if (res.statusCode == 303) method = 'GET';
      continue;
    }
    return (res, u);
  }
  throw const CalDavException('Zu viele Weiterleitungen');
}

/// Schlanker CalDAV-Client (RFC 4791) mit Basic-Anmeldung.
class CalDavClient {
  final http.Client client;
  final String username;
  final String password;
  CalDavClient(this.client, this.username, this.password);

  Future<(http.Response, Uri)> _send(String method, Uri uri,
          {String? body, Map<String, String> headers = const {}, bool askFirst = false}) =>
      sendWithCredentials(client, method, uri,
          username: username, password: password, body: body, headers: headers, askFirst: askFirst);

  static const _propsDiscovery = '''<?xml version="1.0" encoding="utf-8"?>
<d:propfind xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav" xmlns:a="http://apple.com/ns/ical/">
  <d:prop>
    <d:resourcetype/>
    <d:displayname/>
    <d:current-user-principal/>
    <d:current-user-privilege-set/>
    <c:calendar-home-set/>
    <c:supported-calendar-component-set/>
    <a:calendar-color/>
  </d:prop>
</d:propfind>''';

  Future<List<_DavResponse>> _propfind(Uri uri, int depth, {String body = _propsDiscovery, bool askFirst = false}) async {
    final (res, finalUri) = await _send('PROPFIND', uri, body: body, headers: {'Depth': '$depth'}, askFirst: askFirst);
    if (res.statusCode == 401 || res.statusCode == 403) {
      throw CalDavException('Anmeldung abgelehnt (${res.statusCode}) – Benutzername/Passwort bzw. App-Passwort prüfen.',
          status: res.statusCode);
    }
    if (res.statusCode != 207) {
      throw CalDavException('Server antwortet mit ${res.statusCode}', status: res.statusCode);
    }
    return _DavResponse.parse(utf8.decode(res.bodyBytes, allowMalformed: true), finalUri);
  }

  /// Sucht Kalender ab den angegebenen Adressen (erste, die antwortet, gewinnt).
  Future<List<CalDavCalendar>> discover(List<String> candidates) async {
    CalDavException? authError;
    Object? lastError;
    for (final c in candidates) {
      final uri = Uri.tryParse(c);
      if (uri == null) continue;
      try {
        final found = await _discoverAt(uri);
        if (found.isNotEmpty) return found;
      } on CalDavException catch (e) {
        if (e.status == 401 || e.status == 403) authError ??= e;
        lastError = e;
      } catch (e) {
        lastError = e;
      }
    }
    if (authError != null) throw authError;
    if (lastError != null && candidates.length == 1) throw CalDavException('Kein Kalender gefunden: $lastError');
    return const [];
  }

  Future<List<CalDavCalendar>> _discoverAt(Uri uri) async {
    // Geratene Adressen: Passwort erst, wenn der Server danach fragt
    final first = await _propfind(uri, 0, askFirst: true);
    final me = first.isEmpty ? null : first.first;
    if (me != null && me.isCalendar) return [me.toCalendar()];
    // Kalender-Startordner direkt angegeben?
    var home = me?.homeSet;
    if (home == null && me?.principal != null) {
      final p = await _propfind(me!.principal!, 0, askFirst: true);
      if (p.isNotEmpty) home = p.first.homeSet;
    }
    final list = await _propfind(home ?? uri, 1, askFirst: true);
    return [for (final r in list) if (r.isCalendar) r.toCalendar()];
  }

  /// Termine einer Kalendersammlung im Zeitraum.
  Future<List<CalDavResource>> fetch(String calendarUrl, DateTime from, DateTime to) async {
    final uri = Uri.parse(calendarUrl);
    final body = '''<?xml version="1.0" encoding="utf-8"?>
<c:calendar-query xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
  <d:prop><d:getetag/><c:calendar-data/></d:prop>
  <c:filter>
    <c:comp-filter name="VCALENDAR">
      <c:comp-filter name="VEVENT">
        <c:time-range start="${icsUtc(from)}" end="${icsUtc(to)}"/>
      </c:comp-filter>
    </c:comp-filter>
  </c:filter>
</c:calendar-query>''';
    final (res, finalUri) = await _send('REPORT', uri, body: body, headers: {'Depth': '1'});
    if (res.statusCode == 401 || res.statusCode == 403) {
      throw CalDavException('Anmeldung abgelehnt (${res.statusCode})', status: res.statusCode);
    }
    if (res.statusCode == 207) {
      final list = _DavResponse.parse(utf8.decode(res.bodyBytes, allowMalformed: true), finalUri);
      final withData = [for (final r in list) if (r.calendarData != null) CalDavResource(r.href.toString(), r.etag, r.calendarData!)];
      // Manche Server liefern nur Adressen ohne Inhalt → einzeln laden
      final missing = [for (final r in list) if (r.calendarData == null && r.href.path.endsWith('.ics')) r];
      for (final r in missing.take(500)) {
        final g = await _get(r.href);
        if (g != null) withData.add(CalDavResource(r.href.toString(), r.etag ?? g.$2, g.$1));
      }
      return withData;
    }
    // Ersatzweg ohne REPORT: Ordner auflisten und jede Datei laden
    final list = await _propfind(uri, 1,
        body: '<?xml version="1.0"?><d:propfind xmlns:d="DAV:"><d:prop><d:getetag/><d:resourcetype/></d:prop></d:propfind>');
    final out = <CalDavResource>[];
    for (final r in list.where((r) => r.href.path.endsWith('.ics')).take(500)) {
      final g = await _get(r.href);
      if (g != null) out.add(CalDavResource(r.href.toString(), r.etag ?? g.$2, g.$1));
    }
    return out;
  }

  Future<(String, String?)?> _get(Uri u) async {
    final (res, _) = await _send('GET', u);
    if (res.statusCode != 200) return null;
    return (utf8.decode(res.bodyBytes, allowMalformed: true), res.headers['etag']);
  }

  /// Termin speichern. Liefert die neue Versionskennung (falls der Server sie meldet).
  Future<String?> put(String href, String ics, {String? etag, bool create = false}) async {
    final (res, _) = await _send('PUT', Uri.parse(href), body: ics, headers: {
      'Content-Type': 'text/calendar; charset=utf-8',
      if (create) 'If-None-Match': '*',
      if (!create && etag != null) 'If-Match': etag,
    });
    if (res.statusCode == 412) {
      throw const CalDavException('Der Termin wurde inzwischen auf dem Server geändert – bitte Kalender aktualisieren.',
          status: 412);
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw CalDavException('Speichern fehlgeschlagen (${res.statusCode})', status: res.statusCode);
    }
    return res.headers['etag'];
  }

  Future<void> delete(String href, {String? etag}) async {
    final (res, _) = await _send('DELETE', Uri.parse(href), headers: {if (etag != null) 'If-Match': etag});
    if (res.statusCode == 404) return;
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw CalDavException('Löschen fehlgeschlagen (${res.statusCode})', status: res.statusCode);
    }
  }
}

/// Eine <response> aus einer WebDAV-Multistatus-Antwort (Namensräume werden ignoriert).
class _DavResponse {
  final Uri href;
  final Map<String, XmlElement> props;
  _DavResponse(this.href, this.props);

  static List<_DavResponse> parse(String body, Uri base) {
    final XmlDocument doc;
    try {
      doc = XmlDocument.parse(body);
    } catch (_) {
      throw const CalDavException('Ungültige Antwort des Servers');
    }
    final out = <_DavResponse>[];
    for (final r in doc.descendantElements.where((e) => e.localName == 'response')) {
      final href = _child(r, 'href')?.innerText.trim();
      if (href == null || href.isEmpty) continue;
      final props = <String, XmlElement>{};
      for (final ps in r.childElements.where((e) => e.localName == 'propstat')) {
        final status = _child(ps, 'status')?.innerText ?? '';
        if (status.isNotEmpty && !status.contains(' 200')) continue;
        final prop = _child(ps, 'prop');
        if (prop == null) continue;
        for (final p in prop.childElements) {
          props[p.localName] = p;
        }
      }
      out.add(_DavResponse(base.resolve(href), props));
    }
    return out;
  }

  static XmlElement? _child(XmlElement e, String local) {
    for (final c in e.childElements) {
      if (c.localName == local) return c;
    }
    return null;
  }

  Uri? _hrefIn(String prop) {
    final p = props[prop];
    if (p == null) return null;
    final h = p.descendantElements.where((e) => e.localName == 'href').firstOrNull?.innerText.trim();
    return (h == null || h.isEmpty) ? null : href.resolve(h);
  }

  bool get isCalendar {
    final rt = props['resourcetype'];
    if (rt == null || !rt.childElements.any((e) => e.localName == 'calendar')) return false;
    final comps = props['supported-calendar-component-set'];
    if (comps == null || comps.childElements.isEmpty) return true;
    return comps.childElements.any((c) => (c.getAttribute('name') ?? '').toUpperCase() == 'VEVENT');
  }

  Uri? get principal => _hrefIn('current-user-principal');
  Uri? get homeSet => _hrefIn('calendar-home-set');
  String? get etag => props['getetag']?.innerText.trim();
  String? get calendarData {
    final t = props['calendar-data']?.innerText;
    return (t == null || t.trim().isEmpty) ? null : t;
  }

  bool get readOnly {
    final p = props['current-user-privilege-set'];
    if (p == null || p.childElements.isEmpty) return false;
    const write = {'write', 'write-content', 'all', 'bind'};
    return !p.descendantElements.any((e) => write.contains(e.localName));
  }

  int? get color {
    final c = props['calendar-color']?.innerText.trim() ?? '';
    final m = RegExp(r'^#([0-9a-fA-F]{6})').firstMatch(c);
    return m == null ? null : 0xFF000000 | int.parse(m[1]!, radix: 16);
  }

  CalDavCalendar toCalendar() {
    var name = props['displayname']?.innerText.trim() ?? '';
    if (name.isEmpty) {
      final segs = href.pathSegments.where((s) => s.isNotEmpty).toList();
      name = segs.isEmpty ? 'Kalender' : Uri.decodeComponent(segs.last);
    }
    var url = href.toString();
    if (!url.endsWith('/')) url = '$url/';
    return CalDavCalendar(url, name, color: color, readOnly: readOnly);
  }
}
