import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../calendar/calendar_models.dart';
import 'calendar_screen.dart';
import 'calendars_screen.dart';
import 'event_edit_screen.dart';

/// Termine aus einer .ics-Datei oder Mail übernehmen: ein Termin → Bearbeiten mit Kalenderauswahl,
/// mehrere → Zielkalender wählen und alle übernehmen. Liefert true, wenn gespeichert wurde.
Future<bool> importEvents(BuildContext context, AppState s, List<CalEvent> events) async {
  final masters = events.where((e) => e.recurrenceId == null).toList();
  if (events.isEmpty) {
    s.toast('Keine Termine gefunden.');
    return false;
  }
  if (masters.length == 1 && events.length == 1) {
    final r = await Navigator.push<bool>(
        context, MaterialPageRoute(builder: (_) => EventEditScreen(template: events.single)));
    return r == true;
  }
  final targets = s.calendar.targets;
  if (targets.isEmpty) {
    s.toast('Zuerst einen Kalender anhaken oder hinzufügen.');
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const CalendarsScreen()));
    return false;
  }
  var target = s.calendar.defaultTarget!.id;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setD) => AlertDialog(
        title: Text('${masters.length} Termine übernehmen'),
        content: SizedBox(
          width: 420,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<String>(
              key: const ValueKey('import-calendar'),
              initialValue: target,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'In Kalender'),
              items: [
                for (final t in targets)
                  DropdownMenuItem(
                    value: t.id,
                    child: Row(children: [
                      CircleAvatar(radius: 7, backgroundColor: Color(t.color)),
                      const SizedBox(width: 10),
                      Expanded(child: Text(t.name, overflow: TextOverflow.ellipsis)),
                    ]),
                  ),
              ],
              onChanged: (v) => setD(() => target = v ?? target),
            ),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: ListView(shrinkWrap: true, children: [
                for (final e in masters.take(50))
                  ListTile(
                    dense: true,
                    title: Text(e.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                        '${DateFormat('d.M.yyyy', 'de_DE').format(e.start)} · ${occurrenceTime(CalOccurrence(e, e.start, e.end))}'),
                  ),
                if (masters.length > 50) Text('… und ${masters.length - 50} weitere'),
              ]),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
          FilledButton(key: const ValueKey('import-go'), onPressed: () => Navigator.pop(ctx, true), child: const Text('Übernehmen')),
        ],
      ),
    ),
  );
  if (ok != true) return false;
  var n = 0;
  try {
    // Serien zuerst, dann geänderte Einzeltermine
    for (final e in [...masters, ...events.where((e) => e.recurrenceId != null)]) {
      final c = e.copy()
        ..calendarId = target
        ..href = null
        ..etag = null;
      final existing = (s.calendar.events[target] ?? const <CalEvent>[]).where((x) => x.uid == c.uid).firstOrNull;
      if (existing != null) {
        c.href = existing.href;
        c.etag = existing.etag;
      }
      await s.calendar.saveEvent(c);
      n++;
    }
    s.toast('$n Termine übernommen');
  } catch (e) {
    s.toast('$n übernommen, dann Fehler: ${AppState.errText(e)}');
  }
  return n > 0;
}
