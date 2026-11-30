import 'package:flutter/foundation.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

/// HTML einer Mail, aufbereitet für die Anzeige.
class PreparedHtml {
  /// Bereinigtes HTML (ohne Skripte, Stilblöcke, Kommentare, versteckte Teile).
  final String html;

  /// Enthält die Mail externe Bilder/Hintergründe (Tracking)?
  final bool hasRemote;

  const PreparedHtml(this.html, this.hasRemote);
}

/// Ab dieser Länge wird im Hintergrund (eigener Isolate) aufbereitet.
const prepareAsyncFrom = 20000;

/// Tabellen, in denen noch so viele Tabellen-Ebenen stecken (sich selbst mitgezählt),
/// werden in einfache Blöcke umgewandelt. Verschachtelte Layout-Tabellen (Newsletter,
/// Bestellbestätigungen) kosten beim Anzeigen sonst exponentiell Zeit – die App hing.
const maxTableNesting = 2;

/// Bereitet [html] im Hintergrund auf, bei kurzen Mails direkt.
Future<PreparedHtml> prepareMailHtmlAsync(String html, {required bool loadImages}) {
  if (html.length < prepareAsyncFrom) {
    return SynchronousFuture(prepareMailHtml(html, loadImages: loadImages));
  }
  return compute(_prepareIsolate, (html, loadImages));
}

PreparedHtml _prepareIsolate((String, bool) a) => prepareMailHtml(a.$1, loadImages: a.$2);

final _remoteUrl = RegExp(r'^\s*(https?:)?//', caseSensitive: false);
final _cssRemote = RegExp(r'''url\(\s*["']?\s*(https?:)?//[^)]*\)''', caseSensitive: false);
final _displayNone = RegExp(r'(^|;)\s*display\s*:\s*none', caseSensitive: false);

/// Bereitet Mail-HTML für die Anzeige auf (läuft auch in einem Isolate).
PreparedHtml prepareMailHtml(String html, {required bool loadImages}) {
  final dom.Document doc;
  try {
    doc = html_parser.parse(html);
  } catch (_) {
    return PreparedHtml(html, _cssRemote.hasMatch(html));
  }
  final body = doc.body;
  if (body == null) return PreparedHtml(html, false);

  var hasRemote = false;

  // Was nicht angezeigt wird, kommt gar nicht erst in die Anzeige
  for (final e in body.querySelectorAll('script, style, link, meta, title, object, embed, iframe').toList()) {
    e.remove();
  }
  _removeComments(body);
  for (final e in body.querySelectorAll('[style], [hidden]').toList()) {
    if (e.attributes.containsKey('hidden') || _displayNone.hasMatch(e.attributes['style'] ?? '')) e.remove();
  }

  // Externe Inhalte (Tracking-Pixel) erst nach Freigabe
  for (final img in body.querySelectorAll('img').toList()) {
    final src = img.attributes['src'] ?? '';
    if (!_remoteUrl.hasMatch(src)) continue;
    hasRemote = true;
    if (loadImages) continue;
    final w = int.tryParse(img.attributes['width'] ?? '');
    final h = int.tryParse(img.attributes['height'] ?? '');
    if ((w != null && w <= 2) || (h != null && h <= 2)) {
      img.remove(); // Zählpixel
      continue;
    }
    final alt = (img.attributes['alt'] ?? '').trim();
    final span = dom.Element.tag('span')
      ..attributes['style'] = 'color:#888'
      ..text = alt.isEmpty ? '[Bild]' : '[Bild: ${alt.length > 60 ? '${alt.substring(0, 60)}…' : alt}]';
    img.replaceWith(span);
  }
  for (final e in body.querySelectorAll('[background]').toList()) {
    if (!_remoteUrl.hasMatch(e.attributes['background'] ?? '')) continue;
    hasRemote = true;
    if (!loadImages) e.attributes.remove('background');
  }
  for (final e in body.querySelectorAll('[style]').toList()) {
    final st = e.attributes['style']!;
    if (!_cssRemote.hasMatch(st)) continue;
    hasRemote = true;
    if (!loadImages) e.attributes['style'] = st.replaceAll(_cssRemote, 'none');
  }

  _flattenTables(body);

  final bg = body.attributes['bgcolor'];
  final out = body.innerHtml;
  return PreparedHtml(bg == null ? out : '<div style="background-color:$bg">$out</div>', hasRemote);
}

void _removeComments(dom.Node n) {
  for (final c in n.nodes.toList()) {
    if (c is dom.Comment) {
      c.remove();
    } else if (c.hasChildNodes()) {
      _removeComments(c);
    }
  }
}

/// Wandelt Tabellen mit zu vielen eingebetteten Tabellen-Ebenen in Blöcke um.
/// Gibt die Tabellen-Tiefe des Teilbaums zurück (nach dem Umwandeln).
int _flattenTables(dom.Element e) {
  var inner = 0;
  for (final c in e.children.toList()) {
    final d = _flattenTables(c);
    if (d > inner) inner = d;
  }
  if (e.localName != 'table') return inner;
  final depth = inner + 1;
  if (depth <= maxTableNesting) return depth;
  _tableToBlocks(e);
  return inner;
}

const _tableParts = {'table', 'tbody', 'thead', 'tfoot', 'tr', 'td', 'th', 'caption', 'colgroup', 'col'};
final _sizeCss = RegExp(r'(^|;)\s*(min-|max-)?(width|height)\s*:[^;]*', caseSensitive: false);

/// Ersetzt die Tabelle und ihre eigenen Zeilen/Zellen (nicht eingebettete Tabellen) durch <div>.
void _tableToBlocks(dom.Element table) {
  void convert(dom.Element el) {
    for (final c in el.children.toList()) {
      if (c.localName == 'table') continue; // eingebettete (schon geprüfte) Tabelle bleibt
      if (_tableParts.contains(c.localName)) convert(c);
    }
    if (el.localName == 'col' || el.localName == 'colgroup') {
      el.remove();
      return;
    }
    final div = dom.Element.tag('div');
    final css = <String>[];
    final bg = el.attributes['bgcolor'];
    if (bg != null && bg.trim().isNotEmpty) css.add('background-color:${bg.trim()}');
    final align = el.attributes['align'];
    if (el.localName != 'table' && align != null && const ['left', 'right', 'center'].contains(align.toLowerCase())) {
      css.add('text-align:${align.toLowerCase()}');
    }
    final pad = int.tryParse(el.attributes['cellpadding'] ?? '');
    if (el.localName == 'table' && pad != null && pad > 0) css.add('padding:${pad}px');
    final st = (el.attributes['style'] ?? '').replaceAll(_sizeCss, '').trim();
    if (st.isNotEmpty) css.add(st.startsWith(';') ? st.substring(1) : st);
    if (css.isNotEmpty) div.attributes['style'] = css.join(';');
    for (final n in el.nodes.toList()) {
      div.append(n);
    }
    el.replaceWith(div);
  }

  convert(table);
}
