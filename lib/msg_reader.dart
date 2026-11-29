import 'dart:convert';
import 'dart:typed_data';

/// Liest Outlook-Nachrichten (.msg = „Compound File Binary“ mit MAPI-Eigenschaften).
/// Nur das, was zum Anzeigen nötig ist: Betreff, Absender, Empfänger, Datum, Text/HTML, Anhänge.
class MsgFile {
  final String subject;
  final String fromName;
  final String fromEmail;
  final String to;
  final String cc;
  final DateTime? date;
  final String text;
  final String? html;
  final String headers;
  final List<(String, Uint8List)> attachments;
  const MsgFile({
    required this.subject,
    required this.fromName,
    required this.fromEmail,
    required this.to,
    required this.cc,
    required this.date,
    required this.text,
    required this.html,
    required this.headers,
    required this.attachments,
  });

  static bool looksLikeMsg(Uint8List b) =>
      b.length > 512 && b[0] == 0xD0 && b[1] == 0xCF && b[2] == 0x11 && b[3] == 0xE0 && b[4] == 0xA1 && b[5] == 0xB1;

  factory MsgFile.parse(Uint8List bytes) {
    final cfb = _Cfb(bytes);
    final root = cfb.entries.first;
    final top = cfb.children(root);

    String? str(List<_Entry> scope, int id) {
      final hex = id.toRadixString(16).toUpperCase().padLeft(4, '0');
      for (final e in scope) {
        if (e.name == '__substg1.0_${hex}001F') return _utf16(cfb.read(e));
      }
      for (final e in scope) {
        if (e.name == '__substg1.0_${hex}001E') return latin1.decode(_trimZero(cfb.read(e)), allowInvalid: true);
      }
      return null;
    }

    Uint8List? bin(List<_Entry> scope, int id) {
      final hex = id.toRadixString(16).toUpperCase().padLeft(4, '0');
      for (final e in scope) {
        if (e.name == '__substg1.0_${hex}0102') return cfb.read(e);
      }
      return null;
    }

    final headers = str(top, 0x007D) ?? '';
    var fromEmail = str(top, 0x5D01) ?? '';
    if (fromEmail.isEmpty || !fromEmail.contains('@')) {
      final e = str(top, 0x0C1F) ?? '';
      if (e.contains('@')) fromEmail = e;
    }
    if (fromEmail.isEmpty) {
      final m = RegExp(r'^From:.*?<?([^\s<>"]+@[^\s<>"]+)>?', multiLine: true, caseSensitive: false).firstMatch(headers);
      if (m != null) fromEmail = m[1]!;
    }

    String? html = str(top, 0x1013);
    if (html == null) {
      final h = bin(top, 0x1013);
      if (h != null) html = _decodeHtml(h);
    }

    final atts = <(String, Uint8List)>[];
    for (final a in top.where((e) => e.type == 1 && e.name.startsWith('__attach_version1.0_'))) {
      final scope = cfb.children(a);
      final data = bin(scope, 0x3701);
      if (data == null) continue; // eingebettete Nachrichten o. Ä. auslassen
      var name = str(scope, 0x3707) ?? str(scope, 0x3704) ?? str(scope, 0x3001) ?? 'Anhang';
      if (name.trim().isEmpty) name = 'Anhang';
      atts.add((name.trim(), data));
    }

    DateTime? date;
    final props = top.where((e) => e.name == '__properties_version1.0').firstOrNull;
    if (props != null) {
      final p = cfb.read(props);
      final bd = ByteData.sublistView(p);
      for (var off = 32; off + 16 <= p.length; off += 16) {
        final tag = bd.getUint32(off, Endian.little);
        final type = tag & 0xFFFF, id = tag >> 16;
        if (type == 0x0040 && (id == 0x0E06 || id == 0x0039)) {
          final ft = bd.getUint32(off + 8, Endian.little) + bd.getUint32(off + 12, Endian.little) * 4294967296;
          final d = DateTime.utc(1601).add(Duration(microseconds: ft ~/ 10)).toLocal();
          if (id == 0x0039 || date == null) date = d;
        }
      }
    }
    if (date == null) {
      final m = RegExp(r'^Date:\s*(.+)$', multiLine: true, caseSensitive: false).firstMatch(headers);
      if (m != null) date = _parseRfcDate(m[1]!.trim());
    }

    return MsgFile(
      subject: str(top, 0x0037) ?? '',
      fromName: str(top, 0x0C1A) ?? str(top, 0x0042) ?? '',
      fromEmail: fromEmail,
      to: str(top, 0x0E04) ?? '',
      cc: str(top, 0x0E03) ?? '',
      date: date,
      text: str(top, 0x1000) ?? '',
      html: html,
      headers: headers,
      attachments: atts,
    );
  }

  static String _decodeHtml(Uint8List b) {
    final head = latin1.decode(b.sublist(0, b.length < 2048 ? b.length : 2048), allowInvalid: true).toLowerCase();
    if (head.contains('utf-8')) return utf8.decode(b, allowMalformed: true);
    return latin1.decode(b, allowInvalid: true);
  }

  static Uint8List _trimZero(Uint8List b) {
    var n = b.length;
    while (n > 0 && b[n - 1] == 0) {
      n--;
    }
    return b.sublist(0, n);
  }

  static String _utf16(Uint8List b) {
    final codes = <int>[];
    for (var i = 0; i + 1 < b.length; i += 2) {
      final c = b[i] | (b[i + 1] << 8);
      if (c == 0) break;
      codes.add(c);
    }
    return String.fromCharCodes(codes);
  }

  static DateTime? _parseRfcDate(String s) {
    const months = {'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6, 'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12};
    final m = RegExp(r'(\d{1,2})\s+(\w{3})\w*\s+(\d{4})\s+(\d{1,2}):(\d{2})(?::(\d{2}))?\s*([+-]\d{4})?').firstMatch(s);
    if (m == null) return null;
    final mon = months[m[2]!.toLowerCase()];
    if (mon == null) return null;
    var d = DateTime.utc(int.parse(m[3]!), mon, int.parse(m[1]!), int.parse(m[4]!), int.parse(m[5]!), int.parse(m[6] ?? '0'));
    final z = m[7];
    if (z != null) {
      final off = Duration(hours: int.parse(z.substring(1, 3)), minutes: int.parse(z.substring(3, 5)));
      d = z.startsWith('-') ? d.add(off) : d.subtract(off);
    }
    return d.toLocal();
  }
}

class _Entry {
  final String name;
  final int type;
  final int left, right, child;
  final int start;
  final int size;
  _Entry(this.name, this.type, this.left, this.right, this.child, this.start, this.size);
}

/// Minimaler Leser für das Compound-File-Format (MS-CFB).
class _Cfb {
  final Uint8List b;
  late final ByteData d = ByteData.sublistView(b);
  late final int sectorSize;
  late final int miniSize;
  late final int cutoff;
  late final List<int> fat;
  late final List<int> miniFat;
  late final List<_Entry> entries;
  late final Uint8List miniStream;

  static const _end = 0xFFFFFFFE;

  _Cfb(this.b) {
    if (b.length < 512 || b[0] != 0xD0 || b[1] != 0xCF) throw const FormatException('Keine Outlook-Nachricht (.msg)');
    sectorSize = 1 << d.getUint16(0x1E, Endian.little);
    miniSize = 1 << d.getUint16(0x20, Endian.little);
    cutoff = d.getUint32(0x38, Endian.little);
    // FAT-Sektoren aus DIFAT (Kopf + Kette)
    final fatSectors = <int>[];
    for (var i = 0; i < 109; i++) {
      final s = d.getUint32(0x4C + i * 4, Endian.little);
      if (s < 0xFFFFFFFA) fatSectors.add(s);
    }
    var difat = d.getUint32(0x44, Endian.little);
    var guard = 0;
    while (difat < 0xFFFFFFFA && guard++ < 10000) {
      final off = _off(difat);
      final per = sectorSize ~/ 4 - 1;
      for (var i = 0; i < per; i++) {
        final s = d.getUint32(off + i * 4, Endian.little);
        if (s < 0xFFFFFFFA) fatSectors.add(s);
      }
      difat = d.getUint32(off + per * 4, Endian.little);
    }
    fat = [
      for (final s in fatSectors)
        for (var i = 0; i < sectorSize ~/ 4; i++)
          if (_off(s) + i * 4 + 4 <= b.length) d.getUint32(_off(s) + i * 4, Endian.little)
    ];
    final dirData = _chain(d.getUint32(0x30, Endian.little));
    final dd = ByteData.sublistView(dirData);
    entries = [];
    for (var off = 0; off + 128 <= dirData.length; off += 128) {
      final nameLen = dd.getUint16(off + 64, Endian.little);
      final codes = <int>[];
      for (var i = 0; i + 1 < nameLen - 2 && i < 64; i += 2) {
        codes.add(dd.getUint16(off + i, Endian.little));
      }
      entries.add(_Entry(
        String.fromCharCodes(codes),
        dirData[off + 66],
        dd.getUint32(off + 68, Endian.little),
        dd.getUint32(off + 72, Endian.little),
        dd.getUint32(off + 76, Endian.little),
        dd.getUint32(off + 116, Endian.little),
        dd.getUint32(off + 120, Endian.little),
      ));
    }
    if (entries.isEmpty) throw const FormatException('Beschädigte .msg-Datei');
    final mf = _chain(d.getUint32(0x3C, Endian.little));
    final mfd = ByteData.sublistView(mf);
    miniFat = [for (var i = 0; i + 4 <= mf.length; i += 4) mfd.getUint32(i, Endian.little)];
    final root = entries.first;
    miniStream = root.start < 0xFFFFFFFA ? _chain(root.start, root.size) : Uint8List(0);
  }

  int _off(int sector) => (sector + 1) * sectorSize;

  Uint8List _chain(int start, [int? size]) {
    final out = BytesBuilder(copy: false);
    var s = start;
    var guard = 0;
    while (s < 0xFFFFFFFA && s != _end && guard++ < 1000000) {
      final off = _off(s);
      if (off >= b.length) break;
      out.add(Uint8List.sublistView(b, off, (off + sectorSize).clamp(0, b.length)));
      if (s >= fat.length) break;
      s = fat[s];
    }
    final all = out.toBytes();
    return size != null && size < all.length ? Uint8List.sublistView(all, 0, size) : all;
  }

  Uint8List read(_Entry e) {
    if (e.size < cutoff) {
      final out = BytesBuilder(copy: false);
      var s = e.start;
      var guard = 0;
      while (s < 0xFFFFFFFA && guard++ < 1000000) {
        final off = s * miniSize;
        if (off >= miniStream.length) break;
        out.add(Uint8List.sublistView(miniStream, off, (off + miniSize).clamp(0, miniStream.length)));
        if (s >= miniFat.length) break;
        s = miniFat[s];
      }
      final all = out.toBytes();
      return e.size < all.length ? Uint8List.sublistView(all, 0, e.size) : all;
    }
    return _chain(e.start, e.size);
  }

  /// Alle direkten Kinder einer Ablage (Rot-Schwarz-Baum über left/right).
  List<_Entry> children(_Entry storage) {
    final out = <_Entry>[];
    final stack = <int>[storage.child];
    final seen = <int>{};
    while (stack.isNotEmpty) {
      final i = stack.removeLast();
      if (i >= entries.length || !seen.add(i)) continue;
      final e = entries[i];
      out.add(e);
      stack
        ..add(e.left)
        ..add(e.right);
    }
    return out;
  }
}
