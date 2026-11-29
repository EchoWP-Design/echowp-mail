import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../calendar/calendar_models.dart';
import '../local_mail.dart';
import '../models.dart';
import '../widgets/common.dart';
import 'compose_screen.dart';
import 'ics_import.dart';

/// Mail-Dateien (.eml, .msg, .mbox), die von außen geöffnet wurden.
class LocalMailScreen extends StatelessWidget {
  final List<LocalMail> mails;
  final String? title;
  const LocalMailScreen({super.key, required this.mails, this.title});

  @override
  Widget build(BuildContext context) {
    if (mails.length == 1) return LocalMailView(mail: mails.single, fileName: title);
    final s = context.read<AppState>();
    return Scaffold(
      appBar: AppBar(
        title: Text(title ?? '${mails.length} Nachrichten'),
        actions: [
          if (s.accounts.isNotEmpty)
            TextButton.icon(
              key: const ValueKey('local-import-all'),
              icon: const Icon(Icons.drive_file_move_outline),
              label: const Text('Alle in Ordner'),
              onPressed: () => copyToFolder(context, s, mails),
            ),
        ],
      ),
      body: ListView.separated(
        itemCount: mails.length,
        separatorBuilder: (_, __) => const Divider(height: 1),
        itemBuilder: (ctx, i) {
          final m = mails[i];
          return ListTile(
            leading: SenderAvatar(name: m.sender),
            title: Text(m.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text('${m.sender}${m.date != null ? ' · ${formatFullDate(m.date!)}' : ''}',
                maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: m.attachments.isEmpty ? null : const Icon(Icons.attach_file, size: 18),
            onTap: () => Navigator.push(ctx, MaterialPageRoute(builder: (_) => LocalMailView(mail: m))),
          );
        },
      ),
    );
  }
}

/// Nachrichten in einen IMAP-Ordner eines Kontos kopieren (z. B. mbox-Export aus Thunderbird).
Future<void> copyToFolder(BuildContext context, AppState s, List<LocalMail> mails) async {
  EchoAccount? acc = s.accounts.length == 1 ? s.accounts.first : null;
  acc ??= await showDialog<EchoAccount>(
    context: context,
    builder: (ctx) => SimpleDialog(title: const Text('In welches Konto?'), children: [
      for (final a in s.accounts)
        SimpleDialogOption(onPressed: () => Navigator.pop(ctx, a), child: Text('${a.displayName} (${a.email})')),
    ]),
  );
  if (acc == null || !context.mounted) return;
  final path = await pickFolder(context, s, acc.id);
  if (path == null || !context.mounted) return;
  var n = 0;
  try {
    await withProgress(context, 'Kopiere ${mails.length} Nachricht(en) …', () async {
      for (final m in mails) {
        await s.mail.conn(acc!.id).append(path, m.toMime());
        n++;
      }
    });
    s.toast('$n Nachricht(en) abgelegt');
  } catch (e) {
    s.toast('$n abgelegt, dann Fehler: ${AppState.errText(e)}');
  }
}

class LocalMailView extends StatefulWidget {
  final LocalMail mail;
  final String? fileName;
  const LocalMailView({super.key, required this.mail, this.fileName});

  @override
  State<LocalMailView> createState() => _LocalMailViewState();
}

class _LocalMailViewState extends State<LocalMailView> {
  bool _html = true;
  bool _images = false;

  static final _remoteImg = RegExp(r'''<img\b[^>]*\bsrc\s*=\s*["']?\s*(https?:)?//[^>]*>''', caseSensitive: false);
  static final _remoteCss = RegExp(r'''url\(\s*["']?\s*(https?:)?//[^)]*\)''', caseSensitive: false);

  String _safe(String h) => _images ? h : h.replaceAll(_remoteImg, '<span style="color:#888">[Bild]</span>').replaceAll(_remoteCss, 'none');

  Future<void> _save(AppState s, String name, Uint8List bytes) async {
    try {
      final path = await s.whileAway(() => FilePicker.platform.saveFile(dialogTitle: 'Anhang speichern', fileName: name, bytes: bytes));
      if (path == null) return;
      if (!Platform.isAndroid && !Platform.isIOS) await File(path).writeAsBytes(bytes);
      s.toast('Gespeichert: $name');
    } catch (e) {
      s.toast(AppState.errText(e));
    }
  }

  String _quote(LocalMail m) => [
        '',
        '',
        '-------- Ursprüngliche Nachricht --------',
        'Von: ${m.fromName.isNotEmpty ? '${m.fromName} <${m.fromEmail}>' : m.fromEmail}',
        if (m.date != null) 'Datum: ${formatFullDate(m.date!)}',
        if (m.to.isNotEmpty) 'An: ${m.to}',
        'Betreff: ${m.subject}',
        '',
        m.text,
      ].join('\n');

  void _reply(AppState s, bool forward) {
    final m = widget.mail;
    if (s.accounts.isEmpty) {
      s.toast('Zuerst ein Mail-Konto einrichten.');
      return;
    }
    final subj = m.subject.trim();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ComposeScreen(
          accountId: s.viewAccountId,
          initialTo: forward ? null : m.fromEmail,
          initialSubject: forward
              ? (RegExp(r'^(wg|fw|fwd):', caseSensitive: false).hasMatch(subj) ? subj : 'Wg: $subj')
              : (RegExp(r'^(re|aw|antw):', caseSensitive: false).hasMatch(subj) ? subj : 'Re: $subj'),
          initialText: forward
              ? _quote(m)
              : _quote(m).replaceFirst(m.text, m.text.split('\n').map((l) => '> $l').join('\n')),
          initialAttachments: forward ? m.attachments : const [],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.read<AppState>();
    final m = widget.mail;
    final theme = Theme.of(context);
    final events = <CalEvent>[for (final c in m.calendars) ...eventsFromIcs(c, '')];
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.fileName ?? m.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(tooltip: 'Antworten', icon: const Icon(Icons.reply), onPressed: () => _reply(s, false)),
          IconButton(tooltip: 'Weiterleiten', icon: const Icon(Icons.forward), onPressed: () => _reply(s, true)),
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'folder') copyToFolder(context, s, [m]);
              if (v == 'html') setState(() => _html = !_html);
            },
            itemBuilder: (_) => [
              if (s.accounts.isNotEmpty) const PopupMenuItem(value: 'folder', child: Text('In Postfach-Ordner ablegen …')),
              if (m.html != null) PopupMenuItem(value: 'html', child: Text(_html ? 'Als Text anzeigen' : 'Als HTML anzeigen')),
            ],
          ),
        ],
      ),
      body: SelectionArea(
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
          Text(m.title, style: theme.textTheme.titleLarge),
          const SizedBox(height: 12),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SenderAvatar(name: m.sender),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(m.sender, style: theme.textTheme.titleSmall),
                if (m.fromName.isNotEmpty && m.fromEmail.isNotEmpty) Text(m.fromEmail, style: theme.textTheme.bodySmall),
                if (m.to.isNotEmpty) Text('An: ${m.to}', style: theme.textTheme.bodySmall),
                if (m.cc.isNotEmpty) Text('Cc: ${m.cc}', style: theme.textTheme.bodySmall),
                if (m.date != null) Text(formatFullDate(m.date!), style: theme.textTheme.bodySmall),
              ]),
            ),
          ]),
          if (m.attachments.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 4, children: [
              for (final (name, bytes) in m.attachments)
                ActionChip(
                  avatar: const Icon(Icons.attach_file, size: 18),
                  label: Text('$name  (${AttachmentInfo('', name, bytes.length).sizeText})'),
                  onPressed: () => _save(s, name, bytes),
                ),
            ]),
          ],
          if (events.isNotEmpty) ...[
            const SizedBox(height: 12),
            Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                leading: const Icon(Icons.event),
                title: Text(events.length == 1 ? 'Termin: ${events.single.title}' : '${events.length} Termine'),
                trailing: FilledButton(
                  key: const ValueKey('local-import-events'),
                  onPressed: () => importEvents(context, s, events),
                  child: const Text('In Kalender'),
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          const Divider(),
          const SizedBox(height: 12),
          if (_html && m.html != null) ...[
            if (!_images && (_remoteImg.hasMatch(m.html!) || _remoteCss.hasMatch(m.html!)))
              Row(children: [
                const Icon(Icons.image_not_supported_outlined, size: 18),
                const SizedBox(width: 8),
                const Expanded(child: Text('Externe Bilder blockiert (Schutz vor Tracking)')),
                TextButton(onPressed: () => setState(() => _images = true), child: const Text('Bilder laden')),
              ]),
            Container(
              color: Colors.white,
              padding: const EdgeInsets.all(8),
              child: HtmlWidget(_safe(m.html!), textStyle: const TextStyle(color: Colors.black87, fontSize: 15)),
            ),
          ] else
            Text(m.text.trim(), style: theme.textTheme.bodyLarge),
        ]),
      ),
    );
  }
}
