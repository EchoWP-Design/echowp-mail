import 'package:enough_mail/enough_mail.dart' as em;

/// Zeichen, die in einer (vereinfachten) Mailadresse nicht vorkommen dürfen.
const _bad = r'\s@<>(),;:\\\[\]"\x00-\x1F';
final _emailRe = RegExp('^[^$_bad]+@[^$_bad]+\\.[^$_bad]+\$');
final _emailFindRe = RegExp('[^$_bad]+@[^$_bad]+\\.[^$_bad]*[^$_bad.]');

bool isValidEmail(String s) => _emailRe.hasMatch(s);

/// Bereinigt einen Anzeigenamen: keine spitzen Klammern, Anführungszeichen,
/// Zeilenumbrüche, keine eingebettete Mailadresse (z. B. „Max Muster max@x.de“).
String cleanPersonalName(String? name, [String? email]) {
  var n = name ?? '';
  if (email != null && email.isNotEmpty) {
    n = n.replaceAll(RegExp('(mailto:)?${RegExp.escape(email)}', caseSensitive: false), ' ');
  }
  n = n
      .replaceAll(RegExp(r'[<>"\\\x00-\x1F\x7F]'), ' ')
      .replaceAll(RegExp(r'\(\s*\)|\[\s*\]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceAll(RegExp(r'^[,;:\-–\s]+|[,;:\-–\s]+$'), '');
  if (email != null && n.toLowerCase() == email.toLowerCase()) return '';
  return n;
}

/// Macht aus einer (evtl. schief geparsten) Absenderadresse eine saubere:
/// Adresse gültig, Name ohne Klammern/Adresse.
em.MailAddress cleanAddress(em.MailAddress a) {
  var email = a.email.trim().replaceFirst(RegExp(r'^mailto:', caseSensitive: false), '');
  var name = a.personalName ?? '';
  if (!isValidEmail(email)) {
    final m = _emailFindRe.firstMatch(email) ?? _emailFindRe.firstMatch(name);
    if (m != null) {
      final found = m.group(0)!;
      name = '$name ${email.replaceFirst(found, ' ')}';
      email = found;
    }
  }
  final n = cleanPersonalName(name, email);
  return em.MailAddress(n.isEmpty ? null : n, email);
}

/// So steht eine Adresse im Empfängerfeld: `Max Muster <max@x.de>`,
/// Namen mit Komma/Semikolon in Anführungszeichen: `"Muster, Max" <max@x.de>`.
String formatAddress(em.MailAddress a) {
  final c = cleanAddress(a);
  return formatNameEmail(c.personalName ?? '', c.email);
}

String formatNameEmail(String name, String email) {
  final n = cleanPersonalName(name, email);
  if (n.isEmpty) return email;
  return n.contains(RegExp(r'[,;]')) ? '"$n" <$email>' : '$n <$email>';
}

/// Trennt an Komma/Semikolon, aber nicht innerhalb von "…" oder <…>.
/// Teile ohne @ (z. B. „Muster“ aus `Muster, Max <max@x.de>`) gehören zum
/// folgenden Teil.
List<String> splitAddressList(String input) {
  final parts = <String>[];
  final buf = StringBuffer();
  var quoted = false;
  var angle = 0;
  for (final ch in input.split('')) {
    if (ch == '"') {
      quoted = !quoted;
    } else if (!quoted && ch == '<') {
      angle++;
    } else if (!quoted && ch == '>' && angle > 0) {
      angle--;
    } else if (!quoted && angle == 0 && (ch == ',' || ch == ';')) {
      parts.add(buf.toString());
      buf.clear();
      continue;
    }
    buf.write(ch);
  }
  parts.add(buf.toString());

  final out = <String>[];
  var pending = '';
  for (final p in parts) {
    final s = p.trim();
    if (s.isEmpty) continue;
    if (!s.contains('@')) {
      pending = pending.isEmpty ? s : '$pending, $s';
      continue;
    }
    out.add(pending.isEmpty ? s : '$pending, $s');
    pending = '';
  }
  if (pending.isNotEmpty) out.add(pending); // führt zu „Ungültige Adresse“
  return out;
}

/// Zerlegt eine einzelne Adresse in beliebiger üblicher Schreibweise.
em.MailAddress parseAddress(String raw) {
  final s = raw.trim();
  String name;
  String inner;
  final angle = RegExp(r'^(.*)<([^<>]*)>\s*$').firstMatch(s);
  final paren = RegExp(r'^(\S+@\S+)\s*\((.*)\)\s*$').firstMatch(s);
  if (angle != null) {
    name = angle.group(1)!;
    inner = angle.group(2)!.trim();
  } else if (paren != null) {
    inner = paren.group(1)!;
    name = paren.group(2)!;
  } else {
    name = '';
    inner = s;
  }
  inner = inner.replaceFirst(RegExp(r'^mailto:', caseSensitive: false), '');
  String email;
  if (isValidEmail(inner)) {
    email = inner;
  } else {
    // z. B. „Max Muster max@x.de“ oder „<Max Muster max@x.de>“
    final all = _emailFindRe.allMatches(inner).map((m) => m.group(0)!).toSet();
    if (all.length != 1) throw FormatException('Ungültige Adresse: $s');
    email = all.first;
    name = '$name ${inner.replaceFirst(email, ' ')}';
  }
  final n = cleanPersonalName(name, email);
  return em.MailAddress(n.isEmpty ? null : n, email);
}

/// Zerlegt "Max <max@x.de>, anna@y.de" in Adressen.
List<em.MailAddress> parseAddresses(String input) =>
    [for (final s in splitAddressList(input)) parseAddress(s)];
