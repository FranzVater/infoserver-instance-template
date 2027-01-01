#!/bin/bash
#
# new_instance.sh — neue Infoserver-Instanz aus dieser Vorlage anlegen
#
# Erwartet infoserver-base und infoserver-node neben diesem Verzeichnis:
#   <basis>/infoserver-base
#   <basis>/infoserver-node            (npm install schon ausgeführt)
#   <basis>/infoserver-instance-template
#
# Aufruf (fehlende Angaben werden abgefragt):
#   ./new_instance.sh --dir /home/portal/mein-portal --title "Mein Portal" \
#      --domain portal.example.org --db mein_portal --admin admin \
#      --first Vorname --last Nachname --email admin@example.org
#
# Optionen:
#   --dir <pfad>        Instanzverzeichnis (wird angelegt, darf nicht existieren)
#   --title <text>      Name des Portals (Kopfzeile, Mails)
#   --domain <name>     Domain, unter der das Portal erreichbar ist
#   --db <name>         Datenbank (wird angelegt), Standard: Name des Instanzverzeichnisses
#   --db-user <name>    Datenbankbenutzer, Standard: infoserver (wird angelegt, wenn er fehlt)
#   --admin <login>     Login des ersten Admin-Kontos; --first, --last, --email dazu
#   --no-db             nur Dateien anlegen, keine Datenbank
#   --no-examples       ohne Beispiele (Beispielseiten, -gruppe, Diskussion, Protokoll, Comlog)
#
# Passwörter: Das Datenbankpasswort wird erzeugt (bei vorhandenem Benutzer abgefragt oder
# aus DB_PASSWORD gelesen); das Admin-Passwort fragt create_admin.sh ab (oder ADMIN_PASSWORD).
#
# Datenbank: braucht sudo-Rechte für den Benutzer postgres (createuser, createdb).
set -euo pipefail

TEMPLATE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BASE_DIR="${BASE_DIR:-$(cd "$TEMPLATE_DIR/.." && pwd)/infoserver-base}"
NODE_DIR="${NODE_DIR:-$(cd "$TEMPLATE_DIR/.." && pwd)/infoserver-node}"
OS_USER="${OS_USER:-portal}"
OS_GROUP="${OS_GROUP:-www-data}"

INST="" TITLE="" DOMAIN="" DB="" DB_USER="infoserver" ADMIN="" FIRST="" LAST="" EMAIL=""
WITH_DB=1 WITH_EXAMPLES=1

while [ $# -gt 0 ]; do
   case "$1" in
      --dir)         INST="$2";    shift 2 ;;
      --title)       TITLE="$2";   shift 2 ;;
      --domain)      DOMAIN="$2";  shift 2 ;;
      --db)          DB="$2";      shift 2 ;;
      --db-user)     DB_USER="$2"; shift 2 ;;
      --admin)       ADMIN="$2";   shift 2 ;;
      --first)       FIRST="$2";   shift 2 ;;
      --last)        LAST="$2";    shift 2 ;;
      --email)       EMAIL="$2";   shift 2 ;;
      --no-db)       WITH_DB=0;       shift ;;
      --no-examples) WITH_EXAMPLES=0; shift ;;
      -h|--help)     sed -n '2,30p' "$0"; exit 0 ;;
      *) echo "Unbekannte Option: $1" >&2; exit 1 ;;
   esac
done

ask() {   # ask <variable> <frage> [<vorgabe>]
   local cur="${!1}"
   [ -n "$cur" ] && return
   local def="${3:-}" ans
   if [ -t 0 ]; then read -rp "$2${def:+ [$def]}: " ans || ans=""; else ans=""; fi   # ohne Terminal: Vorgabe
   printf -v "$1" '%s' "${ans:-$def}"
   [ -n "${!1}" ] || { echo "Fehler: $2 fehlt." >&2; exit 1; }
}

ask INST   "Instanzverzeichnis" "$(dirname "$BASE_DIR")/mein-portal"
INST="$(realpath -m "$INST")"
ask TITLE  "Name des Portals" "Mein Portal"
ask DOMAIN "Domain" "portal.example.org"
ask DB     "Datenbank" "$(basename "$INST" | tr -c 'A-Za-z0-9_\n' '_')"
if [ $WITH_DB = 1 ]; then
   ask ADMIN "Login des Admin-Kontos" "admin"
   ask FIRST "Vorname des Admins"
   ask LAST  "Nachname des Admins"
fi

# ── Prüfungen ───────────────────────────────────────────────────────────────
[ -f "$BASE_DIR/schema/base.sql" ] || { echo "Fehler: infoserver-base nicht gefunden: $BASE_DIR" >&2; exit 1; }
[ -f "$NODE_DIR/server.js" ]       || { echo "Fehler: infoserver-node nicht gefunden: $NODE_DIR" >&2; exit 1; }
[ -e "$INST" ] && { echo "Fehler: $INST existiert schon." >&2; exit 1; }
[[ "$DB" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]      || { echo "Fehler: ungültiger Datenbankname: $DB" >&2; exit 1; }
[[ "$DB_USER" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || { echo "Fehler: ungültiger Datenbankbenutzer: $DB_USER" >&2; exit 1; }
if [ $WITH_DB = 1 ]; then
   command -v psql >/dev/null || { echo "Fehler: psql fehlt (apt install postgresql-client)." >&2; exit 1; }
   if sudo -u postgres psql -Atc "SELECT 1 FROM pg_database WHERE datname = '$DB'" | grep -q 1; then
      echo "Fehler: Datenbank $DB existiert schon." >&2; exit 1
   fi
fi

if [ $WITH_DB = 1 ]; then
   if sudo -u postgres psql -Atc "SELECT 1 FROM pg_roles WHERE rolname = '$DB_USER'" | grep -q 1; then
      NEW_ROLE=0
      if [ -z "${DB_PASSWORD:-}" ]; then
         if [ -t 0 ]; then
            read -rsp "Passwort des vorhandenen Datenbankbenutzers $DB_USER: " DB_PASSWORD; echo
         fi
         [ -n "${DB_PASSWORD:-}" ] || { echo "Fehler: Datenbankbenutzer $DB_USER existiert; sein Passwort in DB_PASSWORD angeben oder mit --db-user einen neuen Benutzer wählen." >&2; exit 1; }
      fi
      PGPASSWORD="$DB_PASSWORD" psql -h localhost -U "$DB_USER" -d postgres -Atc "SELECT 1" >/dev/null 2>&1 \
         || { echo "Fehler: Anmeldung als Datenbankbenutzer $DB_USER mit diesem Passwort fehlgeschlagen." >&2; exit 1; }
   else
      NEW_ROLE=1
      DB_PASSWORD="${DB_PASSWORD:-$(openssl rand -hex 16)}"
   fi
else
   DB_PASSWORD="${DB_PASSWORD:-}"
fi

echo "== Instanz $INST"

# ── 1. Dateien aus der Vorlage ──────────────────────────────────────────────
mkdir -p "$INST/siteadmin/config" "$INST/log" "$INST/tmp" "$INST/works/public/js"
cp -a "$TEMPLATE_DIR/works/content" "$INST/works/"
cp "$TEMPLATE_DIR/siteadmin/config/docs.xml" "$INST/siteadmin/config/"
cp "$TEMPLATE_DIR/instance.gitignore" "$INST/.gitignore"
cp "$TEMPLATE_DIR/modules.json.example" "$INST/modules.json"
sed -i "s/__INSTANCE__/$(basename "$INST")/" "$INST/modules.json"

# Platzhalter in den Seiten
PORTAL_TITLE="$TITLE" PORTAL_DOMAIN="$DOMAIN" python3 - "$INST/works/content" <<'EOF'
import os, sys
title, domain = os.environ['PORTAL_TITLE'], os.environ['PORTAL_DOMAIN']
esc = title.replace('&', '&amp;').replace('<', '&lt;').replace('>', '&gt;')
for root, dirs, files in os.walk(sys.argv[1]):
    for f in files:
        p = os.path.join(root, f)
        if os.path.islink(p): continue
        try: s = open(p, encoding='utf-8').read()
        except (UnicodeDecodeError, IsADirectoryError): continue
        if '__PORTAL_TITLE__' not in s and '__DOMAIN__' not in s: continue
        t = esc if f.endswith(('.html', '.xml')) else title
        open(p, 'w', encoding='utf-8').write(s.replace('__PORTAL_TITLE__', t).replace('__DOMAIN__', domain))
EOF
echo "  Seiten und Skins aus der Vorlage kopiert"

# ── 2. Geteilte Docs als Symlinks auf infoserver-base ──────────────────────
# Alle Docs, die seed.sql einträgt und die die Vorlage nicht selbst mitbringt
# de und en verlinken auf dieselben Seiten; infoserver-base hat sie nur auf Deutsch
CONTENT="$INST/works/content/de"
REL="$(realpath -m --relative-to="$CONTENT" "$BASE_DIR/works/content/de")"
n=0
for d in $(grep -oE "VALUES \('works/de/[^'/]+'" "$BASE_DIR/schema/seed.sql" | sed "s/.*works\/de\///; s/'//" | sort -u); do
   [ -d "$BASE_DIR/works/content/de/$d" ] || continue
   [ -e "$CONTENT/$d" ] || { ln -s "$REL/$d" "$CONTENT/$d"; n=$((n+1)); }
   [ -e "$INST/works/content/en/$d" ] || ln -s "$REL/$d" "$INST/works/content/en/$d"
done
echo "  $n Docs aus infoserver-base verlinkt (Admin-Seiten, Handbücher, …)"

# Statische Dateien: Bibliotheken, Bilder, Schriften aus infoserver-base
PUB="$INST/works/public"
RELP="$(realpath -m --relative-to="$PUB/js" "$BASE_DIR/works/public/js")"
for d in "$BASE_DIR"/works/public/js/*/; do d="$(basename "$d")"; ln -s "$RELP/$d" "$PUB/js/$d"; done
for d in images fonts; do
   [ -d "$BASE_DIR/works/public/$d" ] && ln -s "$(realpath -m --relative-to="$PUB" "$BASE_DIR/works/public/$d")" "$PUB/$d"
done
for lib in tinymce; do   # npm-Pakete von infoserver-node
   if [ -d "$NODE_DIR/node_modules/$lib" ]; then
      ln -s "$(realpath -m --relative-to="$PUB/js" "$NODE_DIR/node_modules/$lib")" "$PUB/js/$lib"
   else
      echo "  WARNUNG: $NODE_DIR/node_modules/$lib fehlt (npm install in infoserver-node); ohne $lib keine Editoren für Protokolle und Comlogs" >&2
   fi
done

# ── 3. Konfiguration ────────────────────────────────────────────────────────
CONF="$INST/siteadmin/config"
cat > "$CONF/instance" <<EOF
PWSalt=$(openssl rand -hex 8)
ThisDomain=$DOMAIN
AdminAccounts=2005000
EOF

cat > "$CONF/server.ini" <<EOF
[PortalDatabase]
host=localhost
port=5432
db=$DB
user=$DB_USER
password=$DB_PASSWORD

[MailServer]
; servers=smtp.example.org
; ports=587
; username=portal@$DOMAIN
; password=
; from=portal@$DOMAIN

[Privileges]
AdminAccounts=2005000
OwnerAccount=2005000

[Auth]
; SuperPass=on
EOF
chmod 640 "$CONF/instance" "$CONF/server.ini"
echo "  siteadmin/config: instance (PWSalt), server.ini, docs.xml"

# ── 4. Datenbank ────────────────────────────────────────────────────────────
if [ $WITH_DB = 1 ]; then
   if [ $NEW_ROLE = 1 ]; then
      sudo -u postgres psql -q -v ON_ERROR_STOP=1 -v u="$DB_USER" -v pw="$DB_PASSWORD" >/dev/null <<'EOF'
CREATE ROLE :"u" LOGIN PASSWORD :'pw';
EOF
      echo "  Datenbankbenutzer $DB_USER angelegt"
   fi
   sudo -u postgres createdb -O "$DB_USER" "$DB"
   # Tabellen stehen im Schema infoserver; der Code nennt sie ohne Schema
   sudo -u postgres psql -q -d "$DB" -c "ALTER DATABASE \"$DB\" SET search_path TO infoserver, public" >/dev/null
   export PGPASSWORD="$DB_PASSWORD"
   PSQL=(psql -h localhost -U "$DB_USER" -d "$DB" -q -v ON_ERROR_STOP=1)
   for f in "$BASE_DIR/schema/base.sql" "$BASE_DIR/schema/seed.sql" "$TEMPLATE_DIR/schema/instance.sql"; do
      "${PSQL[@]}" < "$f" > /dev/null
   done
   # base.sql und seed.sql sind der Stand nach allen Migrationen von infoserver-base
   for m in "$BASE_DIR"/schema/migrations/*.sql; do
      "${PSQL[@]}" -c "INSERT INTO infoserver.is_schema_migrations (name) VALUES ('$(basename "$m")') ON CONFLICT DO NOTHING" >/dev/null
   done
   echo "  Datenbank $DB: base.sql, seed.sql, instance.sql"
   (cd "$INST" && "$BASE_DIR/schema/migrate.sh" | grep -E "OK:|Fehler" || true)
   if [ -n "${ADMIN_PASSWORD:-}" ]; then
      (cd "$INST" && printf '%s\n%s\n' "$ADMIN_PASSWORD" "$ADMIN_PASSWORD" | "$BASE_DIR/schema/create_admin.sh" "$ADMIN" "$FIRST" "$LAST" ${EMAIL:+"$EMAIL"})
   else
      (cd "$INST" && "$BASE_DIR/schema/create_admin.sh" "$ADMIN" "$FIRST" "$LAST" ${EMAIL:+"$EMAIL"})
   fi
   if [ $WITH_EXAMPLES = 1 ]; then
      (cd "$NODE_DIR" && INSTANCE_DIR="$INST" node --preserve-symlinks "$TEMPLATE_DIR/tools/create_examples.js" "$ADMIN")
   fi
fi

if [ $WITH_EXAMPLES = 0 ]; then
   rm -rf "$INST"/works/content/{de,en}/beispiel.*
   [ $WITH_DB = 1 ] && "${PSQL[@]}" -c "DELETE FROM infoserver.is_docs WHERE path LIKE 'works/de/beispiel.%' OR path LIKE 'works/en/beispiel.%'" >/dev/null
fi

# ── 5. Rechte ───────────────────────────────────────────────────────────────
if [ "$(id -u)" = 0 ]; then
   chown -hR "$OS_USER:$OS_GROUP" "$INST"
fi

cat <<EOF

Fertig: $INST

Noch zu tun:
  1. Platzhalter in works/content/{de,en}/site/kontakt.html, impressum.html und datenschutz.html ausfüllen.
  2. Mailserver in siteadmin/config/server.ini eintragen ([MailServer]).
  3. infoserver-node auf die Instanz zeigen lassen: echo "INSTANCE_DIR=$INST" > $NODE_DIR/instance.conf
     (ein Serverprozess je Instanz) und den Server starten bzw. den Dienst einrichten
     (Handbuch: manual.admin.infoserver/infoserver_setup.html).
  4. Apache als Reverse Proxy für https://$DOMAIN einrichten (manual.admin.infoserver/apache_setup.html).
  5. Optional: Git-Repo im Instanzverzeichnis anlegen (.gitignore ist vorbereitet).
EOF
