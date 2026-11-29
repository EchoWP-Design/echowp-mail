import 'dart:typed_data';

/// Baut eine kleine Outlook-.msg-Datei (Compound File, Version 3) für Tests:
/// kleine Eigenschaften im Mini-Stream, der Anhang (> 4096 Byte) in normalen Sektoren.
Uint8List buildTestMsg({
  required String subject,
  required String body,
  required String fromName,
  required String fromEmail,
  required String to,
  required DateTime sent,
  required String attachmentName,
  required Uint8List attachment,
}) {
  Uint8List u16(String s) {
    final b = BytesBuilder();
    for (final c in s.codeUnits) {
      b
        ..addByte(c & 0xFF)
        ..addByte(c >> 8);
    }
    b.add([0, 0]);
    return b.toBytes();
  }

  // Eigenschaften-Stream der Nachricht: 32 Byte Kopf + Eintrag PR_CLIENT_SUBMIT_TIME (0x0039, PT_SYSTIME)
  final props = ByteData(48);
  final ft = sent.toUtc().difference(DateTime.utc(1601)).inMicroseconds * 10;
  props.setUint32(32, (0x0039 << 16) | 0x0040, Endian.little);
  props.setUint32(36, 6, Endian.little);
  props.setUint32(40, ft & 0xFFFFFFFF, Endian.little);
  props.setUint32(44, ft ~/ 4294967296, Endian.little);

  // (Name, Typ, Inhalt, Kinder-Indizes)
  final entries = <(String, int, Uint8List?)>[
    ('Root Entry', 5, null),
    ('__substg1.0_0037001F', 2, u16(subject)),
    ('__substg1.0_1000001F', 2, u16(body)),
    ('__substg1.0_0C1A001F', 2, u16(fromName)),
    ('__substg1.0_5D01001F', 2, u16(fromEmail)),
    ('__substg1.0_0E04001F', 2, u16(to)),
    ('__properties_version1.0', 2, props.buffer.asUint8List()),
    ('__attach_version1.0_#00000000', 1, null),
    ('__substg1.0_3707001F', 2, u16(attachmentName)),
    ('__substg1.0_37010102', 2, attachment),
  ];
  const sec = 512, mini = 64, cutoff = 4096;
  const endChain = 0xFFFFFFFE, free = 0xFFFFFFFF, fatSect = 0xFFFFFFFD;

  // Mini-Stream und Mini-FAT
  final miniStream = BytesBuilder();
  final miniFat = <int>[];
  final starts = List<int>.filled(entries.length, endChain);
  for (var i = 0; i < entries.length; i++) {
    final data = entries[i].$3;
    if (data == null || data.length >= cutoff) continue;
    final first = miniFat.length;
    final n = (data.length + mini - 1) ~/ mini;
    for (var k = 0; k < n; k++) {
      miniFat.add(k == n - 1 ? endChain : first + k + 1);
    }
    starts[i] = n == 0 ? endChain : first;
    miniStream.add(data);
    miniStream.add(Uint8List((n * mini) - data.length));
  }
  final miniBytes = miniStream.toBytes();

  // Sektoren: 0 = FAT, 1..3 = Verzeichnis, 4 = Mini-FAT, dann Mini-Stream, dann große Streams
  final sectors = <Uint8List>[];
  final fat = <int>[];
  int alloc(Uint8List data) {
    final n = data.isEmpty ? 1 : (data.length + sec - 1) ~/ sec;
    final first = sectors.length;
    for (var k = 0; k < n; k++) {
      final s = Uint8List(sec);
      final end = (k + 1) * sec > data.length ? data.length : (k + 1) * sec;
      if (k * sec < data.length) s.setRange(0, end - k * sec, data.sublist(k * sec, end));
      sectors.add(s);
      fat.add(k == n - 1 ? endChain : first + k + 1);
    }
    return first;
  }

  sectors.add(Uint8List(sec)); // FAT-Platzhalter
  fat.add(fatSect);
  final dirStart = sectors.length;
  final dir = Uint8List(((entries.length + 3) ~/ 4) * 4 * 128);
  alloc(dir); // Platzhalter, wird unten gefüllt
  final miniFatBytes = ByteData(((miniFat.length * 4 + sec - 1) ~/ sec) * sec);
  for (var i = 0; i < miniFatBytes.lengthInBytes ~/ 4; i++) {
    miniFatBytes.setUint32(i * 4, i < miniFat.length ? miniFat[i] : free, Endian.little);
  }
  final miniFatStart = alloc(miniFatBytes.buffer.asUint8List());
  final miniStreamStart = alloc(miniBytes);
  for (var i = 0; i < entries.length; i++) {
    final data = entries[i].$3;
    if (data != null && data.length >= cutoff) starts[i] = alloc(data);
  }

  // Verzeichnis (Geschwister als Kette über „rechts“)
  final dd = ByteData.sublistView(dir);
  for (var i = 0; i < dir.length ~/ 128; i++) {
    final off = i * 128;
    dd.setUint32(off + 68, free, Endian.little);
    dd.setUint32(off + 72, free, Endian.little);
    dd.setUint32(off + 76, free, Endian.little);
    if (i >= entries.length) continue;
    final (name, type, data) = entries[i];
    final n = name.codeUnits;
    for (var k = 0; k < n.length; k++) {
      dd.setUint16(off + k * 2, n[k], Endian.little);
    }
    dd.setUint16(off + 64, (n.length + 1) * 2, Endian.little);
    dir[off + 66] = type;
    dir[off + 67] = 1;
    int? right;
    if (i >= 1 && i <= 6) right = i + 1;
    if (i == 8) right = 9;
    if (right != null) dd.setUint32(off + 72, right, Endian.little);
    if (i == 0) dd.setUint32(off + 76, 1, Endian.little);
    if (i == 7) dd.setUint32(off + 76, 8, Endian.little);
    final start = i == 0 ? miniStreamStart : (type == 2 ? starts[i] : 0);
    final size = i == 0 ? miniBytes.length : (data?.length ?? 0);
    dd.setUint32(off + 116, start, Endian.little);
    dd.setUint32(off + 120, size, Endian.little);
  }
  for (var k = 0; k < dir.length ~/ sec; k++) {
    sectors[dirStart + k] = Uint8List.fromList(dir.sublist(k * sec, (k + 1) * sec));
  }
  final fatBytes = ByteData(sec);
  for (var i = 0; i < sec ~/ 4; i++) {
    fatBytes.setUint32(i * 4, i < fat.length ? fat[i] : free, Endian.little);
  }
  sectors[0] = fatBytes.buffer.asUint8List();

  final h = ByteData(512);
  const sig = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1];
  for (var i = 0; i < 8; i++) {
    h.setUint8(i, sig[i]);
  }
  h.setUint16(0x18, 0x3E, Endian.little);
  h.setUint16(0x1A, 3, Endian.little);
  h.setUint16(0x1C, 0xFFFE, Endian.little);
  h.setUint16(0x1E, 9, Endian.little);
  h.setUint16(0x20, 6, Endian.little);
  h.setUint32(0x2C, 1, Endian.little);
  h.setUint32(0x30, dirStart, Endian.little);
  h.setUint32(0x38, cutoff, Endian.little);
  h.setUint32(0x3C, miniFatStart, Endian.little);
  h.setUint32(0x40, miniFatBytes.lengthInBytes ~/ sec, Endian.little);
  h.setUint32(0x44, endChain, Endian.little);
  h.setUint32(0x48, 0, Endian.little);
  for (var i = 0; i < 109; i++) {
    h.setUint32(0x4C + i * 4, i == 0 ? 0 : free, Endian.little);
  }
  final out = BytesBuilder()..add(h.buffer.asUint8List());
  for (final s in sectors) {
    out.add(s);
  }
  return out.toBytes();
}
