import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_state.dart';
import '../attachment_open.dart';
import '../calendar/calendar_models.dart';
import '../calendar/invites.dart';
import '../external_open.dart';
import '../html_prepare.dart';
import '../widgets/mail_html_view.dart';
import '../mail_service.dart';
import '../mail_window.dart';
import '../models.dart';
import '../pgp.dart';
import '../security_check.dart';
import '../tags.dart';
import '../unsubscribe.dart';
import '../widgets/common.dart';
import '../widgets/mail_tile.dart';
import '../widgets/spam_folder_dialog.dart';
import 'calendar_screen.dart';
import 'calendars_screen.dart';
import 'compose_screen.dart';
import 'event_edit_screen.dart';
import 'ics_import.dart';
import 'contacts_screen.dart';
import 'pgp_screen.dart';

class MessageScreen extends StatelessWidget {
  final MailItem item;
  const MessageScreen({super.key, required this.item});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(item.sender, overflow: TextOverflow.ellipsis)),
      body: MessageView(item: item),
    );
  }
}

class MessageView extends StatefulWidget {
  final MailItem item;
  final bool embedded;
  const MessageView({super.key, required this.item, this.embedded = false});

  @override
  State<MessageView> createState() => _MessageViewState();
}

class _MessageViewState extends State<MessageView> {
  late Future<MailDetail> _future;
  MailDetail? _detail;
  bool _showHtml = true;
  bool _loadImages = false;

  MailDetail? _prepFor;
  bool? _prepImages;
  PreparedHtml? _prep;
  bool _prepFailed = false;

  /// Aufbereitetes HTML der Mail (einmal je Mail und Bilder-Einstellung, große Mails im Hintergrund).
  /// Liefert null, solange die Aufbereitung läuft.
  PreparedHtml? _prepared(MailDetail d) {
    if (identical(_prepFor, d) && _prepImages == _loadImages) return _prep;
    final images = _loadImages;
    _prepFor = d;
    _prepImages = images;
    _prep = null;
    _prepFailed = false;
    var sync = true;
    bool current() => identical(_prepFor, d) && _prepImages == images;
    try {
      prepareMailHtmlAsync(d.html!, loadImages: images).then((p) {
        if (!current()) return;
        _prep = p;
        if (!sync && mounted) setState(() {});
      }, onError: (_) {
        if (!current()) return;
        _prepFailed = true;
        if (!sync && mounted) setState(() {});
      });
    } catch (_) {
      _prepFailed = true;
    }
    sync = false;
    return _prep;
  }

  Future<bool> _openLink(String url) async {
    final s = context.read<AppState>();
    final uri = Uri.tryParse(url.trim());
    if (uri != null && (uri.scheme.toLowerCase() == 'webcal' || uri.scheme.toLowerCase() == 'webcals')) {
      await addIcsSubscription(context, s, url: url.trim());
      return true;
    }
    if (uri == null || !const ['http', 'https', 'mailto'].contains(uri.scheme.toLowerCase())) {
      s.toast('Dieser Link-Typ wird aus Sicherheitsgründen nicht geöffnet.');
      return true;
    }
    if (uri.scheme.toLowerCase() == 'mailto') {
      Navigator.push(context,
          MaterialPageRoute(builder: (_) => ComposeScreen(accountId: widget.item.accountId, initialTo: uri.path)));
      return true;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Link öffnen?'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(uri.host, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          const SizedBox(height: 8),
          Text(url, style: const TextStyle(fontSize: 12), maxLines: 6, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 8),
          const Text('Prüfe die Adresse – Phishing-Mails tarnen Links oft als bekannte Absender.',
              style: TextStyle(fontSize: 12)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Öffnen')),
        ],
      ),
    );
    if (ok == true) {
      try {
        await s.whileAway(() => launchUrl(uri, mode: LaunchMode.externalApplication));
      } catch (_) {}
    }
    return true;
  }

  String? _summary;
  List<String>? _replies;
  String? _folderSuggestion;
  SecurityReport? _security;
  String? _aiBusy;

  @override
  void initState() {
    super.initState();
    _load();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  /// Tastatur: Antworten/Weiterleiten/KI immer; Löschen/Archiv/Markieren nur in der Vollbild-Ansicht
  /// (in der breiten Ansicht übernimmt das die Mail-Liste).
  bool _onKey(KeyEvent e) {
    if (e is! KeyDownEvent) return false;
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? false) || textFieldHasFocus()) return false;
    final hw = HardwareKeyboard.instance;
    final k = e.logicalKey;
    final s = context.read<AppState>();
    if (hw.isControlPressed && !hw.isAltPressed) {
      if (k == LogicalKeyboardKey.keyR) {
        _compose(hw.isShiftPressed ? ComposeMode.replyAll : ComposeMode.reply);
        return _detail != null;
      }
      if (k == LogicalKeyboardKey.keyF && !hw.isShiftPressed) {
        _compose(ComposeMode.forward);
        return _detail != null;
      }
      if (!widget.embedded && !hw.isShiftPressed && (k == LogicalKeyboardKey.keyQ || k == LogicalKeyboardKey.keyU)) {
        s.markSeen([widget.item], k == LogicalKeyboardKey.keyQ);
        if (k == LogicalKeyboardKey.keyU) _close();
        return true;
      }
      if (!widget.embedded && hw.isShiftPressed && k == LogicalKeyboardKey.keyV) {
        pickFolder(context, s, widget.item.accountId, exclude: widget.item.folderPath).then((t) {
          if (t != null) {
            s.moveItems([widget.item], t);
            _close();
          }
        });
        return true;
      }
      return false;
    }
    if (hw.isAltPressed && !hw.isControlPressed) {
      if (k == LogicalKeyboardKey.digit1 || k == LogicalKeyboardKey.numpad1) return _aiKey('summary');
      if (k == LogicalKeyboardKey.digit2 || k == LogicalKeyboardKey.numpad2) return _aiKey('replies');
      if (k == LogicalKeyboardKey.digit3 || k == LogicalKeyboardKey.numpad3) return _aiKey('folder');
      if (k == LogicalKeyboardKey.digit4 || k == LogicalKeyboardKey.numpad4) return _aiKey('security');
      if (k == LogicalKeyboardKey.digit5 || k == LogicalKeyboardKey.numpad5) return _aiKey('unsubscribe');
      if (k == LogicalKeyboardKey.keyB) {
        setState(() => _loadImages = true);
        return true;
      }
      return false;
    }
    if (widget.embedded) return false;
    if (k == LogicalKeyboardKey.delete || k == LogicalKeyboardKey.backspace) {
      s.removeWithUndo([widget.item], k == LogicalKeyboardKey.delete ? SwipeAction.delete : SwipeAction.archive);
      _close();
      return true;
    }
    if (k == LogicalKeyboardKey.insert) {
      s.setFlagged([widget.item], !widget.item.flagged);
      return true;
    }
    return false;
  }

  bool _aiKey(String kind) {
    if (_detail == null || _aiBusy != null) return false;
    _ai(kind);
    return true;
  }

  void _load() {
    final s = context.read<AppState>();
    _future = s.loadDetail(widget.item).then((d) => _detail = d);
  }

  void _close() {
    final s = context.read<AppState>();
    if (widget.embedded) {
      s.setOpen(null);
    } else if (mounted) {
      Navigator.pop(context);
    }
  }

  Future<void> _ai(String kind) async {
    final s = context.read<AppState>();
    final d = _detail;
    if (d == null) return;
    if (kind == 'unsubscribe') return _unsubscribe(s, d);
    if (d.pgp.confidential) {
      s.toast('Verschlüsselte Mails werden nicht an die KI gegeben.');
      return;
    }
    setState(() => _aiBusy = kind);
    try {
      switch (kind) {
        case 'summary':
          final r = await s.aiSummarize(d);
          if (mounted) setState(() => _summary = r);
        case 'replies':
          final r = await s.aiReplies(d);
          if (mounted) setState(() => _replies = r);
        case 'folder':
          final r = await s.aiSuggestFolder(widget.item, detail: d);
          if (r == null) s.toast('Die KI hat keinen eindeutig passenden Ordner gefunden.');
          if (mounted) setState(() => _folderSuggestion = r);
        case 'security':
          final r = await s.securityCheck(d);
          if (mounted) setState(() => _security = r);
      }
    } catch (e) {
      s.toast(AppState.errText(e));
    } finally {
      if (mounted) setState(() => _aiBusy = null);
    }
  }

  /// Newsletter abbestellen: Kopfzeile (One-Click/Mail/Link), sonst Link im Text (Wortliste, dann KI).
  /// Immer mit Rückfrage – bei verdächtigen Mails bzw. Spam mit Warnung; alternativ nur in Spam verschieben.
  Future<void> _unsubscribe(AppState s, MailDetail d) async {
    setState(() => _aiBusy = 'unsubscribe');
    UnsubOption? o;
    try {
      o = await s.findUnsubscribe(d);
    } catch (e) {
      s.toast('Suche nach dem Abmelde-Link fehlgeschlagen: ${AppState.errText(e)}');
      return;
    } finally {
      if (mounted) setState(() => _aiBusy = null);
    }
    if (!mounted) return;
    if (o == null) {
      s.toast(s.settings.aiKey.trim().isEmpty
          ? 'Keine Abmeldemöglichkeit gefunden. (Ohne Claude-API-Key sucht die KI nicht im Mailtext.)'
          : 'Keine Abmeldemöglichkeit gefunden – das ist vermutlich kein Newsletter.');
      return;
    }
    final option = o;
    final risky = s.unsubscribeRisky(d);
    var deleteAfter = true;
    final how = switch (option.method) {
      UnsubMethod.oneClick => 'Direkte Abmeldung beim Versender (${option.host}) – ohne Webseite, wie bei Gmail.',
      UnsubMethod.mail => 'Es wird eine Abmelde-Mail an ${option.mailParts.$1} von deinem Konto gesendet.',
      UnsubMethod.web => 'Die Abmeldeseite wird im Browser geöffnet: ${option.host}. Dort ggf. noch bestätigen.',
    };
    final inSpam = s.folder(d.item.accountId, d.item.folderPath)?.role == 'junk';
    // 'unsub' = abmelden, 'spam' = nur in den Spam-Ordner (WEB.DE „Unerwünscht“) verschieben
    final go = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          key: const ValueKey('unsubscribe-dialog'),
          scrollable: true,
          title: const Text('Newsletter abbestellen?'),
          content: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text('Absender: ${d.item.fromEmail}'),
            const SizedBox(height: 8),
            Text(how),
            if (option.source == UnsubSource.ai) ...[
              const SizedBox(height: 8),
              Text('Den Link hat die KI im Mailtext gefunden – Ziel bitte prüfen:\n${option.uri}',
                  key: const ValueKey('unsubscribe-ai-note')),
            ],
            if (risky) ...[
              const SizedBox(height: 8),
              Text(
                'Achtung: Die Mail wirkt verdächtig oder liegt im Spam. Bei Spam bestätigt eine Abmeldung '
                'oft nur, dass deine Adresse aktiv ist – dann besser nur in den Spam-Ordner verschieben.',
                key: const ValueKey('unsubscribe-warning'),
                style: TextStyle(color: Theme.of(ctx).colorScheme.error),
              ),
            ],
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: deleteAfter,
              onChanged: (v) => setD(() => deleteAfter = v ?? false),
              title: const Text('Diese Mail danach löschen'),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Abbrechen')),
            if (!inSpam)
              OutlinedButton.icon(
                key: const ValueKey('unsubscribe-spam'),
                onPressed: () => Navigator.pop(ctx, 'spam'),
                icon: const Icon(Icons.report_outlined),
                label: const Text('In Spam/Unerwünscht verschieben'),
              ),
            FilledButton(
              key: const ValueKey('unsubscribe-confirm'),
              onPressed: () => Navigator.pop(ctx, 'unsub'),
              child: Text(risky ? 'Trotzdem abmelden' : 'Abmelden'),
            ),
          ],
        ),
      ),
    );
    if (go == null || !mounted) return;
    if (go == 'spam') return _toSpam(s, d.item);
    setState(() => _aiBusy = 'unsubscribe');
    try {
      s.toast(await s.unsubscribe(d, option));
      if (deleteAfter) {
        s.removeWithUndo([widget.item], SwipeAction.delete);
        _close();
      }
    } catch (e) {
      s.toast('Abmelden fehlgeschlagen: ${AppState.errText(e)}');
    } finally {
      if (mounted) setState(() => _aiBusy = null);
    }
  }

  void _compose(ComposeMode mode, {String? text}) {
    final d = _detail;
    if (d == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ComposeScreen(mode: mode, original: d, initialText: text)),
    );
  }

  /// Anhang mit dem System-Programm öffnen (PDF-Betrachter, Bildbetrachter, Office …).
  /// Mail-Dateien (.eml/.msg) zeigt die App selbst; gefährliche Dateitypen nur speichern.
  Future<void> _openAttachment(MailDetail d, AttachmentInfo a) async {
    final s = context.read<AppState>();
    final bytes = d.attachmentBytes(a);
    if (bytes == null) {
      s.toast('Anhang konnte nicht gelesen werden.');
      return;
    }
    if (fileKind(a.name, bytes) == FileKind.mail) {
      await ExternalOpen.handle(s, OpenRequest(files: [(a.name, bytes)]));
      return;
    }
    if (!attachmentOpenable(a.name)) {
      final save = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Anhang nicht direkt öffnen'),
          content: Text('„${a.name}“ kann Programmcode enthalten und wird deshalb nicht direkt geöffnet. '
              'Speichern und erst öffnen, wenn du dem Absender sicher vertraust.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Speichern')),
          ],
        ),
      );
      if (save == true && mounted) await _saveAttachment(d, a);
      return;
    }
    try {
      final ok = await s.whileAway(() => AttachmentOpener.open(a.name, bytes));
      if (!ok) s.toast('Kein Programm zum Öffnen von „${a.name}“ gefunden – über den Pfeil speichern.');
    } catch (e) {
      s.toast('Öffnen fehlgeschlagen: ${AppState.errText(e)}');
    }
  }

  Future<void> _saveAttachment(MailDetail d, AttachmentInfo a) async {
    final s = context.read<AppState>();
    final bytes = d.attachmentBytes(a);
    if (bytes == null) {
      s.toast('Anhang konnte nicht gelesen werden.');
      return;
    }
    try {
      final path = await s.whileAway(() => FilePicker.platform.saveFile(
        dialogTitle: 'Anhang speichern',
        fileName: a.name,
        bytes: bytes,
      ));
      if (path == null) return;
      if (!Platform.isAndroid && !Platform.isIOS) {
        await File(path).writeAsBytes(bytes);
      }
      s.toast('„${a.name}“ gespeichert');
    } catch (e) {
      s.toast('Speichern fehlgeschlagen: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final item = widget.item;
    return Column(children: [
      _toolbar(s, item),
      const Divider(),
      Expanded(
        child: FutureBuilder<MailDetail>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snap.hasError) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(AppState.errText(snap.error!), textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton(onPressed: () => setState(_load), child: const Text('Erneut laden')),
                  ]),
                ),
              );
            }
            return _content(s, snap.data!);
          },
        ),
      ),
    ]);
  }

  /// Tags dieser Mail an- und abwählen (bekannte Tags aus den Regeln plus vorhandene).
  Future<void> _editTags(AppState s, MailItem item) async {
    final catalog = s.tagCatalogMap;
    final all = {...catalog, for (final t in tagsOf(item, catalog)) t.keyword: t}.values.toList()
      ..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialog) => AlertDialog(
          title: const Text('Tags'),
          scrollable: true,
          content: all.isEmpty
              ? const Text('Noch keine Tags angelegt – Einstellungen → Tags & Regeln.')
              : Column(mainAxisSize: MainAxisSize.min, children: [
                  for (final t in all)
                    CheckboxListTile(
                      key: ValueKey('tag-toggle-${t.keyword}'),
                      value: item.keywords.contains(t.keyword),
                      title: Align(alignment: Alignment.centerLeft, child: TagChip(t, dense: false)),
                      controlAffinity: ListTileControlAffinity.leading,
                      onChanged: (v) async {
                        final f = s.setTag(item, t.keyword, t.label, v ?? false);
                        setDialog(() {});
                        await f;
                        if (ctx.mounted) setDialog(() {});
                      },
                    ),
                ]),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Fertig'))],
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Widget _toolbar(AppState s, MailItem item) {
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(children: [
          if (widget.embedded)
            IconButton(tooltip: 'Schließen', icon: const Icon(Icons.close), onPressed: _close),
          IconButton(
              tooltip: 'Antworten', icon: const Icon(Icons.reply), onPressed: () => _compose(ComposeMode.reply)),
          IconButton(
              tooltip: 'Allen antworten',
              icon: const Icon(Icons.reply_all),
              onPressed: () => _compose(ComposeMode.replyAll)),
          IconButton(
              tooltip: 'Weiterleiten',
              icon: const Icon(Icons.forward),
              onPressed: () => _compose(ComposeMode.forward)),
          if (widget.embedded && MediaQuery.sizeOf(context).width >= 700)
            IconButton(
              key: const ValueKey('msg-separate'),
              tooltip: Platform.isWindows ? 'In eigenem Fenster öffnen (Doppelklick)' : 'Vollbild',
              icon: Icon(Platform.isWindows ? Icons.open_in_new : Icons.fullscreen),
              onPressed: () => MailWindows.openSeparately(context, s, item),
            ),
          const Spacer(),
          IconButton(
            tooltip: 'Archivieren',
            icon: const Icon(Icons.archive_outlined),
            onPressed: () {
              s.removeWithUndo([item], SwipeAction.archive);
              _close();
            },
          ),
          IconButton(
            key: const ValueKey('msg-star'),
            tooltip: item.flagged ? 'Stern entfernen (Einfg)' : 'Mit Stern markieren (Einfg)',
            icon: Icon(item.flagged ? Icons.star : Icons.star_border,
                color: item.flagged ? starColor(context) : null),
            onPressed: () => s.setFlagged([item], !item.flagged),
          ),
          IconButton(
            tooltip: 'Löschen',
            icon: const Icon(Icons.delete_outline),
            onPressed: () {
              s.removeWithUndo([item], SwipeAction.delete);
              _close();
            },
          ),
          PopupMenuButton<String>(
            onSelected: (v) async {
              switch (v) {
                case 'move':
                  final t = await pickFolder(context, s, item.accountId, exclude: item.folderPath);
                  if (t != null) {
                    s.moveItems([item], t);
                    _close();
                  }
                case 'unread':
                  s.markSeen([item], false);
                  _close();
                case 'html':
                  setState(() => _showHtml = !_showHtml);
                case 'separate':
                  await MailWindows.openSeparately(context, s, item);
                case 'tags':
                  await _editTags(s, item);
                case 'event':
                  final d = _detail;
                  final now = DateTime.now();
                  final start = DateTime(now.year, now.month, now.day, now.hour + 1);
                  final text = d?.text.trim() ?? '';
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => EventEditScreen(
                        template: CalEvent(
                          calendarId: '',
                          summary: d?.subject ?? item.displaySubject,
                          description: text.length > 2000 ? '${text.substring(0, 2000)} …' : text,
                          start: start,
                          end: start.add(const Duration(hours: 1)),
                        ),
                      ),
                    ),
                  );
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'move', child: Text('Verschieben …')),
              const PopupMenuItem(value: 'unread', child: Text('Als ungelesen markieren')),
              const PopupMenuItem(value: 'tags', child: Text('Tags …')),
              const PopupMenuItem(value: 'event', child: Text('Als Termin anlegen …')),
              PopupMenuItem(value: 'html', child: Text(_showHtml ? 'Als Text anzeigen' : 'Als HTML anzeigen')),
              if (widget.embedded)
                PopupMenuItem(
                    value: 'separate',
                    child: Text(Platform.isWindows ? 'In eigenem Fenster öffnen' : 'Im Vollbild öffnen')),
            ],
          ),
        ]),
      ),
    );
  }

  Widget _content(AppState s, MailDetail d) {
    final theme = Theme.of(context);
    final item = d.item;
    return SelectionArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          Text(d.subject, style: theme.textTheme.titleLarge),
          if (widget.item.keywords.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Wrap(spacing: 6, runSpacing: 6, children: [
                for (final t in tagsOf(widget.item, s.tagCatalogMap))
                  InkWell(onTap: () => _editTags(s, widget.item), child: TagChip(t, dense: false)),
              ]),
            ),
          const SizedBox(height: 12),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SenderAvatar(name: item.sender),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(item.sender, style: theme.textTheme.titleSmall),
                if (item.fromName.isNotEmpty)
                  Text(item.fromEmail, style: theme.textTheme.bodySmall),
                const SizedBox(height: 2),
                Text('An: ${d.to}', style: theme.textTheme.bodySmall),
                if (d.cc.isNotEmpty) Text('Cc: ${d.cc}', style: theme.textTheme.bodySmall),
                Text(formatFullDate(item.date), style: theme.textTheme.bodySmall),
              ]),
            ),
            if (item.fromEmail.contains('@'))
              Builder(builder: (context) {
                final known = s.book.byEmail(item.fromEmail) != null;
                return IconButton(
                  key: const ValueKey('sender-to-book'),
                  tooltip: known ? 'Im Adressbuch öffnen' : 'Absender zum Adressbuch',
                  icon: Icon(known ? Icons.contact_page_outlined : Icons.person_add_alt_1),
                  onPressed: () => addSenderToBook(context, item.fromName, item.fromEmail),
                );
              }),
          ]),
          if (d.pgp.kind != PgpKind.none) ...[
            const SizedBox(height: 12),
            _pgpBar(s, d),
          ],
          if (d.attachments.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 4, children: [
              for (final a in d.attachments)
                // Antippen öffnet mit dem passenden Programm, der Pfeil rechts speichert
                InputChip(
                  key: ValueKey('attachment-${a.name}'),
                  avatar: const Icon(Icons.attach_file, size: 18),
                  label: Text('${a.name}${a.sizeText.isEmpty ? '' : '  (${a.sizeText})'}'),
                  tooltip: 'Öffnen',
                  onPressed: () => _openAttachment(d, a),
                  deleteIcon: Icon(Icons.download, key: ValueKey('attachment-save-${a.name}'), size: 18),
                  deleteButtonTooltipMessage: 'Speichern',
                  onDeleted: () => _saveAttachment(d, a),
                ),
              // Angehängter öffentlicher OpenPGP-Schlüssel → ins Adressbuch übernehmen
              for (final a in d.attachments.where((a) => a.name.toLowerCase().endsWith('.asc')))
                ActionChip(
                  key: ValueKey('import-key-${a.name}'),
                  avatar: const Icon(Icons.key, size: 18),
                  label: const Text('Schlüssel übernehmen'),
                  onPressed: () async {
                    final b = d.attachmentBytes(a);
                    if (b == null) return;
                    try {
                      final done = await s.importPublicKey(String.fromCharCodes(b));
                      s.toast('Schlüssel übernommen für ${done.join(', ')}');
                    } catch (e) {
                      s.toast(pgpError(e));
                    }
                  },
                ),
            ]),
          ],
          for (final ics in _calendarTexts(d)) ...[
            const SizedBox(height: 12),
            _InviteCard(key: ValueKey('invite-${ics.hashCode}'), ics: ics, detail: d),
          ],
          // Verschlüsselte Mails gehen nie an die KI
          if (!d.pgp.confidential) ...[
            const SizedBox(height: 12),
            _aiCard(s, d),
          ],
          const SizedBox(height: 12),
          const Divider(),
          const SizedBox(height: 12),
          if (_showHtml && d.html != null && !_loadImages && !(d.pgp.isEncrypted && !d.pgp.decrypted) &&
              (_prepared(d)?.hasRemote ?? false))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(children: [
                const Icon(Icons.image_not_supported_outlined, size: 18),
                const SizedBox(width: 8),
                const Expanded(child: Text('Externe Bilder blockiert (Schutz vor Tracking)')),
                TextButton(onPressed: () => setState(() => _loadImages = true), child: const Text('Bilder laden')),
              ]),
            ),
          if (d.pgp.isEncrypted && !d.pgp.decrypted)
            const SizedBox.shrink()
          else if (_showHtml && d.html != null && !(_prepared(d) == null && _prepFailed))
            _prep == null
                ? const Padding(
                    key: ValueKey('html-preparing'),
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: LinearProgressIndicator(),
                  )
                : MailHtmlView(
                    key: ObjectKey(_prep),
                    prepared: _prep!,
                    source: d.html!,
                    loadImages: _loadImages,
                    fallbackText: d.text,
                    onTapUrl: _openLink,
                  )
          else
            Text(d.text, style: theme.textTheme.bodyLarge),
        ],
      ),
    );
  }

  MailDetail? _calFor;
  List<String> _cal = const [];

  /// Kalenderdaten der Mail (einmal je geladener Mail ermittelt).
  List<String> _calendarTexts(MailDetail d) {
    if (!identical(_calFor, d)) {
      _calFor = d;
      try {
        _cal = calendarTextsOf(d.content);
      } catch (_) {
        _cal = const [];
      }
    }
    return _cal;
  }

  /// Entschlüsseln auf Knopfdruck (fragt bei gesperrtem Schlüssel das Passwort ab).
  Future<void> _decrypt(AppState s, MailDetail d) async {
    final acc = d.item.accountId;
    if (!s.pgp.isUnlocked(acc)) {
      final pass = await askPassphrase(context, title: 'Passwort für deinen OpenPGP-Schlüssel');
      if (pass == null || !mounted) return;
      try {
        s.pgp.unlock(acc, pass);
      } catch (e) {
        s.toast(pgpError(e));
        return;
      }
    }
    MailDetail next;
    try {
      next = s.decryptDetail(d);
    } on PgpException catch (e) {
      next = d.withStatus(d.pgp.copyWith(error: e.message));
    }
    if (!mounted) return;
    setState(() {
      _detail = next;
      _future = Future.value(next);
    });
  }

  Widget _pgpBar(AppState s, MailDetail d) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final p = d.pgp;
    final rows = <Widget>[];
    Widget line(IconData icon, Color color, String text, {Key? key}) => Row(key: key, children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
        ]);
    if (p.isEncrypted) {
      if (p.decrypted) {
        rows.add(line(Icons.lock, cs.primary, 'Verschlüsselt – entschlüsselt angezeigt', key: const ValueKey('pgp-state-decrypted')));
      } else {
        rows.add(line(Icons.lock, cs.primary, 'Verschlüsselte Nachricht', key: const ValueKey('pgp-state-encrypted')));
        if (s.pgp.hasKey(d.item.accountId)) {
          rows.add(Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                key: const ValueKey('pgp-decrypt'),
                onPressed: () => _decrypt(s, d),
                icon: const Icon(Icons.lock_open, size: 18),
                label: const Text('Entschlüsseln'),
              ),
            ),
          ));
        } else {
          rows.add(Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Für dieses Konto ist kein eigener OpenPGP-Schlüssel eingerichtet '
                '(Einstellungen → OpenPGP).', style: theme.textTheme.bodySmall),
          ));
        }
      }
    }
    final who = p.signer == null ? '' : ' – ${p.signer}';
    switch (p.sig) {
      case PgpSig.valid:
        rows.add(line(Icons.verified, Colors.green.shade600, 'Signatur gültig$who', key: const ValueKey('pgp-sig-valid')));
      case PgpSig.invalid:
        rows.add(line(Icons.warning_amber, cs.error, 'Signatur ungültig – Inhalt wurde verändert oder Signatur beschädigt$who',
            key: const ValueKey('pgp-sig-invalid')));
      case PgpSig.unknownKey:
        rows.add(line(Icons.help_outline, cs.onSurfaceVariant,
            'Signiert – Schlüssel des Absenders unbekannt (öffentlichen Schlüssel ins Adressbuch übernehmen)',
            key: const ValueKey('pgp-sig-unknown')));
      case PgpSig.none:
        break;
    }
    if (p.error != null) {
      rows.add(Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(p.error!, key: const ValueKey('pgp-error'), style: theme.textTheme.bodySmall?.copyWith(color: cs.error)),
      ));
    }
    return Container(
      key: const ValueKey('pgp-bar'),
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: p.sig == PgpSig.invalid ? cs.errorContainer : cs.secondaryContainer.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: rows),
    );
  }

  Widget _aiCard(AppState s, MailDetail d) {
    final theme = Theme.of(context);
    Widget btn(String kind, IconData icon, String label) => FilledButton.tonalIcon(
          onPressed: _aiBusy == null ? () => _ai(kind) : null,
          icon: _aiBusy == kind
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : Icon(icon, size: 18),
          label: Text(label),
        );

    return Card(
      margin: EdgeInsets.zero,
      color: theme.colorScheme.secondaryContainer.withValues(alpha: 0.5),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.auto_awesome, size: 18, color: theme.colorScheme.primary),
            const SizedBox(width: 6),
            Text('KI-Assistent', style: theme.textTheme.titleSmall),
          ]),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            btn('summary', Icons.summarize, 'Zusammenfassen'),
            btn('replies', Icons.quickreply, 'Antwortvorschläge'),
            btn('folder', Icons.drive_file_move, 'Ordner vorschlagen'),
            btn('security', Icons.gpp_maybe_outlined, 'Sicherheit prüfen'),
            btn('unsubscribe', Icons.unsubscribe_outlined, 'Newsletter abbestellen'),
          ]),
          if (_security != null) ...[
            const SizedBox(height: 12),
            _securityPanel(s, d, _security!),
          ],
          if (_summary != null) ...[
            const SizedBox(height: 12),
            Text('Zusammenfassung', style: theme.textTheme.labelLarge),
            const SizedBox(height: 4),
            Text(_summary!),
          ],
          if (_replies != null) ...[
            const SizedBox(height: 12),
            Text('Antwortvorschläge – antippen zum Bearbeiten', style: theme.textTheme.labelLarge),
            const SizedBox(height: 6),
            _replyCards(_replies!),
          ],
          if (_folderSuggestion != null) ...[
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: Text(
                    'Vorschlag: „${s.folder(d.item.accountId, _folderSuggestion!)?.displayName ?? _folderSuggestion}“'),
              ),
              FilledButton(
                onPressed: () {
                  s.moveItems([d.item], _folderSuggestion!);
                  _close();
                },
                child: const Text('Verschieben'),
              ),
            ]),
          ],
        ]),
      ),
    );
  }

  /// Antwortvorschläge als Karten mit vollständigem Text: breit nebeneinander, schmal untereinander.
  Widget _replyCards(List<String> replies) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    Widget card(int i) => Material(
          key: ValueKey('reply-$i'),
          color: cs.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: cs.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _compose(ComposeMode.reply, text: replies[i]),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(
                    child: Text('Vorschlag ${i + 1}', style: theme.textTheme.labelLarge?.copyWith(color: cs.primary)),
                  ),
                  Icon(Icons.edit_outlined, size: 16, color: cs.primary),
                ]),
                const SizedBox(height: 6),
                Text(replies[i].trim(), style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurface)),
              ]),
            ),
          ),
        );
    return LayoutBuilder(builder: (context, box) {
      if (box.maxWidth >= 800) {
        return IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var i = 0; i < replies.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(child: card(i)),
            ],
          ]),
        );
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var i = 0; i < replies.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          card(i),
        ],
      ]);
    });
  }

  Future<void> _toSpam(AppState s, MailItem item) async {
    try {
      var target = await s.spamPath(item.accountId);
      if (target == null) {
        if (!mounted) return;
        target = await pickSpamFolder(context, s, item.accountId);
        if (target == null) return;
      }
      final moved = await s.moveToSpam(item, target: target);
      if (!moved) {
        s.toast('Die Mail liegt bereits im Spam-Ordner.');
        return;
      }
      _close();
    } catch (e) {
      s.toast('Verschieben in Spam fehlgeschlagen: ${AppState.errText(e)}');
    }
  }

  Widget _securityPanel(AppState s, MailDetail d, SecurityReport r) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final (Color bg, Color fg, IconData icon) = switch (r.level) {
      RiskLevel.safe => (const Color(0xFF2E7D32), Colors.white, Icons.verified_user_outlined),
      RiskLevel.suspicious => (const Color(0xFFF9A825), Colors.black, Icons.gpp_maybe),
      RiskLevel.dangerous => (const Color(0xFFC62828), Colors.white, Icons.gpp_bad),
    };
    final inJunk = s.folder(d.item.accountId, d.item.folderPath)?.role == 'junk';
    Widget bullet(String t) => Padding(
          padding: const EdgeInsets.only(bottom: 3),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('•  '),
            Expanded(child: Text(t)),
          ]),
        );
    return Container(
      key: const ValueKey('security-panel'),
      width: double.infinity,
      decoration: BoxDecoration(
        border: Border.all(color: bg, width: 2),
        borderRadius: BorderRadius.circular(8),
        color: cs.surface,
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          color: bg,
          child: Row(children: [
            Icon(icon, color: fg, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text('${r.level.label} – Risiko ${r.score}/100',
                  key: ValueKey('security-level-${r.level.name}'),
                  style: theme.textTheme.titleSmall?.copyWith(color: fg, fontWeight: FontWeight.bold)),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.all(10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (r.aiSummary != null && r.aiSummary!.isNotEmpty) ...[
              Text(r.aiSummary!, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
            ],
            if (r.aiUsed) ...[
              Text('KI-Bewertung (${r.aiScore}/100)', style: theme.textTheme.labelLarge),
              const SizedBox(height: 4),
              if (r.aiReasons.isEmpty) bullet('Keine Begründung geliefert.'),
              for (final t in r.aiReasons) bullet(t),
              const SizedBox(height: 8),
            ],
            Text('Automatische Regelprüfung (${r.local.score}/100)', style: theme.textTheme.labelLarge),
            const SizedBox(height: 4),
            if (r.local.findings.isEmpty) bullet('Keine Auffälligkeiten bei Absender, Links und Anhängen.'),
            for (final f in r.local.findings) bullet('${f.text}  (+${f.weight})'),
            if (r.aiError != null) ...[
              const SizedBox(height: 6),
              Text(r.aiError!, key: const ValueKey('security-ai-error'),
                  style: theme.textTheme.bodySmall?.copyWith(color: cs.error)),
            ],
            const SizedBox(height: 8),
            Text(
              'Bitte prüfe die Analyse selbst. Keine Prüfung erkennt jeden Angriff – '
              'im Zweifel keine Links öffnen, keine Anhänge starten und den Absender auf bekanntem Weg kontaktieren.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            if (inJunk)
              Text('Die Mail liegt bereits im Spam-Ordner.', style: theme.textTheme.bodySmall)
            else
              Wrap(spacing: 8, runSpacing: 8, children: [
                r.level == RiskLevel.safe
                    ? OutlinedButton.icon(
                        key: const ValueKey('security-spam'),
                        onPressed: () => _toSpam(s, d.item),
                        icon: const Icon(Icons.report_outlined, size: 18),
                        label: const Text('In Spam verschieben'),
                      )
                    : FilledButton.icon(
                        key: const ValueKey('security-spam'),
                        style: FilledButton.styleFrom(backgroundColor: bg, foregroundColor: fg),
                        onPressed: () => _toSpam(s, d.item),
                        icon: const Icon(Icons.report, size: 18),
                        label: const Text('In Spam verschieben'),
                      ),
                TextButton(
                  key: const ValueKey('security-close'),
                  onPressed: () => setState(() => _security = null),
                  child: const Text('Ausblenden'),
                ),
              ]),
          ]),
        ),
      ]),
    );
  }
}


/// Einladung oder .ics-Anhang: Termin anzeigen, in einen Kalender übernehmen, zu-/absagen.
class _InviteCard extends StatefulWidget {
  final String ics;
  final MailDetail detail;
  const _InviteCard({super.key, required this.ics, required this.detail});

  @override
  State<_InviteCard> createState() => _InviteCardState();
}

class _InviteCardState extends State<_InviteCard> {
  late final List<CalEvent> _events = eventsFromIcs(widget.ics, '');
  late final String _method = icsMethod(widget.ics);
  String? _answered;
  bool _busy = false;

  Future<void> _answer(AppState s, CalEvent e, String partstat) async {
    if (partstat != 'DECLINED') {
      final saved = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => EventEditScreen(template: e)));
      if (saved != true || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      await s.answerInvite(widget.detail.item.accountId, e, partstat);
      if (mounted) setState(() => _answered = partstat);
      s.toast('Antwort gesendet: ${inviteAnswers[partstat]}');
    } catch (err) {
      s.toast(AppState.errText(err));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeCancelled(AppState s, CalEvent e) async {
    var n = 0;
    for (final src in s.calendar.targets) {
      for (final x in [...?s.calendar.events[src.id]].where((x) => x.uid == e.uid && x.recurrenceId == e.recurrenceId)) {
        try {
          await s.calendar.deleteEvent(x);
          n++;
        } catch (err) {
          s.toast(AppState.errText(err));
        }
      }
    }
    s.toast(n == 0 ? 'Der Termin steht in keinem Kalender.' : 'Termin aus dem Kalender entfernt');
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final theme = Theme.of(context);
    if (_events.isEmpty) return const SizedBox.shrink();
    final e = _events.firstWhere((x) => x.recurrenceId == null, orElse: () => _events.first);
    final known = s.calendar.sources.where((src) => (s.calendar.events[src.id] ?? const <CalEvent>[]).any((x) => x.uid == e.uid)).toList();
    final isInvite = _method == 'REQUEST' && e.organizer.isNotEmpty;
    final cancelled = _method == 'CANCEL';
    final when = '${_fmtDay(e.start)} · ${occurrenceTime(CalOccurrence(e, e.start, e.end))}';
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(cancelled ? Icons.event_busy : Icons.event, color: cancelled ? theme.colorScheme.error : theme.colorScheme.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                cancelled
                    ? 'Termin abgesagt: ${e.title}'
                    : (_events.length > 1 && _events.where((x) => x.recurrenceId == null).length > 1
                        ? '${_events.length} Termine im Anhang'
                        : (isInvite ? 'Einladung: ${e.title}' : 'Termin: ${e.title}')),
                style: theme.textTheme.titleSmall,
              ),
            ),
          ]),
          const SizedBox(height: 4),
          Text(when + (e.rrule.isNotEmpty ? ' · ${repeatLabel(e.rrule)}' : '')),
          if (e.location.isNotEmpty) Text(e.location, style: theme.textTheme.bodySmall),
          if (e.organizer.isNotEmpty) Text('Organisator: ${e.organizer}', style: theme.textTheme.bodySmall),
          if (known.isNotEmpty)
            Text('Steht bereits in: ${known.map((k) => k.name).join(', ')}', style: theme.textTheme.bodySmall),
          if (_answered != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('Deine Antwort: ${inviteAnswers[_answered]}', style: TextStyle(color: theme.colorScheme.primary)),
            ),
          const SizedBox(height: 8),
          if (_busy)
            const LinearProgressIndicator()
          else
            Wrap(spacing: 8, runSpacing: 4, children: [
              if (cancelled)
                OutlinedButton.icon(
                  key: const ValueKey('invite-remove'),
                  icon: const Icon(Icons.event_busy),
                  label: const Text('Aus Kalender entfernen'),
                  onPressed: () => _removeCancelled(s, e),
                )
              else if (isInvite) ...[
                FilledButton.icon(
                  key: const ValueKey('invite-accept'),
                  icon: const Icon(Icons.check),
                  label: const Text('Zusagen'),
                  onPressed: () => _answer(s, e, 'ACCEPTED'),
                ),
                OutlinedButton(
                  key: const ValueKey('invite-tentative'),
                  onPressed: () => _answer(s, e, 'TENTATIVE'),
                  child: const Text('Vielleicht'),
                ),
                OutlinedButton(
                  key: const ValueKey('invite-decline'),
                  onPressed: () => _answer(s, e, 'DECLINED'),
                  child: const Text('Absagen'),
                ),
                TextButton(
                  key: const ValueKey('invite-import'),
                  onPressed: () => importEvents(context, s, _events),
                  child: const Text('Nur eintragen'),
                ),
              ] else
                FilledButton.icon(
                  key: const ValueKey('invite-import'),
                  icon: const Icon(Icons.event_available),
                  label: const Text('In Kalender übernehmen'),
                  onPressed: () => importEvents(context, s, _events),
                ),
            ]),
        ]),
      ),
    );
  }
}

String _fmtDay(DateTime d) => DateFormat('EE, d. MMMM yyyy', 'de_DE').format(d);
