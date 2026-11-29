import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models.dart';
import '../storage.dart';
import 'caldav.dart';
import 'calendar_models.dart';

/// Hinterlegte Kalender und ihre Termine (lokal gespeichert, CalDAV/Abos werden abgeglichen).
class CalendarService extends ChangeNotifier {
  static const _kSources = 'calendars_v1';
  static const _kLastTarget = 'calendar_last_target';
  static String _kEvents(String id) => 'cal_events_$id';

  /// Zugangsdaten eines Mailkontos (für CalDAV mit denselben Anmeldedaten).
  EchoAccount? Function(String id) accountOf = (_) => null;

  /// Austauschbar für Tests.
  http.Client Function() httpClient = http.Client.new;
  FlutterSecureStorage secure = Storage.secure;

  /// Wird nach Änderungen an Kalendern oder lokalen Terminen aufgerufen (Drive-Abgleich).
  VoidCallback? onChanged;

  List<CalendarSource> sources = [];
  final Map<String, List<CalEvent>> events = {};
  String lastTarget = '';
  final Set<String> syncing = {};
  bool loaded = false;

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    try {
      sources = [
        for (final j in (jsonDecode(p.getString(_kSources) ?? '[]') as List))
          CalendarSource.fromJson(Map<String, dynamic>.from(j as Map))
      ];
    } catch (_) {
      sources = [];
    }
    for (final s in sources) {
      try {
        s.password = await secure.read(key: 'calpw_${s.id}') ?? '';
      } catch (_) {}
      events[s.id] = _readEvents(p, s.id);
    }
    lastTarget = p.getString(_kLastTarget) ?? '';
    if (sources.isEmpty) {
      // Erster Start: ein lokaler Kalender, damit sofort Termine angelegt werden können
      sources.add(CalendarSource(name: 'Mein Kalender', color: calendarColors.first, enabled: true));
      events[sources.first.id] = [];
      await _saveSources();
    }
    loaded = true;
    notifyListeners();
  }

  List<CalEvent> _readEvents(SharedPreferences p, String id) {
    try {
      return [
        for (final j in (jsonDecode(p.getString(_kEvents(id)) ?? '[]') as List))
          CalEvent.fromJson(Map<String, dynamic>.from(j as Map))
      ];
    } catch (_) {
      return [];
    }
  }

  Future<void> _saveSources() async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_kSources, jsonEncode(sources.map((s) => s.toJson()).toList()));
    for (final s in sources) {
      try {
        if (s.password.isEmpty) {
          await secure.delete(key: 'calpw_${s.id}');
        } else {
          await secure.write(key: 'calpw_${s.id}', value: s.password);
        }
      } catch (_) {}
    }
  }

  Future<void> _saveEvents(String id) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_kEvents(id), jsonEncode((events[id] ?? const []).map((e) => e.toJson()).toList()));
  }

  CalendarSource? source(String id) {
    for (final s in sources) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// Angehakte Kalender.
  List<CalendarSource> get active => sources.where((s) => s.enabled).toList();

  /// Angehakte Kalender, in die neue Termine dürfen.
  List<CalendarSource> get targets => active.where((s) => s.writable).toList();

  /// Vorauswahl beim Anlegen: zuletzt benutzter Kalender, sonst der erste beschreibbare.
  CalendarSource? get defaultTarget {
    final t = targets;
    if (t.isEmpty) return null;
    return t.firstWhere((s) => s.id == lastTarget, orElse: () => t.first);
  }

  /// Alle Auftreten in angehakten Kalendern.
  List<CalOccurrence> occurrences(DateTime from, DateTime to) =>
      expandEvents([for (final s in active) ...?events[s.id]], from, to);

  // ---------------------------------------------------------------- Kalender verwalten

  Future<void> setEnabled(String id, bool on) async {
    final s = source(id);
    if (s == null) return;
    s.enabled = on;
    notifyListeners();
    await _saveSources();
    onChanged?.call();
    if (on && s.kind != CalKind.local) unawaited(sync(id));
  }

  Future<CalendarSource> addSource(CalendarSource s, {bool syncNow = true}) async {
    sources.add(s);
    events[s.id] = events[s.id] ?? [];
    notifyListeners();
    await _saveSources();
    await _saveEvents(s.id);
    onChanged?.call();
    if (syncNow && s.enabled && s.kind != CalKind.local) await sync(s.id);
    return s;
  }

  Future<void> updateSource(CalendarSource s) async {
    notifyListeners();
    await _saveSources();
    onChanged?.call();
  }

  Future<void> removeSource(String id) async {
    sources.removeWhere((s) => s.id == id);
    events.remove(id);
    notifyListeners();
    final p = await SharedPreferences.getInstance();
    await p.remove(_kEvents(id));
    try {
      await secure.delete(key: 'calpw_$id');
    } catch (_) {}
    await _saveSources();
    onChanged?.call();
  }

  int nextColor() {
    final used = sources.map((s) => s.color).toSet();
    return calendarColors.firstWhere((c) => !used.contains(c), orElse: () => calendarColors[sources.length % calendarColors.length]);
  }

  (String, String) credentials(CalendarSource s) {
    if (s.accountId.isNotEmpty) {
      final a = accountOf(s.accountId);
      if (a != null) return (a.loginName, a.password);
    }
    return (s.username, s.password);
  }

  CalDavClient _client(CalendarSource s) {
    final (u, p) = credentials(s);
    return CalDavClient(httpClient(), u, p);
  }

  /// Kalender eines Postfachs suchen. [user]/[password] ersetzen die Postfach-Anmeldung, z. B. durch ein
  /// App-Passwort, das WEB.DE und GMX für den Kalender verlangen.
  Future<List<CalDavCalendar>> discoverForAccount(EchoAccount a, {String? user, String? password}) =>
      CalDavClient(httpClient(), user ?? a.loginName, password ?? a.password)
          .discover(calDavCandidates(a.email, imapHost: a.imapHost));

  /// Kalender auf einem frei angegebenen CalDAV-Server suchen.
  Future<List<CalDavCalendar>> discoverAt(String url, String user, String password) {
    var u = url.trim();
    if (!u.contains('://')) u = 'https://$u';
    final base = Uri.parse(u);
    final candidates = [u, if (base.path.isEmpty || base.path == '/') base.resolve('/.well-known/caldav').toString()];
    return CalDavClient(httpClient(), user, password).discover(candidates);
  }

  /// ICS-Abo prüfen: lädt die Datei und liefert die Anzahl Termine.
  Future<int> probeIcs(String url) async {
    final text = await _download(url);
    return eventsFromIcs(text, '').length;
  }

  static String normalizeIcsUrl(String url) {
    var u = url.trim();
    if (u.toLowerCase().startsWith('webcals://')) u = 'https://${u.substring(10)}';
    if (u.toLowerCase().startsWith('webcal://')) u = 'https://${u.substring(9)}';
    if (!u.contains('://')) u = 'https://$u';
    return u;
  }

  Future<String> _download(String url, [CalendarSource? s]) async {
    final c = httpClient();
    try {
      final headers = <String, String>{'User-Agent': 'EchoWP-Mail'};
      if (s != null) {
        final (u, p) = credentials(s);
        if (u.isNotEmpty) headers['Authorization'] = 'Basic ${base64Encode(utf8.encode('$u:$p'))}';
      }
      final res = await c.get(Uri.parse(normalizeIcsUrl(url)), headers: headers).timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) throw CalDavException('Abo nicht erreichbar (${res.statusCode})', status: res.statusCode);
      final text = utf8.decode(res.bodyBytes, allowMalformed: true);
      if (!text.contains('BEGIN:VCALENDAR')) throw const CalDavException('Unter dieser Adresse liegt kein Kalender (ICS).');
      return text;
    } finally {
      c.close();
    }
  }

  // ---------------------------------------------------------------- Abgleich

  /// Zeitraum, der von CalDAV-Kalendern geladen wird.
  static DateTime get syncFrom => DateTime.now().subtract(const Duration(days: 400));
  static DateTime get syncTo => DateTime.now().add(const Duration(days: 800));

  Future<void> syncAll() async {
    await Future.wait([for (final s in active) if (s.kind != CalKind.local) sync(s.id)]);
  }

  Future<void> sync(String id) async {
    final s = source(id);
    if (s == null || s.kind == CalKind.local || syncing.contains(id)) return;
    syncing.add(id);
    notifyListeners();
    try {
      final List<CalEvent> list;
      if (s.kind == CalKind.ics) {
        list = eventsFromIcs(await _download(s.url, s), s.id);
      } else {
        final client = _client(s);
        try {
          final res = await client.fetch(s.url, syncFrom, syncTo);
          list = [for (final r in res) ...eventsFromIcs(r.ics, s.id, href: r.href, etag: r.etag)];
        } finally {
          client.client.close();
        }
      }
      events[s.id] = list;
      s.error = null;
      s.lastSync = DateTime.now();
      await _saveEvents(s.id);
      await _saveSources();
    } catch (e) {
      s.error = e.toString().replaceFirst('Exception: ', '');
    } finally {
      syncing.remove(id);
      notifyListeners();
    }
  }

  // ---------------------------------------------------------------- Termine

  /// Alle Einträge derselben Datei (Serie + geänderte Einzeltermine).
  List<CalEvent> _sameResource(CalEvent e) =>
      (events[e.calendarId] ?? const []).where((x) => x.uid == e.uid).toList();

  /// Speichert einen neuen oder geänderten Termin. [previous]: Stand vor der Änderung
  /// (bei Wechsel des Kalenders wird der Termin dort entfernt).
  Future<void> saveEvent(CalEvent e, {CalEvent? previous}) async {
    final cal = source(e.calendarId);
    if (cal == null) throw const CalDavException('Kalender nicht gefunden');
    if (!cal.writable) throw const CalDavException('In diesen Kalender kann nicht geschrieben werden.');
    if (previous != null && previous.calendarId != e.calendarId) {
      await deleteEvent(previous);
      e.href = null;
      e.etag = null;
    }
    final list = events.putIfAbsent(cal.id, () => []);
    final idx = list.indexWhere((x) => x.uid == e.uid && x.recurrenceId == e.recurrenceId);
    if (cal.kind == CalKind.caldav) {
      final others = [for (final x in _sameResource(e)) if (x.recurrenceId != e.recurrenceId) x];
      final create = e.href == null;
      final base = cal.url.endsWith('/') ? cal.url : '${cal.url}/';
      final href = e.href ?? Uri.parse(base).resolve('${Uri.encodeComponent(e.uid.replaceAll(RegExp(r'[^A-Za-z0-9@._-]'), '_'))}.ics').toString();
      final client = _client(cal);
      try {
        final etag = await client.put(href, eventsToIcs([e, ...others]), etag: e.etag, create: create);
        e.href = href;
        e.etag = etag;
        for (final o in others) {
          o.href = href;
          o.etag = etag;
        }
      } finally {
        client.client.close();
      }
    }
    if (idx >= 0) {
      list[idx] = e;
    } else {
      list.add(e);
    }
    lastTarget = cal.id;
    notifyListeners();
    await _saveEvents(cal.id);
    final p = await SharedPreferences.getInstance();
    await p.setString(_kLastTarget, lastTarget);
    if (cal.kind == CalKind.local) onChanged?.call();
  }

  /// Löscht einen Termin (bei Serien die ganze Serie).
  Future<void> deleteEvent(CalEvent e) async {
    final cal = source(e.calendarId);
    if (cal == null) return;
    if (!cal.writable) throw const CalDavException('In diesem Kalender kann nichts gelöscht werden.');
    final list = events[cal.id] ?? [];
    if (cal.kind == CalKind.caldav && e.href != null) {
      final client = _client(cal);
      try {
        if (e.recurrenceId != null) {
          // Nur die Ausnahme entfernen: Datei ohne sie neu schreiben
          final rest = [for (final x in _sameResource(e)) if (x.recurrenceId != e.recurrenceId) x];
          if (rest.isEmpty) {
            await client.delete(e.href!, etag: e.etag);
          } else {
            await client.put(e.href!, eventsToIcs(rest), etag: e.etag);
          }
        } else {
          await client.delete(e.href!, etag: e.etag);
        }
      } finally {
        client.client.close();
      }
    }
    if (e.recurrenceId != null) {
      list.removeWhere((x) => x.uid == e.uid && x.recurrenceId == e.recurrenceId);
    } else {
      list.removeWhere((x) => x.uid == e.uid);
    }
    notifyListeners();
    await _saveEvents(cal.id);
    if (cal.kind == CalKind.local) onChanged?.call();
  }

  // ---------------------------------------------------------------- Drive-Abgleich / Sicherung

  /// Kalender (inkl. Zugangsdaten – die Sicherung ist verschlüsselt) und lokale Termine.
  Map<String, dynamic> toPayload() => {
        'calendars': [
          for (final s in sources)
            {
              ...s.toJson(withPassword: true),
              if (s.kind == CalKind.local) 'events': (events[s.id] ?? const []).map((e) => e.toJson()).toList(),
            }
        ],
      };

  Future<void> applyPayload(Map<String, dynamic> p) async {
    final list = p['calendars'];
    if (list is! List) return;
    final prefs = await SharedPreferences.getInstance();
    final old = {for (final s in sources) s.id};
    sources = [];
    for (final j in list) {
      final m = Map<String, dynamic>.from(j as Map);
      final s = CalendarSource.fromJson(m);
      sources.add(s);
      if (s.kind == CalKind.local) {
        events[s.id] = [
          for (final e in (m['events'] as List? ?? const [])) CalEvent.fromJson(Map<String, dynamic>.from(e as Map))
        ];
        await _saveEvents(s.id);
      } else {
        events[s.id] = _readEvents(prefs, s.id);
      }
    }
    for (final id in old.difference({for (final s in sources) s.id})) {
      events.remove(id);
      await prefs.remove(_kEvents(id));
    }
    await _saveSources();
    notifyListeners();
    unawaited(syncAll());
  }
}
