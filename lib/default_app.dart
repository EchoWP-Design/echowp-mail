import 'dart:io';

import 'package:android_intent_plus/android_intent.dart';

import 'win_registry.dart';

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

/// Registry-Einträge (unter HKEY_CURRENT_USER, ohne Adminrechte), mit denen sich EchoWP-Mail als
/// Mail-Programm, für mailto-Links und für die Dateitypen anmeldet. Die eigentliche Wahl als
/// Standard trifft Windows 10/11 nur in den Einstellungen („Standard-Apps“).
List<(String, Map<String, String>)> windowsRegistryEntries(String exePath) {
  final exe = exePath;
  final open = '"$exe" "%1"';
  final icon = '"$exe",0';
  final out = <(String, Map<String, String>)>[];
  void key(String k, Map<String, String> values) => out.add((k, values));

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
  return out;
}

/// Dieselben Einträge als .reg-Text (zur Kontrolle und für Tests).
String windowsRegistration(String exePath) {
  final b = StringBuffer('Windows Registry Editor Version 5.00\r\n\r\n');
  for (final (k, values) in windowsRegistryEntries(exePath)) {
    b.write('[HKEY_CURRENT_USER\\$k]\r\n');
    values.forEach((name, v) => b.write('${name == '@' ? '@' : _regStr(name)}=${_regStr(v)}\r\n'));
    b.write('\r\n');
  }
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
    // Direkt über die Windows-Schnittstelle schreiben (früher „reg import“ als Hilfsprogramm, das in
    // der installierten Version hängen bleiben konnte – dann passierte nach „Weiter“ nichts).
    final err = writeRegistryHkcu(windowsRegistryEntries(Platform.resolvedExecutable));
    if (err != null) return (DefaultAppResult.failed, err);
    notifyAssociationsChanged();
    // Windows 11 / 10: Einstellungsseite direkt für EchoWP-Mail, sonst die allgemeine Seite
    for (final u in ['ms-settings:defaultapps?registeredAppUser=$_app', 'ms-settings:defaultapps']) {
      if (shellOpen(u)) return (DefaultAppResult.settingsOpened, null);
    }
    return (DefaultAppResult.registeredOnly, null);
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
