import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../models.dart';
import 'common.dart';

/// Mails, die gerade per Drag & Drop gezogen werden (immer aus einem Konto und einem Ordner).
class MailDrag {
  final List<MailItem> items;
  const MailDrag(this.items);

  String get accountId => items.first.accountId;
  String get folderPath => items.first.folderPath;

  /// Darf in diesen Ordner abgelegt werden? Nur dasselbe Konto, nicht der eigene Ordner.
  bool canDropOn(String accountId, FolderInfo f) => accountId == this.accountId && f.selectable && f.path != folderPath;
}

/// Startet das Ziehen einer Mail nach kurzem Halten.
///
/// Finger (Android, Touchscreen): lange drücken, dann ziehen. Maus (Windows): Taste kurz
/// gedrückt halten, dann ziehen. Schnelles Wischen bleibt so den Wischgesten vorbehalten.
class MailDraggable extends StatelessWidget {
  final MailDrag data;
  final Widget child;
  final VoidCallback onStarted;
  final void Function(Offset delta) onUpdate;

  /// [mouse]: mit der Maus gezogen (dann gilt kurzes Halten ohne Bewegung als Klick).
  final void Function(bool accepted, bool mouse) onEnd;

  /// Haltezeit mit der Maus – kürzer als beim Finger, Wischen mit der Maus bleibt möglich.
  static const mouseDelay = Duration(milliseconds: 250);

  const MailDraggable({
    super.key,
    required this.data,
    required this.child,
    required this.onStarted,
    required this.onUpdate,
    required this.onEnd,
  });

  Widget _one(BuildContext context, Widget c, {required bool mouse}) => _DelayedDraggable(
        delay: mouse ? mouseDelay : kLongPressTimeout,
        devices: mouse
            ? const {PointerDeviceKind.mouse}
            : const {
                PointerDeviceKind.touch,
                PointerDeviceKind.stylus,
                PointerDeviceKind.invertedStylus,
                PointerDeviceKind.unknown,
              },
        haptic: !mouse,
        data: data,
        // Kärtchen rechts oberhalb des Fingers, damit es nicht verdeckt wird
        dragAnchorStrategy: (_, __, ___) => const Offset(-16, 56),
        feedback: MailDragFeedback(data: data),
        childWhenDragging: Opacity(opacity: 0.35, child: child),
        onDragStarted: onStarted,
        onDragUpdate: (d) => onUpdate(d.delta),
        onDragEnd: (d) => onEnd(d.wasAccepted, mouse),
        child: c,
      );

  @override
  Widget build(BuildContext context) => _one(context, _one(context, child, mouse: true), mouse: false);
}

class _DelayedDraggable extends Draggable<MailDrag> {
  final Duration delay;
  final Set<PointerDeviceKind> devices;
  final bool haptic;
  const _DelayedDraggable({
    required this.delay,
    required this.devices,
    required this.haptic,
    required super.child,
    required super.feedback,
    super.data,
    super.childWhenDragging,
    super.dragAnchorStrategy,
    super.onDragStarted,
    super.onDragUpdate,
    super.onDragEnd,
  });

  @override
  MultiDragGestureRecognizer createRecognizer(GestureMultiDragStartCallback onStart) =>
      DelayedMultiDragGestureRecognizer(delay: delay, supportedDevices: devices)
        ..onStart = (Offset p) {
          final r = onStart(p);
          if (r != null && haptic) HapticFeedback.selectionClick();
          return r;
        };
}

/// Kärtchen, das beim Ziehen unter dem Finger/Mauszeiger hängt.
class MailDragFeedback extends StatelessWidget {
  final MailDrag data;
  const MailDragFeedback({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final first = data.items.first;
    final n = data.items.length;
    return Material(
      key: const ValueKey('mail-drag-feedback'),
      elevation: 8,
      borderRadius: BorderRadius.circular(10),
      color: cs.surfaceContainerHigh,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 260),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.drive_file_move_outline, color: cs.primary),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                n == 1 ? (first.subject.isEmpty ? '(kein Betreff)' : first.subject) : '$n Nachrichten',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Ablagefläche mit den Ordnern des Kontos, erscheint beim Ziehen über der Mail-Liste.
class MailDropPanel extends StatefulWidget {
  final AppState state;
  final MailDrag drag;
  final void Function(String path) onDrop;
  const MailDropPanel({super.key, required this.state, required this.drag, required this.onDrop});

  @override
  State<MailDropPanel> createState() => _MailDropPanelState();
}

class _MailDropPanelState extends State<MailDropPanel> {
  final _scroll = ScrollController();
  Timer? _auto;
  bool _overflow = false;

  @override
  void initState() {
    super.initState();
    final s = widget.state;
    if (s.folders[widget.drag.accountId] == null) s.loadFolders(widget.drag.accountId);
  }

  @override
  void dispose() {
    _auto?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  /// Beim Ziehen über den Pfeilen blättert die Liste von selbst (der Finger ist ja „besetzt“).
  void _startAuto(double step) {
    if (_auto != null) return;
    _auto = Timer.periodic(const Duration(milliseconds: 30), (_) {
      if (!_scroll.hasClients) return;
      final p = _scroll.position;
      _scroll.jumpTo((p.pixels + step).clamp(0.0, p.maxScrollExtent));
    });
  }

  void _stopAuto() {
    _auto?.cancel();
    _auto = null;
  }

  Widget _arrow(IconData icon, double step, String key) => DragTarget<MailDrag>(
        key: ValueKey(key),
        onWillAcceptWithDetails: (_) => false,
        onMove: (_) => _startAuto(step),
        onLeave: (_) => _stopAuto(),
        builder: (_, __, ___) => SizedBox(height: 28, child: Center(child: Icon(icon, size: 20))),
      );

  void _checkOverflow() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final o = _scroll.position.maxScrollExtent > 0;
      if (o != _overflow) setState(() => _overflow = o);
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    final cs = Theme.of(context).colorScheme;
    final acc = s.account(widget.drag.accountId);
    final all = s.folders[widget.drag.accountId];
    final targets = all == null
        ? const <FolderInfo>[]
        : sortFolders(all.where((f) => widget.drag.canDropOn(widget.drag.accountId, f)).toList());
    _checkOverflow();

    final Widget content;
    if (all == null) {
      content = const Padding(padding: EdgeInsets.all(16), child: Text('Ordner werden geladen …'));
    } else if (targets.isEmpty) {
      content = const Padding(padding: EdgeInsets.all(16), child: Text('Keine anderen Ordner vorhanden.'));
    } else {
      content = Wrap(spacing: 8, runSpacing: 8, children: [
        for (final f in targets)
          DragTarget<MailDrag>(
            key: ValueKey('drop-${f.path}'),
            onWillAcceptWithDetails: (d) => d.data.canDropOn(widget.drag.accountId, f),
            onAcceptWithDetails: (_) => widget.onDrop(f.path),
            builder: (context, cand, _) {
              final hot = cand.isNotEmpty;
              return AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: hot ? cs.primary : cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: hot ? cs.primary : cs.outlineVariant, width: hot ? 2 : 1),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(f.icon, size: 20, color: hot ? cs.onPrimary : null),
                  const SizedBox(width: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 180),
                    child: Text(f.displayName,
                        overflow: TextOverflow.ellipsis, style: TextStyle(color: hot ? cs.onPrimary : null)),
                  ),
                ]),
              );
            },
          ),
      ]);
    }

    return LayoutBuilder(
      builder: (context, box) => Material(
        key: const ValueKey('mail-drop-panel'),
        elevation: 12,
        color: cs.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: max(160, box.maxHeight)),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(
                'Hier ablegen zum Verschieben${acc == null ? '' : ' (${acc.displayName})'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            if (_overflow) _arrow(Icons.keyboard_arrow_up, -12, 'drop-scroll-up'),
            Flexible(
              child: SingleChildScrollView(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                child: content,
              ),
            ),
            if (_overflow) _arrow(Icons.keyboard_arrow_down, 12, 'drop-scroll-down'),
          ]),
        ),
      ),
    );
  }
}
