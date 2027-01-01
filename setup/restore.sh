#!/bin/bash
#
# infoserver-restore — eine Sicherung von infoserver-backup zurückspielen
#
#   infoserver-restore /var/backups/infoserver/<JJJJMMTT-HHMMSS> [--yes]
#
# Auf demselben Server oder auf einem mit setup_server.sh neu eingerichteten (gleicher --instance).
# Nichts wird gelöscht: die jetzige Datenbank und das jetzige Instanzverzeichnis bleiben unter
# neuem Namen erhalten.
set -euo pipefail

CONF=/etc/infoserver/backup.conf
INSTANCE_DIR="" DB=""
. "$CONF"

SRC="${1:-}"
[ -f "$SRC/db.dump" ] && [ -f "$SRC/files.tar.gz" ] || { echo "Aufruf: $0 <Sicherungsordner> [--yes]" >&2; exit 1; }
name="$(basename "$INSTANCE_DIR")"
parent="$(dirname "$INSTANCE_DIR")"
tar -tzf "$SRC/files.tar.gz" "$name/siteadmin/config/server.ini" >/dev/null 2>&1 \
   || { echo "Fehler: Die Sicherung gehört nicht zur Instanz $name." >&2; exit 1; }

if [ "${2:-}" != "--yes" ]; then
   read -rp "Datenbank $DB und $INSTANCE_DIR auf den Stand von $(basename "$SRC") zurücksetzen? (ja/nein) " a
   [ "$a" = ja ] || exit 1
fi

ts="$(date +%Y%m%d_%H%M%S)"
q() { sudo -u postgres psql -q -v ON_ERROR_STOP=1 -At "$@"; }
user="$(tar -xzOf "$SRC/files.tar.gz" "$name/siteadmin/config/server.ini" | sed -n '/^\[PortalDatabase\]/,$s/^user=//p' | head -1)"
pass="$(tar -xzOf "$SRC/files.tar.gz" "$name/siteadmin/config/server.ini" | sed -n '/^\[PortalDatabase\]/,$s/^password=//p' | head -1)"

# 1. erst vollständig daneben einspielen; der laufende Stand bleibt bis dahin unberührt
sudo -u postgres createdb -O "$user" "${DB}_neu_$ts"
sudo -u postgres pg_restore --exit-on-error -d "${DB}_neu_$ts" < "$SRC/db.dump"
q -d postgres -c "ALTER DATABASE \"${DB}_neu_$ts\" SET search_path TO infoserver, public"
work="$(mktemp -d "$parent/.restore.XXXXXX")"
tar -C "$work" -xzpf "$SRC/files.tar.gz"
mkdir -p "$work/$name/log" "$work/$name/tmp"
chown --reference="$work/$name" "$work/$name/log" "$work/$name/tmp"
[ ! -d "$INSTANCE_DIR/log" ] || cp -a "$INSTANCE_DIR/log/." "$work/$name/log/"

# 2. umschalten
systemctl stop infoserver-crawler.timer infoserver-crawler.service infoserver-node
q -d postgres -c "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '$DB'" >/dev/null
q -d postgres -c "ALTER DATABASE \"$DB\" RENAME TO \"${DB}_alt_$ts\""
q -d postgres -c "ALTER DATABASE \"${DB}_neu_$ts\" RENAME TO \"$DB\""
[ ! -e "$INSTANCE_DIR" ] || mv "$INSTANCE_DIR" "$INSTANCE_DIR.alt_$ts"
mv "$work/$name" "$INSTANCE_DIR"
rmdir "$work"
# auf einem neu eingerichteten Server hat der Datenbankbenutzer ein anderes Passwort
echo "ALTER ROLE :\"u\" PASSWORD :'p';" | q -d postgres -v u="$user" -v p="$pass"
systemctl start infoserver-node infoserver-crawler.timer

echo "Zurückgespielt. Vorheriger Stand: Datenbank ${DB}_alt_$ts und $INSTANCE_DIR.alt_$ts (nach Prüfung löschen)."
