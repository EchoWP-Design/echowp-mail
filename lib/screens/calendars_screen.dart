import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_state.dart';
import '../calendar/caldav.dart';
import '../calendar/calendar_models.dart';
import '../calendar/calendar_service.dart';
import '../models.dart';
import '../widgets/common.dart';

/// Kalender verwalten: hinzufügen (aus Postfach, Abo, CalDAV, lokal), an-/abwählen, umbenennen, entfernen.
class CalendarsScreen extends StatefulWidget {
  const CalendarsScreen({super.key});

  @override
  State<CalendarsScreen> createState() => _CalendarsScreenState();
}

class _CalendarsScreenState extends State<CalendarsScreen> {
  late final AppState _hold;

  @override
  void initState() {
    super.initState();
    _hold = context.read<AppState>()..holdView();
  }

  @override
  void dispose() {
    _hold.releaseView();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final cal = s.calendar;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Kalender verwalten')),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('calendar-add'),
        onPressed: () => _add(s),
        icon: const Icon(Icons.add),
        label: const Text('Kalender hinzufügen'),
      ),
      body: ListView(padding: const EdgeInsets.only(bottom: 96), children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Text('Nur angehakte Kalender werden angezeigt, abgeglichen und beim Anlegen eines Termins '
              'zur Auswahl angeboten.'),
        ),
        for (final src in cal.sources)
          ListTile(
            key: ValueKey('calendar-row-${src.id}'),
            leading: Checkbox(
              key: ValueKey('calendar-enable-${src.id}'),
              value: src.enabled,
              activeColor: Color(src.color),
              side: BorderSide(color: Color(src.color), width: 2),
              onChanged: (v) => cal.setEnabled(src.id, v ?? false),
            ),
            title: Text(src.name),
            subtitle: Text(_describe(s, src),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: src.error != null ? TextStyle(color: theme.colorScheme.error) : null),
            trailing: PopupMenuButton<String>(
              onSelected: (v) => _action(s, src, v),
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'rename', child: Text('Umbenennen')),
                const PopupMenuItem(value: 'color', child: Text('Farbe ändern')),
                if (src.kind != CalKind.local) const PopupMenuItem(value: 'sync', child: Text('Jetzt abgleichen')),
                const PopupMenuItem(value: 'remove', child: Text('Entfernen')),
              ],
            ),
          ),
      ]),
    );
  }

  String _describe(AppState s, CalendarSource src) {
    final parts = <String>[src.kind.label];
    if (src.accountId.isNotEmpty) parts.add('Postfach ${s.account(src.accountId)?.email ?? '(entfernt)'}');
    if (src.kind != CalKind.local && src.url.isNotEmpty) parts.add(Uri.tryParse(src.url)?.host ?? src.url);
    if (src.readOnly && src.kind == CalKind.caldav) parts.add('nur lesen');
    final line = parts.join(' · ');
    if (src.error != null) return '$line\nFehler: ${src.error}';
    if (src.lastSync != null) return '$line\nAbgeglichen ${DateFormat('d.M. HH:mm', 'de_DE').format(src.lastSync!)}';
    return line;
  }

  Future<void> _action(AppState s, CalendarSource src, String v) async {
    final cal = s.calendar;
    switch (v) {
      case 'rename':
        final n = await promptText(context, 'Kalender umbenennen', 'Name', initial: src.name);
        if (n != null && n.trim().isNotEmpty) {
          src.name = n.trim();
          await cal.updateSource(src);
        }
      case 'color':
        final c = await showDialog<int>(
          context: context,
          builder: (ctx) => SimpleDialog(title: const Text('Farbe'), children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Wrap(spacing: 12, runSpacing: 12, children: [
                for (final c in calendarColors)
                  InkWell(
                    onTap: () => Navigator.pop(ctx, c),
                    child: CircleAvatar(
                      radius: 18,
                      backgroundColor: Color(c),
                      child: c == src.color ? const Icon(Icons.check, color: Colors.white) : null,
                    ),
                  ),
              ]),
            ),
          ]),
        );
        if (c != null) {
          src.color = c;
          await cal.updateSource(src);
        }
      case 'sync':
        await cal.sync(src.id);
        if (src.error != null) s.toast(src.error!);
      case 'remove':
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text('„${src.name}“ entfernen?'),
            content: Text(src.kind == CalKind.local
                ? 'Alle Termine dieses Kalenders werden gelöscht.'
                : 'Der Kalender wird nur aus EchoWP-Mail entfernt – auf dem Server bleibt alles erhalten.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Entfernen')),
            ],
          ),
        );
        if (ok == true) await cal.removeSource(src.id);
    }
  }

  Future<void> _add(AppState s) async {
    final kind = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              key: const ValueKey('calendar-add-account'),
              leading: const Icon(Icons.mail_outline),
              title: const Text('Kalender eines Postfachs'),
              subtitle:
                  const Text('Sucht die Kalender deines Mail-Anbieters (CalDAV) mit den Zugangsdaten des Postfachs'),
              enabled: s.accounts.isNotEmpty,
              onTap: () => Navigator.pop(ctx, 'account'),
            ),
            ListTile(
              key: const ValueKey('calendar-add-ics'),
              leading: const Icon(Icons.rss_feed),
              title: const Text('Kalender-Abo (Internet-Adresse, ICS)'),
              subtitle:
                  const Text('z. B. Feiertage, Müllabfuhr, Google-Kalender über die „Privatadresse im iCal-Format“'),
              onTap: () => Navigator.pop(ctx, 'ics'),
            ),
            ListTile(
              key: const ValueKey('calendar-add-caldav'),
              leading: const Icon(Icons.dns_outlined),
              title: const Text('CalDAV-Server von Hand'),
              subtitle: const Text('z. B. Nextcloud, mailbox.org, eigener Server'),
              onTap: () => Navigator.pop(ctx, 'caldav'),
            ),
            ListTile(
              key: const ValueKey('calendar-add-local'),
              leading: const Icon(Icons.phone_android),
              title: const Text('Lokaler Kalender'),
              subtitle: const Text('Liegt nur in EchoWP-Mail (wird über den Google-Drive-Abgleich mitgenommen)'),
              onTap: () => Navigator.pop(ctx, 'local'),
            ),
          ]),
        ),
      ),
    );
    if (!mounted || kind == null) return;
    switch (kind) {
      case 'account':
        await _addFromAccount(s);
      case 'ics':
        await addIcsSubscription(context, s);
      case 'caldav':
        await _addManual(s);
      case 'local':
        final n = await promptText(context, 'Lokaler Kalender', 'Name');
        if (n != null && n.trim().isNotEmpty) {
          await s.calendar.addSource(CalendarSource(name: n.trim(), color: s.calendar.nextColor(), enabled: true));
        }
    }
  }

  Future<void> _addFromAccount(AppState s) async {
    EchoAccount? acc = s.accounts.length == 1 ? s.accounts.first : null;
    acc ??= await showDialog<EchoAccount>(
      context: context,
      builder: (ctx) => SimpleDialog(title: const Text('Welches Postfach?'), children: [
        for (final a in s.accounts)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, a),
            child: ListTile(
              leading: CircleAvatar(radius: 10, backgroundColor: Color(a.color)),
              title: Text(a.displayName),
              subtitle: Text(a.email),
            ),
          ),
      ]),
    );
    if (acc == null || !mounted) return;
    if (isGoogleMail(acc.email, acc.imapHost)) {
      final go = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Google-Kalender'),
          content: const Text('Google erlaubt den Kalenderzugriff nicht mit App-Passwörtern. So geht es trotzdem:\n\n'
              '1. calendar.google.com am PC öffnen\n'
              '2. Beim Kalender auf ⋮ → „Einstellungen und Freigabe“\n'
              '3. Ganz unten „Privatadresse im iCal-Format“ kopieren\n'
              '4. Hier als Kalender-Abo einfügen\n\n'
              'Der Kalender ist dann in EchoWP-Mail sichtbar (nur lesen).'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Abo-Adresse einfügen')),
          ],
        ),
      );
      if (go == true && mounted) await addIcsSubscription(context, s, name: 'Google – ${acc.email}');
      return;
    }
    List<CalDavCalendar>? found;
    String? calUser, calPw;
    try {
      found =
          await withProgress(context, 'Suche Kalender von ${acc.email} …', () => s.calendar.discoverForAccount(acc!));
    } on CalDavException catch (e) {
      if (e.status != 401 && e.status != 403) {
        s.toast(AppState.errText(e));
        return;
      }
      // WEB.DE, GMX & Co. verlangen für den Kalender oft ein eigenes App-Passwort
      while (mounted) {
        calPw = await _askAppPassword(acc, again: calPw != null);
        if (calPw == null || !mounted) return;
        calUser = acc.email;
        try {
          found = await withProgress(context, 'Suche Kalender von ${acc.email} …',
              () => s.calendar.discoverForAccount(acc!, user: calUser, password: calPw));
          break;
        } on CalDavException catch (e2) {
          if (e2.status != 401 && e2.status != 403) {
            s.toast(AppState.errText(e2));
            return;
          }
        } catch (e2) {
          s.toast(AppState.errText(e2));
          return;
        }
      }
    } catch (e) {
      s.toast(AppState.errText(e));
      return;
    }
    if (!mounted || found == null) return;
    if (found.isEmpty) {
      final manual = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Keine Kalender gefunden'),
          content: Text('Für ${acc!.email} wurde automatisch kein Kalender gefunden. '
              'Die CalDAV-Adresse steht meist in der Hilfe deines Anbieters.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Schließen')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Adresse eingeben')),
          ],
        ),
      );
      if (manual == true && mounted) await _addManual(s, account: acc);
      return;
    }
    await _choose(s, found,
        accountId: calPw == null ? acc.id : '', username: calUser ?? '', password: calPw ?? '');
  }

  /// Fragt nach einem App-Passwort für den Kalender (Postfach-Passwort wurde abgelehnt).
  Future<String?> _askAppPassword(EchoAccount acc, {bool again = false}) async {
    final help = appPasswordHelp(acc.email);
    final pw = TextEditingController();
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('App-Passwort für den Kalender'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(again
                ? 'Auch dieses Passwort wurde abgelehnt. Bitte prüfen und erneut eingeben.'
                : '${help?.$1 ?? 'Dein Anbieter'} lässt den Kalender von ${acc.email} nicht mit dem Postfach-Passwort '
                    'abrufen. Dafür braucht es ein eigenes App-Passwort.'),
            if (help != null) ...[
              const SizedBox(height: 8),
              Text('So geht es: Im Browser bei ${help.$1} anmelden, unter Sicherheit ein App-Passwort anlegen '
                  'und es hier einfügen.'),
              TextButton.icon(
                icon: const Icon(Icons.open_in_new, size: 18),
                label: const Text('Anleitung öffnen'),
                onPressed: () => launchUrl(Uri.parse(help.$2), mode: LaunchMode.externalApplication),
              ),
            ],
            TextField(
              key: const ValueKey('cal-app-password'),
              controller: pw,
              autofocus: true,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'App-Passwort'),
              onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Abbrechen')),
          FilledButton(
              key: const ValueKey('cal-app-password-ok'),
              onPressed: () => Navigator.pop(ctx, pw.text.trim()),
              child: const Text('Kalender suchen')),
        ],
      ),
    );
    return res == null || res.isEmpty ? null : res;
  }

  Future<void> _addManual(AppState s, {EchoAccount? account}) async {
    final url = TextEditingController();
    final user = TextEditingController(text: account?.loginName ?? '');
    final pw = TextEditingController(text: account?.password ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('CalDAV-Server'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              key: const ValueKey('caldav-url'),
              controller: url,
              autofocus: true,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                  labelText: 'Server-Adresse', hintText: 'https://cloud.beispiel.de/remote.php/dav'),
            ),
            TextField(
                key: const ValueKey('caldav-user'),
                controller: user,
                decoration: const InputDecoration(labelText: 'Benutzername')),
            TextField(
              key: const ValueKey('caldav-password'),
              controller: pw,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Passwort / App-Passwort'),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Suchen')),
        ],
      ),
    );
    if (ok != true || !mounted || url.text.trim().isEmpty) return;
    List<CalDavCalendar>? found;
    try {
      found = await withProgress(
          context, 'Suche Kalender …', () => s.calendar.discoverAt(url.text, user.text.trim(), pw.text));
    } catch (e) {
      s.toast(AppState.errText(e));
      return;
    }
    if (!mounted || found == null) return;
    if (found.isEmpty) {
      s.toast('Unter dieser Adresse wurde kein Kalender gefunden.');
      return;
    }
    final sameAsAccount = account != null && user.text.trim() == account.loginName && pw.text == account.password;
    await _choose(s, found,
        accountId: sameAsAccount ? account.id : '',
        username: sameAsAccount ? '' : user.text.trim(),
        password: sameAsAccount ? '' : pw.text);
  }

  /// Gefundene Kalender zur Auswahl – keiner ist vorausgewählt, jeder wird bewusst angehakt.
  Future<void> _choose(AppState s, List<CalDavCalendar> found,
      {String accountId = '', String username = '', String password = ''}) async {
    final cal = s.calendar;
    final known = {for (final x in cal.sources) x.url};
    final picked = <String>{};
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Gefundene Kalender'),
          content: SizedBox(
            width: 420,
            child: ListView(shrinkWrap: true, children: [
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text('Hake die Kalender an, die EchoWP-Mail anzeigen soll.'),
              ),
              for (final f in found)
                CheckboxListTile(
                  key: ValueKey('found-${f.url}'),
                  value: known.contains(f.url) || picked.contains(f.url),
                  title: Text(f.name),
                  subtitle: Text(known.contains(f.url) ? 'Bereits hinzugefügt' : (f.readOnly ? 'Nur lesen' : f.url),
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  secondary: CircleAvatar(radius: 8, backgroundColor: Color(f.color ?? 0xFF9E9E9E)),
                  onChanged: known.contains(f.url)
                      ? null
                      : (v) => setD(() => v == true ? picked.add(f.url) : picked.remove(f.url)),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
            FilledButton(
              key: const ValueKey('found-add'),
              onPressed: picked.isEmpty ? null : () => Navigator.pop(ctx, true),
              child: Text('${picked.length} hinzufügen'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    for (final f in found.where((f) => picked.contains(f.url))) {
      await cal.addSource(
        CalendarSource(
          name: f.name,
          color: f.color ?? cal.nextColor(),
          kind: CalKind.caldav,
          url: f.url,
          accountId: accountId,
          username: username,
          password: password,
          readOnly: f.readOnly,
          enabled: true,
        ),
        syncNow: false,
      );
    }
    s.toast('${picked.length} Kalender hinzugefügt');
    await cal.syncAll();
  }
}

/// Kalender-Abo hinzufügen (auch für webcal://-Links aus Mails oder dem Browser).
Future<void> addIcsSubscription(BuildContext context, AppState s, {String url = '', String name = ''}) async {
  final u = TextEditingController(text: url);
  final n = TextEditingController(text: name);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Kalender abonnieren'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(
          key: const ValueKey('ics-url'),
          controller: u,
          autofocus: url.isEmpty,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(labelText: 'Adresse (https:// oder webcal://)'),
        ),
        TextField(key: const ValueKey('ics-name'), controller: n, decoration: const InputDecoration(labelText: 'Name')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
        FilledButton(
            key: const ValueKey('ics-add'), onPressed: () => Navigator.pop(ctx, true), child: const Text('Abonnieren')),
      ],
    ),
  );
  if (ok != true || !context.mounted || u.text.trim().isEmpty) return;
  final address = CalendarService.normalizeIcsUrl(u.text);
  try {
    await withProgress(context, 'Lade Kalender …', () => s.calendar.probeIcs(address));
  } catch (e) {
    s.toast(AppState.errText(e));
    return;
  }
  var title = n.text.trim();
  if (title.isEmpty) title = Uri.tryParse(address)?.host ?? 'Abo';
  await s.calendar.addSource(CalendarSource(
    name: title,
    color: s.calendar.nextColor(),
    kind: CalKind.ics,
    url: address,
    readOnly: true,
    enabled: true,
  ));
  s.toast('Kalender „$title“ abonniert');
}
