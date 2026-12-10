<p align="center"><img src="images/replicomator-banner.png" alt="Replicomator" width="800"></p>

# Replicomator

Überträgt die App-Ausstattung eines Macs auf einen neuen Mac, gestützt auf
[Installomator](https://github.com/Installomator/Installomator) und
[Patchomator](https://github.com/Mac-Nerd/patchomator).

1. **Scan** auf dem Quell-Mac: Replicomator lässt Patchomator alle installierten
   Apps erkennen und den passenden Installomator-Labels zuordnen. Das Ergebnis
   landet in einer JSON-Datei.
2. **Anpassen:** In der JSON-Datei legst du fest, welche Apps auf den neuen Mac
   sollen (`"active": true`) und welche nicht (`"active": false`).
3. **Install** auf dem Ziel-Mac: Replicomator installiert Installomator, Homebrew
   und Patchomator und danach alle aktiven Apps über Installomator.

**Abgrenzung zu Patchomator:** Patchomator erkennt installierte Apps und hält sie
aktuell. Mit seinen „Required Labels“ könnte man eine App-Liste zwar auch von Hand
auf einen neuen Mac übertragen. Replicomator nimmt dir diese Handarbeit ab: Es
schreibt eine lesbare JSON-Datei mit einem Schalter pro App, lädt sie bei Bedarf
aus dem Netz und richtet auf einem frischen Mac alles Nötige ein.

## Voraussetzungen

- macOS 12 oder neuer, Administratorrechte (`sudo`)
- Internetverbindung (GitHub und die Download-Server der Hersteller)
- Für Homebrew muss ein Benutzer angemeldet sein. Homebrew wird für diesen
  Benutzer eingerichtet.

Fehlen Installomator oder Patchomator, installiert Replicomator sie selbst.
Installomator wird dabei vor der Installation auf die Team-ID `JME5BW3F3R`
geprüft.

## 1. Scan auf dem Quell-Mac

```bash
sudo zsh replicomator.sh scan
```

Die Datei landet auf dem Schreibtisch, z. B.
`replicomator-Mac-mini-2026-12-10.json`. Der Scan dauert ein paar Minuten, weil
Patchomator alle Installomator-Labels durchprüft.

Zusätzlich hilft der Scan beim Nacharbeiten:

- **Mehrdeutige Labels** (z. B. `firefox_intl`, `zoomclient`) bekommen einen
  `hinweis` und, wo es eine gibt, eine `empfehlung` mit der empfohlenen Variante
  (z. B. `firefoxpkg_intl`). Willst du sie nutzen, trägst du sie als `label` ein.
- **Veraltete Labels:** Hat ein Label inzwischen einen neuen Namen, stellt der
  Scan es um und merkt sich den alten Namen in `label_original`. Labels, die
  Installomator gar nicht mehr kennt, werden deaktiviert.
- **Aktuelle Labels:** Vor dem Scan aktualisiert Replicomator Installomator und
  sorgt dafür, dass Patchomator seine Label-Dateien frisch lädt.
- **Label-Vorschläge:** Findet Patchomator eine App nicht, obwohl es ein Label mit
  passendem Namen gibt, steht es unter `notReplicable` als `suggestedLabels`.
  Typisch sind Apps mit mehreren Kopien auf der Platte, etwa Microsoft Edge.
  Willst du so eine App mitnehmen, trägst du sie selbst unter `apps` ein.
- Installomator und Patchomator selbst tauchen nicht in der Liste auf, weil
  Replicomator sie ohnehin installiert.

| Option | Bedeutung |
|---|---|
| `--output <Pfad>` | Speicherort der JSON-Datei |
| `--interactive` | Bei mehrdeutigen Apps nachfragen (z. B. welche Firefox-Variante). Ohne diese Option wählt Patchomator selbst. |

## 2. JSON-Datei anpassen

```json
{
  "apps": [
    { "label": "vlc",       "name": "VLC",       "active": true  },
    { "label": "handbrake", "name": "HandBrake", "active": false }
  ],
  "notReplicable": [
    { "name": "Magnet", "source": "App Store" }
  ]
}
```

- `active: true`: Die App wird installiert.
- `active: false`: Die App wird übersprungen.
- Weitere Apps kannst du von Hand ergänzen, zum Beispiel mit
  `{ "label": "googlechromepkg", "active": true }`. Die Labels findest du in der
  [Label-Liste von Installomator](https://github.com/Installomator/Installomator/blob/main/Labels.txt).
- `notReplicable` dient zur Information: Diese Apps hat Patchomator keinem Label
  zugeordnet, zum Beispiel App-Store-Apps. Steht dort `suggestedLabels`, gibt es
  vermutlich doch ein Label. Alle anderen musst du anders verteilen.

Ein vollständiges Beispiel steht in `replicomator.example.json`.

## 3. Install auf dem Ziel-Mac

Mit einer lokalen Datei:

```bash
sudo zsh replicomator.sh install --file ~/Downloads/replicomator.json
```

Mit einer Datei aus dem Netz, z. B. als Raw-Link aus GitHub oder einem Gist:

```bash
sudo zsh replicomator.sh install --url "https://raw.githubusercontent.com/<user>/<repo>/main/meine-apps.json"
```

Erst einmal nur anschauen, was passieren würde:

```bash
sudo zsh replicomator.sh install --file replicomator.json --dry-run
```

| Option | Bedeutung |
|---|---|
| `--file <Pfad>` | Lokale JSON-Datei |
| `--url <URL>` | JSON-Datei herunterladen |
| `--dry-run` | Testlauf, es wird nichts installiert |
| `--no-homebrew` | Homebrew nicht installieren |
| `--no-patchomator` | Patchomator nicht installieren |

Dabei passiert Folgendes:

- Installomator wird installiert oder auf die neueste Version gebracht.
- Jedes Label wird gegen diese Installomator-Version geprüft. Veraltete Namen
  werden automatisch ersetzt, unbekannte Labels übersprungen und am Ende gemeldet.
  Der Testlauf zeigt das schon vorher an.
- Schlägt eine Installation fehl (z. B. weil ein Download-Server kurz streikt),
  versucht Replicomator es nach 15 Sekunden ein zweites Mal.

Zum Schluss legt Replicomator die Patchomator-Konfiguration an. Spätere Updates
laufen dann wie gewohnt:

```bash
sudo zsh /usr/local/Installomator/patchomator.sh --yes --install
```

## Protokoll

Alle Schritte und die Ausgaben von Installomator stehen in
`/var/log/replicomator.log`.

## Danke

Replicomator ist nur ein kleiner Aufsatz. Er steht auf den Schultern von zwei
großartigen Projekten und ihren Entwicklern:

- **Armin Briegel** hat [Installomator](https://github.com/Installomator/Installomator)
  ins Leben gerufen, das Werkzeug, mit dem viele Mac-Admins ihre Apps installieren.
  Jede App, die Replicomator auf einen neuen Mac bringt, installiert in Wahrheit
  Installomator. Danke, Armin, für dieses Werkzeug und alles, was du für die
  Mac-Admin-Community tust!
- **Charles Mangin** hat [Patchomator](https://github.com/Mac-Nerd/patchomator)
  geschrieben. Seine Idee, installierte Apps automatisch den Installomator-Labels
  zuzuordnen, hat Replicomator überhaupt erst inspiriert, und seine Erkennung
  steckt im Scan. Danke, Charles!

Ebenfalls danke an alle, die bei Installomator und Patchomator Labels und
Verbesserungen beisteuern.
