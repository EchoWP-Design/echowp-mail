import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:enough_mail/enough_mail.dart' as em;
import 'package:ffi/ffi.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:win32/win32.dart';

import 'app_state.dart';
import 'mail_service.dart';
import 'models.dart';
import 'screens/compose_screen.dart';
import 'screens/message_screen.dart';

/// Höchster Abstand zweier Klicks, die als Doppelklick zählen (Windows-Standard).
const doubleClickTime = Duration(milliseconds: 500);

/// Mail in einem eigenen Fenster (Doppelklick in der Liste).
///
/// - Windows: eigenes Programmfenster (Paket desktop_multi_window, je Fenster eine eigene
///   Flutter-Engine). Das Fenster bekommt die Mail als Text (MIME) und zeigt sie an; Antworten,
///   Weiterleiten, Archivieren und Löschen erledigt das Hauptfenster (Kanal „echowp/mailwindow“).
/// - Android (und wenn das Fenster nicht aufgeht): Vollbildansicht der Mail.
class MailWindows {
  static const channel = WindowMethodChannel('echowp/mailwindow', mode: ChannelMode.unidirectional);

  /// Fensterklasse der Zusatzfenster (desktop_multi_window) bzw. des Hauptfensters (Flutter-Vorlage).
  static const subWindowClass = 'FLUTTER_MULTI_WINDOW_WIN32_WINDOW';
  static const mainWindowClass = 'FLUTTER_RUNNER_WIN32_WINDOW';

  static bool get supported => Platform.isWindows;

  /// Geöffnete Mails je Fenster (Fenster-ID → Mail, Fenster-Handle).
  static final Map<String, (MailItem, int)> _open = {};
  static AppState? _state;

  /// Im Hauptfenster: Aufträge der Mail-Fenster annehmen.
  static Future<void> initMain(AppState s) async {
    if (!supported) return;
    _state = s;
    try {
      await channel.setMethodCallHandler(_handle);
    } catch (_) {}
  }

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

  static Future<bool> _openWindow(AppState s, MailItem item) async {
    final d = await s.loadDetail(item);
    // Verschlüsselte Mails bleiben im Hauptfenster (Schlüssel und Passwort liegen nur dort)
    if (d.pgp.isEncrypted) return false;
    final args = MailWindowArgs.fromDetail(d, s.settings.themeMode);
    final c = await WindowController.create(WindowConfiguration(arguments: args.encode(), hiddenAtLaunch: true));
    final hwnd = _findNewWindow();
    if (hwnd != 0) _placeWindow(hwnd, '${d.subject.isEmpty ? '(kein Betreff)' : d.subject} – EchoWP-Mail');
    _open[c.windowId] = (item, hwnd);
    await c.show();
    if (hwnd != 0) SetForegroundWindow(hwnd);
    return true;
  }

  static Future<dynamic> _handle(MethodCall call) async {
    final s = _state;
    final args = call.arguments is Map ? Map<String, dynamic>.from(call.arguments as Map) : const <String, dynamic>{};
    final id = args['window'] as String? ?? '';
    final entry = _open[id];
    if (s == null) return false;
    switch (call.method) {
      case 'close':
        _close(id);
        return true;
      case 'mailto':
        _toFront();
        s.navigatorKey.currentState?.push(MaterialPageRoute(
            builder: (_) => ComposeScreen(accountId: entry?.$1.accountId, initialTo: args['to'] as String?)));
        return true;
    }
    if (entry == null) return false;
    final item = entry.$1;
    switch (call.method) {
      case 'reply':
      case 'replyAll':
      case 'forward':
        final mode = switch (call.method) {
          'reply' => ComposeMode.reply,
          'replyAll' => ComposeMode.replyAll,
          _ => ComposeMode.forward,
        };
        final d = await s.loadDetail(item, markSeen: false);
        _toFront();
        s.navigatorKey.currentState?.push(MaterialPageRoute(builder: (_) => ComposeScreen(mode: mode, original: d)));
        return true;
      case 'archive':
      case 'delete':
        s.removeWithUndo([item], call.method == 'archive' ? SwipeAction.archive : SwipeAction.delete);
        _close(id);
        return true;
    }
    return false;
  }

  static void _close(String id) {
    final e = _open.remove(id);
    if (e != null && e.$2 != 0) PostMessage(e.$2, WM_CLOSE, 0, 0);
  }

  // ---------- Windows-Fenster (Win32) ----------

  static bool _ours(int hwnd) {
    final pid = calloc<Uint32>();
    try {
      GetWindowThreadProcessId(hwnd, pid);
      return pid.value == GetCurrentProcessId();
    } finally {
      calloc.free(pid);
    }
  }

  static int _find(String cls, String? title, {bool hiddenOnly = false}) {
    final c = cls.toNativeUtf16();
    final t = title?.toNativeUtf16();
    try {
      var h = 0;
      while (true) {
        h = FindWindowEx(0, h, c, t ?? nullptr);
        if (h == 0) return 0;
        if (_ours(h) && (!hiddenOnly || IsWindowVisible(h) == 0)) return h;
      }
    } finally {
      calloc.free(c);
      if (t != null) calloc.free(t);
    }
  }

  /// Das eben angelegte (noch unsichtbare, titellose) Mail-Fenster.
  static int _findNewWindow() => _find(subWindowClass, '', hiddenOnly: true);

  static int _mainWindow() => _find(mainWindowClass, null);

  /// Titel setzen und das Fenster leicht versetzt über das Hauptfenster legen.
  static void _placeWindow(int hwnd, String title) {
    final t = title.toNativeUtf16();
    SetWindowText(hwnd, t);
    calloc.free(t);
    final main = _mainWindow();
    final dpi = main != 0 ? GetDpiForWindow(main) : 96;
    final scale = dpi <= 0 ? 1.0 : dpi / 96;
    var w = (960 * scale).round();
    var h = (820 * scale).round();
    var x = (80 * scale).round();
    var y = (60 * scale).round();
    if (main != 0) {
      final r = calloc<RECT>();
      try {
        if (GetWindowRect(main, r) != 0) {
          final mw = r.ref.right - r.ref.left;
          final mh = r.ref.bottom - r.ref.top;
          if (mw > 0 && mh > 0) {
            w = w.clamp(400, mw);
            h = h.clamp(300, mh);
            x = r.ref.left + (mw - w) ~/ 2 + (24 * scale).round() * (_open.length % 5);
            y = r.ref.top + (mh - h) ~/ 2 + (24 * scale).round() * (_open.length % 5);
          }
        }
      } finally {
        calloc.free(r);
      }
    }
    SetWindowPos(hwnd, 0, x, y, w, h, SWP_NOZORDER | SWP_NOACTIVATE);
  }

  static void _toFront() {
    final main = _mainWindow();
    if (main == 0) return;
    if (IsIconic(main) != 0) ShowWindow(main, SW_RESTORE);
    SetForegroundWindow(main);
  }

  // ---------- im Mail-Fenster ----------

  /// Argumente, wenn dieses Programm-Fenster ein Mail-Fenster ist (sonst null = Hauptfenster).
  static Future<MailWindowArgs?> currentArgs() async {
    if (!supported) return null;
    try {
      final c = await WindowController.fromCurrentEngine().timeout(const Duration(seconds: 3));
      final a = MailWindowArgs.decode(c.arguments);
      return a?.withWindow(c.windowId);
    } catch (_) {
      return null;
    }
  }

  /// Auftrag aus dem Mail-Fenster an das Hauptfenster.
  static Future<bool> send(String method, String window, [Map<String, dynamic> extra = const {}]) async {
    try {
      return await channel.invokeMethod<bool>(method, {'window': window, ...extra}) ?? false;
    } catch (_) {
      return false;
    }
  }
}

/// Was ein Mail-Fenster zum Anzeigen braucht.
class MailWindowArgs {
  static const type = 'echowp-mail';

  final String window;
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
    this.window = '',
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

  MailWindowArgs withWindow(String id) => MailWindowArgs(
      window: id,
      accountId: accountId,
      folderPath: folderPath,
      uid: uid,
      subject: subject,
      fromName: fromName,
      fromEmail: fromEmail,
      date: date,
      raw: raw,
      theme: theme);

  String encode() => jsonEncode({
        'type': type,
        'accountId': accountId,
        'folderPath': folderPath,
        'uid': uid,
        'subject': subject,
        'fromName': fromName,
        'fromEmail': fromEmail,
        'date': date.millisecondsSinceEpoch,
        'raw': raw,
        'theme': theme.name,
      });

  static MailWindowArgs? decode(String s) {
    if (!s.trimLeft().startsWith('{')) return null;
    try {
      final m = jsonDecode(s) as Map<String, dynamic>;
      if (m['type'] != type) return null;
      return MailWindowArgs(
        accountId: m['accountId'] as String,
        folderPath: m['folderPath'] as String,
        uid: m['uid'] as int,
        subject: m['subject'] as String? ?? '',
        fromName: m['fromName'] as String? ?? '',
        fromEmail: m['fromEmail'] as String? ?? '',
        date: DateTime.fromMillisecondsSinceEpoch(m['date'] as int),
        raw: m['raw'] as String,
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
