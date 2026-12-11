import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_state.dart';
import 'calendar/calendar_models.dart';
import 'calendar/calendar_service.dart';
import 'local_mail.dart';
import 'mail_window.dart';
import 'screens/calendars_screen.dart';
import 'screens/compose_screen.dart';
import 'screens/ics_import.dart';
import 'screens/local_mail_screen.dart';

/// Etwas, das von außen geöffnet wurde: mailto-Link, Kalender-Abo, Dateien (Doppelklick, „Öffnen mit“, „Teilen“).
class OpenRequest {
  final String to;
  final String cc;
  final String bcc;
  final String? subject;
  final String? body;
  final String? webcal;
  final List<(String, Uint8List)> files;

  /// true = Dateien wurden „geteilt“ (als Anhang einer neuen Mail), false = „geöffnet“ (anzeigen/übernehmen).
  final bool share;
  const OpenRequest({
    this.to = '',
    this.cc = '',
    this.bcc = '',
    this.subject,
    this.body,
    this.webcal,
    this.files = const [],
    this.share = false,
  });

  bool get isCompose => share || to.isNotEmpty || cc.isNotEmpty || bcc.isNotEmpty || subject != null || body != null;
  bool get isEmpty => !isCompose && webcal == null && files.isEmpty;
}

/// mailto-Link nach RFC 6068 (mehrere Empfänger, cc, bcc, subject, body). „+“ bleibt „+“.
OpenRequest parseMailto(String link) {
  var s = link.trim();
  if (s.toLowerCase().startsWith('mailto:')) s = s.substring(7);
  final q = s.indexOf('?');
  final addr = q < 0 ? s : s.substring(0, q);
  final query = q < 0 ? '' : s.substring(q + 1);
  String dec(String v) {
    try {
      return Uri.decodeComponent(v);
    } catch (_) {
      return v;
    }
  }

  final to = <String>[if (addr.isNotEmpty) ...dec(addr).split(',').map((x) => x.trim()).where((x) => x.isNotEmpty)];
  final cc = <String>[], bcc = <String>[];
  String? subject, body;
  for (final pair in query.split('&')) {
    if (pair.isEmpty) continue;
    final eq = pair.indexOf('=');
    final k = (eq < 0 ? pair : pair.substring(0, eq)).toLowerCase();
    final v = eq < 0 ? '' : dec(pair.substring(eq + 1));
    switch (k) {
      case 'to':
        to.addAll(v.split(',').map((x) => x.trim()).where((x) => x.isNotEmpty));
      case 'cc':
        cc.addAll(v.split(',').map((x) => x.trim()).where((x) => x.isNotEmpty));
      case 'bcc':
        bcc.addAll(v.split(',').map((x) => x.trim()).where((x) => x.isNotEmpty));
      case 'subject':
        subject = v;
      case 'body':
        body = v.replaceAll('\r\n', '\n');
    }
  }
  return OpenRequest(to: to.join(', '), cc: cc.join(', '), bcc: bcc.join(', '), subject: subject, body: body ?? '');
}

/// Startparameter unter Windows („mailto:…“, „webcal://…“ oder Dateipfade).
Future<List<OpenRequest>> requestsFromArgs(List<String> args) async {
  final out = <OpenRequest>[];
  final files = <(String, Uint8List)>[];
  for (final a in args) {
    final arg = a.trim();
    if (arg.isEmpty || arg.startsWith('--')) continue;
    final low = arg.toLowerCase();
    if (low.startsWith('mailto:')) {
      out.add(parseMailto(arg));
    } else if (low.startsWith('webcal:') || low.startsWith('webcals:')) {
      out.add(OpenRequest(webcal: arg));
    } else {
      final f = File(arg);
      try {
        if (await f.exists() && await f.length() <= 100 * 1024 * 1024) {
          files.add((f.uri.pathSegments.isEmpty ? arg : f.uri.pathSegments.last, await f.readAsBytes()));
        }
      } catch (_) {}
    }
  }
  if (files.isNotEmpty) out.add(OpenRequest(files: files));
  return out;
}

/// Daten der Android-Seite (MainActivity) in eine Anfrage übersetzen.
OpenRequest? requestFromAndroid(Map<Object?, Object?> m) {
  final action = (m['action'] as String?) ?? '';
  final data = (m['data'] as String?) ?? '';
  final files = <(String, Uint8List)>[
    for (final f in (m['files'] as List? ?? const []))
      if (f is Map && f['bytes'] is Uint8List) ((f['name'] as String?) ?? 'Datei', f['bytes'] as Uint8List)
  ];
  List<String> list(String k) => [for (final x in (m[k] as List? ?? const [])) if (x is String && x.trim().isNotEmpty) x.trim()];
  final low = data.toLowerCase();
  if (low.startsWith('mailto:')) {
    final r = parseMailto(data);
    return OpenRequest(
      to: [r.to, ...list('to')].where((x) => x.isNotEmpty).join(', '),
      cc: [r.cc, ...list('cc')].where((x) => x.isNotEmpty).join(', '),
      bcc: [r.bcc, ...list('bcc')].where((x) => x.isNotEmpty).join(', '),
      subject: r.subject ?? m['subject'] as String?,
      body: (r.body?.isNotEmpty ?? false) ? r.body : (m['text'] as String? ?? ''),
      files: files,
      share: files.isNotEmpty,
    );
  }
  if (low.startsWith('webcal')) return OpenRequest(webcal: data);
  if (action.endsWith('.SEND') || action.endsWith('.SEND_MULTIPLE')) {
    return OpenRequest(
      to: list('to').join(', '),
      cc: list('cc').join(', '),
      bcc: list('bcc').join(', '),
      subject: m['subject'] as String?,
      body: m['text'] as String? ?? '',
      files: files,
      share: true,
    );
  }
  if (files.isNotEmpty) return OpenRequest(files: files);
  return null;
}

enum FileKind { mail, calendar, contacts, other }

FileKind fileKind(String name, Uint8List bytes) {
  final n = name.toLowerCase();
  if (n.endsWith('.eml') || n.endsWith('.msg') || n.endsWith('.mbox') || n.endsWith('.mbx') || n.endsWith('.emlx')) {
    return FileKind.mail;
  }
  if (n.endsWith('.ics') || n.endsWith('.ical') || n.endsWith('.ifb') || n.endsWith('.vcs')) return FileKind.calendar;
  if (n.endsWith('.vcf') || n.endsWith('.vcard')) return FileKind.contacts;
  // Ohne passende Endung (z. B. Android „content://…“): am Inhalt erkennen
  final head = String.fromCharCodes(bytes.take(400)).toUpperCase();
  if (head.contains('BEGIN:VCALENDAR')) return FileKind.calendar;
  if (head.contains('BEGIN:VCARD')) return FileKind.contacts;
  if (bytes.length > 8 && bytes[0] == 0xD0 && bytes[1] == 0xCF) return FileKind.mail;
  if (RegExp(r'^(RETURN-PATH|RECEIVED|FROM|DATE|MESSAGE-ID|MIME-VERSION|SUBJECT|DELIVERED-TO|X-[A-Z-]+):', multiLine: true)
      .hasMatch(head)) {
    return FileKind.mail;
  }
  return FileKind.other;
}

/// Empfängt Öffnen-Wünsche vom Betriebssystem und zeigt das Passende an.
class ExternalOpen {
  static const channel = MethodChannel('echowp/open');
  static AppState? _state;

  /// Startet die Verarbeitung (nach dem Laden der Konten aufrufen).
  static Future<void> init(AppState s, List<String> args) async {
    _state = s;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'open' && call.arguments is Map) {
        final r = requestFromAndroid(Map<Object?, Object?>.from(call.arguments as Map));
        if (r != null) await handle(s, r);
      } else if (call.method == 'args' && call.arguments is List) {
        final list = [for (final a in call.arguments as List) '$a'];
        // Auftrag aus einem Mail-Fenster (Antworten, Löschen …)
        if (MailWindows.handleCommand(s, list)) return null;
        for (final r in await requestsFromArgs(list)) {
          await handle(s, r);
        }
      }
      return null;
    });
    if (Platform.isWindows) {
      for (final r in await requestsFromArgs(args)) {
        await handle(s, r);
      }
    } else if (Platform.isAndroid) {
      try {
        final m = await channel.invokeMethod<Map<Object?, Object?>>('initial');
        final r = m == null ? null : requestFromAndroid(m);
        if (r != null) await handle(s, r);
      } on MissingPluginException {
        // Ältere Plattform-Dateien ohne Kanal – nichts zu tun
      } catch (_) {}
    }
  }

  static AppState? get state => _state;

  /// Zeigt die Anfrage an: neue Mail, Mail-Datei, Termine, Kontakte oder Kalender-Abo.
  static Future<void> handle(AppState s, OpenRequest r) async {
    if (r.isEmpty) return;
    final nav = s.navigatorKey.currentState;
    final ctx = s.navigatorKey.currentContext;
    if (nav == null || ctx == null) return;
    s.holdView();
    try {
      if (r.webcal != null) {
        await addIcsSubscription(ctx, s, url: CalendarService.normalizeIcsUrl(r.webcal!));
        return;
      }
      if (r.isCompose) {
        if (s.accounts.isEmpty) {
          s.toast('Zuerst ein Mail-Konto einrichten.');
          return;
        }
        unawaited(nav.push(MaterialPageRoute(
          builder: (_) => ComposeScreen(
            accountId: s.viewAccountId,
            initialTo: r.to,
            initialCc: r.cc,
            initialBcc: r.bcc,
            initialSubject: r.subject,
            initialText: r.body,
            initialAttachments: r.files,
          ),
        )));
        return;
      }
      final mails = <LocalMail>[];
      final events = <CalEvent>[];
      final others = <(String, Uint8List)>[];
      final contacts = <(String, Uint8List)>[];
      for (final (name, bytes) in r.files) {
        try {
          switch (fileKind(name, bytes)) {
            case FileKind.mail:
              mails.addAll(parseMailFile(name, bytes));
            case FileKind.calendar:
              events.addAll(eventsFromIcs(utf8.decode(bytes, allowMalformed: true), ''));
            case FileKind.contacts:
              contacts.add((name, bytes));
            case FileKind.other:
              others.add((name, bytes));
          }
        } catch (e) {
          s.toast('„$name“ konnte nicht gelesen werden: ${AppState.errText(e)}');
        }
      }
      if (mails.isNotEmpty) {
        unawaited(nav.push(MaterialPageRoute(
            builder: (_) => LocalMailScreen(mails: mails, title: r.files.length == 1 ? r.files.single.$1 : null))));
      }
      if (events.isNotEmpty) await importEvents(ctx, s, events);
      for (final (name, bytes) in contacts) {
        await importContacts(ctx, s, name, utf8.decode(bytes, allowMalformed: true));
      }
      if (others.isNotEmpty && s.accounts.isNotEmpty) {
        unawaited(nav.push(MaterialPageRoute(
            builder: (_) => ComposeScreen(accountId: s.viewAccountId, initialAttachments: others))));
      }
    } finally {
      Future.delayed(const Duration(seconds: 3), s.releaseView);
    }
  }
}

/// Kontakte aus einer .vcf-Datei ins Adressbuch übernehmen (mit Rückfrage).
Future<void> importContacts(BuildContext context, AppState s, String name, String text) async {
  final list = parseVcf(text);
  if (list.isEmpty) {
    s.toast('In „$name“ wurde kein Kontakt gefunden.');
    return;
  }
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(list.length == 1 ? 'Kontakt übernehmen?' : '${list.length} Kontakte übernehmen?'),
      content: SizedBox(
        width: 400,
        child: ListView(shrinkWrap: true, children: [
          for (final c in list.take(30))
            ListTile(dense: true, title: Text(c.label), subtitle: c.emails.isEmpty ? null : Text(c.emails.join(', '))),
          if (list.length > 30) Text('… und ${list.length - 30} weitere'),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Ins Adressbuch')),
      ],
    ),
  );
  if (ok != true) return;
  var added = 0, merged = 0;
  for (final c in list) {
    final existing = c.emails.map(s.book.byEmail).whereType<Object>().firstOrNull;
    if (existing != null) {
      merged++;
      continue;
    }
    await s.saveContact(c);
    added++;
  }
  s.toast('$added Kontakt(e) übernommen${merged > 0 ? ', $merged schon vorhanden' : ''}');
}
