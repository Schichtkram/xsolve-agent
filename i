#!/usr/bin/env bash
# xSolve Monitoring: Agent einrichten (Agent v0.1.123)
#
# Auf dem Gerät eintippen (Ubuntu, Debian oder Raspberry Pi OS, jeweils 64 Bit, mit Internet):
#   curl -fsSL https://raw.githubusercontent.com/schichtkram/xsolve-agent/main/i | sudo bash
# Das Skript fragt nach dem Einrichtungscode aus der Oberfläche. Ohne Rückfrage:
#   curl -fsSL https://raw.githubusercontent.com/schichtkram/xsolve-agent/main/i | sudo bash -s -- CODE
#
# Dieses Skript enthält kein Geheimnis. Es lädt das Agent-Programm, prüft dessen Signatur und richtet den
# Agent mit dem Code ein. Kann gefahrlos wiederholt werden.
#
# Alles steckt in einer Funktion, die erst in der letzten Zeile startet: Bricht der Download ab, läuft nichts.

haupt() {
set -Eeuo pipefail
umask 022
# Nie stumm abbrechen: Jeder unerwartete Fehler nennt Zeile und Befehl
trap 'printf "\nFEHLER: unerwarteter Abbruch in Zeile %s: %s\nBitte diese Ausgabe an xSolve schicken.\n" "$LINENO" "$BASH_COMMAND" >&2' ERR

VERSION='v0.1.123'
ENDPUNKT='vpn.monitoring.schichtkram.de:51820'
SERVER='jL1O+tDPoNHIIDyQMMIkq9lQU0iXohJk9TVdce2/fxs='
DOWNLOAD="${XSOLVE_AGENT_DOWNLOAD:-https://github.com/schichtkram/xsolve-agent/releases/download/v0.1.123}"

fehler() { printf '\nFEHLER: %s\n' "$*" >&2; exit 1; }
schritt() { printf '==> %s\n' "$*"; }

[ "$(id -u)" = 0 ] || fehler "Bitte mit sudo starten: ... | sudo bash"
command -v systemctl >/dev/null || fehler "systemd fehlt. Unterstützt: Ubuntu, Debian, Raspberry Pi OS."
case "$(uname -m)" in
  x86_64|amd64) ARCH=amd64 ;;
  aarch64|arm64) ARCH=arm64 ;;
  armv7l|armv6l) fehler "32-Bit-System erkannt. Bitte Raspberry Pi OS (64 Bit) installieren." ;;
  *) fehler "Nicht unterstützte Hardware: $(uname -m)" ;;
esac

TMP="$(mktemp -d)"
GESTOPPT=0
aufraeumen() {
  rm -rf "$TMP"
  # Wurde der Agent angehalten und ging danach etwas schief: wieder starten, nie gestoppt zurücklassen
  if [ "$GESTOPPT" = 1 ]; then systemctl restart xsolve-agent 2>/dev/null || true; fi
}
trap aufraeumen EXIT

schritt "Werkzeuge"
fehlt=""
command -v curl >/dev/null || fehlt="$fehlt curl"
command -v openssl >/dev/null || fehlt="$fehlt openssl"
if [ -n "$fehlt" ]; then
  echo "    wird installiert:$fehlt"
  apt-get update -qq >/dev/null || fehler "Paketlisten nicht ladbar. Hat das Gerät Internet?"
  # shellcheck disable=SC2086
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq $fehlt >/dev/null || fehler "Nicht installierbar:$fehlt"
fi

schritt "Agent-Programm laden ($VERSION, $ARCH)"
laden() { # laden NAME ZIEL
  case "$DOWNLOAD" in
    /*) cp "$DOWNLOAD/$1" "$2" ;;
    *) curl -fsSL --retry 3 --connect-timeout 15 -o "$2" "$DOWNLOAD/$1" ;;
  esac
}
laden "xsolve-agent-linux-$ARCH" "$TMP/xsolve-agent" || fehler "Download fehlgeschlagen. Hat das Gerät Internet?"
laden "xsolve-agent-linux-$ARCH.sig" "$TMP/xsolve-agent.sig" || fehler "Download der Signatur fehlgeschlagen."

# Signatur prüfen, bevor irgendetwas installiert wird (gleiche Nachricht wie beim Signieren in der CI)
cat > "$TMP/schluessel.pem" <<'SCHLUESSEL'
-----BEGIN PUBLIC KEY-----
MCowBQYDK2VwAyEAY5r9jdTYJiVaa43/zK3Dzg1rzHehrsl4ZSpo7xPlbe4=
-----END PUBLIC KEY-----
SCHLUESSEL
SUMME="$(openssl dgst -sha256 -r "$TMP/xsolve-agent" | cut -d' ' -f1)"
printf 'xsolve-agent\n%s\n%s\n%s\n' "$ARCH" "$VERSION" "$SUMME" > "$TMP/nachricht"
openssl pkeyutl -verify -pubin -inkey "$TMP/schluessel.pem" -rawin -in "$TMP/nachricht" -sigfile "$TMP/xsolve-agent.sig" >/dev/null 2>&1 ||
  fehler "Die Signatur des Agent-Programms stimmt nicht. Es wird NICHT installiert. Bitte xSolve informieren."
chmod 755 "$TMP/xsolve-agent"
GELADEN="$("$TMP/xsolve-agent" -version 2>/dev/null | cut -d' ' -f1)" || fehler "Das Programm startet auf diesem Gerät nicht."
[ "$GELADEN" = "$VERSION" ] || fehler "Das Programm meldet Version $GELADEN statt $VERSION."

schritt "Einrichtungscode"
CODE="${1:-}"
versuche=0
while :; do
  if [ -z "$CODE" ]; then
    [ -r /dev/tty ] || fehler "Kein Code angegeben und keine Eingabe möglich. Aufruf mit Code: curl -fsSL https://raw.githubusercontent.com/schichtkram/xsolve-agent/main/i | sudo bash -s -- CODE"
    printf '    Code aus der Oberfläche (z. B. K3F7-MPQ9-TRD2-WHF6): ' > /dev/tty
    IFS= read -r CODE < /dev/tty || fehler "Kein Code eingegeben."
  fi
  if MELDUNG="$("$TMP/xsolve-agent" code-pruefen "$CODE" 2>&1)"; then
    break
  fi
  echo "    $MELDUNG"
  versuche=$((versuche + 1))
  [ "$versuche" -lt 3 ] && [ -z "${1:-}" ] || fehler "Code nicht angenommen."
  CODE=""
done

# Bevor auf dem Gerät irgendetwas geändert wird: Nimmt die Zentrale den Code an? So bleibt ein laufender
# Agent unberührt, wenn der Code abgelaufen ist oder die Firewall den Tunnel nicht durchlässt.
schritt "Verbindung zum Server und Code prüfen (bis zu 45 Sekunden)"
"$TMP/xsolve-agent" code-testen "$CODE" "$ENDPUNKT" "$SERVER" 2>&1 | sed 's/^/    /' || fehler "Es wurde nichts verändert."

# Vorbereitungen, die scheitern können, ohne einen laufenden Agent zu stören
schritt "Vorbereitung"
getent group xsolve-agent >/dev/null || groupadd --system xsolve-agent
getent passwd xsolve-agent >/dev/null || useradd --system --gid xsolve-agent --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin xsolve-agent
if ! command -v unattended-upgrade >/dev/null; then
  echo "    unattended-upgrades wird installiert ..."
  apt-get update -qq >/dev/null || fehler "Paketlisten nicht ladbar. Hat das Gerät Internet?"
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq unattended-upgrades >/dev/null || fehler "unattended-upgrades nicht installierbar"
fi
install -d -m 750 -o root -g xsolve-agent /etc/xsolve-agent
install -d -m 755 -o root -g root /var/lib/xsolve-agent-wartung

schritt "Programm und Zugang"
GESTOPPT=1
systemctl stop xsolve-agent 2>/dev/null || true
install -m 755 "$TMP/xsolve-agent" /usr/local/bin/xsolve-agent.neu
mv -f /usr/local/bin/xsolve-agent.neu /usr/local/bin/xsolve-agent
/usr/local/bin/xsolve-agent -konfig /etc/xsolve-agent/agent.conf zugang-einrichten "$CODE" "$ENDPUNKT" "$SERVER" ||
  fehler "Zugang konnte nicht geschrieben werden."
chown root:xsolve-agent /etc/xsolve-agent/agent.conf
chmod 640 /etc/xsolve-agent/agent.conf
# Ein eigener Schlüssel aus einer früheren Installation gilt nicht mehr
rm -f /var/lib/xsolve-agent/zugang.json /var/lib/xsolve-agent/zustand.json
# Neu installiert: eine Markierung einer früher unterbrochenen Aktualisierung gilt nicht mehr
rm -f /var/lib/xsolve-agent-wartung/update-laeuft.json

schritt "Wartung (Selbstaktualisierung, nächtlicher Neustart bei Bedarf)"
# Wartungszeit: eine bestehende behalten, sonst zufällig zwischen 02:30 und 04:59 (nicht alle gleichzeitig)
ZEIT=""
if [ -f /etc/xsolve-agent/wartung.conf ]; then
  ZEIT="$(sed -n 's/^WARTUNGSZEIT=\(\([01][0-9]\|2[0-3]\):[0-5][0-9]\)$/\1/p' /etc/xsolve-agent/wartung.conf | head -n1 || true)"
fi
if [ -z "$ZEIT" ]; then
  m=$((150 + RANDOM % 150))
  ZEIT="$(printf '%02d:%02d' $((m / 60)) $((m % 60)))"
fi
printf 'WARTUNGSZEIT=%s\n' "$ZEIT" > /etc/xsolve-agent/wartung.conf.neu
chown root:xsolve-agent /etc/xsolve-agent/wartung.conf.neu
chmod 640 /etc/xsolve-agent/wartung.conf.neu
mv -f /etc/xsolve-agent/wartung.conf.neu /etc/xsolve-agent/wartung.conf
echo "    Wartungsfenster nachts um $ZEIT"
# Einheiten für Dienst, Selbstaktualisierung und Wartungsfenster sowie die Einstellungen der automatischen
# Updates schreibt das Programm selbst. So kommen spätere Änderungen auch über die Selbstaktualisierung an.
/usr/local/bin/xsolve-agent wartung einrichten | sed 's/^/    /' || fehler "Einrichtung fehlgeschlagen (siehe oben)"

schritt "Dienst"
systemctl restart xsolve-agent
GESTOPPT=0

schritt "Verbindung zur Zentrale (bis zu 2 Minuten)"
if /usr/local/bin/xsolve-agent warten 120 >/dev/null; then
  printf '\nFertig. Der Agent ist mit der Zentrale verbunden und hat seinen eigenen Schlüssel.\n'
  echo "Der Code ist damit verbraucht. Status jederzeit mit: sudo xsolve-agent status"
  exit 0
fi
cat <<'HINWEIS'

Der Agent ist installiert, hat die Einrichtung aber noch nicht abgeschlossen. Häufige Ursachen:
  * Der Code ist abgelaufen (24 Stunden), schon verwendet oder wurde zurückgenommen.
    Dann in der Oberfläche einen neuen Code erzeugen und diesen Befehl wiederholen.
  * Die Firewall beim Kunden lässt ausgehend UDP 51820 nicht durch (dann freigeben).
  * Kein Internet oder keine Namensauflösung auf diesem Gerät.
Der Agent versucht es selbst weiter. Status: sudo xsolve-agent status
Protokoll: sudo journalctl -u xsolve-agent -n 50
HINWEIS
/usr/local/bin/xsolve-agent status || true
exit 1
}

haupt "$@"
