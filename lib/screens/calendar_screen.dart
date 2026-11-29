import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../calendar/calendar_models.dart';
import '../widgets/common.dart';
import 'calendars_screen.dart';
import 'event_edit_screen.dart';

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// Kalenderansicht: Monat mit Tagesliste oder fortlaufende Terminliste.
/// Links (breites Fenster) bzw. über das Symbol oben: Kalender an-/abwählen.
class CalendarScreen extends StatefulWidget {
  const CalendarScreen({super.key});

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> {
  late DateTime _month;
  late DateTime _selected;
  bool _list = false;

  @override
  void initState() {
    super.initState();
    _selected = _day(DateTime.now());
    _month = DateTime(_selected.year, _selected.month);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<AppState>().calendar.syncAll();
    });
  }

  void _goMonth(int delta) => setState(() {
        _month = DateTime(_month.year, _month.month + delta);
        _selected = _month.year == DateTime.now().year && _month.month == DateTime.now().month
            ? _day(DateTime.now())
            : _month;
      });

  void _today() => setState(() {
        _selected = _day(DateTime.now());
        _month = DateTime(_selected.year, _selected.month);
      });

  Future<void> _newEvent() async {
    final now = DateTime.now();
    final start = _selected == _day(now)
        ? DateTime(now.year, now.month, now.day, now.hour + 1)
        : DateTime(_selected.year, _selected.month, _selected.day, 9);
    await Navigator.push(context, MaterialPageRoute(builder: (_) => EventEditScreen(start: start)));
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final cal = s.calendar;
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final busy = cal.syncing.isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: Text(_list ? 'Termine' : DateFormat('MMMM yyyy', 'de_DE').format(_month)),
        actions: [
          if (!_list) ...[
            IconButton(tooltip: 'Vorheriger Monat', icon: const Icon(Icons.chevron_left), onPressed: () => _goMonth(-1)),
            IconButton(tooltip: 'Nächster Monat', icon: const Icon(Icons.chevron_right), onPressed: () => _goMonth(1)),
          ],
          IconButton(tooltip: 'Heute', icon: const Icon(Icons.today), onPressed: _today),
          IconButton(
            key: const ValueKey('calendar-view-toggle'),
            tooltip: _list ? 'Monatsansicht' : 'Listenansicht',
            icon: Icon(_list ? Icons.calendar_view_month : Icons.view_agenda_outlined),
            onPressed: () => setState(() => _list = !_list),
          ),
          busy
              ? const Padding(
                  padding: EdgeInsets.all(14),
                  child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)))
              : IconButton(tooltip: 'Aktualisieren', icon: const Icon(Icons.sync), onPressed: cal.syncAll),
          if (!wide)
            IconButton(
              key: const ValueKey('calendar-choose'),
              tooltip: 'Kalender auswählen',
              icon: const Icon(Icons.checklist),
              onPressed: () => showModalBottomSheet(
                context: context,
                showDragHandle: true,
                builder: (_) => const SafeArea(child: SingleChildScrollView(child: CalendarToggleList())),
              ),
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('calendar-new-event'),
        onPressed: _newEvent,
        icon: const Icon(Icons.add),
        label: const Text('Termin'),
      ),
      body: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (wide) ...[
          const SizedBox(width: 280, child: SingleChildScrollView(child: CalendarToggleList())),
          const VerticalDivider(width: 1),
        ],
        Expanded(child: _list ? _agenda(s) : _monthView(s, wide)),
      ]),
    );
  }

  Widget _monthView(AppState s, bool wide) {
    final first = DateTime(_month.year, _month.month, 1);
    final gridStart = DateTime(first.year, first.month, first.day - (first.weekday - 1));
    final gridEnd = DateTime(gridStart.year, gridStart.month, gridStart.day + 42);
    final occ = s.calendar.occurrences(gridStart, gridEnd);
    final byDay = <DateTime, List<CalOccurrence>>{};
    for (var i = 0; i < 42; i++) {
      final d = DateTime(gridStart.year, gridStart.month, gridStart.day + i);
      byDay[d] = occ.where((o) => o.onDay(d)).toList();
    }
    final grid = _MonthGrid(
      month: _month,
      gridStart: gridStart,
      byDay: byDay,
      selected: _selected,
      showTitles: wide,
      colorOf: (o) => Color(s.calendar.source(o.event.calendarId)?.color ?? 0xFF1E88E5),
      onSelect: (d) => setState(() {
        _selected = d;
        if (d.month != _month.month) _month = DateTime(d.year, d.month);
      }),
    );
    final dayList = _DayList(day: _selected, items: byDay[_selected] ?? const []);
    if (wide) {
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(flex: 3, child: Padding(padding: const EdgeInsets.all(8), child: grid)),
        const VerticalDivider(width: 1),
        SizedBox(width: 320, child: dayList),
      ]);
    }
    return Column(children: [
      Padding(padding: const EdgeInsets.fromLTRB(4, 4, 4, 0), child: AspectRatio(aspectRatio: 7 / 6.4, child: grid)),
      const Divider(height: 1),
      Expanded(child: dayList),
    ]);
  }

  Widget _agenda(AppState s) {
    final from = _day(DateTime.now());
    final occ = s.calendar.occurrences(from, from.add(const Duration(days: 120)));
    if (occ.isEmpty) {
      return const Center(child: Text('Keine Termine in den nächsten vier Monaten'));
    }
    final rows = <Widget>[];
    DateTime? last;
    for (final o in occ) {
      final d = _day(o.start.isBefore(from) ? from : o.start);
      if (d != last) {
        rows.add(Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text(_dayTitle(d), style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Theme.of(context).colorScheme.primary)),
        ));
        last = d;
      }
      rows.add(EventTile(o: o));
    }
    return ListView(padding: const EdgeInsets.only(bottom: 88), children: rows);
  }
}

String _dayTitle(DateTime d) {
  final today = _day(DateTime.now());
  final diff = _day(d).difference(today).inDays;
  final base = DateFormat('EEEE, d. MMMM yyyy', 'de_DE').format(d);
  return switch (diff) { 0 => 'Heute – $base', 1 => 'Morgen – $base', _ => base };
}

/// Zeitangabe eines Termins für Listen.
String occurrenceTime(CalOccurrence o, {DateTime? day}) {
  final e = o.event;
  final t = DateFormat('HH:mm', 'de_DE');
  if (e.allDay) {
    final days = o.end.difference(o.start).inDays;
    if (days <= 1) return 'Ganztägig';
    return 'Ganztägig bis ${DateFormat('d.M.', 'de_DE').format(o.end.subtract(const Duration(days: 1)))}';
  }
  final sameDay = _day(o.start) == _day(o.end) || o.end == _day(o.end) && _day(o.start) == _day(o.end.subtract(const Duration(minutes: 1)));
  if (sameDay) return o.start == o.end ? t.format(o.start) : '${t.format(o.start)} – ${t.format(o.end)}';
  final dt = DateFormat('d.M. HH:mm', 'de_DE');
  return '${dt.format(o.start)} – ${dt.format(o.end)}';
}

class _MonthGrid extends StatelessWidget {
  final DateTime month;
  final DateTime gridStart;
  final Map<DateTime, List<CalOccurrence>> byDay;
  final DateTime selected;
  final bool showTitles;
  final Color Function(CalOccurrence) colorOf;
  final void Function(DateTime) onSelect;
  const _MonthGrid({
    required this.month,
    required this.gridStart,
    required this.byDay,
    required this.selected,
    required this.showTitles,
    required this.colorOf,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final today = _day(DateTime.now());
    const names = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];
    return Column(children: [
      Row(children: [
        for (final n in names)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(n, textAlign: TextAlign.center, style: theme.textTheme.labelMedium),
            ),
          ),
      ]),
      Expanded(
        child: Column(children: [
          for (var w = 0; w < 6; w++)
            Expanded(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (var i = 0; i < 7; i++)
                  Expanded(child: _cell(context, DateTime(gridStart.year, gridStart.month, gridStart.day + w * 7 + i), today, cs, theme)),
              ]),
            ),
        ]),
      ),
    ]);
  }

  Widget _cell(BuildContext context, DateTime d, DateTime today, ColorScheme cs, ThemeData theme) {
    final items = byDay[d] ?? const <CalOccurrence>[];
    final inMonth = d.month == month.month;
    final isSel = d == selected;
    final isToday = d == today;
    return InkWell(
      key: ValueKey('cal-day-${d.year}-${d.month}-${d.day}'),
      onTap: () => onSelect(d),
      child: Container(
        margin: const EdgeInsets.all(1),
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: isSel ? cs.primaryContainer.withValues(alpha: 0.6) : null,
          border: Border.all(color: theme.dividerColor.withValues(alpha: 0.3)),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: isToday ? BoxDecoration(color: cs.primary, borderRadius: BorderRadius.circular(10)) : null,
              child: Text('${d.day}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: isToday ? FontWeight.bold : null,
                    color: isToday ? cs.onPrimary : (inMonth ? null : theme.disabledColor),
                  )),
            ),
          ),
          if (showTitles)
            for (final o in items.take(3))
              Container(
                margin: const EdgeInsets.only(top: 2),
                padding: const EdgeInsets.symmetric(horizontal: 3),
                decoration: BoxDecoration(color: colorOf(o), borderRadius: BorderRadius.circular(3)),
                child: Text(
                  o.event.allDay ? o.event.title : '${DateFormat('HH:mm').format(o.start)} ${o.event.title}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: onColor(colorOf(o))),
                ),
              )
          else if (items.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Wrap(alignment: WrapAlignment.center, spacing: 2, runSpacing: 2, children: [
                for (final o in items.take(4))
                  Container(width: 6, height: 6, decoration: BoxDecoration(color: colorOf(o), shape: BoxShape.circle)),
              ]),
            ),
          if (showTitles && items.length > 3)
            Text('+${items.length - 3}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 11)),
        ]),
      ),
    );
  }
}

class _DayList extends StatelessWidget {
  final DateTime day;
  final List<CalOccurrence> items;
  const _DayList({required this.day, required this.items});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(padding: const EdgeInsets.only(bottom: 88), children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Text(_dayTitle(day), style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary)),
      ),
      if (items.isEmpty)
        const Padding(padding: EdgeInsets.all(16), child: Text('Keine Termine'))
      else
        for (final o in items) EventTile(o: o),
    ]);
  }
}

/// Termin in einer Liste (Farbe des Kalenders, Zeit, Ort).
class EventTile extends StatelessWidget {
  final CalOccurrence o;
  const EventTile({super.key, required this.o});

  @override
  Widget build(BuildContext context) {
    final s = context.read<AppState>();
    final src = s.calendar.source(o.event.calendarId);
    final color = Color(src?.color ?? 0xFF1E88E5);
    final sub = [occurrenceTime(o), if (o.event.location.isNotEmpty) o.event.location, if (src != null) src.name].join(' · ');
    return ListTile(
      leading: Container(width: 6, height: 36, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
      minLeadingWidth: 6,
      title: Text(o.event.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: o.event.rrule.isNotEmpty ? const Icon(Icons.repeat, size: 18) : null,
      onTap: () => showEventDetails(context, o),
    );
  }
}

/// Details eines Termins mit Bearbeiten/Löschen (wenn der Kalender beschreibbar ist).
Future<void> showEventDetails(BuildContext context, CalOccurrence o) async {
  final s = context.read<AppState>();
  final e = o.event;
  final src = s.calendar.source(e.calendarId);
  final writable = src?.writable ?? false;
  final theme = Theme.of(context);
  final action = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(e.title, style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          Text('${DateFormat('EEEE, d. MMMM yyyy', 'de_DE').format(o.start)} · ${occurrenceTime(o)}'),
          if (e.rrule.isNotEmpty) Text(repeatLabel(e.rrule)),
          if (src != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(children: [
                CircleAvatar(radius: 6, backgroundColor: Color(src.color)),
                const SizedBox(width: 8),
                Expanded(child: Text(src.name)),
              ]),
            ),
          if (e.location.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(children: [const Icon(Icons.place_outlined, size: 18), const SizedBox(width: 6), Expanded(child: SelectableText(e.location))]),
          ],
          if (e.organizer.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('Organisiert von ${e.organizer}', style: theme.textTheme.bodySmall),
          ],
          if (e.attendees.isNotEmpty)
            Text('Teilnehmer: ${e.attendees.join(', ')}', style: theme.textTheme.bodySmall),
          if (e.description.isNotEmpty) ...[
            const SizedBox(height: 12),
            SelectableText(e.description),
          ],
          const SizedBox(height: 16),
          if (!writable)
            Text('Dieser Kalender kann nur gelesen werden.', style: theme.textTheme.bodySmall)
          else
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              TextButton.icon(
                key: const ValueKey('event-delete'),
                icon: const Icon(Icons.delete_outline),
                label: const Text('Löschen'),
                onPressed: () => Navigator.pop(ctx, 'delete'),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                key: const ValueKey('event-edit'),
                icon: const Icon(Icons.edit),
                label: const Text('Bearbeiten'),
                onPressed: () => Navigator.pop(ctx, 'edit'),
              ),
            ]),
        ]),
      ),
    ),
  );
  if (!context.mounted) return;
  if (action == 'edit') {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => EventEditScreen(existing: e)));
  } else if (action == 'delete') {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Termin löschen?'),
        content: Text(e.rrule.isNotEmpty ? '„${e.title}“ – die ganze Serie wird gelöscht.' : '„${e.title}“'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
          FilledButton(key: const ValueKey('event-delete-confirm'), onPressed: () => Navigator.pop(ctx, true), child: const Text('Löschen')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await s.calendar.deleteEvent(e);
      s.toast('Termin gelöscht');
    } catch (err) {
      s.toast(AppState.errText(err));
    }
  }
}

/// Liste der Kalender mit Häkchen – nur angehakte Kalender werden angezeigt und abgeglichen.
class CalendarToggleList extends StatelessWidget {
  const CalendarToggleList({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final cal = s.calendar;
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Text('Kalender', style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary)),
      ),
      for (final src in cal.sources)
        CheckboxListTile(
          key: ValueKey('cal-toggle-${src.id}'),
          dense: true,
          controlAffinity: ListTileControlAffinity.leading,
          activeColor: Color(src.color),
          side: BorderSide(color: Color(src.color), width: 2),
          value: src.enabled,
          title: Text(src.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: src.error != null
              ? Text(src.error!, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: theme.colorScheme.error))
              : null,
          secondary: cal.syncing.contains(src.id)
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : (src.readOnly || src.kind == CalKind.ics ? const Icon(Icons.lock_outline, size: 16) : null),
          onChanged: (v) => cal.setEnabled(src.id, v ?? false),
        ),
      ListTile(
        key: const ValueKey('calendar-manage'),
        leading: const Icon(Icons.edit_calendar_outlined),
        title: const Text('Kalender verwalten / hinzufügen'),
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CalendarsScreen())),
      ),
    ]);
  }
}
