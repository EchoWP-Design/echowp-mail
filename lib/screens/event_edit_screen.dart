import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../calendar/calendar_models.dart';
import 'calendars_screen.dart';

/// Termin anlegen oder bearbeiten. Der Zielkalender wird aus den angehakten, beschreibbaren
/// Kalendern gewählt. [template]: Vorlage (z. B. aus einer Einladung in einer Mail).
class EventEditScreen extends StatefulWidget {
  final CalEvent? existing;
  final CalEvent? template;
  final DateTime? start;
  const EventEditScreen({super.key, this.existing, this.template, this.start});

  @override
  State<EventEditScreen> createState() => _EventEditScreenState();
}

class _EventEditScreenState extends State<EventEditScreen> {
  late final AppState _hold;
  final _title = TextEditingController();
  final _location = TextEditingController();
  final _description = TextEditingController();
  String? _calendarId;
  late DateTime _start;
  late DateTime _end;
  bool _allDay = false;
  String _rrule = '';
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _hold = context.read<AppState>()..holdView();
    final cal = _hold.calendar;
    final src = widget.existing ?? widget.template;
    if (src != null) {
      _title.text = src.summary;
      _location.text = src.location;
      _description.text = src.description;
      _start = src.start;
      _end = src.end;
      _allDay = src.allDay;
      _rrule = src.rrule;
      if (_allDay) _end = _end.subtract(const Duration(days: 1)); // Anzeige: letzter Tag inklusive
    } else {
      final s = widget.start ?? DateTime.now();
      _start = DateTime(s.year, s.month, s.day, s.hour, s.minute);
      _end = _start.add(const Duration(hours: 1));
    }
    final ex = widget.existing;
    if (ex != null && cal.source(ex.calendarId)?.writable == true) {
      _calendarId = ex.calendarId;
    } else {
      _calendarId = cal.defaultTarget?.id;
    }
  }

  @override
  void dispose() {
    _hold.releaseView();
    _title.dispose();
    _location.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _pickDate(bool start) async {
    final cur = start ? _start : _end;
    final d = await showDatePicker(
      context: context,
      initialDate: cur,
      firstDate: DateTime(1990),
      lastDate: DateTime(2100),
      helpText: start ? 'Beginn' : 'Ende',
      cancelText: 'Abbrechen',
      confirmText: 'OK',
    );
    if (d == null) return;
    setState(() {
      final dur = _end.difference(_start);
      if (start) {
        _start = DateTime(d.year, d.month, d.day, _start.hour, _start.minute);
        _end = _start.add(dur);
      } else {
        _end = DateTime(d.year, d.month, d.day, _end.hour, _end.minute);
        if (_end.isBefore(_start)) _start = _allDay ? _end : _end.subtract(const Duration(hours: 1));
      }
    });
  }

  Future<void> _pickTime(bool start) async {
    final cur = start ? _start : _end;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(cur),
      helpText: start ? 'Beginn' : 'Ende',
      cancelText: 'Abbrechen',
      confirmText: 'OK',
      builder: (ctx, child) => MediaQuery(data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (t == null) return;
    setState(() {
      final dur = _end.difference(_start);
      if (start) {
        _start = DateTime(_start.year, _start.month, _start.day, t.hour, t.minute);
        _end = _start.add(dur);
      } else {
        _end = DateTime(_end.year, _end.month, _end.day, t.hour, t.minute);
        if (!_end.isAfter(_start)) _end = DateTime(_end.year, _end.month, _end.day + 1, t.hour, t.minute);
      }
    });
  }

  Future<void> _save() async {
    final s = context.read<AppState>();
    final calId = _calendarId;
    if (calId == null) {
      s.toast('Bitte einen Kalender wählen.');
      return;
    }
    if (_title.text.trim().isEmpty) {
      s.toast('Bitte einen Titel eingeben.');
      return;
    }
    final DateTime start;
    final DateTime end;
    if (_allDay) {
      start = DateTime(_start.year, _start.month, _start.day);
      final last = DateTime(_end.year, _end.month, _end.day);
      end = DateTime(last.year, last.month, last.day + 1);
      if (!end.isAfter(start)) {
        s.toast('Das Ende liegt vor dem Beginn.');
        return;
      }
    } else {
      start = _start;
      end = _end;
      if (end.isBefore(start)) {
        s.toast('Das Ende liegt vor dem Beginn.');
        return;
      }
    }
    final base = widget.existing?.copy() ?? widget.template?.copy();
    final e = (base ?? CalEvent(calendarId: calId, start: start, end: end))
      ..calendarId = calId
      ..summary = _title.text.trim()
      ..location = _location.text.trim()
      ..description = _description.text.trim()
      ..start = start
      ..end = end
      ..allDay = _allDay
      ..rrule = _rrule;
    if (widget.existing == null) {
      // Neu (auch aus Einladung): nicht an eine fremde Serverdatei binden
      e.href = null;
      e.etag = null;
      final dup = (s.calendar.events[calId] ?? const <CalEvent>[]).any((x) => x.uid == e.uid);
      if (dup && widget.template != null) {
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Termin schon vorhanden'),
            content: const Text('Dieser Termin steht bereits in dem Kalender. Mit den neuen Angaben überschreiben?'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Überschreiben')),
            ],
          ),
        );
        if (ok != true) return;
        final old = s.calendar.events[calId]!.firstWhere((x) => x.uid == e.uid);
        e.href = old.href;
        e.etag = old.etag;
      }
    }
    setState(() => _saving = true);
    try {
      await s.calendar.saveEvent(e, previous: widget.existing);
      final name = s.calendar.source(calId)?.name ?? '';
      s.toast('Termin gespeichert in „$name“');
      if (mounted) Navigator.pop(context, true);
    } catch (err) {
      s.toast(AppState.errText(err));
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final targets = s.calendar.targets;
    if (_calendarId != null && !targets.any((t) => t.id == _calendarId)) _calendarId = targets.firstOrNull?.id;
    final dateFmt = DateFormat('EE, d. MMM yyyy', 'de_DE');
    final timeFmt = DateFormat('HH:mm', 'de_DE');
    final repeats = {...simpleRepeats, if (!simpleRepeats.containsKey(_rrule)) _rrule: repeatLabel(_rrule)};

    Widget when(String label, bool start) {
      final v = start ? _start : _end;
      return Row(children: [
        SizedBox(width: 56, child: Text(label)),
        Expanded(
          child: OutlinedButton(
            key: ValueKey(start ? 'event-start-date' : 'event-end-date'),
            onPressed: () => _pickDate(start),
            child: Text(dateFmt.format(v)),
          ),
        ),
        if (!_allDay) ...[
          const SizedBox(width: 8),
          OutlinedButton(
            key: ValueKey(start ? 'event-start-time' : 'event-end-time'),
            onPressed: () => _pickTime(start),
            child: Text(timeFmt.format(v)),
          ),
        ],
      ]);
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.existing == null ? 'Neuer Termin' : 'Termin bearbeiten'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(
              key: const ValueKey('event-save'),
              onPressed: _saving || targets.isEmpty ? null : _save,
              child: _saving
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Speichern'),
            ),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(padding: const EdgeInsets.all(16), children: [
            TextField(
              key: const ValueKey('event-title'),
              controller: _title,
              autofocus: widget.existing == null && widget.template == null,
              decoration: const InputDecoration(labelText: 'Titel', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 16),
            if (targets.isEmpty)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.info_outline),
                  title: const Text('Kein Kalender angehakt, in den geschrieben werden kann'),
                  subtitle: const Text('Unter „Kalender verwalten“ einen Kalender anhaken oder hinzufügen.'),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CalendarsScreen())),
                ),
              )
            else
              DropdownButtonFormField<String>(
                key: const ValueKey('event-calendar'),
                initialValue: _calendarId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Kalender', border: OutlineInputBorder()),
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
                onChanged: (v) => setState(() => _calendarId = v),
              ),
            const SizedBox(height: 8),
            SwitchListTile(
              key: const ValueKey('event-allday'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Ganztägig'),
              value: _allDay,
              onChanged: (v) => setState(() {
                _allDay = v;
                if (!v && !_end.isAfter(_start)) _end = _start.add(const Duration(hours: 1));
              }),
            ),
            when('Beginn', true),
            const SizedBox(height: 8),
            when('Ende', false),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              key: const ValueKey('event-repeat'),
              initialValue: _rrule,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Wiederholung', border: OutlineInputBorder()),
              items: [for (final r in repeats.entries) DropdownMenuItem(value: r.key, child: Text(r.value))],
              onChanged: (v) => setState(() => _rrule = v ?? ''),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('event-location'),
              controller: _location,
              decoration: const InputDecoration(labelText: 'Ort', border: OutlineInputBorder(), prefixIcon: Icon(Icons.place_outlined)),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('event-description'),
              controller: _description,
              minLines: 3,
              maxLines: 10,
              decoration: const InputDecoration(labelText: 'Beschreibung', border: OutlineInputBorder(), alignLabelWithHint: true),
            ),
          ]),
        ),
      ),
    );
  }
}
