import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:win32/win32.dart';

import 'mail_service.dart' show safeFileName;

/// Anhänge mit dem passenden Programm des Systems öffnen (PDF-Betrachter, Bilder, Office …).
///
/// Die Datei wird dazu in einen eigenen Zwischenordner geschrieben:
/// - Android: Cache-Ordner der App (`anhaenge/`), freigegeben über den FileProvider
///   aus `tool/patch_platforms.py` (Kanal „echowp/open“, Methode „view“).
/// - Windows: `%TEMP%\EchoWP-Mail\anhaenge`, geöffnet über die Windows-Shell; die Datei
///   bekommt die Internet-Kennzeichnung („Mark of the Web“), damit z. B. Office sie in der
///   geschützten Ansicht öffnet.
class AttachmentOpener {
  static const _channel = MethodChannel('echowp/open');

  /// Austauschbar für Tests: Ordner für die Zwischendateien.
  static Future<Directory> Function() baseDir = _defaultDir;

  static Future<Directory> _defaultDir() async {
    final tmp = await getTemporaryDirectory();
    return Directory(Platform.isWindows ? '${tmp.path}\\EchoWP-Mail\\anhaenge' : '${tmp.path}/anhaenge');
  }

  /// Schreibt die Datei in den Zwischenordner (alte Dateien > 1 Tag werden dabei entfernt).
  static Future<File> writeTemp(String name, Uint8List bytes) async {
    final dir = await baseDir();
    await dir.create(recursive: true);
    _cleanup(dir);
    // Eigener Unterordner je Öffnen: gleiche Namen aus verschiedenen Mails überschreiben sich nicht
    final sub = Directory('${dir.path}${Platform.pathSeparator}${DateTime.now().microsecondsSinceEpoch}');
    await sub.create();
    final f = File('${sub.path}${Platform.pathSeparator}${safeFileName(name)}');
    await f.writeAsBytes(bytes, flush: true);
    return f;
  }

  static void _cleanup(Directory dir) {
    try {
      final limit = DateTime.now().subtract(const Duration(days: 1));
      for (final e in dir.listSync()) {
        if (e.statSync().modified.isBefore(limit)) e.deleteSync(recursive: true);
      }
    } catch (_) {}
  }

  /// Öffnet den Anhang. Liefert false, wenn kein Programm dafür gefunden wurde.
  static Future<bool> open(String name, Uint8List bytes) async {
    final f = await writeTemp(name, bytes);
    if (Platform.isWindows) {
      _markFromInternet(f);
      return _shellOpen(f.path);
    }
    if (Platform.isAndroid) {
      final ok = await _channel.invokeMethod<bool>('view', {'path': f.path, 'mime': mimeTypeFor(name)});
      return ok ?? false;
    }
    if (Platform.isMacOS) return (await Process.run('open', [f.path])).exitCode == 0;
    if (Platform.isLinux) return (await Process.run('xdg-open', [f.path])).exitCode == 0;
    return false;
  }

  /// Windows: Zone.Identifier wie bei Downloads aus dem Internet (ZoneId 3).
  static void _markFromInternet(File f) {
    try {
      File('${f.path}:Zone.Identifier').writeAsStringSync('[ZoneTransfer]\r\nZoneId=3\r\n');
    } catch (_) {}
  }

  static bool _shellOpen(String path) {
    try {
      return using((arena) =>
          ShellExecute(0, 'open'.toNativeUtf16(allocator: arena), path.toNativeUtf16(allocator: arena), nullptr,
              nullptr, SW_SHOWNORMAL) >
          32);
    } catch (_) {
      return false;
    }
  }
}

/// MIME-Typ nach Dateiendung (für Android, damit die passende App angeboten wird).
String mimeTypeFor(String name) {
  final n = name.toLowerCase();
  final dot = n.lastIndexOf('.');
  final ext = dot < 0 ? '' : n.substring(dot + 1);
  return const {
        'pdf': 'application/pdf',
        'jpg': 'image/jpeg',
        'jpeg': 'image/jpeg',
        'png': 'image/png',
        'gif': 'image/gif',
        'webp': 'image/webp',
        'heic': 'image/heic',
        'bmp': 'image/bmp',
        'tif': 'image/tiff',
        'tiff': 'image/tiff',
        'txt': 'text/plain',
        'csv': 'text/csv',
        'rtf': 'application/rtf',
        'doc': 'application/msword',
        'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        'xls': 'application/vnd.ms-excel',
        'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        'ppt': 'application/vnd.ms-powerpoint',
        'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
        'odt': 'application/vnd.oasis.opendocument.text',
        'ods': 'application/vnd.oasis.opendocument.spreadsheet',
        'odp': 'application/vnd.oasis.opendocument.presentation',
        'zip': 'application/zip',
        'mp3': 'audio/mpeg',
        'm4a': 'audio/mp4',
        'wav': 'audio/wav',
        'ogg': 'audio/ogg',
        'mp4': 'video/mp4',
        'mov': 'video/quicktime',
        'ics': 'text/calendar',
        'vcf': 'text/vcard',
        'eml': 'message/rfc822',
      }[ext] ??
      '*/*';
}
