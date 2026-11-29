import 'dart:convert';
import 'dart:io';

import 'package:android_intent_plus/android_intent.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

/// Dateitypen, die EchoWP-Mail öffnen kann (Windows-Endung → Beschreibung).
const handledExtensions = <String, String>{
  '.eml': 'E-Mail-Nachricht',
  '.msg': 'Outlook-Nachricht',
  '.mbox': 'Mail-Archiv (mbox)',
  '.ics': 'Kalender-Termin (iCalendar)',
  '.vcf': 'Kontakt (vCard)',
};

/// Protokolle (Links), die EchoWP-Mail übernimmt.
const handledProtocols = <String, String>{
  'mailto': 'E-Mail-Link (mailto)',
  'webcal': 'Kalender-Abo (webcal)',
};

const _app = 'EchoWP-Mail';
const _progPrefix = 'EchoWP.Mail';
const _clientKey = r'Software\Clients\Mail\EchoWP-Mail';

String _regStr(String v) => '"${v.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';

/// Inhalt einer .reg-Datei, die EchoWP-Mail für den angemeldeten Benutzer (ohne Adminrechte) als
/// Mail-Programm, für mailto-Links und für die Dateitypen anmeldet. Die eigentliche Wahl als
/// Standard trifft Windows 10/11 nur in den Einstellungen („Standard-Apps“).
String windowsRegistration(String exePath) {
  final exe = exePath;
  final open = '"$exe" "%1"';
  final icon = '"$exe",0';
  final b = StringBuffer('Windows Registry Editor Version 5.00\r\n\r\n');
  void key(String k, Map<String, String> values) {
    b.write('[HKEY_CURRENT_USER\\$k]\r\n');
    values.forEach((name, v) => b.write('${name == '@' ? '@' : _regStr(name)}=${_regStr(v)}\r\n'));
    b.write('\r\n');
  }

  // Programm-IDs für Protokolle
  handledProtocols.forEach((proto, desc) {
    final id = '$_progPrefix.$proto';
    key('Software\\Classes\\$id', {'@': 'URL:$desc', 'URL Protocol': '', 'FriendlyTypeName': desc});
    key('Software\\Classes\\$id\\DefaultIcon', {'@': icon});
    key('Software\\Classes\\$id\\shell\\open\\command', {'@': open});
  });
  // Programm-IDs für Dateitypen + „Öffnen mit“-Liste
  handledExtensions.forEach((ext, desc) {
    final id = '$_progPrefix${ext.toLowerCase()}';
    key('Software\\Classes\\$id', {'@': desc, 'FriendlyTypeName': desc});
    key('Software\\Classes\\$id\\DefaultIcon', {'@': icon});
    key('Software\\Classes\\$id\\shell\\open\\command', {'@': open});
    key('Software\\Classes\\$ext\\OpenWithProgids', {id: ''});
  });
  // Als Mail-Programm mit Fähigkeiten anmelden (erscheint unter „Standard-Apps“)
  key(_clientKey, {'@': _app});
  key('$_clientKey\\shell\\open\\command', {'@': '"$exe"'});
  key('$_clientKey\\Capabilities', {
    'ApplicationName': _app,
    'ApplicationDescription': 'E-Mail, Kalender und Kontakte von EchoWP',
    'ApplicationIcon': icon,
  });
  key('$_clientKey\\Capabilities\\FileAssociations', {
    for (final ext in handledExtensions.keys) ext: '$_progPrefix${ext.toLowerCase()}',
  });
  key('$_clientKey\\Capabilities\\URLAssociations', {
    for (final p in handledProtocols.keys) p: '$_progPrefix.$p',
  });
  key('Software\\RegisteredApplications', {_app: '$_clientKey\\Capabilities'});
  // „Öffnen mit“-Eintrag des Programms selbst
  final exeName = exe.split(RegExp(r'[\\/]')).last;
  key('Software\\Classes\\Applications\\$exeName\\shell\\open\\command', {'@': open});
  key('Software\\Classes\\Applications\\$exeName\\SupportedTypes', {for (final ext in handledExtensions.keys) ext: ''});
  return b.toString();
}

/// Ergebnis von [DefaultMailApp.request].
enum DefaultAppResult { settingsOpened, registeredOnly, failed, unsupported }

class DefaultMailApp {
  static bool get supported => Platform.isWindows || Platform.isAndroid;

  /// Windows: anmelden und die Einstellungsseite „Standard-Apps“ für EchoWP-Mail öffnen.
  /// Android: Einstellungen „Standard-Apps“ öffnen.
  static Future<(DefaultAppResult, String?)> request() async {
    if (Platform.isWindows) return _windows();
    if (Platform.isAndroid) return _android();
    return (DefaultAppResult.unsupported, null);
  }

  static Future<(DefaultAppResult, String?)> _windows() async {
    try {
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}${Platform.pathSeparator}echowp-mail-standard.reg');
      // .reg-Dateien erwartet Windows als UTF-16 LE mit BOM
      final text = windowsRegistration(Platform.resolvedExecutable);
      final bytes = <int>[0xFF, 0xFE];
      for (final c in text.codeUnits) {
        bytes
          ..add(c & 0xFF)
          ..add(c >> 8);
      }
      await file.writeAsBytes(bytes, flush: true);
      final r = await Process.run('reg', ['import', file.path], stdoutEncoding: utf8, stderrEncoding: utf8);
      try {
        await file.delete();
      } catch (_) {}
      if (r.exitCode != 0) return (DefaultAppResult.failed, '${r.stderr}'.trim());
      // Explorer über die neuen Zuordnungen informieren (Symbole, „Öffnen mit“)
      try {
        await Process.run('ie4uinit.exe', ['-show']);
      } catch (_) {}
      // Windows 11 / 10: Einstellungsseite direkt für EchoWP-Mail
      for (final u in ['ms-settings:defaultapps?registeredAppUser=$_app', 'ms-settings:defaultapps']) {
        try {
          if (await launchUrl(Uri.parse(u))) return (DefaultAppResult.settingsOpened, null);
        } catch (_) {}
      }
      return (DefaultAppResult.registeredOnly, null);
    } catch (e) {
      return (DefaultAppResult.failed, '$e');
    }
  }

  static Future<(DefaultAppResult, String?)> _android() async {
    for (final action in ['android.settings.MANAGE_DEFAULT_APPS_SETTINGS', 'android.settings.SETTINGS']) {
      try {
        await AndroidIntent(action: action).launch();
        return (DefaultAppResult.settingsOpened, null);
      } catch (_) {}
    }
    return (DefaultAppResult.failed, null);
  }

  /// Android: Auswahl „Öffnen mit“ für einen Mail-Link auslösen (dort „Immer“ wählen).
  static Future<void> androidTestMailto() async {
    await const AndroidIntent(action: 'android.intent.action.SENDTO', data: 'mailto:').launch();
  }

  /// Android: App-Info von EchoWP-Mail („Standardmäßig öffnen“).
  static Future<void> androidAppDetails() async {
    await const AndroidIntent(
      action: 'android.settings.APPLICATION_DETAILS_SETTINGS',
      data: 'package:de.echowp.echowp_mail',
    ).launch();
  }
}
