import 'dart:math';

import 'ical.dart';

/// Art eines Kalenders.
enum CalKind { local, caldav, ics }

extension CalKindInfo on CalKind {
  String get label => switch (this) {
        CalKind.local => 'Lokal (nur EchoWP-Mail)',
        CalKind.caldav => 'CalDAV',
        CalKind.ics => 'Abo (nur lesen)',
      };
}

const calendarColors = <int>[
  0xFF1E88E5, 0xFF43A047, 0xFFE53935, 0xFFFB8C00, 0xFF8E24AA, 0xFF00897B, 0xFF6D4C41, 0xFFF4B400,
  0xFF3949AB, 0xFFD81B60,
];

String newCalId() => '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${Random().nextInt(1 << 20).toRadixString(36)}';

/// Ein hinterlegter Kalender. [enabled] = vom Nutzer angehakt (nur dann sichtbar, abgeglichen und
/// als Ziel für neue Termine wählbar).
class CalendarSource {
  String id;
  String name;
  int color;
  CalKind kind;

  /// CalDAV: Adresse der Kalendersammlung, ICS: Abo-Adresse.
  String url;

  /// Zugangsdaten des Mailkontos verwenden (leer = eigene [username]/[password]).
  String accountId;
  String username;
  String password;
  bool enabled;
  bool readOnly;
  DateTime? lastSync;

  /// Letzter Fehler beim Abgleich (nicht gespeichert).
  String? error;

  CalendarSource({
    String? id,
    required this.name,
    this.color = 0xFF1E88E5,
    this.kind = CalKind.local,
    this.url = '',
    this.accountId = '',
    this.username = '',
    this.password = '',
    this.enabled = true,
    this.readOnly = false,
    this.lastSync,
  }) : id = id ?? newCalId();

  bool get writable => !readOnly && kind != CalKind.ics;

  Map<String, dynamic> toJson({bool withPassword = false}) => {
        'id': id,
        'name': name,
        'color': color,
        'kind': kind.name,
        'url': url,
        'accountId': accountId,
        'username': username,
        if (withPassword) 'password': password,
        'enabled': enabled,
        'readOnly': readOnly,
        if (lastSync != null) 'lastSync': lastSync!.toIso8601String(),
      };

  factory CalendarSource.fromJson(Map<String, dynamic> j) => CalendarSource(
        id: j['id'] as String?,
        name: j['name'] as String? ?? 'Kalender',
        color: (j['color'] as num?)?.toInt() ?? 0xFF1E88E5,
        kind: CalKind.values.firstWhere((k) => k.name == j['kind'], orElse: () => CalKind.local),
        url: j['url'] as String? ?? '',
        accountId: j['accountId'] as String? ?? '',
        username: j['username'] as String? ?? '',
        password: j['password'] as String? ?? '',
        enabled: j['enabled'] as bool? ?? false,
        readOnly: j['readOnly'] as bool? ?? false,
        lastSync: DateTime.tryParse(j['lastSync'] as String? ?? ''),
      );
}

/// Ein Termin (ein VEVENT). Wiederholte Termine einmal mit [rrule]; geänderte Einzeltermine
/// einer Serie als eigener Eintrag mit [recurrenceId].
class CalEvent {
  String uid;
  String calendarId;
  String summary;
  String location;
  String description;
  DateTime start;

  /// Ende (exklusiv; bei ganztägigen Terminen Mitternacht des Folgetags).
  DateTime end;
  bool allDay;
  String rrule;
  List<DateTime> exdates;
  DateTime? recurrenceId;

  /// CalDAV: Adresse der .ics-Datei und Versionskennung.
  String? href;
  String? etag;

  /// Organisator (E-Mail) und Teilnehmer – nur zur Anzeige; die Originalzeilen stehen in [extra].
  String organizer;
  List<String> attendees;

  /// Unbekannte Zeilen (inkl. Erinnerungen, Teilnehmer) – bleiben beim Speichern erhalten.
  List<String> extra;

  CalEvent({
    String? uid,
    required this.calendarId,
    this.summary = '',
    this.location = '',
    this.description = '',
    required this.start,
    required this.end,
    this.allDay = false,
    this.rrule = '',
    List<DateTime>? exdates,
    this.recurrenceId,
    this.href,
    this.etag,
    this.organizer = '',
    List<String>? attendees,
    List<String>? extra,
  })  : uid = uid ?? '${newCalId()}@echowp-mail',
        exdates = exdates ?? [],
        attendees = attendees ?? [],
        extra = extra ?? [];

  bool get recurring => rrule.isNotEmpty && recurrenceId == null;
  String get title => summary.trim().isEmpty ? '(ohne Titel)' : summary.trim();

  CalEvent copy() => CalEvent.fromJson(toJson());

  Map<String, dynamic> toJson() => {
        'uid': uid,
        'cal': calendarId,
        's': summary,
        'l': location,
        'd': description,
        'st': start.toIso8601String(),
        'en': end.toIso8601String(),
        'ad': allDay,
        if (rrule.isNotEmpty) 'rr': rrule,
        if (exdates.isNotEmpty) 'ex': exdates.map((e) => e.toIso8601String()).toList(),
        if (recurrenceId != null) 'rid': recurrenceId!.toIso8601String(),
        if (href != null) 'href': href,
        if (etag != null) 'etag': etag,
        if (organizer.isNotEmpty) 'org': organizer,
        if (attendees.isNotEmpty) 'att': attendees,
        if (extra.isNotEmpty) 'x': extra,
      };

  factory CalEvent.fromJson(Map<String, dynamic> j) => CalEvent(
        uid: j['uid'] as String?,
        calendarId: j['cal'] as String? ?? '',
        summary: j['s'] as String? ?? '',
        location: j['l'] as String? ?? '',
        description: j['d'] as String? ?? '',
        start: DateTime.parse(j['st'] as String),
        end: DateTime.parse(j['en'] as String),
        allDay: j['ad'] as bool? ?? false,
        rrule: j['rr'] as String? ?? '',
        exdates: [for (final e in (j['ex'] as List? ?? const [])) DateTime.parse(e as String)],
        recurrenceId: DateTime.tryParse(j['rid'] as String? ?? ''),
        href: j['href'] as String?,
        etag: j['etag'] as String?,
        organizer: j['org'] as String? ?? '',
        attendees: (j['att'] as List? ?? const []).whereType<String>().toList(),
        extra: (j['x'] as List? ?? const []).whereType<String>().toList(),
      );
}

/// Ein einzelnes Auftreten (bei Serien eines von vielen).
class CalOccurrence {
  final CalEvent event;
  final DateTime start;
  final DateTime end;
  const CalOccurrence(this.event, this.start, this.end);

  /// Berührt dieser Termin den Tag [day]?
  bool onDay(DateTime day) {
    final d0 = DateTime(day.year, day.month, day.day);
    final d1 = DateTime(day.year, day.month, day.day + 1);
    if (start == end) return !start.isBefore(d0) && start.isBefore(d1);
    return start.isBefore(d1) && end.isAfter(d0);
  }
}

bool _sameMinute(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day && a.hour == b.hour && a.minute == b.minute;

/// Alle Auftreten der Termine im Zeitraum [from] bis [to].
List<CalOccurrence> expandEvents(Iterable<CalEvent> events, DateTime from, DateTime to) {
  final out = <CalOccurrence>[];
  final overrides = <String, List<DateTime>>{};
  for (final e in events) {
    if (e.recurrenceId != null) overrides.putIfAbsent('${e.calendarId}|${e.uid}', () => []).add(e.recurrenceId!);
  }
  for (final e in events) {
    final dur = e.end.difference(e.start);
    final rule = e.recurrenceId == null ? RecurrenceRule.parse(e.rrule) : null;
    if (rule == null) {
      if (e.start.isBefore(to) && (e.end.isAfter(from) || (e.end == e.start && !e.start.isBefore(from)))) {
        out.add(CalOccurrence(e, e.start, e.end));
      }
      continue;
    }
    final skip = [...e.exdates, ...?overrides['${e.calendarId}|${e.uid}']];
    for (final s in rule.starts(e.start, to)) {
      if (skip.any((x) => e.allDay ? (x.year == s.year && x.month == s.month && x.day == s.day) : _sameMinute(x, s))) {
        continue;
      }
      final end = e.allDay
          ? DateTime(s.year, s.month, s.day + e.end.difference(e.start).inDays.clamp(1, 3660))
          : s.add(dur);
      if (end.isAfter(from) || (end == s && !s.isBefore(from))) out.add(CalOccurrence(e, s, end));
    }
  }
  out.sort((a, b) {
    if (a.event.allDay != b.event.allDay && _sameDay(a.start, b.start)) return a.event.allDay ? -1 : 1;
    final c = a.start.compareTo(b.start);
    return c != 0 ? c : a.event.title.compareTo(b.event.title);
  });
  return out;
}

bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

// ---------------------------------------------------------------- iCalendar ↔ Termine

const _known = {
  'UID', 'SUMMARY', 'LOCATION', 'DESCRIPTION', 'DTSTART', 'DTEND', 'DURATION', 'RRULE', 'EXDATE', 'RECURRENCE-ID',
  'DTSTAMP', 'LAST-MODIFIED', 'CREATED',
};

/// Liest alle Termine einer iCalendar-Datei (mit Zeitzonen aus der Datei).
List<CalEvent> eventsFromIcs(String text, String calendarId, {String? href, String? etag}) {
  final roots = parseIcs(text);
  final zones = <String, IcsTimeZone>{};
  final vevents = <IcsComponent>[];
  void walk(IcsComponent c) {
    if (c.name == 'VTIMEZONE') {
      final z = IcsTimeZone.fromComponent(c);
      if (z.id.isNotEmpty) zones[z.id] = z;
    } else if (c.name == 'VEVENT') {
      vevents.add(c);
      return;
    }
    c.children.forEach(walk);
  }

  roots.forEach(walk);
  final out = <CalEvent>[];
  for (final v in vevents) {
    final st = parseIcsTime(v.prop('DTSTART'), zones);
    if (st == null) continue;
    final en = parseIcsTime(v.prop('DTEND'), zones);
    DateTime end;
    if (en != null) {
      end = en.local;
    } else {
      final dur = parseIcsDuration(v.prop('DURATION')?.value);
      end = dur != null
          ? (st.allDay ? DateTime(st.local.year, st.local.month, st.local.day + dur.inDays.clamp(1, 3660)) : st.local.add(dur))
          : (st.allDay ? DateTime(st.local.year, st.local.month, st.local.day + 1) : st.local);
    }
    if (st.allDay && !end.isAfter(st.local)) end = DateTime(st.local.year, st.local.month, st.local.day + 1);
    if (end.isBefore(st.local)) end = st.local;
    final ex = <DateTime>[
      for (final p in v.all('EXDATE'))
        for (final val in p.value.split(','))
          if (parseIcsTimeValue(val, p.param('VALUE'), p.param('TZID'), zones) case final t?) t.local
    ];
    String mail(String v) => v.replaceFirst(RegExp(r'^mailto:', caseSensitive: false), '').trim();
    final extra = <String>[
      for (final p in v.props)
        if (!_known.contains(p.name)) p.line,
      for (final c in v.children) ...c.lines,
    ];
    out.add(CalEvent(
      uid: v.prop('UID')?.value.trim().isNotEmpty == true ? v.prop('UID')!.value.trim() : null,
      calendarId: calendarId,
      summary: v.text('SUMMARY'),
      location: v.text('LOCATION'),
      description: v.text('DESCRIPTION'),
      start: st.local,
      end: end,
      allDay: st.allDay,
      rrule: v.prop('RRULE')?.value ?? '',
      exdates: ex,
      recurrenceId: parseIcsTime(v.prop('RECURRENCE-ID'), zones)?.local,
      href: href,
      etag: etag,
      organizer: mail(v.prop('ORGANIZER')?.value ?? ''),
      attendees: [for (final a in v.all('ATTENDEE')) mail(a.value)],
      extra: extra,
    ));
  }
  return out;
}

/// Methode der Einladung (REQUEST, CANCEL, REPLY …), falls angegeben.
String icsMethod(String text) {
  for (final r in parseIcs(text)) {
    final m = r.prop('METHOD')?.value.trim().toUpperCase();
    if (m != null && m.isNotEmpty) return m;
  }
  return '';
}

/// Schreibt Termine (gleiche UID: Serie + Ausnahmen) als iCalendar-Datei.
String eventsToIcs(List<CalEvent> events, {String? method, DateTime? now}) {
  final cet = deviceIsCet();
  var usesTz = false;
  String time(String name, DateTime t, bool allDay) {
    if (allDay) return '$name;VALUE=DATE:${icsDate(t)}';
    if (cet) {
      usesTz = true;
      return '$name;TZID=Europe/Berlin:${icsWall(t)}';
    }
    return '$name:${icsUtc(t)}';
  }

  final stamp = icsUtc(now ?? DateTime.now());
  final body = <String>[];
  for (final e in events) {
    body.add('BEGIN:VEVENT');
    body.add('UID:${e.uid}');
    body.add('DTSTAMP:$stamp');
    body.add(time('DTSTART', e.start, e.allDay));
    body.add(time('DTEND', e.end, e.allDay));
    if (e.recurrenceId != null) body.add(time('RECURRENCE-ID', e.recurrenceId!, e.allDay));
    if (e.summary.isNotEmpty) body.add('SUMMARY:${escapeText(e.summary)}');
    if (e.location.isNotEmpty) body.add('LOCATION:${escapeText(e.location)}');
    if (e.description.isNotEmpty) body.add('DESCRIPTION:${escapeText(e.description)}');
    if (e.rrule.isNotEmpty && e.recurrenceId == null) body.add('RRULE:${e.rrule}');
    for (final x in e.exdates) {
      body.add(time('EXDATE', x, e.allDay));
    }
    body.addAll(e.extra);
    body.add('END:VEVENT');
  }
  final lines = [
    'BEGIN:VCALENDAR',
    'VERSION:2.0',
    'PRODID:-//EchoWP//EchoWP-Mail//DE',
    'CALSCALE:GREGORIAN',
    if (method != null) 'METHOD:$method',
    if (usesTz) ...berlinVTimezone,
    ...body,
    'END:VCALENDAR',
  ];
  return '${lines.map(foldLine).join('\r\n')}\r\n';
}

/// Einfache Wiederholungen für die Auswahl beim Anlegen.
const simpleRepeats = <String, String>{
  '': 'Keine Wiederholung',
  'FREQ=DAILY': 'Täglich',
  'FREQ=WEEKLY': 'Wöchentlich',
  'FREQ=WEEKLY;INTERVAL=2': 'Alle 2 Wochen',
  'FREQ=MONTHLY': 'Monatlich',
  'FREQ=YEARLY': 'Jährlich',
};

String repeatLabel(String rrule) {
  if (rrule.isEmpty) return 'Keine Wiederholung';
  if (simpleRepeats.containsKey(rrule)) return simpleRepeats[rrule]!;
  return RecurrenceRule.parse(rrule)?.label ?? 'Eigene Wiederholung';
}
