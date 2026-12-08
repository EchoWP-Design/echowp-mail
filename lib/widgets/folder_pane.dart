import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../models.dart';
import '../screens/account_edit_screen.dart';
import '../screens/calendar_screen.dart';
import '../screens/contacts_screen.dart';
import '../screens/settings_screen.dart';
import 'common.dart';
import 'folder_sync_sheet.dart';
import 'mail_drag.dart';

class FolderPane extends StatelessWidget {
  final bool inDrawer;
  const FolderPane({super.key, this.inDrawer = false});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    void done() {
      if (inDrawer) Navigator.pop(context);
    }

    void push(Widget w) {
      done();
      Navigator.push(context, MaterialPageRoute(builder: (_) => w));
    }

    return SafeArea(
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          Container(
            color: cs.primary,
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
            child: Row(children: [
              Icon(Icons.mark_email_unread, color: cs.onPrimary, size: 32),
              const SizedBox(width: 12),
              Expanded(
                child: Text('EchoWP-Mail',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: cs.onPrimary, fontSize: 22, fontWeight: FontWeight.w600)),
              ),
            ]),
          ),
          ListTile(
            leading: const Icon(Icons.all_inbox),
            title: const Text('Aktuell'),
            trailing: UnreadBadge(count: s.totalInboxUnread, background: cs.primary, foreground: cs.onPrimary),
            selected: s.unified && s.searchQuery == null,
            onTap: () {
              s.setView(null);
              done();
            },
          ),
          const SizedBox(height: 4),
          for (final acc in s.accounts) _AccountBlock(acc: acc, onDone: done, onPush: push),
          const SizedBox(height: 4),
          const Divider(),
          ListTile(
            key: const ValueKey('nav-calendar'),
            leading: const Icon(Icons.calendar_month_outlined),
            title: const Text('Kalender'),
            onTap: () => push(const CalendarScreen()),
          ),
          ListTile(
            leading: const Icon(Icons.contacts_outlined),
            title: const Text('Adressbuch'),
            onTap: () => push(const AddressBookScreen()),
          ),
          ListTile(
            leading: const Icon(Icons.person_add),
            title: const Text('Konto hinzufügen'),
            onTap: () => push(const AccountEditScreen()),
          ),
          ListTile(
            leading: const Icon(Icons.settings),
            title: const Text('Einstellungen'),
            onTap: () => push(const SettingsScreen()),
          ),
        ],
      ),
    );
  }
}

/// Konto als farbig hinterlegter Block (Kontofarbe) mit passender Schriftfarbe und Ungelesen-Zählern.
class _AccountBlock extends StatelessWidget {
  final EchoAccount acc;
  final VoidCallback onDone;
  final void Function(Widget) onPush;
  const _AccountBlock({required this.acc, required this.onDone, required this.onPush});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final theme = Theme.of(context);
    final bg = Color(acc.color);
    final fg = onColor(bg);
    final selectedBg = Color.alphaBlend((fg == Colors.white ? Colors.black : Colors.white).withValues(alpha: 0.22), bg);
    final inboxUnread = s.unreadFor(acc.id, 'INBOX');

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Theme(
          data: theme.copyWith(
            dividerColor: Colors.transparent,
            listTileTheme: ListTileThemeData(
              textColor: fg,
              iconColor: fg,
              selectedColor: fg,
              selectedTileColor: selectedBg,
            ),
          ),
          child: ExpansionTile(
            key: PageStorageKey('acc_${acc.id}'),
            backgroundColor: bg,
            collapsedBackgroundColor: bg,
            textColor: fg,
            collapsedTextColor: fg,
            iconColor: fg,
            collapsedIconColor: fg,
            leading: CircleAvatar(
              radius: 14,
              backgroundColor: fg.withValues(alpha: 0.2),
              child: Text(
                acc.displayName.isEmpty ? '?' : acc.displayName[0].toUpperCase(),
                style: TextStyle(color: fg, fontWeight: FontWeight.bold, fontSize: 14),
              ),
            ),
            title: Row(children: [
              Expanded(
                child: Text(acc.displayName,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: fg, fontWeight: FontWeight.w600)),
              ),
              NewBadge(count: s.newForAccount(acc.id)),
              UnreadBadge(count: inboxUnread, background: fg, foreground: bg),
            ]),
            subtitle: Text(acc.email,
                style: TextStyle(fontSize: 12, color: fg.withValues(alpha: 0.85)), overflow: TextOverflow.ellipsis),
            initiallyExpanded: s.viewAccountId == acc.id || s.accounts.length == 1,
            onExpansionChanged: (open) {
              if (open && (s.folders[acc.id] == null || s.folderErrors[acc.id] != null)) {
                s.loadFolders(acc.id, manual: true);
              }
              if (open) s.loadUnread(acc.id);
            },
            children: [
              if (s.folders[acc.id] == null && s.folderErrors[acc.id] != null)
                // Laden gescheitert: Grund zeigen und neu versuchen lassen (die App versucht es auch selbst)
                ListTile(
                  key: ValueKey('folders-error-${acc.id}'),
                  dense: true,
                  leading: Icon(Icons.cloud_off, size: 20, color: fg),
                  title: Text('Ordner konnten nicht geladen werden', style: TextStyle(color: fg)),
                  subtitle: Text(s.folderErrors[acc.id]!,
                      maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg.withValues(alpha: 0.85))),
                  trailing: TextButton(
                    key: ValueKey('folders-retry-${acc.id}'),
                    onPressed: () => s.loadFolders(acc.id, manual: true),
                    child: const Text('Erneut versuchen'),
                  ),
                )
              else if (s.folders[acc.id] == null)
                const ListTile(dense: true, title: Text('Ordner werden geladen …'))
              else ...[
                if (s.folderErrors[acc.id] != null)
                  // Zuletzt bekannte Ordner werden angezeigt, der Server antwortet gerade nicht
                  ListTile(
                    key: ValueKey('folders-offline-${acc.id}'),
                    dense: true,
                    leading: Icon(Icons.cloud_off, size: 18, color: fg),
                    title: Text('Server nicht erreichbar – Stand von zuletzt',
                        style: TextStyle(fontSize: 12, color: fg.withValues(alpha: 0.85))),
                    onTap: () => s.loadFolders(acc.id, manual: true),
                  ),
                for (final f in sortFolders(s.folders[acc.id]!))
                  Focus(
                    // Tastatur: Umschalt+F10 bzw. Menütaste auf dem markierten Ordner öffnet das Kontextmenü
                    canRequestFocus: false,
                    skipTraversal: true,
                    onKeyEvent: (node, e) {
                      final menu = e.logicalKey == LogicalKeyboardKey.contextMenu ||
                          (e.logicalKey == LogicalKeyboardKey.f10 && HardwareKeyboard.instance.isShiftPressed);
                      if (e is KeyDownEvent && menu && f.selectable) {
                        showFolderSyncSheet(context, acc, f);
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                    // Drag & Drop: gezogene Mails desselben Kontos hier ablegen = verschieben
                    child: DragTarget<MailDrag>(
                    onWillAcceptWithDetails: (d) => d.data.canDropOn(acc.id, f),
                    onAcceptWithDetails: (d) {
                      s.moveItems(d.data.items, f.path);
                      if (s.selection.isNotEmpty) s.clearSelection();
                    },
                    builder: (context, cand, _) => GestureDetector(
                    // Rechtsklick (PC) öffnet ebenfalls das Kontextmenü
                    onSecondaryTap: f.selectable ? () => showFolderSyncSheet(context, acc, f) : null,
                    child: ListTile(
                      tileColor: cand.isNotEmpty ? selectedBg : null,
                      key: ValueKey('folder-${acc.id}-${f.path}'),
                      dense: true,
                      enabled: f.selectable,
                      contentPadding: EdgeInsets.only(left: 28.0 + 16 * f.depth, right: 16),
                      leading: Icon(f.icon, size: 20),
                      title: Row(children: [
                        Flexible(
                          child: Text(f.displayName,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: fg,
                                fontWeight: s.unreadFor(acc.id, f.path) > 0 ? FontWeight.bold : FontWeight.normal,
                              )),
                        ),
                        if (acc.syncOf(f.path).mode != SyncMode.manual)
                          Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: Icon(syncIcon(acc.syncOf(f.path).mode),
                                key: ValueKey('syncicon-${f.path}'), size: 14, color: fg.withValues(alpha: 0.85)),
                          ),
                      ]),
                      trailing: AppState.showsUnread(f) || s.newFor(acc.id, f.path) > 0
                          ? Row(mainAxisSize: MainAxisSize.min, children: [
                              NewBadge(count: s.newFor(acc.id, f.path)),
                              if (AppState.showsUnread(f))
                                UnreadBadge(count: s.unreadFor(acc.id, f.path), background: fg, foreground: bg),
                            ])
                          : null,
                      selected: s.viewAccountId == acc.id && s.viewPath == f.path,
                      onTap: () {
                        s.setView(acc.id, f.path);
                        onDone();
                      },
                      onLongPress: f.selectable ? () => showFolderSyncSheet(context, acc, f) : null,
                    ),
                  ),
                  ),
                  ),
              ],
              ListTile(
                dense: true,
                contentPadding: const EdgeInsets.only(left: 28, right: 16),
                leading: const Icon(Icons.manage_accounts, size: 20),
                title: Text('Konto bearbeiten', style: TextStyle(color: fg)),
                onTap: () => onPush(AccountEditScreen(account: acc)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
