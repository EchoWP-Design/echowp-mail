import 'package:flutter/material.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:html/dom.dart' as dom;

import '../html_prepare.dart';
import '../mail_service.dart' show htmlToText;

/// Zeigt das (aufbereitete) HTML einer Mail an – mit Rückfallstufen, falls der HTML-Baustein
/// an einer Mail scheitert (früher stand dann nur ein rotes ❌ in einem weißen Balken):
///
/// 1. aufbereitetes HTML ([prepared]),
/// 2. vereinfachtes HTML ohne Stilangaben, Farben und Tabellenlayout,
/// 3. Textfassung der Mail ([fallbackText]).
class MailHtmlView extends StatefulWidget {
  /// Aufbereitetes HTML (aus `prepareMailHtml`).
  final PreparedHtml prepared;

  /// Ursprüngliches HTML der Mail (für die vereinfachte Fassung).
  final String source;

  final bool loadImages;

  /// Textfassung der Mail (text/plain oder aus dem HTML gewonnen).
  final String fallbackText;

  final Future<bool> Function(String url)? onTapUrl;

  const MailHtmlView({
    super.key,
    required this.prepared,
    required this.source,
    required this.loadImages,
    required this.fallbackText,
    this.onTapUrl,
  });

  @override
  State<MailHtmlView> createState() => MailHtmlViewState();
}

/// Stufen der Anzeige.
enum MailHtmlStage { html, simple, text }

class MailHtmlViewState extends State<MailHtmlView> {
  MailHtmlStage stage = MailHtmlStage.html;
  PreparedHtml? _simple;
  bool _stepScheduled = false;

  @override
  void didUpdateWidget(MailHtmlView old) {
    super.didUpdateWidget(old);
    if (!identical(old.prepared, widget.prepared) || old.source != widget.source) {
      stage = MailHtmlStage.html;
      _simple = null;
    }
  }

  /// Nächste Stufe (nach dem aktuellen Bild, da der Fehler beim Aufbau gemeldet wird).
  void _step() {
    if (_stepScheduled) return;
    _stepScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _stepScheduled = false;
      if (!mounted) return;
      setState(() {
        if (stage == MailHtmlStage.html) {
          stage = MailHtmlStage.simple;
          _prepareSimple();
        } else {
          stage = MailHtmlStage.text;
        }
      });
    });
  }

  void _prepareSimple() {
    final src = widget.source;
    try {
      prepareMailHtmlAsync(src, loadImages: widget.loadImages, safe: true).then((p) {
        if (!mounted || widget.source != src || stage != MailHtmlStage.simple) return;
        setState(() => _simple = p);
      }, onError: (_) {
        if (mounted && stage == MailHtmlStage.simple) setState(() => stage = MailHtmlStage.text);
      });
    } catch (_) {
      stage = MailHtmlStage.text;
    }
  }

  Widget? _onError(BuildContext context, dom.Element element, dynamic error) {
    // Einzelnes Bild nicht ladbar (z. B. eingebettet über cid:) → nur ein Platzhalter
    if (element.localName == 'img') {
      return const Text('[Bild]', style: TextStyle(color: Color(0xFF888888)));
    }
    // Die ganze Mail ließ sich nicht aufbauen → nächste Stufe
    _step();
    return const SizedBox.shrink();
  }

  Widget _html(PreparedHtml p) => RepaintBoundary(
        child: Container(
          color: Colors.white,
          padding: const EdgeInsets.all(8),
          child: DefaultTextStyle(
            style: const TextStyle(color: Colors.black87, fontSize: 15),
            child: HtmlWidget(
              p.html,
              key: ObjectKey(p),
              textStyle: const TextStyle(color: Colors.black87, fontSize: 15),
              onTapUrl: widget.onTapUrl,
              onErrorBuilder: _onError,
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    switch (stage) {
      case MailHtmlStage.html:
        return _html(widget.prepared);
      case MailHtmlStage.simple:
        final s = _simple;
        if (s == null) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: LinearProgressIndicator(),
          );
        }
        return Column(
          key: const ValueKey('html-simple'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [_note(context, 'Vereinfachte Darstellung – das Original-Layout ließ sich nicht anzeigen.'), _html(s)],
        );
      case MailHtmlStage.text:
        return Column(
          key: const ValueKey('html-text'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _note(context, 'Textfassung – die HTML-Darstellung dieser Mail ist fehlgeschlagen.'),
            Text(widget.fallbackText.trim().isEmpty ? htmlToText(widget.source) : widget.fallbackText,
                style: Theme.of(context).textTheme.bodyLarge),
          ],
        );
    }
  }

  Widget _note(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(children: [
          const Icon(Icons.info_outline, size: 18),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: Theme.of(context).textTheme.bodySmall)),
        ]),
      );
}
