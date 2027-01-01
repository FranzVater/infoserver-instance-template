#!/bin/bash
#
# infoserver-backup — Datenbank und Instanzverzeichnis sichern
#
# Wird von setup_server.sh nach /usr/local/sbin/infoserver-backup kopiert und täglich vom
# infoserver-backup.timer aufgerufen. Einstellungen: /etc/infoserver/backup.conf
#   INSTANCE_DIR=/home/portal/portal   DB=portal
#   BACKUP_DIR=/var/backups/infoserver  KEEP_DAYS=14
#   REMOTE=            rclone-Ziel für eine Kopie außerhalb des Servers, z.B. backup:portal
#
# Ergebnis je Lauf: BACKUP_DIR/<JJJJMMTT-HHMMSS>/ mit db.dump und files.tar.gz (ohne log/ und tmp/).
# Beides enthält Passwörter und Personendaten; nur root darf lesen.
set -euo pipefail
umask 077

CONF="${1:-/etc/infoserver/backup.conf}"
INSTANCE_DIR="" DB="" BACKUP_DIR=/var/backups/infoserver KEEP_DAYS=14 REMOTE=""
. "$CONF"
[ -d "$INSTANCE_DIR" ] && [ -n "$DB" ] || { echo "Fehler: INSTANCE_DIR oder DB in $CONF fehlt." >&2; exit 1; }

stamp="$(date +%Y%m%d-%H%M%S)"
mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"
part="$BACKUP_DIR/$stamp.partial"
mkdir "$part"
trap 'rm -rf "$part"' EXIT

sudo -u postgres pg_dump -Fc "$DB" > "$part/db.dump"

name="$(basename "$INSTANCE_DIR")"
rc=0
tar -C "$(dirname "$INSTANCE_DIR")" -czf "$part/files.tar.gz" --exclude="$name/log/*" --exclude="$name/tmp/*" "$name" || rc=$?
[ $rc -le 1 ] || exit $rc      # 1: eine Datei wurde während des Lesens geändert

mv "$part" "$BACKUP_DIR/$stamp"
trap - EXIT
echo "gesichert: $BACKUP_DIR/$stamp ($(du -sh "$BACKUP_DIR/$stamp" | cut -f1))"

find "$BACKUP_DIR" -mindepth 1 -maxdepth 1 -type d -name '20??????-??????' -mtime +"$KEEP_DAYS" -exec rm -rf {} +

if [ -n "$REMOTE" ]; then
   rclone copy "$BACKUP_DIR/$stamp" "$REMOTE/$stamp"
   # nur die eigenen Sicherungsordner aufräumen
   rclone delete "$REMOTE" --min-age "${KEEP_DAYS}d" --include '/20??????-??????/*' --rmdirs
   echo "Kopie: $REMOTE/$stamp"
else
   echo "Hinweis: Die Sicherung liegt nur auf diesem Server (REMOTE in $CONF ist leer)."
fi
