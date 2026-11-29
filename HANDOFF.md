# Übergabe – 2026-11-29, 21:00

## Ziel der Sitzung
Jans Wunsch: Button „Als Standard-Mail-Programm festlegen“ (alle passenden Dateiendungen) und Kalender wie bei Betterbird (beliebige Kalender, jeder aktiv an-/abwählbar, Termine in den gewählten Kalender). Version 6.5.0 – PR offen, Release erst nach Jans Okay.

## Erledigt (Zweig `feature/kalender-standardprogramm`)
- Kalender: `lib/calendar/` (iCalendar inkl. Zeitzonen/RRULE, CalDAV-Client, `CalendarService`), Bildschirme `calendar_screen`, `calendars_screen`, `event_edit_screen`, `ics_import`; Einladungen in `message_screen` (Zusagen/Vielleicht/Absagen per iTIP REPLY, übernehmen, Absage entfernt)
- Standard-Programm: `default_app.dart` (Windows: .reg-Import HKCU + ms-settings:defaultapps; Android: Einstellungen/mailto-Test), `external_open.dart` (mailto, webcal, Dateien), `local_mail.dart` + `msg_reader.dart` (.eml/.mbox/.msg/.vcf), `local_mail_screen.dart`
- Nativ in `tool/patch_platforms.py`: Android-Intent-Filter + eigene MainActivity (Kanal `echowp/open`), Windows ein Fenster (WM_COPYDATA → `echowp/open`/„args“); Installer `[Registry]`
- Neuer Workflow `native-check.yml` baut Android/Windows testweise, wenn `tool/`, `installer/` oder `pubspec.yaml` geändert werden
- Flutter lässt sich in der Cloud-Sitzung doch installieren (git clone flutter stable) → Tests lokal; 178 Tests grün

## Offen / nächster Schritt
1. PR prüfen lassen, Native-Check abwarten, nach Jans Okay mergen → Release 6.5.0
2. Jan testen: Windows-Knopf → Standard-Apps; mailto-Link im Browser; .msg/.eml doppelklicken; WEB.DE/GMX-Kalender finden
3. Ideen: Erinnerungen (VALARM) als Benachrichtigung, Wochenansicht, Google-Kalender per OAuth

## Bekannte Probleme
- Google-Kalender nur als ICS-Abo (Google erlaubt CalDAV nicht mit App-Passwort)

## Zustand
- Branch `feature/kalender-standardprogramm`, Version 6.5.0+32 (noch nicht released)
