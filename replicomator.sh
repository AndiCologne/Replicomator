#!/bin/zsh --no-rcs
# shellcheck shell=bash
#
# Replicomator
# -----------------------------------------------------------------------------
# Repliziert die App-Ausstattung eines Macs auf einen anderen Mac – mit Hilfe von
# Installomator (https://github.com/Installomator/Installomator) und
# Patchomator  (https://github.com/Mac-Nerd/patchomator).
#
#   scan     Auf dem Quell-Mac: erkennt installierte Apps, ordnet ihnen die
#            Installomator-Labels zu und schreibt eine JSON-Datei.
#   install  Auf dem Ziel-Mac: installiert Installomator, Homebrew, Patchomator
#            und alle Apps aus der JSON-Datei, die "active": true haben.
#
# Aufruf:  sudo zsh replicomator.sh scan    [Optionen]
#          sudo zsh replicomator.sh install --file <Pfad> | --url <URL> [Optionen]
#          zsh replicomator.sh help
# -----------------------------------------------------------------------------

VERSION="0.3.0"

INSTALLOMATOR="/usr/local/Installomator/Installomator.sh"
PATCHOMATOR="/usr/local/Installomator/patchomator.sh"
INSTALLOMATOR_TEAMID="JME5BW3F3R"
LOGFILE="/var/log/replicomator.log"

# Labels, die Replicomator selbst verwaltet und nicht doppelt installiert
SELF_MANAGED_LABELS=(installomator installomator_theile patchomator homebrew)

# -----------------------------------------------------------------------------
# Hilfsfunktionen
# -----------------------------------------------------------------------------

log() {
    local msg="$(date '+%Y-%m-%d %H:%M:%S') [Replicomator] $*"
    print -r -- "$msg"
    [[ -w "$LOGFILE" || ( ! -e "$LOGFILE" && -w "${LOGFILE:h}" ) ]] && print -r -- "$msg" >> "$LOGFILE"
}

fatal() {
    log "FEHLER: $*"
    exit 1
}

usage() {
    cat <<EOF
Replicomator $VERSION – App-Ausstattung eines Macs auf einen anderen übertragen

Verwendung:
  sudo zsh replicomator.sh scan [Optionen]
      Erkennt die installierten Apps (über Patchomator) und schreibt eine
      JSON-Datei mit den Installomator-Labels.

      --output <Pfad>   Ziel der JSON-Datei
                        (Standard: Schreibtisch des angemeldeten Benutzers)
      --interactive     Bei mehrdeutigen Apps nachfragen (z. B. welche
                        Firefox-Variante). Standard: Patchomator wählt selbst.

  sudo zsh replicomator.sh install (--file <Pfad> | --url <URL>) [Optionen]
      Installiert Installomator, Homebrew, Patchomator und alle Apps aus der
      JSON-Datei mit "active": true.

      --file <Pfad>     Lokale JSON-Datei
      --url <URL>       JSON-Datei aus dem Netz laden (z. B. GitHub Raw-Link)
      --dry-run         Nur anzeigen, was installiert würde
      --no-homebrew     Homebrew nicht installieren
      --no-patchomator  Patchomator nicht installieren

  zsh replicomator.sh help | version
EOF
}

require_root() {
    [[ $EUID -eq 0 ]] || fatal "Bitte mit sudo starten: sudo zsh $0 $*"
}

console_user() {
    stat -f%Su /dev/console 2>/dev/null
}

user_home() {
    dscl . -read "/Users/$1" NFSHomeDirectory 2>/dev/null | awk '{print $2}'
}

check_network() {
    curl -fsS --max-time 10 -o /dev/null https://api.github.com \
        || fatal "Keine Verbindung zu GitHub. Bitte Internetverbindung prüfen."
}

# Kleines JavaScript-for-Automation-Hilfsprogramm (JXA) – auf jedem Mac
# vorhanden, daher keine Abhängigkeit von jq oder Python.
run_jxa() {
    local jsfile
    jsfile="$(mktemp -t replicomator)" || fatal "Temporäre Datei konnte nicht angelegt werden."
    cat > "$jsfile" <<'JXA'
ObjC.import('Foundation');

function readText(p) {
    const s = $.NSString.stringWithContentsOfFileEncodingError(p, $.NSUTF8StringEncoding, null);
    if (s.isNil()) throw new Error('Datei nicht lesbar: ' + p);
    return s.js;
}
function writeText(p, t) {
    const ok = $(t).writeToFileAtomicallyEncodingError(p, true, $.NSUTF8StringEncoding, null);
    if (!ok) throw new Error('Datei nicht schreibbar: ' + p);
}
function readPlist(p) {
    const d = $.NSDictionary.dictionaryWithContentsOfFile(p);
    return d.isNil() ? null : ObjC.deepUnwrap(d);
}
function exists(p) {
    return $.NSFileManager.defaultManager.fileExistsAtPath(p);
}
function listDir(p) {
    const c = $.NSFileManager.defaultManager.contentsOfDirectoryAtPathError(p, null);
    return c.isNil() ? [] : ObjC.deepUnwrap(c);
}
function baseName(p) {
    return p.split('/').pop().replace(/\.app$/, '');
}
function appInfo(path) {
    const i = readPlist(path + '/Contents/Info.plist') || {};
    return {
        name: i.CFBundleDisplayName || i.CFBundleName || baseName(path),
        version: i.CFBundleShortVersionString || i.CFBundleVersion || '',
        bundleID: i.CFBundleIdentifier || ''
    };
}
// Von Patchomator als mehrdeutig eingestufte Labels (recommendedIgnores)
const AMBIGUOUS = ['bbedit', 'firefox', 'firefox_da', 'firefox_intl', 'firefoxesr', 'firefoxesr_intl',
    'firefoxpkg_intl', 'googlechrome', 'googlechromeenterprise', 'microsoftofficebusinesspro',
    'microsoftonedrive-deferred', 'microsoftonedrive-rollingout', 'microsoftonedrive-rollingoutdeferred',
    'microsoftonedrivesuinsiders', 'microsoftonedrivesuprod', 'microsoftoutlook-monthly', 'zoomgov',
    'zoomclient', 'virtualboxbeta', 'virtualboxlatest', 'virtualboxstable'];
const SELF_MANAGED = ['installomator', 'installomator_theile', 'patchomator', 'homebrew'];
// Empfohlene Variante für mehrdeutige Labels
const RECOMMENDED = {
    'firefox': 'firefoxpkg', 'firefox_intl': 'firefoxpkg_intl', 'firefox_da': 'firefoxpkg_intl',
    'firefoxesr': 'firefoxesrpkg', 'firefoxesr_intl': 'firefoxesrpkg', 'googlechrome': 'googlechromepkg',
    'googlechromeenterprise': 'googlechromepkg', 'microsoftonedrivesuprod': 'microsoftonedrive',
    'microsoftonedrivesuinsiders': 'microsoftonedrive', 'microsoftonedrive-deferred': 'microsoftonedrive',
    'microsoftonedrive-rollingout': 'microsoftonedrive', 'microsoftonedrive-rollingoutdeferred': 'microsoftonedrive',
    'microsoftoutlook-monthly': 'microsoftoutlook', 'zoomclient': 'zoom', 'zoomgov': 'zoom'
};
function norm(l) { return l.replace(/[_-]/g, ''); }

// Label-Index (label<TAB>name<TAB>appName) -> Map: kleingeschriebener App-Name -> [Labels]
function loadIndex(p) {
    const map = {};
    if (!p || !exists(p)) return map;
    readText(p).split('\n').forEach(function (line) {
        const f = line.split('\t');
        if (f.length < 2 || !f[0]) return;
        [f[1], (f[2] || '').split('/').pop().replace(/\.app$/, '')].forEach(function (key) {
            if (!key || key.indexOf('$') >= 0) return;
            key = key.toLowerCase();
            (map[key] = map[key] || []);
            if (map[key].indexOf(f[0]) < 0) map[key].push(f[0]);
        });
    });
    return map;
}
function suggest(index, path, info) {
    const out = [];
    [baseName(path), info.name].forEach(function (key) {
        (index[key.replace(/^\u200e/, '').toLowerCase()] || []).forEach(function (l) {
            if (out.indexOf(l) < 0 && SELF_MANAGED.indexOf(l) < 0) out.push(l);
        });
    });
    return out.sort().slice(0, 6);
}

function isActive(v) {
    if (v === true) return true;
    if (typeof v === 'string') return ['true', 'yes', 'ja', 'active', 'aktiv', '1'].indexOf(v.toLowerCase()) >= 0;
    return v === 1;
}

// build <patchomator.plist> <ausgabe.json> <computername> <macOS> <version> <label-index>
function build(a) {
    const conf = readPlist(a[0]) || {};
    const index = loadIndex(a[5]);
    const valid = {}, byNorm = {};
    if (a[6] && exists(a[6])) readText(a[6]).split('\n').forEach(function (l) {
        if (!l) return; valid[l] = true; byNorm[norm(l)] = l;
    });
    const hasValid = Object.keys(valid).length > 0;
    const apps = [], seen = {}, matchedPaths = {};
    let ambiguous = 0, suggested = 0, renamed = 0, unknown = 0;

    Object.keys(conf).forEach(function (path) {
        const label = conf[path];
        if (path.charAt(0) !== '/' || typeof label !== 'string') return;
        matchedPaths[path] = true;
        if (seen[label] || SELF_MANAGED.indexOf(label) >= 0) return;
        seen[label] = true;
        const info = appInfo(path);
        const entry = { label: label, name: info.name.replace(/^\u200e/, ''), version: info.version, path: path, active: true };
        if (hasValid && !valid[label]) {
            const repl = byNorm[norm(label)];
            if (repl) {
                entry.label_original = label; entry.label = repl;
                entry.hinweis = 'Label heisst inzwischen "' + repl + '" und wurde umgestellt.';
                renamed++;
            } else {
                entry.active = false;
                entry.hinweis = 'Installomator kennt dieses Label nicht mehr - deaktiviert.';
                unknown++;
            }
        } else if (AMBIGUOUS.indexOf(label) >= 0) {
            const rec = RECOMMENDED[label];
            entry.hinweis = 'Mehrdeutiges Label - bitte pruefen, ob es die richtige Variante ist.' +
                (rec && (!hasValid || valid[rec]) ? ' Empfohlen: "' + rec + '".' : '');
            if (rec && (!hasValid || valid[rec])) entry.empfehlung = rec;
            ambiguous++;
        }
        apps.push(entry);
    });
    apps.sort(function (x, y) { return x.name.toLowerCase().localeCompare(y.name.toLowerCase()); });

    // Apps ohne Installomator-Label (nur zur Information)
    const notReplicable = [];
    ['/Applications', '/Applications/Utilities'].forEach(function (dir) {
        listDir(dir).forEach(function (entry) {
            if (!/\.app$/.test(entry)) return;
            const path = dir + '/' + entry;
            if (matchedPaths[path]) return;
            const info = appInfo(path);
            if (info.bundleID.indexOf('com.apple.') === 0) return;
            const item = {
                name: info.name.replace(/^\u200e/, ''),
                path: path,
                bundleID: info.bundleID,
                source: exists(path + '/Contents/_MASReceipt/receipt') ? 'App Store' : 'unbekannt'
            };
            const s = suggest(index, path, info).filter(function (l) { return !hasValid || valid[l]; });
            if (s.length) { item.suggestedLabels = s; suggested++; }
            notReplicable.push(item);
        });
    });
    notReplicable.sort(function (x, y) { return x.name.toLowerCase().localeCompare(y.name.toLowerCase()); });

    const out = {
        _hinweis: 'Setze "active" auf false fuer Apps, die auf dem Ziel-Mac NICHT installiert werden sollen. Weitere Apps koennen mit {"label": "...", "active": true} ergaenzt werden. Unter notReplicable stehen bei manchen Apps suggestedLabels: Vorschlaege, die Patchomator nicht bestaetigen konnte.',
        replicomatorVersion: a[4],
        created: new Date().toISOString(),
        sourceComputer: a[2],
        sourceMacOS: a[3],
        apps: apps,
        notReplicable: notReplicable
    };
    writeText(a[1], JSON.stringify(out, null, 2) + '\n');
    return [apps.length, notReplicable.length, ambiguous, suggested, renamed, unknown].join(' ');
}

// labels <datei.json>  -> aktive Labels, eins pro Zeile
function labels(a) {
    const data = JSON.parse(readText(a[0]));
    if (!data || !Array.isArray(data.apps)) throw new Error('Kein "apps"-Array in der JSON-Datei gefunden.');
    const out = [], seen = {};
    data.apps.forEach(function (app) {
        if (!app || typeof app.label !== 'string' || !isActive(app.active)) return;
        const l = app.label.trim();
        if (l && !seen[l]) { seen[l] = true; out.push(l); }
    });
    return out.join('\n');
}

function run(argv) {
    const mode = argv.shift();
    if (mode === 'build') return build(argv);
    if (mode === 'labels') return labels(argv);
    throw new Error('Unbekannter Modus: ' + mode);
}
JXA
    osascript -l JavaScript "$jsfile" "$@"
    local rc=$?
    rm -f "$jsfile"
    return $rc
}

# Index aller Installomator-Labels aus den Fragmenten, die Patchomator lädt:
# label<TAB>name<TAB>appName
build_label_index() {
    local dir="${PATCHOMATOR:h}/fragments/labels"
    [[ -d "$dir" ]] || return 1
    awk 'FNR==1 { if (f) print l "\t" n "\t" a; f=FILENAME; l=FILENAME; sub(/.*\//, "", l); sub(/\.sh$/, "", l); n=""; a="" }
         n=="" && /^[[:space:]]*name="/    { s=$0; sub(/^[^"]*"/, "", s); sub(/".*/, "", s); n=s }
         a=="" && /^[[:space:]]*appName="/ { s=$0; sub(/^[^"]*"/, "", s); sub(/".*/, "", s); a=s }
         END { if (f) print l "\t" n "\t" a }' "$dir"/*.sh > "$1"
}

# -----------------------------------------------------------------------------
# Installomator / Patchomator / Homebrew
# -----------------------------------------------------------------------------

install_installomator() {
    local release url tmp teamid current latest
    release="$(curl -fsSL "https://api.github.com/repos/Installomator/Installomator/releases/latest")"
    url=$(awk -F '"' '/browser_download_url/ && /\.pkg"/ { print $4; exit }' <<< "$release")
    latest=$(awk -F '"' '/"tag_name"/ { print $4; exit }' <<< "$release" | tr -d 'v')

    if [[ -x "$INSTALLOMATOR" ]]; then
        current="$("$INSTALLOMATOR" version 2>/dev/null)"
        if [[ -z "$latest" || "$current" == "$latest" ]]; then
            log "Installomator ist vorhanden ($current)."
            return 0
        fi
        log "Installomator $current ist veraltet – aktualisiere auf $latest …"
    else
        log "Installomator wird installiert …"
    fi
    [[ "$url" == https://*.pkg ]] || fatal "Download-Link für Installomator nicht gefunden."

    tmp="$(mktemp -d)" || fatal "Temporärer Ordner konnte nicht angelegt werden."
    curl -fsSL "$url" -o "$tmp/Installomator.pkg" || fatal "Download von Installomator fehlgeschlagen."

    teamid=$(spctl -a -vv -t install "$tmp/Installomator.pkg" 2>&1 | awk '/origin=/ {print $NF}' | tr -d '()')
    [[ "$teamid" == "$INSTALLOMATOR_TEAMID" ]] \
        || fatal "Signatur von Installomator ungültig (Team-ID '$teamid', erwartet $INSTALLOMATOR_TEAMID)."

    installer -pkg "$tmp/Installomator.pkg" -target / >/dev/null || fatal "Installation von Installomator fehlgeschlagen."
    rm -rf "$tmp"
    [[ -x "$INSTALLOMATOR" ]] || fatal "Installomator wurde nicht unter $INSTALLOMATOR gefunden."
    log "Installomator installiert ($("$INSTALLOMATOR" version 2>/dev/null))."
}

# Ein Installomator-Label installieren; gibt den Exit-Code von Installomator zurück
installomator_label() {
    "$INSTALLOMATOR" "$1" NOTIFY=silent BLOCKING_PROCESS_ACTION=ignore LOGGING=WARN >> "$LOGFILE" 2>&1
}

# Wie installomator_label, aber mit einem zweiten Versuch nach einer Pause
# (z. B. bei vorübergehenden Serverfehlern wie HTTP 500)
installomator_label_retry() {
    installomator_label "$1" && return 0
    log "  → erster Versuch fehlgeschlagen, neuer Versuch in 15 Sekunden …"
    sleep 15
    installomator_label "$1"
}

# Alle Labels, die das installierte Installomator kennt (eins pro Zeile),
# auf dieselbe Weise ermittelt wie von Installomator selbst
installomator_labels() {
    grep -E '^[a-z0-9\_-]*(\)|\|\\)$' "$INSTALLOMATOR" | tr -d ')|\\' \
        | grep -v -E '^(broken.*|longversion|version|valuesfromarguments)$' | sort -u
}

# Für ein unbekanntes Label einen aktuellen Namen suchen (Unterschied nur in _ oder -)
label_replacement() {
    local wanted="${1//[_-]/}" l
    for l in ${(f)2}; do
        [[ "${l//[_-]/}" == "$wanted" ]] && { print -r -- "$l"; return 0; }
    done
    return 1
}

# Patchomator lädt seine Label-Dateien nur neu, wenn sie älter als 30 Tage sind.
# Damit der Scan mit aktuellen Labels arbeitet, markieren wir sie als veraltet.
refresh_patchomator_labels() {
    local dir="${PATCHOMATOR:h}/fragments/labels"
    [[ -d "$dir" ]] || return 0
    touch -t 200001010000 "$dir" && log "Patchomator lädt die Label-Dateien neu."
}

install_patchomator() {
    if [[ -f "$PATCHOMATOR" ]]; then
        log "Patchomator ist vorhanden."
        return 0
    fi
    log "Patchomator wird installiert …"
    installomator_label patchomator || fatal "Installation von Patchomator fehlgeschlagen (Details: $LOGFILE)."
    [[ -f "$PATCHOMATOR" ]] || fatal "Patchomator wurde nicht unter $PATCHOMATOR gefunden."
    log "Patchomator installiert."
}

install_homebrew() {
    local user
    user="$(console_user)"
    if [[ -z "$user" || "$user" == "root" || "$user" == "loginwindow" || "$user" == "_mbsetupuser" ]]; then
        log "WARNUNG: Kein Benutzer angemeldet – Homebrew wird übersprungen (es wird für den angemeldeten Benutzer eingerichtet)."
        return 1
    fi
    if [[ -x /opt/homebrew/bin/brew || -x /usr/local/bin/brew ]]; then
        log "Homebrew ist vorhanden."
        return 0
    fi
    log "Homebrew wird für Benutzer '$user' installiert …"
    if installomator_label homebrew; then
        log "Homebrew installiert."
    else
        log "WARNUNG: Installation von Homebrew fehlgeschlagen (Details: $LOGFILE)."
        return 1
    fi
}

# -----------------------------------------------------------------------------
# Modus: scan
# -----------------------------------------------------------------------------

cmd_scan() {
    local output="" interactive=0
    while (( $# )); do
        case "$1" in
            --output)      output="$2"; shift 2 ;;
            --interactive) interactive=1; shift ;;
            *) usage; fatal "Unbekannte Option: $1" ;;
        esac
    done

    require_root scan
    check_network
    log "Replicomator $VERSION – Scan gestartet."

    install_installomator
    install_patchomator

    local user home computer osver
    user="$(console_user)"
    home="$(user_home "$user")"
    computer="$(scutil --get ComputerName 2>/dev/null || hostname -s)"
    osver="$(sw_vers -productVersion)"

    if [[ -z "$output" ]]; then
        local safe="${computer//[^A-Za-z0-9_-]/-}"
        if [[ -n "$home" && -d "$home/Desktop" ]]; then
            output="$home/Desktop/replicomator-${safe}-$(date +%Y-%m-%d).json"
        else
            output="/Users/Shared/replicomator-${safe}-$(date +%Y-%m-%d).json"
        fi
    fi

    local tmp plist
    tmp="$(mktemp -d)" || fatal "Temporärer Ordner konnte nicht angelegt werden."
    plist="$tmp/patchomator.plist"

    refresh_patchomator_labels
    log "Patchomator sucht nach installierten Apps (das dauert einige Minuten) …"
    if (( interactive )); then
        zsh "$PATCHOMATOR" --write --config "$plist"
    else
        zsh "$PATCHOMATOR" --yes --quiet --write --config "$plist"
    fi
    [[ -f "$plist" ]] || fatal "Patchomator hat keine Ergebnisdatei erzeugt."

    local index="$tmp/labels.tsv" valid="$tmp/valid.txt"
    build_label_index "$index" || log "WARNUNG: Label-Fragmente nicht gefunden – keine Label-Vorschläge."
    installomator_labels > "$valid"

    local counts
    counts="$(run_jxa build "$plist" "$output" "$computer" "$osver" "$VERSION" "$index" "$valid")" \
        || fatal "JSON-Datei konnte nicht erstellt werden."
    rm -rf "$tmp"

    [[ -n "$user" && "$user" != "root" ]] && chown "$user" "$output"

    local -a c=(${=counts})
    log "Fertig: ${c[1]} Apps mit Installomator-Label, ${c[2]} Apps ohne Label."
    (( ${c[3]} )) && log "Hinweis: ${c[3]} Apps haben ein mehrdeutiges Label (in der Datei markiert) – bitte prüfen."
    (( ${c[4]} )) && log "Hinweis: Für ${c[4]} Apps ohne Label gibt es Vorschläge (suggestedLabels)."
    (( ${c[5]} )) && log "Hinweis: ${c[5]} veraltete Labels wurden auf den aktuellen Namen umgestellt."
    (( ${c[6]} )) && log "WARNUNG: ${c[6]} Labels kennt Installomator nicht mehr – sie sind deaktiviert (siehe hinweis)."
    log "Datei: $output"
    log "Tipp: In der Datei bei unerwünschten Apps \"active\": false setzen."
}

# -----------------------------------------------------------------------------
# Modus: install
# -----------------------------------------------------------------------------

cmd_install() {
    local file="" url="" dryrun=0 homebrew=1 patchomator=1
    while (( $# )); do
        case "$1" in
            --file)           file="$2"; shift 2 ;;
            --url)            url="$2"; shift 2 ;;
            --dry-run)        dryrun=1; shift ;;
            --no-homebrew)    homebrew=0; shift ;;
            --no-patchomator) patchomator=0; shift ;;
            *) usage; fatal "Unbekannte Option: $1" ;;
        esac
    done

    [[ -n "$file" || -n "$url" ]] || { usage; fatal "Bitte --file oder --url angeben."; }
    require_root install
    check_network
    log "Replicomator $VERSION – Installation gestartet."

    local tmp=""
    if [[ -n "$url" ]]; then
        tmp="$(mktemp -d)" || fatal "Temporärer Ordner konnte nicht angelegt werden."
        file="$tmp/replicomator.json"
        log "Lade Konfiguration von $url …"
        curl -fsSL "$url" -o "$file" || fatal "Download der JSON-Datei fehlgeschlagen."
    fi
    [[ -r "$file" ]] || fatal "JSON-Datei nicht gefunden: $file"

    local raw label
    raw="$(run_jxa labels "$file")" || fatal "JSON-Datei ist ungültig: $file"

    local -a labels skipped
    for label in ${(f)raw}; do
        if [[ ! "$label" =~ '^[A-Za-z0-9_.-]+$' ]]; then
            log "WARNUNG: Ungültiges Label übersprungen: '$label'"
            continue
        fi
        if (( ${SELF_MANAGED_LABELS[(Ie)$label]} )); then
            skipped+=("$label")
            continue
        fi
        labels+=("$label")
    done
    [[ -n "$tmp" ]] && rm -rf "$tmp"

    log "${#labels} Apps sind zur Installation markiert."
    (( ${#skipped} )) && log "Wird separat behandelt: ${skipped[*]}"

    if (( dryrun )); then
        log "Testlauf – es wird nichts installiert."
        log "Installomator: $([[ -x $INSTALLOMATOR ]] && echo "vorhanden ($("$INSTALLOMATOR" version 2>/dev/null))" || echo 'würde installiert')"
        if (( homebrew )); then
            if [[ -x /opt/homebrew/bin/brew || -x /usr/local/bin/brew ]]; then
                log "Homebrew: vorhanden"
            else
                local u="$(console_user)"
                if [[ -z "$u" || "$u" == "root" || "$u" == "loginwindow" || "$u" == "_mbsetupuser" ]]; then
                    log "Homebrew: würde übersprungen (kein Benutzer angemeldet)"
                else
                    log "Homebrew: würde für Benutzer '$u' installiert"
                fi
            fi
        fi
        (( patchomator )) && log "Patchomator: $([[ -f $PATCHOMATOR ]] && echo vorhanden || echo 'würde installiert')"
        local known="" repl
        [[ -x "$INSTALLOMATOR" ]] && known="$(installomator_labels)"
        for label in $labels; do
            if [[ -z "$known" ]] || grep -qx -- "$label" <<< "$known"; then
                log "  • $label"
            elif repl="$(label_replacement "$label" "$known")"; then
                log "  • $label → heißt inzwischen '$repl'"
            else
                log "  • $label → UNBEKANNT, würde übersprungen"
            fi
        done
        [[ -z "$known" ]] && log "(Labels werden geprüft, sobald Installomator installiert ist.)"
        exit 0
    fi

    install_installomator

    # Labels gegen das installierte Installomator prüfen
    local known repl
    known="$(installomator_labels)"
    local -a checked unknown_labels
    for label in $labels; do
        if grep -qx -- "$label" <<< "$known"; then
            checked+=("$label")
        elif repl="$(label_replacement "$label" "$known")"; then
            log "Label '$label' heißt inzwischen '$repl' – verwende '$repl'."
            checked+=("$repl")
        else
            log "WARNUNG: Installomator kennt das Label '$label' nicht – übersprungen."
            unknown_labels+=("$label")
        fi
    done
    labels=(${(u)checked})

    (( homebrew ))    && install_homebrew
    (( patchomator )) && install_patchomator

    local -a ok failed
    local i=0 total=${#labels}
    for label in $labels; do
        (( i++ ))
        log "[$i/$total] Installiere $label …"
        if installomator_label_retry "$label"; then
            ok+=("$label")
        else
            failed+=("$label")
            log "  → fehlgeschlagen (Details: $LOGFILE)"
        fi
    done

    if (( patchomator )) && [[ -f "$PATCHOMATOR" ]]; then
        log "Patchomator-Konfiguration wird für spätere Updates angelegt …"
        zsh "$PATCHOMATOR" --yes --quiet --write >> "$LOGFILE" 2>&1 \
            || log "WARNUNG: Patchomator-Konfiguration konnte nicht geschrieben werden."
    fi

    log "-------------------------------------------------------------"
    log "Fertig: ${#ok} erfolgreich, ${#failed} fehlgeschlagen, ${#unknown_labels} unbekannt."
    (( ${#failed} )) && log "Fehlgeschlagen: ${failed[*]}"
    (( ${#unknown_labels} )) && log "Unbekannte Labels: ${unknown_labels[*]}"
    log "Protokoll: $LOGFILE"
    (( ${#failed} == 0 && ${#unknown_labels} == 0 ))
}

# -----------------------------------------------------------------------------
# Start
# -----------------------------------------------------------------------------

[[ "$(uname -s)" == "Darwin" ]] || { echo "Replicomator läuft nur auf macOS."; exit 1; }

case "$1" in
    scan)            shift; cmd_scan "$@" ;;
    install)         shift; cmd_install "$@" ;;
    version|--version) echo "$VERSION" ;;
    help|--help|-h|"") usage ;;
    *) usage; exit 1 ;;
esac
