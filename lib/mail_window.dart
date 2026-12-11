import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:enough_mail/enough_mail.dart' as em;
import 'package:ffi/ffi.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:win32/win32.dart';

import 'app_state.dart';
import 'mail_service.dart';
import 'models.dart';
import 'screens/compose_screen.dart';
import 'screens/message_screen.dart';

/// Höchster Abstand zweier Klicks, die als Doppelklick zählen (Windows-Standard).
const doubleClickTime = Duration(milliseconds: 500);

/// Erstes Startargument eines Mail-Fensters (zweiter Programmstart, siehe `tool/patch_platforms.py`).
const mailWindowFlag = '--mail-window';

/// Kennung der Aufträge aus einem Mail-Fenster an das Hauptfenster (über WM_COPYDATA wie beim
/// Standard-Mail-Programm, Kanal „echowp/open“, Methode „args“).
const mailWindowCommand = 'echowp-mailwindow:';

/// Mail in einem eigenen Fenster (Doppelklick in der Liste).
///
/// - Windows: eigener, abgeschotteter Programmstart (`EchoWP-Mail.exe --mail-window <datei>`).
///   6.6.5 öffnete das Fenster im selben Prozess (desktop_multi_window) – ein Fehler dort beendete
///   das ganze Programm. Jetzt kann ein Problem im Mail-Fenster das Hauptfenster nicht mehr
///   mitreißen. Die Mail geht als Datei (MIME-Text) hinüber; Antworten, Weiterleiten, Archivieren
///   und Löschen erledigt das Hauptfenster.
/// - Android (und wenn das Fenster nicht aufgeht): Vollbildansicht der Mail.
class MailWindows {
  static const mainWindowClass = 'FLUTTER_RUNNER_WIN32_WINDOW';
  static const mainWindowTitle = 'EchoWP-Mail';

  static bool get supported => Platform.isWindows;

  /// Öffnet [item] getrennt: unter Windows im eigenen Fenster, sonst (oder wenn das scheitert)
  /// als Vollbildansicht im Hauptfenster.
  static Future<void> openSeparately(BuildContext context, AppState s, MailItem item) async {
    if (supported) {
      try {
        if (await _openWindow(s, item)) return;
      } catch (_) {}
    }
    if (!context.mounted) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => MessageScreen(item: item)));
  }

  static Future<Directory> _dir() async {
    final tmp = await getTemporaryDirectory();
    return Directory('${tmp.path}\\EchoWP-Mail\\fenster');
  }

  static Future<bool> _openWindow(AppState s, MailItem item) async {
    final d = await s.loadDetail(item);
    // Verschlüsselte Mails bleiben im Hauptfenster (Schlüssel und Passwort liegen nur dort)
    if (d.pgp.isEncrypted) return false;
    final args = MailWindowArgs.fromDetail(d, s.settings.themeMode);
    final dir = await _dir();
    await dir.create(recursive: true);
    _cleanup(dir);
    final f = File('${dir.path}\\${clock.now().microsecondsSinceEpoch}.json');
    await f.writeAsString(args.encode(), flush: true);
    await Process.start(Platform.resolvedExecutable, [mailWindowFlag, f.path], mode: ProcessStartMode.detached);
    return true;
  }

  static void _cleanup(Directory dir) {
    try {
      final limit = clock.now().subtract(const Duration(hours: 1));
      for (final e in dir.listSync()) {
        if (e.statSync().modified.isBefore(limit)) e.deleteSync();
      }
    } catch (_) {}
  }

  // ---------- im Hauptfenster ----------

  /// Ist [args] ein Auftrag aus einem Mail-Fenster? Dann wird er erledigt (true).
  static bool handleCommand(AppState s, List<String> args) {
    if (args.isEmpty || !args.first.startsWith(mailWindowCommand)) return false;
    final method = args.first.substring(mailWindowCommand.length);
    Map<String, dynamic> m;
    try {
      m = jsonDecode(args.length > 1 ? args[1] : '{}') as Map<String, dynamic>;
    } catch (_) {
      return true;
    }
    _run(s, method, m);
    return true;
  }

  static Future<void> _run(AppState s, String method, Map<String, dynamic> m) async {
    final a = MailWindowArgs.decodeMap(m);
    if (a == null) return;
    final key = '${a.accountId}|${a.folderPath}|${a.uid}';
    final item = s.items.where((i) => i.key == key).firstOrNull ?? a.item;
    switch (method) {
      case 'mailto':
        _toFront();
        s.navigatorKey.currentState?.push(MaterialPageRoute(
            builder: (_) => ComposeScreen(accountId: item.accountId, initialTo: m['to'] as String?)));
      case 'reply':
      case 'replyAll':
      case 'forward':
        final mode = switch (method) {
          'reply' => ComposeMode.reply,
          'replyAll' => ComposeMode.replyAll,
          _ => ComposeMode.forward,
        };
        _toFront();
        try {
          final d = await s.loadDetail(item, markSeen: false);
          s.navigatorKey.currentState?.push(MaterialPageRoute(builder: (_) => ComposeScreen(mode: mode, original: d)));
        } catch (e) {
          s.toast('Mail konnte nicht geladen werden: ${AppState.errText(e)}');
        }
      case 'archive':
      case 'delete':
        s.removeWithUndo([item], method == 'archive' ? SwipeAction.archive : SwipeAction.delete);
    }
  }

  static void _toFront() {
    if (!supported) return;
    final main = _find(mainWindowClass, mainWindowTitle, ownProcess: true);
    if (main == 0) return;
    if (IsIconic(main) != 0) ShowWindow(main, SW_RESTORE);
    SetForegroundWindow(main);
  }

  // ---------- im Mail-Fenster ----------

  /// Liest die Mail eines Mail-Fensters (Startargumente `--mail-window <datei>`), sonst null.
  static Future<MailWindowArgs?> fromStartArgs(List<String> args) async {
    if (!supported || args.length < 2 || args.first != mailWindowFlag) return null;
    try {
      final f = File(args[1]);
      final a = MailWindowArgs.decode(await f.readAsString());
      try {
        await f.delete();
      } catch (_) {}
      return a;
    } catch (_) {
      return null;
    }
  }

  /// Titel setzen und das Fenster über das Hauptfenster legen.
  static void placeOwnWindow(String title) {
    if (!supported) return;
    final own = _find(mainWindowClass, null, ownProcess: true);
    if (own == 0) return;
    final t = title.toNativeUtf16();
    SetWindowText(own, t);
    calloc.free(t);
    final main = _find(mainWindowClass, mainWindowTitle, ownProcess: false);
    if (main == 0) return;
    final r = calloc<RECT>();
    final o = calloc<RECT>();
    try {
      if (GetWindowRect(main, r) == 0 || GetWindowRect(own, o) == 0) return;
      final mw = r.ref.right - r.ref.left, mh = r.ref.bottom - r.ref.top;
      final w = (o.ref.right - o.ref.left).clamp(400, mw < 400 ? 400 : mw);
      final h = (o.ref.bottom - o.ref.top).clamp(300, mh < 300 ? 300 : mh);
      SetWindowPos(own, 0, r.ref.left + (mw - w) ~/ 2, r.ref.top + (mh - h) ~/ 2, w, h, SWP_NOZORDER);
    } finally {
      calloc.free(r);
      calloc.free(o);
    }
  }

  /// Schließt das eigene Mail-Fenster (beendet diesen Programmstart).
  static void closeOwnWindow() {
    if (!supported) return;
    final own = _find(mainWindowClass, null, ownProcess: true);
    if (own != 0) PostMessage(own, WM_CLOSE, 0, 0);
  }

  /// Auftrag aus dem Mail-Fenster an das Hauptfenster (false: Hauptfenster nicht gefunden).
  static Future<bool> send(String method, MailWindowArgs a, [Map<String, dynamic> extra = const {}]) async {
    if (!supported) return false;
    final main = _find(mainWindowClass, mainWindowTitle, ownProcess: false);
    if (main == 0) return false;
    // Hauptfenster darf sich nach vorn holen (Antworten öffnet dort den Editor)
    AllowSetForegroundWindow(0xFFFFFFFF);
    final text = '$mailWindowCommand$method\n${jsonEncode({...a.toMap(withRaw: false), ...extra})}\n';
    final bytes = utf8.encode(text);
    final data = calloc<Uint8>(bytes.length);
    final cds = calloc<_CopyData>();
    final result = calloc<IntPtr>();
    try {
      data.asTypedList(bytes.length).setAll(0, bytes);
      cds.ref
        ..dwData = 0xEC40
        ..cbData = bytes.length
        ..lpData = data.cast();
      final ok = SendMessageTimeout(main, _wmCopyData, 0, cds.address, SMTO_ABORTIFHUNG, 5000, result.cast());
      return ok != 0;
    } finally {
      calloc.free(data);
      calloc.free(cds);
      calloc.free(result);
    }
  }

  // ---------- Win32 ----------

  static const _wmCopyData = 0x004A;

  static int _pidOf(int hwnd) {
    final pid = calloc<Uint32>();
    try {
      GetWindowThreadProcessId(hwnd, pid);
      return pid.value;
    } finally {
      calloc.free(pid);
    }
  }

  /// Fenster der Klasse [cls] (und mit Titel [title]) im eigenen bzw. einem anderen Prozess.
  static int _find(String cls, String? title, {required bool ownProcess}) {
    final c = cls.toNativeUtf16();
    final t = title?.toNativeUtf16();
    final me = GetCurrentProcessId();
    try {
      var h = 0;
      while (true) {
        h = FindWindowEx(0, h, c, t ?? nullptr);
        if (h == 0) return 0;
        if ((_pidOf(h) == me) == ownProcess) return h;
      }
    } finally {
      calloc.free(c);
      if (t != null) calloc.free(t);
    }
  }
}

/// COPYDATASTRUCT (WM_COPYDATA).
final class _CopyData extends Struct {
  @IntPtr()
  external int dwData;
  @Uint32()
  external int cbData;
  external Pointer<Void> lpData;
}

/// Was ein Mail-Fenster zum Anzeigen braucht.
class MailWindowArgs {
  static const type = 'echowp-mail';

  final String accountId;
  final String folderPath;
  final int uid;
  final String subject;
  final String fromName;
  final String fromEmail;
  final DateTime date;
  final String raw;
  final ThemeMode theme;

  const MailWindowArgs({
    required this.accountId,
    required this.folderPath,
    required this.uid,
    required this.subject,
    required this.fromName,
    required this.fromEmail,
    required this.date,
    required this.raw,
    required this.theme,
  });

  factory MailWindowArgs.fromDetail(MailDetail d, ThemeMode theme) => MailWindowArgs(
        accountId: d.item.accountId,
        folderPath: d.item.folderPath,
        uid: d.item.uid,
        subject: d.subject,
        fromName: d.item.fromName,
        fromEmail: d.item.fromEmail,
        date: d.item.date,
        raw: d.mime.renderMessage(),
        theme: theme,
      );

  String encode() => jsonEncode(toMap());

  Map<String, dynamic> toMap({bool withRaw = true}) => {
        'type': type,
        'accountId': accountId,
        'folderPath': folderPath,
        'uid': uid,
        'subject': subject,
        'fromName': fromName,
        'fromEmail': fromEmail,
        'date': date.millisecondsSinceEpoch,
        if (withRaw) 'raw': raw,
        'theme': theme.name,
      };

  static MailWindowArgs? decode(String s) {
    if (!s.trimLeft().startsWith('{')) return null;
    try {
      return decodeMap(jsonDecode(s) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  static MailWindowArgs? decodeMap(Map<String, dynamic> m) {
    try {
      if (m['type'] != type) return null;
      return MailWindowArgs(
        accountId: m['accountId'] as String,
        folderPath: m['folderPath'] as String,
        uid: m['uid'] as int,
        subject: m['subject'] as String? ?? '',
        fromName: m['fromName'] as String? ?? '',
        fromEmail: m['fromEmail'] as String? ?? '',
        date: DateTime.fromMillisecondsSinceEpoch(m['date'] as int),
        raw: m['raw'] as String? ?? '',
        theme: ThemeMode.values.firstWhere((t) => t.name == m['theme'], orElse: () => ThemeMode.system),
      );
    } catch (_) {
      return null;
    }
  }

  MailItem get item => MailItem(
        accountId: accountId,
        folderPath: folderPath,
        uid: uid,
        subject: subject,
        fromName: fromName,
        fromEmail: fromEmail,
        date: date,
        seen: true,
        flagged: false,
        hasAttachments: false,
      );

  /// Die Mail, wie sie das Hauptfenster geladen hat.
  MailDetail detail() {
    final mime = em.MimeMessage.parseFromText(raw);
    return MailDetail.fromMime(item, mime);
  }
}
