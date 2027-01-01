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
# Für die Seite portal.admin.backup schreibt jeder Lauf den Stand (ohne Geheimnisse) nach
# /var/lib/infoserver/backup-status.json.
set -euo pipefail
umask 077

CONF="${1:-/etc/infoserver/backup.conf}"
INSTANCE_DIR="" DB="" BACKUP_DIR=/var/backups/infoserver KEEP_DAYS=14 REMOTE=""
. "$CONF"
[ -d "$INSTANCE_DIR" ] && [ -n "$DB" ] || { echo "Fehler: INSTANCE_DIR oder DB in $CONF fehlt." >&2; exit 1; }

stamp="$(date +%Y%m%d-%H%M%S)"
STATUS_FILE="${STATUS_FILE:-/var/lib/infoserver/backup-status.json}"
remote_state=none
[ -z "$REMOTE" ] || remote_state=failed     # bis die Kopie gelungen ist
part=""

finish() {
   rc=$?
   [ -z "$part" ] || rm -rf "$part"
   mkdir -p "$(dirname "$STATUS_FILE")" && chmod 755 "$(dirname "$STATUS_FILE")"
   I="$INSTANCE_DIR" B="$BACKUP_DIR" K="$KEEP_DAYS" R="$remote_state" RC="$rc" \
   python3 -I - "$STATUS_FILE" <<'EOF' || echo "Warnung: Stand nicht geschrieben." >&2
import datetime, json, os, re, sys
e, out = os.environ, sys.argv[1]
backups = []
for n in sorted(os.listdir(e['B']) if os.path.isdir(e['B']) else [], reverse=True):
    if re.fullmatch(r'\d{8}-\d{6}', n):
        d = os.path.join(e['B'], n)
        t = datetime.datetime.strptime(n, '%Y%m%d-%H%M%S').astimezone()
        backups.append({'time': t.isoformat(), 'bytes': sum(os.path.getsize(os.path.join(d, f)) for f in os.listdir(d))})
data = {'instance': e['I'], 'time': datetime.datetime.now().astimezone().isoformat(timespec='seconds'),
        'ok': e['RC'] == '0', 'keepDays': int(e['K']), 'remote': e['R'], 'backups': backups}
with open(out + '.tmp', 'w') as fh:
    json.dump(data, fh)
os.chmod(out + '.tmp', 0o644)
os.replace(out + '.tmp', out)
EOF
}
trap finish EXIT
mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"
part="$BACKUP_DIR/$stamp.partial"
mkdir "$part"

sudo -u postgres pg_dump -Fc "$DB" > "$part/db.dump"

name="$(basename "$INSTANCE_DIR")"
rc=0
tar -C "$(dirname "$INSTANCE_DIR")" -czf "$part/files.tar.gz" --exclude="$name/log/*" --exclude="$name/tmp/*" "$name" || rc=$?
[ $rc -le 1 ] || exit $rc      # 1: eine Datei wurde während des Lesens geändert

mv "$part" "$BACKUP_DIR/$stamp"
part=""
echo "gesichert: $BACKUP_DIR/$stamp ($(du -sh "$BACKUP_DIR/$stamp" | cut -f1))"

find "$BACKUP_DIR" -mindepth 1 -maxdepth 1 -type d -name '20??????-??????' -mtime +"$KEEP_DAYS" -exec rm -rf {} +

if [ -n "$REMOTE" ]; then
   rclone copy "$BACKUP_DIR/$stamp" "$REMOTE/$stamp"
   # nur die eigenen Sicherungsordner aufräumen
   rclone delete "$REMOTE" --min-age "${KEEP_DAYS}d" --include '/20??????-??????/*' --rmdirs
   remote_state=ok
   echo "Kopie: $REMOTE/$stamp"
else
   echo "Hinweis: Die Sicherung liegt nur auf diesem Server (REMOTE in $CONF ist leer)."
fi
