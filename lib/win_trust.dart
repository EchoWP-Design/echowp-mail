import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'models.dart';

/// Hilfe gegen „CERTIFICATE_VERIFY_FAILED: unable to get local issuer certificate“
/// unter Windows.
///
/// Windows lädt viele Stammzertifikate erst bei Bedarf nach (automatische
/// Stammzertifikat-Aktualisierung). Die TLS-Bibliothek von Flutter/Dart
/// (BoringSSL) liest nur die bereits vorhandenen und stößt das Nachladen nicht
/// an (dart-lang/sdk#52266). Auf einem frischen Windows schlägt die Verbindung
/// deshalb fehl, obwohl das Zertifikat in Ordnung ist.
///
/// Lösung: Scheitert die Prüfung, prüft Windows selbst (Schannel über
/// PowerShell, inkl. Hostname). Das lädt das Stammzertifikat nach. Nur wenn
/// Windows das Zertifikat für gültig hält, wird genau dieses Server-Zertifikat
/// für diesen Host in dieser Sitzung angenommen. Die Prüfung wird nie
/// abgeschaltet.
class WinTrust {
  static final Map<String, Set<String>> _trusted = {};
  static final Map<String, Future<WinCheck>> _checks = {};

  /// Für `onBadCertificate`: nur ein von Windows bestätigtes Zertifikat zulassen.
  static bool Function(X509Certificate) handler(String host) =>
      (c) => _trusted[host.toLowerCase()]?.contains(base64Encode(c.der)) ?? false;

  static bool isCertError(Object e) => e.toString().contains('CERTIFICATE_VERIFY_FAILED');

  /// Führt [connect] aus. Scheitert es unter Windows an der Zertifikatsprüfung,
  /// prüft Windows das Zertifikat und es wird einmal neu versucht.
  static Future<T> guard<T>(String host, int port, SecurityType sec, String proto,
      Future<T> Function() connect) async {
    try {
      return await connect();
    } catch (e) {
      if (!Platform.isWindows || !isCertError(e)) rethrow;
      final r = await check(host, port, sec, proto);
      if (!r.ok) throw CertCheckException(host, r.detail);
      _trusted.putIfAbsent(host.toLowerCase(), () => {}).add(r.der);
      try {
        return await connect();
      } catch (e2) {
        // STARTTLS lässt sich in enough_mail nicht abfangen; das von Windows
        // nachgeladene Stammzertifikat greift erst nach einem Neustart der App.
        if (isCertError(e2)) throw CertRestartException(host);
        rethrow;
      }
    }
  }

  static Future<WinCheck> check(String host, int port, SecurityType sec, String proto) {
    final key = '${host.toLowerCase()}:$port';
    return _checks[key] ??= _run(host, port, sec, proto).then((r) {
      if (!r.ok) _checks.remove(key); // später erneut versuchen dürfen
      return r;
    });
  }

  static Future<WinCheck> _run(String host, int port, SecurityType sec, String proto) async {
    if (!RegExp(r'^[A-Za-z0-9.\-]+$').hasMatch(host)) {
      return const WinCheck(false, '', 'ungültiger Servername');
    }
    final mode = sec == SecurityType.starttls ? proto : 'ssl';
    final script = psScript(host, port, mode);
    try {
      final r = await Process.run('powershell.exe', [
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-EncodedCommand',
        _encode(script),
      ]).timeout(const Duration(seconds: 40));
      return parse('${r.stdout}', '${r.stderr}');
    } catch (e) {
      return WinCheck(false, '', 'Windows-Prüfung nicht möglich ($e)');
    }
  }

  static String _encode(String s) {
    final units = s.codeUnits;
    final bytes = <int>[];
    for (final u in units) {
      bytes
        ..add(u & 0xff)
        ..add(u >> 8);
    }
    return base64Encode(bytes);
  }

  static WinCheck parse(String out, String err) {
    String? res;
    var der = '';
    for (final l in const LineSplitter().convert(out)) {
      if (l.startsWith('RESULT=')) res = l.substring(7).trim();
      if (l.startsWith('DER=')) der = l.substring(4).trim();
    }
    if (res == null) {
      final msg = err.trim().split('\n').first.trim();
      return WinCheck(false, '', msg.isEmpty ? 'keine Antwort' : msg);
    }
    return WinCheck(res == 'None' && der.isNotEmpty, der, res);
  }

  /// PowerShell: Verbindung über Windows (Schannel) aufbauen, Ergebnis der
  /// Windows-Zertifikatsprüfung und das Server-Zertifikat ausgeben.
  static String psScript(String host, int port, String mode) => '''
\$ErrorActionPreference = 'Stop'
\$h = '$host'; \$p = $port; \$mode = '$mode'
\$t = New-Object Net.Sockets.TcpClient
\$t.ReceiveTimeout = 15000; \$t.SendTimeout = 15000
\$t.Connect(\$h, \$p)
\$s = \$t.GetStream()
if (\$mode -ne 'ssl') {
  \$r = New-Object IO.StreamReader(\$s, [Text.Encoding]::ASCII)
  \$w = New-Object IO.StreamWriter(\$s, [Text.Encoding]::ASCII)
  \$w.NewLine = "`r`n"; \$w.AutoFlush = \$true
  if (\$mode -eq 'smtp') {
    do { \$l = \$r.ReadLine() } while (\$l -match '^[0-9]{3}-')
    \$w.WriteLine('EHLO echowp.mail')
    do { \$l = \$r.ReadLine() } while (\$l -match '^[0-9]{3}-')
    \$w.WriteLine('STARTTLS')
    \$l = \$r.ReadLine()
    if (\$l -notmatch '^220') { throw "STARTTLS abgelehnt: \$l" }
  } else {
    \$l = \$r.ReadLine()
    \$w.WriteLine('e1 STARTTLS')
    do { \$l = \$r.ReadLine() } while (\$l -notmatch '^e1 ')
    if (\$l -notmatch '^e1 OK') { throw "STARTTLS abgelehnt: \$l" }
  }
}
\$global:res = 'none'; \$global:der = ''
\$cb = [Net.Security.RemoteCertificateValidationCallback] {
  param(\$a, \$c, \$ch, \$e)
  \$global:res = [string]\$e
  if (\$c) { \$global:der = [Convert]::ToBase64String(\$c.GetRawCertData()) }
  return \$true
}
\$ssl = New-Object Net.Security.SslStream(\$s, \$false, \$cb)
\$ssl.AuthenticateAsClient(\$h, \$null, [Security.Authentication.SslProtocols]::Tls12, \$false)
"RESULT=\$global:res"
"DER=\$global:der"
\$ssl.Dispose(); \$t.Close()
''';
}

class WinCheck {
  final bool ok;
  final String der;
  final String detail;
  const WinCheck(this.ok, this.der, this.detail);
}

/// Auch Windows hält das Zertifikat nicht für vertrauenswürdig.
class CertCheckException implements Exception {
  final String host;
  final String detail;
  CertCheckException(this.host, this.detail);
  @override
  String toString() => 'CERTIFICATE_VERIFY_FAILED bei $host (Windows meldet: $detail)';
}

/// Windows hat das Stammzertifikat nachgeladen; wirksam erst nach Neustart.
class CertRestartException implements Exception {
  final String host;
  CertRestartException(this.host);
  @override
  String toString() => 'Stammzertifikat nachgeladen, Neustart nötig ($host)';
}
