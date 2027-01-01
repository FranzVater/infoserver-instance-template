#!/bin/bash
#
# setup_server.sh — richtet einen frischen Server vollständig als Infoserver ein
#
# Läuft als root auf dem neuen Server (Ubuntu 26.04), z.B. direkt aus dem Repo:
#   curl -fsSLO https://raw.githubusercontent.com/FranzVater/infoserver-instance-template/main/setup_server.sh
#   bash setup_server.sh --domain portal.example.org --title "Mein Portal" \
#        --email admin@example.org --first Ada --last Admin
#
# Pflicht:
#   --domain <name>     Domain des Portals; ihr DNS-Eintrag muss schon auf diesen Server zeigen
#                       (zum Testen ohne eigene Domain: <ip-mit-bindestrichen>.sslip.io)
#   --title <text>      Name des Portals
#   --email <adresse>   für Let's Encrypt und das Admin-Konto
#   --first, --last     Vor- und Nachname des Admins
# Optional:
#   --admin <login>     Login des Admin-Kontos (Standard: admin)
#   --instance <name>   Name von Instanzverzeichnis und Datenbank (Standard: portal)
#   --pubkey <schlüssel|datei>  öffentlicher SSH-Schlüssel, der zusätzlich für root eingetragen wird;
#                       unnötig, wenn man schon mit dem eigenen Schlüssel angemeldet ist
#   --timezone <zone>   Standard: Europe/Berlin
#   --no-examples       ohne Beispielinhalte
#   --staging           Testzertifikat von Let's Encrypt (Browser warnt; schont das Ausstellungs-Limit)
#   --no-firewall       ufw nicht einrichten
# Mailversand (ohne ihn funktioniert u.a. "Passwort vergessen" nicht):
#   --smtp-server <name>  SMTP-Server; am Ende geht eine Testmail an --email
#   --smtp-port <port>    587 (STARTTLS, Standard) oder 465
#   --smtp-user <login>   Anmeldename; das Passwort wird abgefragt oder steht in SMTP_PASSWORD
#                         bzw. in der Datei --smtp-password-file
#   --smtp-from <adresse> Absender (Standard: der Anmeldename, wenn er eine Adresse ist, sonst portal@<domain>)
# Sicherung: täglich Datenbank und Instanz nach /var/backups/infoserver (siehe infoserver-backup).
#
# Nach einem Abbruch kann das Skript erneut aufgerufen werden; fertige Schritte werden übersprungen.
# Das Admin-Passwort und der Status stehen am Ende in der Ausgabe und in /root/infoserver-setup.txt.
set -euo pipefail

BASE=/home/portal
OS_USER=portal
REPOS="${REPOS:-https://github.com/FranzVater}"
UBUNTU_VERSION=26.04
# Ubuntu hat kein wkhtmltopdf mit "patched Qt"; Paket des Projekts (für 22.04, läuft auf 26.04)
WKHTML_URL="https://github.com/wkhtmltopdf/packaging/releases/download/0.12.6.1-2/wkhtmltox_0.12.6.1-2.jammy_amd64.deb"
WKHTML_SHA256="ee88d74834bdec650f7432c7d3ef1c981e42ae7a762a75a01f7f5da59abc18d5"
LOG=/var/log/infoserver-setup.log
STATE=/var/lib/infoserver-setup
RESULT=/root/infoserver-setup.txt

DOMAIN="" TITLE="" EMAIL="" FIRST="" LAST="" ADMIN=admin NAME=portal PUBKEY="" TZONE=Europe/Berlin
EXAMPLES=1 STAGING=0 FIREWALL=1
SMTP_SERVER="" SMTP_PORT=587 SMTP_USER="" SMTP_FROM="" SMTP_PWFILE=""

die()  { echo "Fehler: $*" >&2; exit 1; }
step() { echo; echo "== $*"; }

while [ $# -gt 0 ]; do
   case "$1" in
      --domain)      DOMAIN="${2:?}"; shift 2 ;;
      --title)       TITLE="${2:?}";  shift 2 ;;
      --email)       EMAIL="${2:?}";  shift 2 ;;
      --first)       FIRST="${2:?}";  shift 2 ;;
      --last)        LAST="${2:?}";   shift 2 ;;
      --admin)       ADMIN="${2:?}";  shift 2 ;;
      --instance)    NAME="${2:?}";   shift 2 ;;
      --pubkey)      PUBKEY="${2:?}"; shift 2 ;;
      --timezone)    TZONE="${2:?}";  shift 2 ;;
      --no-examples) EXAMPLES=0; shift ;;
      --staging)     STAGING=1;  shift ;;
      --no-firewall) FIREWALL=0; shift ;;
      --smtp-server) SMTP_SERVER="${2:?}"; shift 2 ;;
      --smtp-port)   SMTP_PORT="${2:?}";   shift 2 ;;
      --smtp-user)   SMTP_USER="${2:?}";   shift 2 ;;
      --smtp-from)   SMTP_FROM="${2:?}";   shift 2 ;;
      --smtp-password-file) SMTP_PWFILE="${2:?}"; shift 2 ;;
      -h|--help)     sed -n '2,/^set /{/^#/p}' "$0"; exit 0 ;;
      *) die "unbekannte Option: $1" ;;
   esac
done

# ── Prüfungen, bevor irgendetwas geändert wird ──────────────────────────────
[ "$(id -u)" = 0 ] || die "bitte als root ausführen."
# in einer Subshell lesen: os-release setzt selbst NAME und würde --instance überschreiben
os="$(. /etc/os-release; echo "$ID $VERSION_ID")"
[ "$os" = "ubuntu $UBUNTU_VERSION" ] || die "getestet nur mit Ubuntu $UBUNTU_VERSION, hier läuft $os."
[ "$(dpkg --print-architecture)" = amd64 ] || die "nur für amd64."
for v in DOMAIN TITLE EMAIL FIRST LAST; do
   [ -n "${!v}" ] || die "--$(echo "$v" | tr 'A-Z' 'a-z') fehlt (Hilfe: --help)."
done
# Domain und Name landen in Konfigurationsdateien und Befehlen
[[ "$DOMAIN" =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+$ ]] || die "ungültige Domain: $DOMAIN"
[[ "$NAME" =~ ^[a-z][a-z0-9_]*$ ]] || die "ungültiger Instanzname: $NAME (Kleinbuchstaben, Ziffern, _)"
[[ "$ADMIN" =~ ^[A-Za-z0-9._-]+$ ]] || die "ungültiger Login: $ADMIN"
INST="$BASE/$NAME"

SMTP_PASSWORD="${SMTP_PASSWORD:-}"
if [ -n "$SMTP_SERVER" ]; then
   [[ "$SMTP_SERVER" =~ ^[A-Za-z0-9.-]+$ ]] || die "ungültiger SMTP-Server: $SMTP_SERVER"
   [[ "$SMTP_PORT" =~ ^[0-9]+$ ]] || die "ungültiger SMTP-Port: $SMTP_PORT"
   if [ -z "$SMTP_FROM" ]; then
      case "$SMTP_USER" in *@*) SMTP_FROM="$SMTP_USER" ;; *) SMTP_FROM="portal@$DOMAIN" ;; esac
   fi
   [ -z "$SMTP_PWFILE" ] || SMTP_PASSWORD="$(head -n1 "$SMTP_PWFILE")"
   if [ -n "$SMTP_USER" ] && [ -z "$SMTP_PASSWORD" ]; then
      [ -t 0 ] || die "SMTP-Passwort fehlt (SMTP_PASSWORD oder --smtp-password-file)."
      read -rsp "Passwort für $SMTP_USER auf $SMTP_SERVER: " SMTP_PASSWORD; echo
   fi
   case "$SMTP_USER$SMTP_FROM$SMTP_PASSWORD" in *$'\n'*) die "SMTP-Angaben dürfen keine Zeilenumbrüche enthalten." ;; esac
elif [ -n "$SMTP_USER$SMTP_FROM$SMTP_PWFILE" ]; then
   die "--smtp-server fehlt."
fi

if [ -n "$PUBKEY" ]; then
   [ -f "$PUBKEY" ] && PUBKEY="$(cat "$PUBKEY")"
   case "$PUBKEY" in *$'\n'*) die "--pubkey: bitte genau einen Schlüssel angeben." ;; esac
   ssh-keygen -l -f <(printf '%s\n' "$PUBKEY") >/dev/null 2>&1 || die "--pubkey ist kein öffentlicher SSH-Schlüssel."
fi

RESOLVED="$(getent ahostsv4 "$DOMAIN" | awk '{print $1; exit}' || true)"
[ -n "$RESOLVED" ] || die "$DOMAIN hat keinen DNS-Eintrag."
ip -4 -o addr show scope global | grep -qw "$RESOLVED" \
   || echo "WARNUNG: $DOMAIN zeigt auf $RESOLVED, das ist keine Adresse dieses Servers (bei NAT normal)." >&2

mkdir -p "$STATE"
if [ -e "$INST" ] && [ ! -e "$STATE/instance-$NAME" ]; then
   die "$INST existiert, wurde aber nicht vollständig angelegt. Verzeichnis, Datenbank $NAME und Datenbankbenutzer infoserver entfernen, dann erneut starten."
fi

touch "$LOG"; chmod 600 "$LOG"
exec 3>&1                            # ursprüngliche Ausgabe, am Protokoll vorbei (Passwort)
exec > >(tee -a "$LOG") 2>&1
echo "setup_server.sh $(date -Is) für $DOMAIN"
trap 'echo; echo "ABGEBROCHEN in Zeile $LINENO. Protokoll: $LOG" >&2' ERR

# ── 1. SSH-Schlüssel des Betreibers (zuerst: Zugang auch bei späterem Abbruch) ──
if [ -n "$PUBKEY" ]; then
   step "SSH-Schlüssel für root"
   install -d -m 700 /root/.ssh
   touch /root/.ssh/authorized_keys; chmod 600 /root/.ssh/authorized_keys
   if grep -qxF "$PUBKEY" /root/.ssh/authorized_keys; then
      echo "schon eingetragen"
   else
      # vorhandene letzte Zeile ohne Zeilenende nicht verlängern
      [ -z "$(tail -c1 /root/.ssh/authorized_keys)" ] || echo >> /root/.ssh/authorized_keys
      printf '%s\n' "$PUBKEY" >> /root/.ssh/authorized_keys
      echo "eingetragen"
   fi
fi

# ── 2. Pakete ───────────────────────────────────────────────────────────────
step "Pakete installieren"
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get upgrade -y -q
apt-get install -y -q ca-certificates curl git openssl python3 sudo nodejs npm postgresql \
   apache2 certbot python3-certbot-apache ufw rclone libjpeg-turbo8 fontconfig xfonts-75dpi xfonts-base
timedatectl set-timezone "$TZONE" || echo "WARNUNG: Zeitzone $TZONE nicht gesetzt." >&2

if ! command -v wkhtmltopdf >/dev/null; then
   step "wkhtmltopdf (PDF-Export der Bücher)"
   tmp="$(mktemp -d)"
   curl -fsSL -o "$tmp/wkhtmltox.deb" "$WKHTML_URL"
   echo "$WKHTML_SHA256  $tmp/wkhtmltox.deb" | sha256sum -c --quiet
   chmod 755 "$tmp"
   apt-get install -y -q "$tmp/wkhtmltox.deb"
   rm -rf "$tmp"
fi
systemctl enable --now postgresql

# ── 3. Benutzer und Repositories ────────────────────────────────────────────
step "Benutzer $OS_USER und Repositories"
id "$OS_USER" >/dev/null 2>&1 || adduser --disabled-password --gecos Infoserver "$OS_USER"
usermod -aG www-data "$OS_USER"
usermod -aG "$OS_USER" www-data      # Apache liest die statischen Dateien unter $BASE
for r in infoserver-base infoserver-node infoserver-instance-template; do
   if [ -d "$BASE/$r/.git" ]; then
      echo "$r vorhanden"
   else
      sudo -u "$OS_USER" env GIT_TERMINAL_PROMPT=0 git clone -q "$REPOS/$r.git" "$BASE/$r"
      echo "$r geklont"
   fi
done
(cd "$BASE/infoserver-node" && sudo -u "$OS_USER" env PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD=1 npm install --no-fund --no-audit)
TEMPLATE="$BASE/infoserver-instance-template"

# ── 4. Instanz und Datenbank ────────────────────────────────────────────────
ADMIN_PW=""
if [ -e "$STATE/instance-$NAME" ]; then
   step "Instanz $INST ist schon angelegt"
else
   step "Instanz und Datenbank"
   ADMIN_PW="$(openssl rand -base64 18 | tr -d '/+=' | cut -c1-16)"
   opts=()
   [ $EXAMPLES = 1 ] || opts+=(--no-examples)
   # create_admin.sh und create_examples.js laufen aus dem Instanzverzeichnis
   ADMIN_PASSWORD="$ADMIN_PW" "$TEMPLATE/new_instance.sh" --dir "$INST" --title "$TITLE" --domain "$DOMAIN" \
      --db "$NAME" --admin "$ADMIN" --first "$FIRST" --last "$LAST" --email "$EMAIL" "${opts[@]}" < /dev/null
   touch "$STATE/instance-$NAME"
   # sofort sichern: ein späterer Abbruch darf das Passwort nicht verlieren
   (umask 077; printf 'Portal:   https://%s/\nLogin:    %s\nPasswort: %s\n' "$DOMAIN" "$ADMIN" "$ADMIN_PW" > "$RESULT")
fi

# ── Mailserver ──────────────────────────────────────────────────────────────
if [ -n "$SMTP_SERVER" ]; then
   step "Mailserver eintragen"
   # Abschnitt [MailServer] ersetzen; Werte gehen über die Umgebung, nicht über die Befehlszeile
   S="$SMTP_SERVER" P="$SMTP_PORT" U="$SMTP_USER" W="$SMTP_PASSWORD" F="$SMTP_FROM" \
   python3 -I - "$INST/siteadmin/config/server.ini" <<'EOF'
import os, re, sys
p = sys.argv[1]
s = open(p, encoding='utf-8').read()
e = os.environ
block = f"[MailServer]\nservers={e['S']}\nports={e['P']}\nusername={e['U']}\npassword={e['W']}\nfrom={e['F']}\n\n"
s, n = re.subn(r'(?ms)^\[MailServer\]\n.*?(?=^\[|\Z)', lambda m: block, s)
open(p, 'w', encoding='utf-8').write(s if n else s.rstrip('\n') + '\n\n' + block)
EOF
fi

# ── 5. Dienste ──────────────────────────────────────────────────────────────
step "systemd-Dienste"
echo "INSTANCE_DIR=$INST" > "$BASE/infoserver-node/instance.conf"
chown "$OS_USER:$OS_USER" "$BASE/infoserver-node/instance.conf"
for f in msg err; do
   touch "$INST/log/instance.${NAME}_$f"; chown "$OS_USER:www-data" "$INST/log/instance.${NAME}_$f"
done
cat > /etc/systemd/system/infoserver-node.service <<EOF
[Unit]
Description=Infoserver Node.js (port 3001)
After=network.target postgresql.service

[Service]
Type=simple
User=$OS_USER
WorkingDirectory=$BASE/infoserver-node
ExecStart=/usr/bin/node --preserve-symlinks server.js
Restart=on-failure
RestartSec=5
StandardOutput=append:$INST/log/instance.${NAME}_msg
StandardError=append:$INST/log/instance.${NAME}_err

[Install]
WantedBy=multi-user.target
EOF
cat > /etc/systemd/system/infoserver-crawler.service <<EOF
[Unit]
Description=Infoserver Volltext-Crawler (is_search_index)
After=infoserver-node.service postgresql.service
Requires=infoserver-node.service

[Service]
Type=oneshot
User=$OS_USER
WorkingDirectory=$BASE/infoserver-node
ExecStart=/usr/bin/node --preserve-symlinks ../infoserver-base/tools/crawler.js
Nice=10
IOSchedulingClass=idle
TimeoutStartSec=1h
EOF
cat > /etc/systemd/system/infoserver-crawler.timer <<EOF
[Unit]
Description=Infoserver Volltext-Crawler alle 30 Minuten

[Timer]
OnCalendar=*:05,35
RandomizedDelaySec=60
Persistent=true

[Install]
WantedBy=timers.target
EOF
# Sicherung: die Skripte gehören root, damit der Benutzer portal nicht ändern kann, was root ausführt
install -m 755 "$TEMPLATE/setup/backup.sh"  /usr/local/sbin/infoserver-backup
install -m 755 "$TEMPLATE/setup/restore.sh" /usr/local/sbin/infoserver-restore
install -d -m 755 /etc/infoserver
if [ ! -e /etc/infoserver/backup.conf ]; then    # vorhandene Einstellungen (REMOTE) behalten
   cat > /etc/infoserver/backup.conf <<EOF
INSTANCE_DIR=$INST
DB=$NAME
BACKUP_DIR=/var/backups/infoserver
KEEP_DAYS=14
# rclone-Ziel für eine Kopie außerhalb des Servers (als root mit "rclone config" anlegen)
REMOTE=
EOF
fi
cat > /etc/systemd/system/infoserver-backup.service <<EOF
[Unit]
Description=Infoserver Sicherung (Datenbank und Instanz)
After=postgresql.service

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/infoserver-backup
Nice=10
IOSchedulingClass=idle
EOF
cat > /etc/systemd/system/infoserver-backup.timer <<EOF
[Unit]
Description=Infoserver Sicherung täglich

[Timer]
OnCalendar=*-*-* 02:30
RandomizedDelaySec=600
Persistent=true

[Install]
WantedBy=timers.target
EOF
systemctl daemon-reload
systemctl enable infoserver-node infoserver-crawler.timer infoserver-backup.timer
systemctl start infoserver-backup.timer
systemctl restart infoserver-node
systemctl start infoserver-crawler.timer

# ── 6. Firewall (SSH-Port des laufenden sshd bleibt offen) ──────────────────
if [ $FIREWALL = 1 ]; then
   step "Firewall"
   ports="$(sshd -T 2>/dev/null | awk '$1=="port"{print $2}')"
   [ -n "${SSH_CONNECTION:-}" ] && ports="$ports $(echo "$SSH_CONNECTION" | awk '{print $4}')"
   for p in ${ports:-22} 80 443; do ufw allow "$p/tcp" >/dev/null; done
   ufw --force enable
fi

# ── 7. Zertifikat und Apache ────────────────────────────────────────────────
step "Zertifikat und Apache"
a2enmod -q ssl rewrite proxy proxy_http headers
systemctl restart apache2
CERTDIR="/etc/letsencrypt/live/$DOMAIN"
certopts=()
[ $STAGING = 1 ] && certopts+=(--staging)
# Wechsel vom Testzertifikat zum gültigen: --keep-until-expiring würde das Testzertifikat behalten
if [ $STAGING = 0 ] && [ -f "$CERTDIR/cert.pem" ] && openssl x509 -noout -issuer -in "$CERTDIR/cert.pem" | grep -q STAGING; then
   certopts+=(--force-renewal --server https://acme-v02.api.letsencrypt.org/directory)
fi
certbot certonly --apache -d "$DOMAIN" -m "$EMAIL" --agree-tos --non-interactive --keep-until-expiring \
   --deploy-hook "systemctl reload apache2" "${certopts[@]}"
sed -e "s|__DOMAIN__|$DOMAIN|g" -e "s|__INSTANCE_DIR__|$INST|g" -e "s|__BASE_DIR__|$BASE|g" \
    -e "s|__CERT__|$CERTDIR/fullchain.pem|" -e "s|__KEY__|$CERTDIR/privkey.pem|" \
    "$TEMPLATE/setup/apache.conf.template" > /etc/apache2/sites-available/infoserver.conf
a2dissite -q 000-default default-ssl >/dev/null 2>&1 || true
a2ensite -q infoserver
apache2ctl configtest
systemctl restart apache2

# ── 8. Prüfen ───────────────────────────────────────────────────────────────
step "Prüfen"
sleep 5
ok=1
check() { if "${@:2}" >/dev/null 2>&1; then echo "  ok      $1"; else echo "  FEHLER  $1"; ok=0; fi; }
page() {   # Seite liefert 200 und keine stehengebliebenen Platzhalter (lokal, unabhängig von DNS/NAT)
   local out; out="$(curl -fsSk --resolve "$DOMAIN:443:127.0.0.1" "https://$DOMAIN/coop/public/$1/pages/site/index.html")" || return 1
   ! grep -q '#\[' <<< "$out"
}
check "Dienst infoserver-node"   systemctl is-active infoserver-node
check "Apache"                   systemctl is-active apache2
check "Startseite deutsch"       page de
check "Startseite englisch"      page en
check "Crawler-Timer"            systemctl is-active infoserver-crawler.timer
check "Crawler-Lauf"             systemctl start infoserver-crawler.service
check "wkhtmltopdf"              wkhtmltopdf --version
check "Sicherung"                systemctl start infoserver-backup.service
check "Sicherungs-Timer"         systemctl is-active infoserver-backup.timer
testmail() {   # mit dem Mailer und den Einstellungen des Servers
   cd "$BASE/infoserver-node" && sudo -u "$OS_USER" env INSTANCE_DIR="$INST" TO="$EMAIL" timeout 60 \
      node --preserve-symlinks --input-type=module -e \
      'const m = await import("./lib/mailer.js");
       await m.sendMail({ to: process.env.TO, subject: "Testmail vom neuen Portal", text: "Der Mailversand funktioniert." });
       process.exit(0);'
}
if [ -n "$SMTP_SERVER" ]; then
   if err="$(testmail 2>&1)"; then echo "  ok      Testmail an $EMAIL abgeschickt"
   else echo "  FEHLER  Testmail: $(grep -m1 -E 'Error|error' <<< "$err" || tail -n1 <<< "$err")"; ok=0; fi
fi
check "Zertifikat erneuerbar"    certbot renew --dry-run --cert-name "$DOMAIN"

echo
if [ $ok = 1 ]; then echo "Status: FERTIG"; else echo "Status: MIT FEHLERN (siehe oben und $INST/log/)"; fi
echo "Portal: https://$DOMAIN/"
if [ -n "$ADMIN_PW" ]; then
   sleep 1                          # tee ausschreiben lassen
   printf 'Login:    %s\nPasswort: %s\n' "$ADMIN" "$ADMIN_PW" >&3   # nicht ins Protokoll
fi
echo "Zugangsdaten auch in $RESULT (nach dem ersten Login ändern und die Datei löschen)."
echo "Noch von Hand: Impressum, Datenschutz und Kontakt ausfüllen."
grep -q '^servers=' "$INST/siteadmin/config/server.ini" \
   || echo "ACHTUNG: Kein Mailserver eingetragen (--smtp-server); \"Passwort vergessen\" funktioniert nicht."
grep -q '^REMOTE=.' /etc/infoserver/backup.conf \
   || echo "ACHTUNG: Sicherungen liegen nur auf diesem Server; REMOTE in /etc/infoserver/backup.conf setzen."
exit $((1 - ok))
