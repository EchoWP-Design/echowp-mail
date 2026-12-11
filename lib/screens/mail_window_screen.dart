import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../attachment_open.dart';
import '../html_prepare.dart';
import '../mail_service.dart';
import '../mail_window.dart';
import '../models.dart';
import '../security_check.dart' show attachmentOpenable;
import '../theme.dart';
import '../widgets/mail_html_view.dart';

/// Programm im eigenen Mail-Fenster (Windows, Doppelklick in der Liste).
class MailWindowApp extends StatelessWidget {
  final MailWindowArgs args;
  const MailWindowApp({super.key, required this.args});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'EchoWP-Mail',
      debugShowCheckedModeBanner: false,
      themeMode: args.theme,
      theme: echoTheme(Brightness.light),
      darkTheme: echoTheme(Brightness.dark),
      home: MailWindowScreen(args: args),
    );
  }
}

/// Anzeige einer Mail im eigenen Fenster. Aktionen, die das Konto brauchen (Antworten,
/// Weiterleiten, Archivieren, Löschen), erledigt das Hauptfenster.
class MailWindowScreen extends StatefulWidget {
  final MailWindowArgs args;

  /// Austauschbar für Tests: Auftrag an das Hauptfenster.
  final Future<bool> Function(String method, MailWindowArgs args, [Map<String, dynamic> extra])? sendToMain;

  /// Austauschbar für Tests: Fenster schließen.
  final VoidCallback? onClose;

  const MailWindowScreen({super.key, required this.args, this.sendToMain, this.onClose});

  @override
  State<MailWindowScreen> createState() => _MailWindowScreenState();
}

class _MailWindowScreenState extends State<MailWindowScreen> {
  late final MailDetail? _detail;
  Object? _error;
  bool _loadImages = false;
  PreparedHtml? _prep;
  bool? _prepImages;

  @override
  void initState() {
    super.initState();
    MailDetail? d;
    try {
      d = widget.args.detail();
    } catch (e) {
      _error = e;
    }
    _detail = d;
    HardwareKeyboard.instance.addHandler(_key);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final subj = widget.args.subject.trim();
      MailWindows.placeOwnWindow('${subj.isEmpty ? '(kein Betreff)' : subj} – EchoWP-Mail');
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_key);
    super.dispose();
  }

  bool _key(KeyEvent e) {
    if (e is! KeyDownEvent) return false;
    if (e.logicalKey == LogicalKeyboardKey.escape) {
      _close();
      return true;
    }
    return false;
  }

  Future<bool> _send(String method, [Map<String, dynamic> extra = const {}]) =>
      (widget.sendToMain ?? MailWindows.send)(method, widget.args, extra);

  void _close() => (widget.onClose ?? MailWindows.closeOwnWindow)();

  Future<void> _action(String method) async {
    final ok = await _send(method);
    if (!ok) {
      _snack('Das Hauptfenster von EchoWP-Mail ist nicht geöffnet.');
      return;
    }
    // Archiviert/gelöscht: Fenster schließen („Rückgängig“ steht im Hauptfenster)
    if (method == 'archive' || method == 'delete') _close();
  }

  PreparedHtml? _prepared(MailDetail d) {
    if (_prep != null && _prepImages == _loadImages) return _prep;
    _prepImages = _loadImages;
    _prep = null;
    final images = _loadImages;
    prepareMailHtmlAsync(d.html!, loadImages: images).then((p) {
      if (!mounted || images != _loadImages) return;
      setState(() => _prep = p);
    }, onError: (_) {});
    return _prep;
  }

  Future<bool> _openLink(String url) async {
    final uri = Uri.tryParse(url.trim());
    final scheme = uri?.scheme.toLowerCase();
    if (uri == null || !const ['http', 'https', 'mailto'].contains(scheme)) {
      _snack('Dieser Link-Typ wird aus Sicherheitsgründen nicht geöffnet.');
      return true;
    }
    if (scheme == 'mailto') {
      await _send('mailto', {'to': uri.path});
      return true;
    }
    await launchUrl(uri, mode: LaunchMode.externalApplication);
    return true;
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _openAttachment(MailDetail d, AttachmentInfo a) async {
    final bytes = d.attachmentBytes(a);
    if (bytes == null) return _snack('Anhang konnte nicht gelesen werden.');
    if (!attachmentOpenable(a.name)) return _saveAttachment(d, a);
    try {
      final ok = await AttachmentOpener.open(a.name, bytes);
      if (!ok) _snack('Kein Programm zum Öffnen von „${a.name}“ gefunden – über den Pfeil speichern.');
    } catch (e) {
      _snack('Öffnen fehlgeschlagen: $e');
    }
  }

  Future<void> _saveAttachment(MailDetail d, AttachmentInfo a) async {
    final bytes = d.attachmentBytes(a);
    if (bytes == null) return _snack('Anhang konnte nicht gelesen werden.');
    try {
      final path = await FilePicker.platform.saveFile(dialogTitle: 'Anhang speichern', fileName: a.name, bytes: bytes);
      if (path != null && Platform.isWindows) await File(path).writeAsBytes(bytes, flush: true);
      if (path != null) _snack('Gespeichert: $path');
    } catch (e) {
      _snack('Speichern fehlgeschlagen: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _detail;
    return Scaffold(
      body: Column(children: [
        Material(
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(children: [
              IconButton(tooltip: 'Antworten', icon: const Icon(Icons.reply), onPressed: () => _action('reply')),
              IconButton(
                  tooltip: 'Allen antworten', icon: const Icon(Icons.reply_all), onPressed: () => _action('replyAll')),
              IconButton(tooltip: 'Weiterleiten', icon: const Icon(Icons.forward), onPressed: () => _action('forward')),
              const Spacer(),
              IconButton(
                  tooltip: 'Archivieren', icon: const Icon(Icons.archive_outlined), onPressed: () => _action('archive')),
              IconButton(tooltip: 'Löschen', icon: const Icon(Icons.delete_outline), onPressed: () => _action('delete')),
              IconButton(tooltip: 'Fenster schließen (Esc)', icon: const Icon(Icons.close), onPressed: _close),
            ]),
          ),
        ),
        Expanded(
          child: d == null
              ? Center(child: Text('Die Mail konnte nicht angezeigt werden.\n$_error', textAlign: TextAlign.center))
              : _content(d),
        ),
      ]),
    );
  }

  Widget _content(MailDetail d) {
    final theme = Theme.of(context);
    final when = DateFormat('EEEE, d. MMMM y, HH:mm', 'de_DE').format(d.item.date);
    final prep = d.html != null ? _prepared(d) : null;
    return SelectionArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          Text(d.subject, style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(d.item.fromName.isEmpty ? d.item.fromEmail : '${d.item.fromName} <${d.item.fromEmail}>',
              style: theme.textTheme.titleSmall),
          if (d.to.isNotEmpty) Text('An: ${d.to}', style: theme.textTheme.bodySmall),
          if (d.cc.isNotEmpty) Text('Cc: ${d.cc}', style: theme.textTheme.bodySmall),
          Text(when, style: theme.textTheme.bodySmall),
          if (d.attachments.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final a in d.attachments)
                InputChip(
                  avatar: const Icon(Icons.attach_file, size: 18),
                  label: Text('${a.name} (${a.sizeText})'),
                  onPressed: () => _openAttachment(d, a),
                  deleteIcon: const Icon(Icons.download, size: 18),
                  deleteButtonTooltipMessage: 'Speichern',
                  onDeleted: () => _saveAttachment(d, a),
                ),
            ]),
          ],
          const SizedBox(height: 12),
          const Divider(),
          const SizedBox(height: 12),
          if (d.html != null && !_loadImages && (prep?.hasRemote ?? false))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(children: [
                const Icon(Icons.image_not_supported_outlined, size: 18),
                const SizedBox(width: 8),
                const Expanded(child: Text('Externe Bilder blockiert (Schutz vor Tracking)')),
                TextButton(onPressed: () => setState(() => _loadImages = true), child: const Text('Bilder laden')),
              ]),
            ),
          if (d.html == null)
            Text(d.text, style: theme.textTheme.bodyLarge)
          else if (prep == null)
            const Padding(padding: EdgeInsets.symmetric(vertical: 24), child: LinearProgressIndicator())
          else
            MailHtmlView(
              key: ObjectKey(prep),
              prepared: prep,
              source: d.html!,
              loadImages: _loadImages,
              fallbackText: d.text,
              onTapUrl: _openLink,
            ),
        ],
      ),
    );
  }
}
