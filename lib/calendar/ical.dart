import 'dart:convert';
import 'dart:math';

/// iCalendar (RFC 5545): Lesen, Schreiben, Zeitzonen und Wiederholungen – so viel,
/// wie ein Mail-Client für Termine aus CalDAV-Kalendern, Abos und Einladungen braucht.

// ---------------------------------------------------------------- Grundbausteine

class IcsProp {
  final String name;
  final Map<String, String> params;
  final String value;
  const IcsProp(this.name, this.params, this.value);

  String? param(String n) => params[n.toUpperCase()];

  /// Zeile ohne Faltung, z. B. `DTSTART;TZID=Europe/Berlin:20261201T100000`.
  String get line {
    final p = params.entries.map((e) => ';${e.key}=${_quoteParam(e.value)}').join();
    return '$name$p:$value';
  }

  static String _quoteParam(String v) => RegExp(r'[;:,]').hasMatch(v) ? '"${v.replaceAll('"', '')}"' : v;
}

class IcsComponent {
  final String name;
  final List<IcsProp> props = [];
  final List<IcsComponent> children = [];
  IcsComponent(this.name);

  IcsProp? prop(String n) {
    for (final p in props) {
      if (p.name == n) return p;
    }
    return null;
  }

  Iterable<IcsProp> all(String n) => props.where((p) => p.name == n);
  Iterable<IcsComponent> childrenNamed(String n) => children.where((c) => c.name == n);

  /// Text eines Feldes (Escapes aufgelöst).
  String text(String n) => unescapeText(prop(n)?.value ?? '');

  List<String> get lines => [
        'BEGIN:$name',
        for (final p in props) p.line,
        for (final c in children) ...c.lines,
        'END:$name',
      ];
}

String unescapeText(String v) {
  final b = StringBuffer();
  for (var i = 0; i < v.length; i++) {
    final c = v[i];
    if (c == r'\' && i + 1 < v.length) {
      final n = v[++i];
      b.write(switch (n) { 'n' || 'N' => '\n', _ => n });
    } else {
      b.write(c);
    }
  }
  return b.toString();
}

String escapeText(String v) => v
    .replaceAll(r'\', r'\\')
    .replaceAll(';', r'\;')
    .replaceAll(',', r'\,')
    .replaceAll('\r\n', '\n')
    .replaceAll('\n', r'\n');

/// Entfaltete Zeilen (RFC 5545 3.1).
List<String> unfoldLines(String text) {
  final out = <String>[];
  for (final raw in text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n')) {
    if ((raw.startsWith(' ') || raw.startsWith('\t')) && out.isNotEmpty) {
      out[out.length - 1] += raw.substring(1);
    } else if (raw.isNotEmpty) {
      out.add(raw);
    }
  }
  return out;
}

/// Faltet eine Zeile nach höchstens 75 Byte (UTF-8), ohne Zeichen zu zerteilen.
String foldLine(String line) {
  final b = StringBuffer();
  var bytes = 0;
  for (final r in line.runes) {
    final ch = String.fromCharCode(r);
    final n = utf8.encode(ch).length;
    if (bytes + n > 75) {
      b.write('\r\n ');
      bytes = 1;
    }
    b.write(ch);
    bytes += n;
  }
  return b.toString();
}

IcsProp? parsePropLine(String line) {
  // Name und Parameter bis zum ersten Doppelpunkt außerhalb von Anführungszeichen
  var inQuote = false;
  var colon = -1;
  for (var i = 0; i < line.length; i++) {
    final c = line[i];
    if (c == '"') inQuote = !inQuote;
    if (c == ':' && !inQuote) {
      colon = i;
      break;
    }
  }
  if (colon < 0) return null;
  final head = line.substring(0, colon);
  final value = line.substring(colon + 1);
  final parts = <String>[];
  var cur = StringBuffer();
  inQuote = false;
  for (var i = 0; i < head.length; i++) {
    final c = head[i];
    if (c == '"') {
      inQuote = !inQuote;
      continue;
    }
    if (c == ';' && !inQuote) {
      parts.add(cur.toString());
      cur = StringBuffer();
    } else {
      cur.write(c);
    }
  }
  parts.add(cur.toString());
  final params = <String, String>{};
  for (final p in parts.skip(1)) {
    final eq = p.indexOf('=');
    if (eq > 0) params[p.substring(0, eq).toUpperCase()] = p.substring(eq + 1);
  }
  return IcsProp(parts.first.toUpperCase(), params, value);
}

/// Liest alle Komponenten der obersten Ebene (meist ein VCALENDAR).
List<IcsComponent> parseIcs(String text) {
  final roots = <IcsComponent>[];
  final stack = <IcsComponent>[];
  for (final line in unfoldLines(text)) {
    final p = parsePropLine(line);
    if (p == null) continue;
    if (p.name == 'BEGIN') {
      final c = IcsComponent(p.value.trim().toUpperCase());
      if (stack.isEmpty) {
        roots.add(c);
      } else {
        stack.last.children.add(c);
      }
      stack.add(c);
    } else if (p.name == 'END') {
      if (stack.isNotEmpty) stack.removeLast();
    } else if (stack.isNotEmpty) {
      stack.last.props.add(p);
    }
  }
  return roots;
}

// ---------------------------------------------------------------- Zeitzonen

class _Observance {
  final DateTime start; // Ortszeit vor dem Wechsel (als UTC-Wert gespeichert)
  final Duration offsetFrom;
  final Duration offsetTo;
  final Map<String, String>? rule;
  final List<DateTime> rdates;
  _Observance(this.start, this.offsetFrom, this.offsetTo, this.rule, this.rdates);

  /// Wechselzeitpunkte (in UTC) im angegebenen Jahr.
  Iterable<DateTime> onsetsIn(int year) sync* {
    if (rule == null) {
      for (final d in [start, ...rdates]) {
        if (d.year == year) yield d.subtract(offsetFrom);
      }
      return;
    }
    if (year < start.year) return;
    final until = _parseUntil(rule!['UNTIL']);
    final months = (rule!['BYMONTH'] ?? '${start.month}').split(',').map(int.tryParse).whereType<int>();
    for (final m in months) {
      DateTime? day;
      final byday = rule!['BYDAY'];
      if (byday != null) {
        final bd = _ByDay.parse(byday.split(',').first);
        if (bd != null) day = bd.inMonth(year, m).firstOrNull;
      } else if (rule!['BYMONTHDAY'] != null) {
        final md = int.tryParse(rule!['BYMONTHDAY']!.split(',').first) ?? start.day;
        day = _monthDay(year, m, md);
      } else {
        day = DateTime.utc(year, m, start.day);
      }
      if (day == null) continue;
      final wall = DateTime.utc(day.year, day.month, day.day, start.hour, start.minute, start.second);
      final utc = wall.subtract(offsetFrom);
      if (until != null && utc.isAfter(until)) continue;
      yield utc;
    }
  }
}

DateTime? _parseUntil(String? v) {
  if (v == null) return null;
  final m = RegExp(r'^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})(\d{2})(Z)?)?$').firstMatch(v.trim());
  if (m == null) return null;
  return DateTime.utc(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!), int.parse(m[4] ?? '23'),
      int.parse(m[5] ?? '59'), int.parse(m[6] ?? '59'));
}

Duration? _parseOffset(String? v) {
  final m = RegExp(r'^([+-])(\d{2})(\d{2})(\d{2})?$').firstMatch((v ?? '').trim());
  if (m == null) return null;
  final d = Duration(hours: int.parse(m[2]!), minutes: int.parse(m[3]!), seconds: int.parse(m[4] ?? '0'));
  return m[1] == '-' ? -d : d;
}

Map<String, String> parseRuleParts(String rule) => {
      for (final part in rule.split(';'))
        if (part.contains('=')) part.substring(0, part.indexOf('=')).toUpperCase(): part.substring(part.indexOf('=') + 1)
    };

class IcsTimeZone {
  final String id;
  final List<_Observance> _obs;
  IcsTimeZone(this.id, this._obs);

  factory IcsTimeZone.fromComponent(IcsComponent c) {
    final obs = <_Observance>[];
    for (final o in c.children.where((x) => x.name == 'STANDARD' || x.name == 'DAYLIGHT')) {
      final start = _wall(o.prop('DTSTART')?.value) ?? DateTime.utc(1970);
      final from = _parseOffset(o.prop('TZOFFSETFROM')?.value);
      final to = _parseOffset(o.prop('TZOFFSETTO')?.value);
      if (to == null) continue;
      final rr = o.prop('RRULE')?.value;
      final rdates = [
        for (final p in o.all('RDATE'))
          for (final v in p.value.split(','))
            if (_wall(v) != null) _wall(v)!
      ];
      obs.add(_Observance(start, from ?? to, to, rr == null ? null : parseRuleParts(rr), rdates));
    }
    return IcsTimeZone(c.prop('TZID')?.value ?? '', obs);
  }

  /// Versatz zur UTC für einen Zeitpunkt in Ortszeit dieser Zone.
  Duration offsetAtWall(DateTime wall) {
    if (_obs.isEmpty) return Duration.zero;
    // Aus Sicht der Ortszeit: letzter Wechsel vor diesem Zeitpunkt (Näherung über UTC mit Standardversatz)
    DateTime? best;
    Duration offset = _obs.first.offsetFrom;
    final asUtc = DateTime.utc(wall.year, wall.month, wall.day, wall.hour, wall.minute, wall.second);
    for (final o in _obs) {
      for (final y in [wall.year - 1, wall.year]) {
        for (final onset in o.onsetsIn(y)) {
          final t = asUtc.subtract(o.offsetFrom);
          if (!onset.isAfter(t) && (best == null || onset.isAfter(best))) {
            best = onset;
            offset = o.offsetTo;
          }
        }
      }
    }
    if (best == null) {
      // Vor allen bekannten Wechseln: frühesten Eintrag nehmen
      final first = _obs.reduce((a, b) => a.start.isBefore(b.start) ? a : b);
      offset = first.offsetFrom;
    }
    return offset;
  }

  static DateTime? _wall(String? v) {
    final m = RegExp(r'^(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})').firstMatch((v ?? '').trim());
    if (m == null) return null;
    return DateTime.utc(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!), int.parse(m[4]!), int.parse(m[5]!),
        int.parse(m[6]!));
  }

  // Eingebaute Regeln für häufige Zonen (wenn die Datei kein VTIMEZONE mitliefert)
  static IcsTimeZone _rule(String id, int stdMin, int dstMin, String dstRule, String dstTime, String stdRule,
      String stdTime) {
    final std = Duration(minutes: stdMin), dst = Duration(minutes: dstMin);
    return IcsTimeZone(id, [
      _Observance(_wall('19700101T$dstTime')!, std, dst, parseRuleParts(dstRule), const []),
      _Observance(_wall('19700101T$stdTime')!, dst, std, parseRuleParts(stdRule), const []),
    ]);
  }

  static final cet = _rule('Europe/Berlin', 60, 120, 'FREQ=YEARLY;BYMONTH=3;BYDAY=-1SU', '020000',
      'FREQ=YEARLY;BYMONTH=10;BYDAY=-1SU', '030000');
  static final uk = _rule('Europe/London', 0, 60, 'FREQ=YEARLY;BYMONTH=3;BYDAY=-1SU', '010000',
      'FREQ=YEARLY;BYMONTH=10;BYDAY=-1SU', '020000');
  static final eet = _rule('Europe/Athens', 120, 180, 'FREQ=YEARLY;BYMONTH=3;BYDAY=-1SU', '030000',
      'FREQ=YEARLY;BYMONTH=10;BYDAY=-1SU', '040000');
  static final usEast = _rule('America/New_York', -300, -240, 'FREQ=YEARLY;BYMONTH=3;BYDAY=2SU', '020000',
      'FREQ=YEARLY;BYMONTH=11;BYDAY=1SU', '020000');
  static final utc = IcsTimeZone('UTC', []);

  static IcsTimeZone? builtin(String tzid) {
    final t = tzid.toLowerCase().replaceAll('"', '');
    if (t == 'utc' || t == 'gmt' || t.endsWith('/utc') || t == 'z' || t.contains('coordinated universal')) return utc;
    if (t.contains('london') || t.contains('dublin') || t.contains('lisbon') || t.contains('gmt standard')) return uk;
    if (t.contains('athens') || t.contains('helsinki') || t.contains('bucharest') || t.contains('kiev') ||
        t.contains('kyiv') || t.contains('e. europe') || t.contains('fle standard') || t.contains('gtb standard')) {
      return eet;
    }
    if (t.contains('new_york') || t.contains('eastern standard') || t.contains('us/eastern')) return usEast;
    const cetNames = [
      'berlin', 'vienna', 'zurich', 'paris', 'amsterdam', 'brussels', 'rome', 'madrid', 'prague', 'warsaw',
      'copenhagen', 'stockholm', 'oslo', 'budapest', 'luxembourg', 'busingen', 'w. europe', 'romance standard',
      'central europe', 'central european', 'mitteleurop', 'cet', 'cest'
    ];
    if (cetNames.any(t.contains)) return cet;
    return null;
  }
}

/// Ob die Gerätezeit der mitteleuropäischen Zeit entspricht (dann schreiben wir TZID=Europe/Berlin).
bool deviceIsCet([int? year]) {
  final y = year ?? DateTime.now().year;
  return DateTime(y, 1, 15).timeZoneOffset == const Duration(hours: 1) &&
      DateTime(y, 7, 15).timeZoneOffset == const Duration(hours: 2);
}

class IcsTime {
  final DateTime local;
  final bool allDay;
  const IcsTime(this.local, this.allDay);
}

/// Datum/Zeit eines Feldes in Gerätezeit. Ganztägige Daten als Mitternacht (Ortszeit).
IcsTime? parseIcsTime(IcsProp? p, Map<String, IcsTimeZone> zones) {
  if (p == null) return null;
  return parseIcsTimeValue(p.value, p.param('VALUE'), p.param('TZID'), zones);
}

IcsTime? parseIcsTimeValue(String value, String? valueType, String? tzid, Map<String, IcsTimeZone> zones) {
  final v = value.trim();
  final d = RegExp(r'^(\d{4})(\d{2})(\d{2})$').firstMatch(v);
  if (d != null || valueType?.toUpperCase() == 'DATE') {
    final m = d ?? RegExp(r'^(\d{4})(\d{2})(\d{2})').firstMatch(v);
    if (m == null) return null;
    return IcsTime(DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!)), true);
  }
  final m = RegExp(r'^(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})?(Z)?$').firstMatch(v);
  if (m == null) return null;
  final parts = [for (var i = 1; i <= 5; i++) int.parse(m[i]!)];
  final sec = int.parse(m[6] ?? '0');
  if (m[7] == 'Z') {
    return IcsTime(DateTime.utc(parts[0], parts[1], parts[2], parts[3], parts[4], sec).toLocal(), false);
  }
  if (tzid != null && tzid.isNotEmpty) {
    final zone = zones[tzid] ?? IcsTimeZone.builtin(tzid);
    if (zone != null) {
      final wall = DateTime.utc(parts[0], parts[1], parts[2], parts[3], parts[4], sec);
      return IcsTime(wall.subtract(zone.offsetAtWall(wall)).toLocal(), false);
    }
  }
  // Ohne bekannte Zone: „schwebende“ Zeit = Ortszeit des Geräts
  return IcsTime(DateTime(parts[0], parts[1], parts[2], parts[3], parts[4], sec), false);
}

Duration? parseIcsDuration(String? v) {
  final m = RegExp(r'^([+-])?P(?:(\d+)W)?(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$').firstMatch((v ?? '').trim());
  if (m == null) return null;
  int n(int i) => int.tryParse(m[i] ?? '') ?? 0;
  final d = Duration(days: n(2) * 7 + n(3), hours: n(4), minutes: n(5), seconds: n(6));
  return m[1] == '-' ? -d : d;
}

String _two(int n) => n.toString().padLeft(2, '0');
String icsDate(DateTime d) => '${d.year.toString().padLeft(4, '0')}${_two(d.month)}${_two(d.day)}';
String icsUtc(DateTime d) {
  final u = d.toUtc();
  return '${icsDate(u)}T${_two(u.hour)}${_two(u.minute)}${_two(u.second)}Z';
}

String icsWall(DateTime d) => '${icsDate(d)}T${_two(d.hour)}${_two(d.minute)}${_two(d.second)}';

const berlinVTimezone = [
  'BEGIN:VTIMEZONE',
  'TZID:Europe/Berlin',
  'BEGIN:DAYLIGHT',
  'TZOFFSETFROM:+0100',
  'TZOFFSETTO:+0200',
  'TZNAME:CEST',
  'DTSTART:19700329T020000',
  'RRULE:FREQ=YEARLY;BYMONTH=3;BYDAY=-1SU',
  'END:DAYLIGHT',
  'BEGIN:STANDARD',
  'TZOFFSETFROM:+0200',
  'TZOFFSETTO:+0100',
  'TZNAME:CET',
  'DTSTART:19701025T030000',
  'RRULE:FREQ=YEARLY;BYMONTH=10;BYDAY=-1SU',
  'END:STANDARD',
  'END:VTIMEZONE',
];

// ---------------------------------------------------------------- Wiederholungen

class _ByDay {
  final int weekday; // DateTime.monday … sunday
  final int? ordinal;
  const _ByDay(this.weekday, this.ordinal);

  static const _days = {'MO': 1, 'TU': 2, 'WE': 3, 'TH': 4, 'FR': 5, 'SA': 6, 'SU': 7};

  static _ByDay? parse(String s) {
    final m = RegExp(r'^([+-]?\d{1,2})?(MO|TU|WE|TH|FR|SA|SU)$').firstMatch(s.trim().toUpperCase());
    if (m == null) return null;
    return _ByDay(_days[m[2]]!, m[1] == null ? null : int.parse(m[1]!));
  }

  /// Passende Tage im Monat (UTC-Datum ohne Uhrzeit).
  List<DateTime> inMonth(int year, int month) {
    final last = DateTime.utc(year, month + 1, 0).day;
    final all = [
      for (var d = 1; d <= last; d++)
        if (DateTime.utc(year, month, d).weekday == weekday) DateTime.utc(year, month, d)
    ];
    if (ordinal == null) return all;
    final i = ordinal! > 0 ? ordinal! - 1 : all.length + ordinal!;
    return (i >= 0 && i < all.length) ? [all[i]] : const [];
  }
}

DateTime? _monthDay(int year, int month, int md) {
  final last = DateTime.utc(year, month + 1, 0).day;
  final d = md > 0 ? md : last + md + 1;
  if (d < 1 || d > last) return null;
  return DateTime.utc(year, month, d);
}

/// Wiederholungsregel (vereinfachte RRULE).
class RecurrenceRule {
  final String freq; // DAILY, WEEKLY, MONTHLY, YEARLY
  final int interval;
  final int? count;
  final DateTime? until; // Gerätezeit
  final List<_ByDay> byDay;
  final List<int> byMonthDay;
  final List<int> byMonth;

  RecurrenceRule._(this.freq, this.interval, this.count, this.until, this.byDay, this.byMonthDay, this.byMonth);

  static RecurrenceRule? parse(String rule, {Map<String, IcsTimeZone> zones = const {}}) {
    if (rule.trim().isEmpty) return null;
    final p = parseRuleParts(rule);
    final freq = (p['FREQ'] ?? '').toUpperCase();
    if (!const {'DAILY', 'WEEKLY', 'MONTHLY', 'YEARLY'}.contains(freq)) return null;
    DateTime? until;
    if (p['UNTIL'] != null) {
      final t = parseIcsTimeValue(p['UNTIL']!, null, null, zones);
      if (t != null) until = t.allDay ? DateTime(t.local.year, t.local.month, t.local.day, 23, 59, 59) : t.local;
    }
    List<int> ints(String? v) => (v ?? '').split(',').map((x) => int.tryParse(x.trim())).whereType<int>().toList();
    return RecurrenceRule._(
      freq,
      max(1, int.tryParse(p['INTERVAL'] ?? '1') ?? 1),
      int.tryParse(p['COUNT'] ?? ''),
      until,
      (p['BYDAY'] ?? '').split(',').map(_ByDay.parse).whereType<_ByDay>().toList(),
      ints(p['BYMONTHDAY']),
      ints(p['BYMONTH']),
    );
  }

  /// Beginnzeiten aller Termine ab [start] bis einschließlich [to] (Gerätezeit, Uhrzeit von [start]).
  Iterable<DateTime> starts(DateTime start, DateTime to, {int limit = 3000}) sync* {
    var emitted = 0;
    var guard = 0;
    DateTime at(DateTime day) => DateTime(day.year, day.month, day.day, start.hour, start.minute, start.second);
    bool done(DateTime t) => (until != null && t.isAfter(until!)) || t.isAfter(to);

    for (var period = 0; guard < 20000; period++) {
      guard++;
      final days = <DateTime>[];
      switch (freq) {
        case 'DAILY':
          days.add(DateTime(start.year, start.month, start.day + period * interval));
        case 'WEEKLY':
          final monday = DateTime(start.year, start.month, start.day - (start.weekday - 1) + period * 7 * interval);
          final wds = byDay.isEmpty ? [start.weekday] : (byDay.map((b) => b.weekday).toSet().toList()..sort());
          for (final wd in wds) {
            days.add(DateTime(monday.year, monday.month, monday.day + wd - 1));
          }
        case 'MONTHLY':
          final first = DateTime(start.year, start.month + period * interval, 1);
          days.addAll(_daysInMonth(first.year, first.month, start));
        case 'YEARLY':
          final y = start.year + period * interval;
          final months = byMonth.isEmpty ? [start.month] : byMonth;
          for (final m in months) {
            if (byDay.isEmpty && byMonthDay.isEmpty) {
              final d = _monthDay(y, m, start.day);
              if (d != null) days.add(d);
            } else {
              days.addAll(_daysInMonth(y, m, start));
            }
          }
      }
      days.sort();
      var allPast = days.isNotEmpty;
      for (final d in days) {
        final t = at(d);
        if (t.isBefore(start)) continue;
        if (done(t)) return;
        allPast = false;
        if (byMonth.isNotEmpty && freq != 'YEARLY' && !byMonth.contains(t.month)) continue;
        yield t;
        emitted++;
        if ((count != null && emitted >= count!) || emitted >= limit) return;
      }
      if (days.isEmpty) {
        // z. B. 31. in kurzen Monaten – weiterzählen, aber Ende prüfen
        final probe = DateTime(start.year, start.month + (freq == 'MONTHLY' ? period * interval : 0),
            start.day + (freq == 'DAILY' ? period * interval : 0));
        if (freq == 'YEARLY' && start.year + period * interval > to.year) return;
        if (done(probe)) return;
      }
      if (allPast && guard > 5000) return;
    }
  }

  List<DateTime> _daysInMonth(int y, int m, DateTime start) {
    final out = <DateTime>[];
    if (byDay.isNotEmpty) {
      for (final b in byDay) {
        out.addAll(b.inMonth(y, m).map((d) => DateTime(d.year, d.month, d.day)));
      }
      if (byMonthDay.isNotEmpty) {
        out.retainWhere((d) => byMonthDay.any((md) => _monthDay(y, m, md)?.day == d.day));
      }
    } else if (byMonthDay.isNotEmpty) {
      for (final md in byMonthDay) {
        final d = _monthDay(y, m, md);
        if (d != null) out.add(DateTime(d.year, d.month, d.day));
      }
    } else {
      final d = _monthDay(y, m, start.day);
      if (d != null) out.add(DateTime(d.year, d.month, d.day));
    }
    return out;
  }

  /// Kurze deutsche Beschreibung für die Anzeige.
  String get label {
    final every = interval == 1;
    return switch (freq) {
      'DAILY' => every ? 'Täglich' : 'Alle $interval Tage',
      'WEEKLY' => every ? 'Wöchentlich' : 'Alle $interval Wochen',
      'MONTHLY' => every ? 'Monatlich' : 'Alle $interval Monate',
      _ => every ? 'Jährlich' : 'Alle $interval Jahre',
    };
  }
}
