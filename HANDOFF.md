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
