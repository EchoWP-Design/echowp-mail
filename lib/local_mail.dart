import 'dart:convert';
import 'dart:typed_data';

import 'package:enough_mail/enough_mail.dart' as em;

import 'calendar/ical.dart';
import 'contacts.dart';
import 'msg_reader.dart';

/// Eine Mail aus einer Datei (.eml, .msg, .mbox) – zum Anzeigen, Antworten oder Einsortieren.
class LocalMail {
  final String subject;
  final String fromName;
  final String fromEmail;
  final String to;
  final String cc;
  final DateTime? date;
  final String text;
  final String? html;
  final List<(String, Uint8List)> attachments;

  /// Original (RFC 822) – fehlt bei Outlook-Dateien, dann wird beim Einsortieren neu gebaut.
  final Uint8List? raw;

  /// Kalenderdaten aus der Mail (Einladungen).
  final List<String> calendars;

  const LocalMail({
    required this.subject,
    required this.fromName,
    required this.fromEmail,
    required this.to,
    required this.cc,
    required this.date,
    required this.text,
    required this.html,
    required this.attachments,
    this.raw,
    this.calendars = const [],
  });

  String get sender => fromName.isNotEmpty ? fromName : (fromEmail.isNotEmpty ? fromEmail : '(unbekannt)');
  String get title => subject.trim().isEmpty ? '(kein Betreff)' : subject.trim();

  factory LocalMail.fromMime(em.MimeMessage m, {Uint8List? raw, List<String> calendars = const []}) {
    String fmt(List<em.MailAddress>? l) => (l ?? const [])
        .map((a) => (a.personalName?.isNotEmpty ?? false) ? '${a.personalName} <${a.email}>' : a.email)
        .join(', ');
    String? html;
    var text = '';
    try {
      html = m.decodeTextHtmlPart();
    } catch (_) {}
    try {
      text = m.decodeTextPlainPart() ?? '';
    } catch (_) {}
    if (text.isEmpty && html != null) {
      text = html.replaceAll(RegExp(r'<[^>]*>'), ' ').replaceAll(RegExp(r'[ \t]+'), ' ').trim();
    }
    final atts = <(String, Uint8List)>[];
    try {
      for (final info in m.findContentInfo(disposition: em.ContentDisposition.attachment)) {
        final part = m.getPart(info.fetchId);
        final bytes = part?.decodeContentBinary();
        if (bytes != null) atts.add((info.fileName ?? 'Anhang', bytes));
      }
    } catch (_) {}
    final from = m.from?.firstOrNull;
    return LocalMail(
      subject: m.decodeSubject() ?? '',
      fromName: from?.personalName ?? '',
      fromEmail: from?.email ?? '',
      to: fmt(m.to),
      cc: fmt(m.cc),
      date: m.decodeDate(),
      text: text,
      html: html,
      attachments: atts,
      raw: raw,
      calendars: calendars,
    );
  }

  factory LocalMail.fromMsg(MsgFile f) => LocalMail(
        subject: f.subject,
        fromName: f.fromName,
        fromEmail: f.fromEmail,
        to: f.to,
        cc: f.cc,
        date: f.date,
        text: f.text,
        html: f.html,
        attachments: f.attachments,
        calendars: [
          for (final (n, b) in f.attachments)
            if (n.toLowerCase().endsWith('.ics')) utf8.decode(b, allowMalformed: true)
        ],
      );

  /// Nachricht zum Ablegen in einem IMAP-Ordner.
  em.MimeMessage toMime() {
    if (raw != null) return em.MimeMessage.parseFromData(raw!);
    final b = attachments.isEmpty && html == null
        ? em.MessageBuilder()
        : (attachments.isEmpty
            ? em.MessageBuilder.prepareMessageWithMediaType(em.MediaSubtype.multipartAlternative)
            : em.MessageBuilder.prepareMultipartMixedMessage());
    if (fromEmail.isNotEmpty) b.from = [em.MailAddress(fromName.isEmpty ? null : fromName, fromEmail)];
    final toList = _addresses(to);
    if (toList.isNotEmpty) b.to = toList;
    final ccList = _addresses(cc);
    if (ccList.isNotEmpty) b.cc = ccList;
    b.subject = subject.replaceAll(RegExp(r'[\r\n]+'), ' ');
    if (date != null) b.date = date!;
    if (html == null) {
      b.addTextPlain(text);
    } else {
      final alt = attachments.isEmpty ? b : b.addPart(mediaSubtype: em.MediaSubtype.multipartAlternative);
      alt.addTextPlain(text);
      alt.addTextHtml(html!);
    }
    for (final (name, bytes) in attachments) {
      b.addBinary(bytes, em.MediaType.guessFromFileName(name), filename: name);
    }
    return b.buildMimeMessage();
  }

  static List<em.MailAddress> _addresses(String s) {
    final out = <em.MailAddress>[];
    for (final part in s.split(RegExp(r'[;,]'))) {
      final m = RegExp(r'([^\s<>"]+@[^\s<>"]+)').firstMatch(part);
      if (m == null) continue;
      final name = part.replaceAll(m[1]!, '').replaceAll(RegExp(r'[<>"]'), '').trim();
      out.add(em.MailAddress(name.isEmpty ? null : name, m[1]!));
    }
    return out;
  }
}

/// Liest .eml, .msg oder .mbox (anhand des Inhalts, nicht nur der Endung).
List<LocalMail> parseMailFile(String name, Uint8List bytes) {
  if (MsgFile.looksLikeMsg(bytes)) return [LocalMail.fromMsg(MsgFile.parse(bytes))];
  final lower = name.toLowerCase();
  final head = latin1.decode(bytes.sublist(0, bytes.length < 5 ? bytes.length : 5), allowInvalid: true);
  if (lower.endsWith('.mbox') || lower.endsWith('.mbx') || head == 'From ') {
    return [for (final m in splitMbox(bytes)) _fromBytes(m)];
  }
  return [_fromBytes(bytes)];
}

LocalMail _fromBytes(Uint8List b) {
  final m = em.MimeMessage.parseFromData(b);
  List<String> cals = const [];
  try {
    cals = [
      for (final p in m.allPartsFlat)
        if (p.mediaType.text.toLowerCase().startsWith('text/calendar') ||
            (p.decodeFileName() ?? '').toLowerCase().endsWith('.ics'))
          if (p.decodeContentText() case final t? when t.contains('BEGIN:VCALENDAR')) t
    ];
  } catch (_) {}
  return LocalMail.fromMime(m, raw: b, calendars: cals);
}

/// Teilt eine mbox-Datei (Thunderbird/Betterbird-Export) in einzelne Nachrichten.
List<Uint8List> splitMbox(Uint8List bytes) {
  final out = <Uint8List>[];
  final starts = <int>[];
  bool fromAt(int i) =>
      i + 5 <= bytes.length && bytes[i] == 0x46 && bytes[i + 1] == 0x72 && bytes[i + 2] == 0x6F && bytes[i + 3] == 0x6D && bytes[i + 4] == 0x20;
  if (fromAt(0)) starts.add(0);
  for (var i = 1; i < bytes.length; i++) {
    if (bytes[i - 1] == 0x0A && fromAt(i)) starts.add(i);
  }
  if (starts.isEmpty) return [bytes];
  for (var k = 0; k < starts.length; k++) {
    final s = starts[k];
    final e = k + 1 < starts.length ? starts[k + 1] : bytes.length;
    var bodyStart = s;
    while (bodyStart < e && bytes[bodyStart] != 0x0A) {
      bodyStart++;
    }
    bodyStart++;
    if (bodyStart >= e) continue;
    // „>From “ am Zeilenanfang wieder zurückverwandeln (mboxrd)
    final text = latin1.decode(bytes.sublist(bodyStart, e));
    final fixed = text.replaceAllMapped(RegExp(r'^>(>*From )', multiLine: true), (m) => m[1]!);
    out.add(Uint8List.fromList(latin1.encode(fixed.replaceAll('\r\n', '\n').replaceAll('\n', '\r\n'))));
  }
  return out;
}

/// Kontakte aus einer vCard-Datei (.vcf, auch mehrere Karten, vCard 2.1–4.0).
List<Contact> parseVcf(String text) {
  final out = <Contact>[];
  Contact? cur;
  for (final rawLine in _unfoldVcf(text)) {
    final p = parsePropLine(rawLine);
    if (p == null) continue;
    final name = p.name.contains('.') ? p.name.substring(p.name.indexOf('.') + 1) : p.name;
    if (name == 'BEGIN' && p.value.toUpperCase() == 'VCARD') {
      cur = Contact();
      continue;
    }
    if (name == 'END' && p.value.toUpperCase() == 'VCARD') {
      if (cur != null && (cur.label != '(ohne Namen)')) out.add(cur);
      cur = null;
      continue;
    }
    if (cur == null) continue;
    var value = p.value;
    if ((p.param('ENCODING') ?? '').toUpperCase() == 'QUOTED-PRINTABLE') {
      value = _qp(value, p.param('CHARSET'));
    }
    String v() => unescapeText(value).trim();
    final types = '${p.param('TYPE') ?? ''} ${p.params.keys.join(' ')}'.toUpperCase();
    switch (name) {
      case 'FN':
        cur.name = v();
      case 'N':
        if (cur.name.isEmpty) {
          final parts = value.split(';').map((x) => unescapeText(x).trim()).toList();
          cur.name = [if (parts.length > 1) parts[1], if (parts.length > 2) parts[2], parts[0]]
              .where((x) => x.isNotEmpty)
              .join(' ');
        }
      case 'ORG':
        cur.company = value.split(';').map((x) => unescapeText(x).trim()).where((x) => x.isNotEmpty).join(', ');
      case 'EMAIL':
        final e = v().replaceFirst(RegExp(r'^mailto:', caseSensitive: false), '');
        if (e.contains('@') && !cur.hasEmail(e)) cur.emails.add(e);
      case 'TEL':
        final t = v().replaceFirst(RegExp(r'^tel:', caseSensitive: false), '');
        if (types.contains('CELL') && cur.mobile.isEmpty) {
          cur.mobile = t;
        } else if (cur.phone.isEmpty) {
          cur.phone = t;
        } else if (cur.mobile.isEmpty) {
          cur.mobile = t;
        }
      case 'ADR':
        if (cur.address.isEmpty) {
          final a = value.split(';').map((x) => unescapeText(x).trim()).toList();
          String at(int i) => i < a.length ? a[i] : '';
          final cityLine = [at(5), at(3)].where((x) => x.isNotEmpty).join(' ');
          cur.address = [at(2), cityLine, at(4), at(6)].where((x) => x.isNotEmpty).join('\n');
        }
      case 'BDAY':
        final m = RegExp(r'^(\d{4})-?(\d{2})-?(\d{2})').firstMatch(v());
        cur.birthday = m == null ? v() : '${m[3]}.${m[2]}.${m[1]}';
      case 'NOTE':
        cur.notes = v();
    }
  }
  return out;
}

List<String> _unfoldVcf(String text) {
  // vCard 2.1: Quoted-Printable-Zeilen enden mit „=“ als weiche Umbrüche
  final lines = unfoldLines(text);
  final out = <String>[];
  for (final l in lines) {
    if (out.isNotEmpty && out.last.toUpperCase().contains('QUOTED-PRINTABLE') && out.last.endsWith('=')) {
      out[out.length - 1] = out.last.substring(0, out.last.length - 1) + l;
    } else {
      out.add(l);
    }
  }
  return out;
}

String _qp(String s, String? charset) {
  final bytes = <int>[];
  for (var i = 0; i < s.length; i++) {
    if (s[i] == '=' && i + 2 < s.length) {
      final h = int.tryParse(s.substring(i + 1, i + 3), radix: 16);
      if (h != null) {
        bytes.add(h);
        i += 2;
        continue;
      }
    }
    bytes.add(s.codeUnitAt(i) & 0xFF);
  }
  final cs = (charset ?? 'utf-8').toLowerCase();
  if (cs.contains('8859') || cs.contains('1252') || cs.contains('latin')) return latin1.decode(bytes, allowInvalid: true);
  return utf8.decode(bytes, allowMalformed: true);
}
