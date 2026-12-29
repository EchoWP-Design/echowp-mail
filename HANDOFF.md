# Übergabe – 2026-12-29 (später)

## 6.6.10 (Zweig `claude/project-thread-oki5zr`)
- 6.6.9 ist veröffentlicht, Jan bestätigt: Antwortvorschläge kommen an. Darstellung passte nicht (abgeschnittener Text in Ovalen).
- `message_screen.dart` `_replyCards`: Karten mit vollständigem Text, ab 800 px Breite nebeneinander, sonst untereinander. Tests in widget_test („Antwortvorschläge zeigen den ganzen Text“).

## Offen / nächster Schritt
1. Nach Jans Okay mergen → Release 6.6.10

# Übergabe – 2026-12-29

## 6.6.9 (Zweig `claude/project-thread-oki5zr`)
- Jan: „die ki-antwort geht nicht“, Meldung „KI-Antwort nicht lesbar.“ Ursache: Die 5.5-Modelle denken standardmäßig nach, das zählt in `max_tokens` (bisher 200–2000) → Antwort leer oder abgeschnitten.
- `lib/ai_service.dart`: einheitlich `max_tokens` 16000, `output_config.effort: low` nur für Modelle aus `aiModels`; `stop_reason` (refusal, max_tokens) und leere Antworten mit eigener Meldung. Tests: `test/ai_service_test.dart` (nachgebaute API, nicht gegen die echte API geprüft).

## Offen / nächster Schritt
1. Nach Jans Okay mergen → Release 6.6.9
2. Jan testet Antwortvorschläge am PC

# Übergabe – 2026-12-19

## 6.6.8 (Zweig `claude/project-thread-70f3w0`)
- Jans Wunsch: Löschen in der Android-Benachrichtigung muss auch im Eingang gelöscht sein; Löschen im Eingang muss die Benachrichtigung entfernen.
- Benachrichtigung → Eingang: `PendingActions.pendingDeleteKeys()`; `processPendingActions` blendet vorgemerkte Löschungen sofort aus (`_removing`, null = läuft), nach Erfolg noch 15 s. `notifyActionDone` merkt alle UIDs 15 s in `_removing` vor, damit ein laufender Abruf sie nicht zurückholt.
- Eingang → Benachrichtigung: nach `_execute` in `removeWithUndo` ruft `Notifier.dismissFor` `getActiveNotifications()` (Payload je Benachrichtigung) ab, einzelne werden entfernt, Sammel-Benachrichtigungen leise verkleinert (`afterRemoval`, `groupTitle`). Gilt auch für Archivieren/Verschieben. Nur Android.

## Offen / nächster Schritt
1. native-check/CI abwarten, Jan testet am Handy beide Richtungen
2. Nach Jans Okay mergen → Release 6.6.8

# Übergabe – 2026-12-11 (später)

## 6.6.6 (Zweig `fix/mail-fenster-absturz`)
- Jan: Doppelklick unter 6.6.5 → Fenster erscheint kurz, dann schließt sich das ganze Programm. desktop_multi_window (eigene Engine im selben Prozess, Sub-Engine mit `RunOnSeparateThread`, Plugins doppelt registriert) ließ den Prozess abstürzen; genaue native Ursache am PC nicht prüfbar.
- Umbau: Mail-Fenster = zweiter Programmstart `EchoWP-Mail.exe --mail-window <json-datei>` (Datei in %TEMP%\EchoWP-Mail\fenster, wird gelesen und gelöscht). `main.cpp` (patch_platforms.py): bei `--mail-window` keine Weitergabe an das laufende Programm, eigener Titel „EchoWP-Mail – Mail“, 960×820. Dart setzt Titel = Betreff und legt das Fenster über das Hauptfenster.
- Aufträge (Antworten, Weiterleiten, Archivieren, Löschen, mailto) per WM_COPYDATA (0xEC40, wie Standard-Mail-Programm) mit Kennung `echowp-mailwindow:<methode>` + JSON → `ExternalOpen` → `MailWindows.handleCommand`.
- desktop_multi_window entfernt.

## Offen / nächster Schritt
1. native-check abwarten, Jan testet Doppelklick, Antworten und Löschen aus dem Fenster
2. Nach Jans Okay mergen → Release 6.6.6

# Übergabe – 2026-12-11

## 6.6.5 (Zweig `fix/html-anzeige-mail-fenster`)
- Jans Screenshot: UPS-PIN-Mail zeigte in EchoWP-Mail nur weißen Balken mit rotem ❌ (Betterbird zeigt Text). Ursache: fwfh wirft beim Aufbau für die ganze Mail, wenn eine Farbangabe ungültig ist (`color:#`, `#zzz`, `# 333`, auch `<font color>`); ❌ ist fwfh-Standard-onErrorBuilder. Fix in `html_prepare.dart` (`badColor`, `sanitizeStyle`, negative font-size) + `lib/widgets/mail_html_view.dart` mit Rückfallstufen (HTML → vereinfacht `safe: true` → Textfassung). Nicht ladbare Bilder (cid:) → „[Bild]“.
- Doppelklick: `home_screen._tap` (zwei Klicks auf dieselbe Mail ≤ 500 ms, `clock` für Tests) → `MailWindows.openSeparately` (`lib/mail_window.dart`). Windows: desktop_multi_window 0.3.1, Mail als MIME-Text im Fenster-Argument, Anzeige `lib/screens/mail_window_screen.dart`; Aktionen per `WindowMethodChannel('echowp/mailwindow')` ans Hauptfenster; Titel/Größe/Position per Win32 (FindWindowEx Klasse `FLUTTER_MULTI_WINDOW_WIN32_WINDOW`). `patch_platforms.py` meldet Plugins für neue Fenster an. Android / Fehlschlag / PGP-verschlüsselt → Vollbild `MessageScreen`. In der Vorschau zusätzlich Knopf bzw. Menüpunkt.
- Tests: `test/html_view_test.dart`, `test/mail_window_test.dart`, Doppelklick in widget_test; alle 219 grün.

## Offen / nächster Schritt
1. native-check abwarten (Windows-Build mit desktop_multi_window), Jan testet UPS-Mail und Doppelklick am PC
2. Nach Jans Okay mergen → Release 6.6.5
3. Idee: eingebettete Bilder (cid:) aus den MIME-Teilen als data:-URI anzeigen

# Übergabe – 2026-12-08

## 6.6.4 (Zweig `feature/drag-drop-ordner`)
- Jans Wunsch: Mails per Drag & Drop aus „Aktuell“ (und jeder anderen Liste) in Ordner verschieben, Wischgesten unverändert.
- `lib/widgets/mail_drag.dart`: `MailDrag` (nur dasselbe Konto, nicht der eigene Ordner), `MailDraggable` (zwei verzögerte Erkenner: Finger 500 ms, Maus 250 ms – schnelles Wischen bleibt beim `Dismissible`), `MailDropPanel` (Ablagefläche unten mit Ordner-Kacheln, Pfeile blättern beim Drüberziehen).
- `home_screen`: Stack/Listener stehen immer im Baum (sonst wird die Liste beim Ziehstart neu gebaut und das Ziehen bricht ab). Halten ohne Ziehen: Finger → auswählen (wie bisher), Maus → Klick (öffnen). Ausgewählte Mails werden gemeinsam gezogen.
- Ordnerleiste (breites Fenster): Ordner sind ebenfalls Ablageziele.
- Tests: Gruppe „Drag & Drop in Ordner“ (5), alle 212 grün, analyze ohne Fehler.

## Offen / nächster Schritt
1. Jan testet auf Handy und PC; nach Jans Okay mergen → Release 6.6.4

# Übergabe – 2026-12-07 (abends)

## Nachtrag 6.6.1 (Zweig `fix/aktuell-haengt`)
- Jans Screenshot nach 6.6.0: „Aktuell“ leer mit „Server antwortet langsam …“. Mit nachgebautem IMAP-Server (`test/imap_server_test.dart`) geprüft: Zeitgrenzen greifen. Ursache: jeder neue `refresh()` (Push, Rückkehr) verwarf das Ergebnis des laufenden (gen) und stellte sich am Lock dahinter an; Hintergrundarbeit lief vor der Liste.
- Fix: ein Abruf je Ansicht (`_inflight`), Teilergebnisse je Konto sofort (`lateUpdate`), `stillLoadingFrom` nennt Konto, nach `lateLimit` 30 s Fehlermeldung „Keine Antwort von …“; `_Lock` mit Vorrang (Hintergrund: unreadCounts, unseenAmong, checkNew, Tags). Timeouts in `AccountConnection` sind jetzt änderbar (Tests).
- Offen: Probe-Build, nach Jans Okay mergen → Release 6.6.1; Jan soll bei erneutem Hänger Screenshot schicken (zeigt jetzt das Konto).

## Ziel der Sitzung
Jans Wünsche (Version 6.6.0): 1) Spam/Unerwünscht aktualisiert sich beim gezielten Öffnen, 2) Anhänge per Antippen öffnen (nicht nur speichern), 3) Hänger „Ordner konnten nicht geladen werden“ / „Ordner werden geladen …“ beheben.

## Erledigt (Zweig `fix/ordner-haenger-anhaenge-oeffnen`)
- Ursache Hänger: scheiterte `loadFolders` (Funkloch, Standby, langsamer Server), blieb `folders[id]` leer → „Ordner werden geladen …“ für immer; neuer Versuch nur beim Auf-/Zuklappen des Kontos (bei einem Konto nie). Zusätzlich stauten sich bei totem Server alle Aufträge (Zähler, Abgleich je Ordner, Abruf) hinter dem Verbindungs-Lock mit je bis zu 2 × 60 s.
- `mail_service`: Verbindungsaufbau+Anmeldung max. 20 s, Befehl max. 45 s; nach Verbindungsfehler/Zeitüberschreitung Wartezeit 5/10/20/30 s, in der Aufträge sofort mit `ServerUnreachable` scheitern (`retryNow()` hebt auf); späte Verbindungen nach Abbruch werden verworfen (`_gen`); `close()` mit Zeitgrenze.
- `app_state`: `folderErrors`, automatisches Neuladen (5 s, 15 s, 30 s, dann minütlich), Meldung nur beim 1. Fehlschlag; Ordnerliste in SharedPreferences (`folders_<id>`) und beim Start angezeigt; `userRefresh()` (Ziehen, F5, Aktualisieren, „Erneut versuchen“); `loadUnread` je Konto nur einmal gleichzeitig; `reconcileNew` bricht bei Serverfehler ab; `poll()` lädt fehlende Ordnerlisten; `stillLoading` → „Server antwortet langsam …“ statt „Keine Nachrichten“.
- Ordnerleiste: Fehlerzeile mit „Erneut versuchen“, Hinweis „Server nicht erreichbar – Stand von zuletzt“.
- Spam: `setView` hebt Wartezeit auf → beim Öffnen sofort Abruf + Zähler (Hintergrund weiter nur Push/Automatik-Ordner).
- Anhänge: `lib/attachment_open.dart`; Chip antippen = öffnen, Pfeil = speichern; .eml/.msg in der App; gefährliche Typen (`attachmentOpenable`) nur speichern. Android: `EchoFileProvider` + `res/xml/echowp_file_paths.xml` + Methode „view“ in MainActivity + `androidx.core` (patch_platforms.py). Windows: `%TEMP%\EchoWP-Mail\anhaenge`, Zone.Identifier, ShellExecute.
- Tests: `test/reliability_test.dart` (10), alle 184 grün, analyze ohne Fehler.

## Offen / nächster Schritt
1. Native-Check (Android-Build mit FileProvider, Windows) abwarten, nach Jans Okay mergen → Release 6.6.0
2. Jan testen: PDF antippen (Handy + PC), Unerwünscht öffnen, Flugmodus kurz an/aus → Ordner kommen von selbst wieder
