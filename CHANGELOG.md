# Changelog

## 0.3.0 – 2026-12-10

- Installomator wird bei Scan und Installation auf die neueste Version gebracht.
- Labels werden gegen die installierte Installomator-Version geprüft:
  veraltete Namen werden ersetzt (z. B. `libreofficelanguagepack_intl` →
  `libreofficelanguagepackintl`), unbekannte Labels übersprungen und gemeldet.
- Zweiter Installationsversuch nach 15 Sekunden, z. B. bei Serverfehlern (HTTP 500).
- Scan: Patchomator lädt seine Label-Dateien vor dem Scan frisch.
- Scan: mehrdeutige Labels bekommen eine `empfehlung`; Firefox jetzt mit
  `firefoxpkg` / `firefoxpkg_intl`.
- Testlauf zeigt unbekannte und umbenannte Labels an.

## 0.2.0 – 2026-12-10

- Label-Vorschläge für Apps ohne Zuordnung (`suggestedLabels`).
- Hinweise bei mehrdeutigen Labels.
- Installomator und Patchomator erscheinen nicht mehr in der App-Liste.
- Testlauf prüft, ob Homebrew und Patchomator schon vorhanden sind.

## 0.1.0 – 2026-12-10

- Erste Version: Scan (Patchomator → JSON) und Installation (Installomator,
  Homebrew, Patchomator, ausgewählte Apps).
