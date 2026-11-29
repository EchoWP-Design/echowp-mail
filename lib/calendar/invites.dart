import 'dart:convert';

import 'package:enough_mail/enough_mail.dart' as em;

import 'calendar_models.dart';

/// Kalenderdaten (Einladungen, .ics-Anhänge) aus einer Mail.
List<String> calendarTextsOf(em.MimeMessage m) {
  final out = <String>[];
  for (final p in m.allPartsFlat) {
    final type = p.mediaType.text.toLowerCase();
    final name = (p.decodeFileName() ?? '').toLowerCase();
    final isCal = type.startsWith('text/calendar') || type == 'application/ics' || type == 'text/x-vcalendar' ||
        name.endsWith('.ics') || name.endsWith('.ifb');
    if (!isCal || p.parts?.isNotEmpty == true) continue;
    String? text;
    try {
      final bin = p.decodeContentBinary();
      text = bin == null ? p.decodeContentText() : utf8.decode(bin, allowMalformed: true);
    } catch (_) {
      try {
        text = p.decodeContentText();
      } catch (_) {}
    }
    if (text != null && text.contains('BEGIN:VCALENDAR') && !out.contains(text)) out.add(text);
  }
  return out;
}

/// Teilnahmestatus für Antworten auf Einladungen.
const inviteAnswers = <String, String>{
  'ACCEPTED': 'Zugesagt',
  'TENTATIVE': 'Vorläufig zugesagt',
  'DECLINED': 'Abgesagt',
};

/// Antwort (iTIP REPLY) auf eine Einladung für [attendee].
String buildInviteReply(CalEvent invite, String attendee, String partstat, {DateTime? now}) {
  final keep = <String>[];
  for (final l in invite.extra) {
    final u = l.toUpperCase();
    if (u.startsWith('ORGANIZER') || u.startsWith('SEQUENCE')) keep.add(l);
  }
  keep.add('ATTENDEE;PARTSTAT=$partstat:mailto:$attendee');
  final reply = invite.copy()
    ..rrule = invite.rrule
    ..description = ''
    ..extra = keep;
  return eventsToIcs([reply], method: 'REPLY', now: now);
}
