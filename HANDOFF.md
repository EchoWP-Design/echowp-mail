# Übergabe – 2026-11-29, 10:30

## Ziel der Sitzung
Jans Wunsch: im Dialog „Newsletter abbestellen?“ zusätzlich „In Spam/Unerwünscht verschieben“. Veröffentlicht als v6.4.1.

## Erledigt
- Knopf `unsubscribe-spam` im Abbestellen-Dialog (lib/screens/message_screen.dart), nutzt `_toSpam` (Spam-Ordner-Erkennung inkl. WEB.DE „Unerwünscht“, sonst Auswahl); ausgeblendet, wenn die Mail schon im Spam liegt – PR #1
- Widget-Test Handy-Ansicht; 131 Tests grün
- Release v6.4.1-build-60 (APKs, Setup.exe, ZIP, SHA256SUMS)

## Offen / nächster Schritt
1. Jan: 6.4.1 testen – Newsletter abbestellen → „In Spam/Unerwünscht verschieben“ (WEB.DE)
2. Idee: Spam-Knopf auch anbieten, wenn keine Abmeldemöglichkeit gefunden wird (bisher nur Hinweis)
3. Aus 6.4.0 noch offen: Löschen aus Benachrichtigung am Handy prüfen; alte Zweige löschen (`fix/benachrichtigung-newsletter`, `fix/neu-zaehler`, `feature/laufband-tags`, `feature/abbestellen-spam`)

## Bekannte Probleme
- Flutter lokal nicht installierbar → Tests nur über GitHub Actions

## Zustand
- Branch `main`, letzter Code-Commit 346dc2d, keine offenen Änderungen
- Letzter Build: Release v6.4.1-build-60 grün
