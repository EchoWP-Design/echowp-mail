# Übergabe – 2026-11-30, 23:45

## Ziel der Sitzung
Jans Fehlerbericht (Android): App hängt („reagiert nicht“) beim Öffnen einer Vans-Bestellbestätigung (WEB.DE), wird mit der Zeit langsamer, Löschen dauert lange. Version 6.5.2 – PR offen, Release erst nach Jans Okay.

## Erledigt (Zweig `fix/html-haenger-loeschen`)
- Ursache Hänger: `flutter_widget_from_html_core` legt verschachtelte Tabellen ohne feste Breiten mehrfach aus – Aufwand verdoppelt sich je Ebene (gemessen: 8 Ebenen 0,4 s, 10 Ebenen 1,5 s am PC; Newsletter haben oft 10–15).
- `lib/html_prepare.dart`: HTML wird einmal je Mail aufbereitet (ab 20 KB per `compute` im Isolate): Skripte/Stile/Kommentare/`display:none` raus, externe Bilder blockiert (Zählpixel entfernt), Tabellen mit mehr als 2 Tabellen-Ebenen werden zu `<div>` (innerste Tabellen wie Preislisten bleiben).
- `message_screen`: nutzt das aufbereitete HTML, keine Regex-Ersetzung mehr bei jedem Neuaufbau, `RepaintBoundary`.
- Löschen: Mails in Rückgängig-Frist bzw. bis 15 s nach dem Serverauftrag werden aus Abrufen herausgefiltert (`_removing`); beim Verlassen der App (`paused`) laufen wartende Aufträge sofort (`flushPendingRemovals`).
- `mail_service`: nach > 90 s Pause erst NOOP (8 s), tote Verbindung wird neu aufgebaut statt 60 s zu hängen.
- Tests: `test/performance_test.dart` (8 neue), alle grün.

## Offen / nächster Schritt
1. Native-Check abwarten, nach Jans Okay mergen → Release 6.5.2
2. Jan testen: Vans-Mail öffnen, Bilder laden, Löschen in Liste und in der Mail
