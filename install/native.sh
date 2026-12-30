#!/usr/bin/env bash
# Installe Nexus Panel sans Docker : services systemd, base et cache du système, et moteur Nexus pour les serveurs.
set -euo pipefail
export LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive
source_dir=$(cd "$(dirname "$0")/.." && pwd)
cd "$source_dir"

usage() {
  cat <<'TXT'
Usage : sudo ./install/native.sh <commande> [options]

  panel                   installe ou met à jour le panel
    --domain <nom>        HTTPS automatique (ports 80 et 443, DNS déjà en place)
    --acme-email <e>      contact transmis à Let's Encrypt, facultatif
    --url <adresse>       sans --domain : adresse d'accès, par exemple http://192.168.1.10:8080
    --bind <ip:port>      sans --domain : adresse d'écoute (défaut 127.0.0.1:8080)
    --admin-email <e>     adresse du premier administrateur
    --admin-name <nom>    identifiant du premier administrateur (défaut admin)

  node                    installe ou met à jour l'agent et le moteur Nexus
    --local               node sur la machine du panel : déclaré tout seul, agent invisible du réseau
    --bind <ip>           adresse d'écoute de l'agent (défaut 0.0.0.0, ou celle déjà en place)
    --port <port>         port de l'agent (défaut 8443)
    --sftp-port <port>    accès SFTP aux fichiers des serveurs (défaut 2022, 0 pour le fermer)
    --cert <f> --key <f>  certificat et clé TLS (PEM)
    --name --public-host --memory --disk --ports    avec --local, voir install/node.sh
    --no-database         avec --local : ne pas installer MariaDB pour les bases des serveurs
                          Le jeton est lu dans NEXUS_AGENT_TOKEN, ou celui en place est gardé

  change-address          change l'adresse du panel et reconfigure tout. L'ancienne renvoie vers la nouvelle
    --domain <nom>        avec HTTPS automatique (ports 80 et 443, DNS déjà en place)
    --url <adresse>       sans --domain : retour à une adresse IP, ou domaine servi par votre propre proxy
    --acme-email --bind   comme pour l'installation

  licence --key <clé>     installe une clé de licence, sans passer par le panel
  admin                   crée un administrateur de plus (--admin-email, --admin-name)
  add-domain --domain <nom>      sert en HTTPS un site relié à son propre domaine
  drop-domain --domain <nom>     arrête de servir ce domaine, ou une ancienne adresse du panel
  allow-private --address <ip>   laisse les serveurs de jeu joindre cette adresse privée, ou un réseau comme 10.0.0.0/24
  block-private --address <ip>   la leur ferme à nouveau
  from-docker             reprend une installation Docker de cette machine : base, réglages et serveurs
  remove-panel [--purge]  retire le panel. --purge efface aussi la base et la configuration
  remove-node [--purge]   retire l'agent et les serveurs. --purge efface aussi leurs fichiers
TXT
}
failure=''
fail() { failure=$*; echo "Erreur : $*" >&2; exit 1; }
say() { echo "→ $*"; }
# shellcheck source=install/release.sh
source ./install/release.sh
# shellcheck source=install/reach.sh
source ./install/reach.sh

base=/opt/nexus
panel_config=/etc/nexus-panel
node_config=/etc/nexus
data_dir=/var/lib/nexus
panel_data=/var/lib/nexus-panel
engine_store=/var/lib/nexus-engine
units=/etc/systemd/system
api_port=3010
redis_port=6390
address_requests=$panel_data/requests
address_status=$panel_data/address.status
acme_site=/etc/nginx/sites-available/nexus-panel-acme
old_url='' step=check kept='' announced=false

domain='' acme_email='' url='' bind='' admin_email='' admin_name=admin
is_local=false port='' sftp_port='' cert='' key='' name=local public_host='' memory='' disk='' ports=25565-25600 purge=false with_database=true address=''
command=${1:-}
[[ -n $command ]] || { usage; exit 1; }
shift
while (($#)); do
  case $1 in
    -h | --help) usage; exit ;;
    --local) is_local=true; shift ;;
    --purge) purge=true; shift ;;
    --no-database) with_database=false; shift ;;
    --domain | --acme-email | --url | --bind | --admin-email | --admin-name | --port | --sftp-port | --cert | --key | --name | --public-host | --memory | --disk | --ports | --address)
      [[ -n ${2:-} ]] || fail "valeur manquante pour $1"
      option=${1#--}; printf -v "${option//-/_}" '%s' "$2"; shift 2 ;;
    *) usage >&2; fail "option inconnue : $1" ;;
  esac
done

((EUID == 0)) || fail 'lancez ce script avec sudo'
[[ -d /run/systemd/system ]] || fail 'systemd est nécessaire'

apt_install() {
  local missing=() package
  for package in "$@"; do dpkg -s "$package" > /dev/null 2>&1 || missing+=("$package"); done
  ((${#missing[@]})) || return 0
  say "Paquets : ${missing[*]}"
  apt-get -o DPkg::Lock::Timeout=300 update -qq
  apt-get -o DPkg::Lock::Timeout=300 install -y -qq --no-install-recommends "${missing[@]}" > /dev/null
}

make_user() {
  id "$1" > /dev/null 2>&1 || useradd --system --user-group --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin "$1"
}

setting() { [[ ! -f $2 ]] || sed -n "s/^$1=//p" "$2" | head -n 1; }
secret() { openssl rand -hex "$1"; }

wait_for() {
  local label=$1 unit=$2 _
  shift 2
  for _ in {1..60}; do
    ! "$@" > /dev/null 2>&1 || return 0
    sleep 1
  done
  journalctl --unit "$unit" --lines 30 --no-pager >&2 || true
  fail "$label ne démarre pas"
}

### Version

# Node.js officiel, vérifié avec les empreintes publiées : la version des distributions est trop ancienne.
install_node_runtime() {
  local arch archive work sums
  case $(uname -m) in
    x86_64) arch=x64 ;;
    aarch64) arch=arm64 ;;
    *) fail "architecture $(uname -m) non prise en charge" ;;
  esac
  sums=$(curl -fsSL --retry 3 https://nodejs.org/dist/latest-v22.x/SHASUMS256.txt)
  archive=$(awk -v suffix="linux-$arch.tar.xz" '$2 ~ suffix"$" {print $2}' <<< "$sums")
  [[ -n $archive ]] || fail 'version de Node.js introuvable'
  if [[ ! -x $base/${archive%.tar.xz}/bin/node ]]; then
    say "Node.js ${archive%.tar.xz}"
    work=$(mktemp -d)
    curl -fsSL --retry 3 "https://nodejs.org/dist/latest-v22.x/$archive" -o "$work/$archive"
    (cd "$work" && grep " $archive\$" <<< "$sums" | sha256sum --check --quiet) || fail 'archive Node.js altérée'
    tar --extract --xz --no-same-owner --file "$work/$archive" --directory "$base"
    rm -rf "$work"
  fi
  ln -sfn "$base/${archive%.tar.xz}" "$base/node"
}

# Range la version compilée dans releases/, sous le numéro du commit qui la décrit.
install_release() {
  local commit
  apt_install ca-certificates curl openssl xz-utils gzip git
  install -d -m 0755 "$base" "$base/releases"
  commit=$(git -c safe.directory='*' rev-parse HEAD)
  release=$base/releases/$commit
  if [[ -f $release/release.env ]]; then
    say "Version ${commit:0:7} déjà présente"
    return
  fi
  install_node_runtime
  fetch_release "$release"
  printf 'NEXUS_COMMIT=%s\nNEXUS_COMMIT_DATE=%s\n' "$commit" "$(git -c safe.directory='*' show -s --format=%cI HEAD)" > "$release/release.env"
  # Compte des installations d'avant les versions compilées, devenu inutile.
  ! id nexus-build > /dev/null 2>&1 || userdel nexus-build
}

# Les deux versions précédentes restent en place, au cas où il faudrait y revenir.
activate_release() {
  local old
  ln -sfn "$release" "$base/.next"
  mv -T "$base/.next" "$base/current"
  touch "$release"
  while read -r old; do rm -rf "${base:?}/releases/$old"; done < <(ls -1t "$base/releases" | tail -n +4)
}

sandbox() {
  cat <<'TXT'
NoNewPrivileges=yes
CapabilityBoundingSet=
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
PrivateDevices=yes
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectKernelLogs=yes
ProtectControlGroups=yes
ProtectClock=yes
RestrictSUIDSGID=yes
RestrictRealtime=yes
LockPersonality=yes
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX AF_NETLINK
SystemCallArchitectures=native
TXT
}

### Panel

sql() { runuser -u postgres -- psql --port "$pg_port" --no-psqlrc --quiet --tuples-only --no-align --set ON_ERROR_STOP=1 "$@"; }

prepare_database() {
  apt_install postgresql
  systemctl enable --quiet --now postgresql
  pg_port=$(pg_lsclusters --no-header | awk '$4 == "online" {print $3; exit}')
  [[ -n $pg_port ]] || fail 'aucune base PostgreSQL en marche'
}

write_panel_config() {
  local database_password=$1 redis_password=$2 app_key=$3
  install -d -m 0750 -o root -g nexus-panel "$panel_config"
  (
    umask 077
    {
      echo "APP_URL=$url"
      echo "APP_KEY=$app_key"
      echo "DATABASE_URL=postgres://nexus:$database_password@127.0.0.1:$pg_port/nexus"
      echo "REDIS_URL=redis://:$redis_password@127.0.0.1:$redis_port/0"
      echo 'HOST=127.0.0.1'
      echo "PORT=$api_port"
      echo 'TRUST_PROXY=true'
      echo 'LOG_LEVEL=info'
      echo "NEXUS_BIND=$bind"
      echo "NEXUS_DOMAIN=$domain"
      echo 'NEXUS_TRUSTED_PROXY=127.0.0.1'
    } > "$panel_config/panel.env"
    cat > "$panel_config/redis.conf" <<TXT
bind 127.0.0.1
port $redis_port
requirepass $redis_password
dir $panel_data/redis
appendonly yes
maxmemory-policy noeviction
TXT
  )
  chown redis:redis "$panel_config/redis.conf"
  chmod 0755 "$panel_config"
}

panel_cli() {
  (
    set -a
    . "$panel_config/panel.env"
    set +a
    export NODE_ENV=production
    cd "$release/api"
    setpriv --reuid nexus-panel --regid nexus-panel --clear-groups "$base/node/bin/node" dist/cli.js "$@"
  )
}

panel_unit() {
  cat <<TXT
[Unit]
Description=Nexus Panel, $1
After=network-online.target postgresql.service nexus-redis.service
Wants=network-online.target nexus-redis.service

[Service]
User=nexus-panel
Group=nexus-panel
EnvironmentFile=$panel_config/panel.env
EnvironmentFile=$base/current/release.env
Environment=NODE_ENV=production EXTENSIONS_DIR=$source_dir/extensions
WorkingDirectory=$base/current/api
ExecStart=$base/node/bin/node $2
Restart=always
RestartSec=3
LimitNOFILE=65536
${3:-}
$(sandbox)

[Install]
WantedBy=multi-user.target
TXT
}

write_panel_units() {
  cat > "$units/nexus-redis.service" <<TXT
[Unit]
Description=Nexus Panel, files d'attente
After=network.target

[Service]
User=redis
Group=redis
ExecStart=/usr/bin/redis-server $panel_config/redis.conf
Restart=always
ReadWritePaths=$panel_data/redis
$(sandbox)

[Install]
WantedBy=multi-user.target
TXT
  local requests=''
  # Le service lancé en root exécute ce dossier : il n'existe que si root est seul à pouvoir y écrire.
  if only_root_writes "$source_dir"; then
    install -d -m 0700 -o nexus-panel -g nexus-panel "$address_requests"
    requests="Environment=NEXUS_ADDRESS_DIR=$panel_data
ReadWritePaths=$address_requests"
    write_address_units
  fi
  panel_unit API dist/main.js "$requests" > "$units/nexus-api.service"
  panel_unit 'service de tâches' dist/worker.js > "$units/nexus-worker.service"
  systemctl daemon-reload
}

# Anciennes adresses du panel : elles renvoient vers la nouvelle. La redirection reste temporaire, pour qu'un navigateur
# ne la retienne pas si le panel revient à son adresse d'avant.
redirect_servers() {
  local old live
  if [[ -n $1 && $bind != 127.* && $bind != *:443 ]]; then
    printf '\nserver {\n  listen %s;\n  server_tokens off;\n  return 307 %s$request_uri;\n}\n' "$bind" "$url"
  fi
  while read -r old; do
    live=/etc/letsencrypt/live/$old
    [[ -n $old && -f $live/fullchain.pem ]] || continue
    cat <<TXT

server {
  listen 80;
  listen [::]:80;
  listen 443 ssl;
  listen [::]:443 ssl;
  server_name $old;
  server_tokens off;
  ssl_certificate $live/fullchain.pem;
  ssl_certificate_key $live/privkey.pem;
  ssl_protocols TLSv1.2 TLSv1.3;
  location /.well-known/acme-challenge/ { root $panel_data/acme; }
  location / { return 307 $url\$request_uri; }
}
TXT
  done < <(old_domains)
}

write_nginx() {
  local site=/etc/nginx/sites-available/nexus-panel headers=/etc/nginx/nexus-headers.conf trusted certificate='' listen
  trusted=$(setting NEXUS_TRUSTED_PROXY "$panel_config/panel.env")
  [[ -z $domain || ! -f /etc/letsencrypt/live/$domain/fullchain.pem ]] || certificate=/etc/letsencrypt/live/$domain
  cp docker/headers.conf "$headers"
  if [[ -n $certificate ]]; then
    echo 'add_header Strict-Transport-Security "max-age=31536000" always;' >> "$headers"
    listen="listen 443 ssl;\n  listen [::]:443 ssl;\n  server_name $domain;\n  ssl_certificate $certificate/fullchain.pem;\n  ssl_certificate_key $certificate/privkey.pem;\n  ssl_protocols TLSv1.2 TLSv1.3;\n  ssl_session_cache shared:nexus:10m;\n  add_header Strict-Transport-Security \"max-age=31536000\" always;"
  else
    listen="listen ${bind:-127.0.0.1:8080};"
  fi
  sed -e "s#^  listen 8080;#  $listen#" \
    -e "s#/usr/share/nginx/html#$base/current/web#" \
    -e "s#\${NEXUS_TRUSTED_PROXY}#${trusted:-127.0.0.1}#" \
    -e "s#/etc/nginx/headers.conf#$headers#" \
    -e "s#connection_upgrade#nexus_upgrade#" \
    -e '/Résolution à chaque requête/d' -e '/^  resolver /d' -e '/^  set \$api /d' \
    -e "s#proxy_pass \$api;#proxy_pass http://127.0.0.1:$api_port;#" \
    docker/nginx.conf > "$site.new"
  redirect_servers "$certificate" >> "$site.new"
  if [[ -n $domain ]]; then
    cat >> "$site.new" <<TXT

server {
  listen 80;
  listen [::]:80;
  server_name $domain;
  server_tokens off;
  location /.well-known/acme-challenge/ { root $panel_data/acme; }
  location / { return 301 https://\$host\$request_uri; }
}
TXT
  fi
  mv "$site.new" "$site"
  ln -sfn "$site" /etc/nginx/sites-enabled/nexus-panel
  nginx -t -q || fail 'configuration nginx refusée'
  systemctl enable --quiet nginx
  systemctl reload-or-restart nginx
}

# Le site par défaut des paquets occupe le port 80 : il n'est retiré que s'il n'a jamais été modifié.
free_default_site() {
  local enabled=/etc/nginx/sites-enabled/default changed
  [[ -L $enabled ]] || return 0
  changed=$(dpkg --verify nginx-common 2> /dev/null || true)
  [[ $changed == *sites-available/default* ]] || rm -f "$enabled"
}

request_certificate() {
  ! openssl x509 -checkend 86400 -noout -in "/etc/letsencrypt/live/$domain/fullchain.pem" > /dev/null 2>&1 || return 0
  apt_install certbot
  local contact=(--register-unsafely-without-email)
  [[ -z $acme_email ]] || contact=(--email "$acme_email")
  say "Certificat de $domain"
  certbot certonly --quiet --non-interactive --agree-tos --keep-until-expiring "${contact[@]}" --webroot --webroot-path "$panel_data/acme" \
    --domain "$domain" --deploy-hook 'systemctl reload nginx' || fail "Let's Encrypt a refusé le certificat : le domaine pointe-t-il bien ici, port 80 ouvert ?"
}

install_certificate() {
  [[ -n $domain && ! -f /etc/letsencrypt/live/$domain/fullchain.pem ]] || return 0
  request_certificate
  write_nginx
}

backup_database() {
  [[ $(sql -d nexus -c "select to_regclass('public.users') is not null") == t ]] || return 0
  local dump
  install -d -m 0700 /var/backups/nexus
  dump=/var/backups/nexus/nexus-$(date +%Y%m%d-%H%M%S).sql.gz
  (umask 077; runuser -u postgres -- pg_dump --port "$pg_port" nexus | gzip > "$dump")
  say "Base sauvegardée : $dump"
}

install_panel() {
  local fresh=false database_password redis_password app_key=${import_app_key:-}
  if [[ ! -f $panel_config/panel.env ]]; then
    fresh=true
    [[ -z $domain || $domain =~ ^[A-Za-z0-9.-]+$ ]] || fail 'domaine invalide'
    bind=${bind:-127.0.0.1:8080}
    [[ $bind =~ ^[0-9.]+:[0-9]+$ ]] || fail "adresse d'écoute invalide : $bind"
    if [[ -n $domain ]]; then url=https://$domain; else url=${url:-http://$bind}; fi
    [[ $url =~ ^https?://[^[:space:]/]+$ ]] || fail "adresse invalide : $url"
  else
    [[ -z $domain$url ]] || fail 'déjà installé : pour changer son adresse, lancez ./install/address.sh'
    domain=$(setting NEXUS_DOMAIN "$panel_config/panel.env")
    bind=$(setting NEXUS_BIND "$panel_config/panel.env")
    url=$(setting APP_URL "$panel_config/panel.env")
  fi

  install_release
  apt_install redis-server nginx
  prepare_database
  make_user nexus-panel
  install -d -m 0755 "$panel_data" "$panel_data/acme"
  install -d -m 0700 -o redis -g redis "$panel_data/redis"
  if $fresh; then
    # Le Redis du paquet ne sert pas : le panel a le sien, protégé par mot de passe.
    if [[ -z $(redis-cli dbsize 2> /dev/null | grep -v '^0$') ]]; then systemctl disable --quiet --now redis-server || true; fi
    free_default_site
    database_password=$(secret 24) redis_password=$(secret 24)
    if [[ $(sql -c "select 1 from pg_roles where rolname = 'nexus'") != 1 ]]; then sql -c 'create role nexus login'; fi
    sql <<< "alter role nexus password '$database_password'"
    [[ $(sql -c "select 1 from pg_database where datname = 'nexus'") == 1 ]] || sql -c 'create database nexus owner nexus encoding utf8 template template0'
    write_panel_config "$database_password" "$redis_password" "${app_key:-$(secret 32)}"
  fi
  if [[ -n ${import_dump:-} ]]; then
    say 'Reprise de la base'
    # Les réglages propres à PostgreSQL 17 sont retirés : la base du système peut être plus ancienne.
    { echo 'set role nexus;'; gunzip --stdout "$import_dump" | sed -e '/^SET transaction_timeout/d' -e '/^\\\(un\)\{0,1\}restrict /d'; } \
      | runuser -u postgres -- psql --port "$pg_port" --no-psqlrc --quiet --set ON_ERROR_STOP=1 --single-transaction nexus > /dev/null
  fi

  backup_database
  panel_cli migrate
  activate_release
  write_panel_units
  systemctl enable --quiet nexus-redis nexus-api nexus-worker
  [[ ! -f $units/nexus-address.path ]] || systemctl enable --quiet --now nexus-address.path
  systemctl start nexus-redis
  systemctl restart nexus-api nexus-worker
  wait_for "l'API" nexus-api curl -fsS "http://127.0.0.1:$api_port/healthz"
  write_nginx
  install_certificate

  if [[ $(sql -d nexus -c 'select count(*) from users') == 0 ]]; then
    if [[ -z $admin_email ]]; then
      [[ -t 0 ]] || fail 'précisez --admin-email'
      read -rp "Adresse e-mail de l'administrateur : " admin_email
    fi
    panel_cli create-admin --email "$admin_email" --username "$admin_name"
  fi
  echo
  echo "Panel prêt : $url"
}

### Node

write_token() {
  ((${#1} >= 32)) || fail 'jeton invalide : copiez-le en entier depuis le panel'
  install -m 0640 -o root -g nexus /dev/null "$node_config/agent.token"
  printf '%s' "$1" > "$node_config/agent.token"
}

check_kernel() {
  local major minor
  IFS=. read -r major minor _ < <(uname -r)
  minor=${minor%%[!0-9]*}
  ((major > 5 || (major == 5 && minor >= 12))) || fail "le moteur Nexus demande Linux 5.12 ou plus (ici $(uname -r)). Ubuntu 22.04 et Debian 12 conviennent"
  [[ -f /sys/fs/cgroup/cgroup.controllers ]] || fail 'cgroup v2 est nécessaire : retirez systemd.unified_cgroup_hierarchy=0 des options du noyau'
}

write_node_units() {
  local tls=''
  [[ ! -f $node_config/tls.crt ]] || tls="Environment=NEXUS_TLS_CERT=$node_config/tls.crt NEXUS_TLS_KEY=$node_config/tls.key"
  cat > "$units/nexus-engine.service" <<TXT
[Unit]
Description=Moteur Nexus
After=network.target
Before=nexus-agent.service

[Service]
Environment=NEXUS_UID=$(id -u nexus) NEXUS_GID=$(id -g nexus) NEXUS_DATA_DIR=$data_dir NEXUS_ENGINE_STORE=$engine_store
Environment=NEXUS_CELL=$base/bin/nexus-cell NODE_ENV=production
EnvironmentFile=-$node_config/engine.env
WorkingDirectory=$base/current/agent
ExecStart=$base/node/bin/node dist/engine.js
Restart=always
RestartSec=2
# Les serveurs ont leurs propres cgroups et survivent au moteur.
KillMode=process
LimitNOFILE=1048576
OOMScoreAdjust=-500
# Demander ces mesures garde les contrôleurs actifs à la racine, dont dépendent les limites des serveurs.
CPUWeight=100
IOWeight=100
MemoryAccounting=yes
TasksAccounting=yes

[Install]
WantedBy=multi-user.target
TXT
  cat > "$units/nexus-agent.service" <<TXT
[Unit]
Description=Agent Nexus
After=network-online.target nexus-engine.service
Wants=network-online.target nexus-engine.service

[Service]
User=nexus
Group=nexus
EnvironmentFile=$node_config/agent.env
EnvironmentFile=$base/current/release.env
Environment=NODE_ENV=production NEXUS_RUNTIME=nexus NEXUS_DATA_DIR=$data_dir NEXUS_AGENT_TOKEN_FILE=$node_config/agent.token
$tls
WorkingDirectory=$base/current/agent
ExecStart=$base/node/bin/node dist/main.js
Restart=always
RestartSec=3
LimitNOFILE=65536
# Une sauvegarde ne prend que ce que les jeux laissent.
CPUWeight=50
IOWeight=50
ReadWritePaths=$data_dir
$(sandbox)

[Install]
WantedBy=multi-user.target
TXT
  systemctl daemon-reload
}

# Les bases des serveurs de jeu : MariaDB n'écoute que sur cette machine, et le moteur y conduit les serveurs.
# Ne se fait qu'une fois : un hôte retiré ensuite du panel ne revient pas à la mise à jour suivante.
database_marker=$panel_config/databases
mariadb_config=/etc/mysql/mariadb.conf.d/90-nexus.cnf

# Celui que laisse une désinstallation, par exemple : ni base ni compte à qui que ce soit.
mariadb_is_empty() {
  dpkg -s mariadb-server > /dev/null 2>&1 && systemctl is-active --quiet mariadb || return 1
  [[ $(mariadb --skip-column-names <<< "select (select count(*) from information_schema.schemata where schema_name not in ('information_schema', 'mysql', 'performance_schema', 'sys'))
    + (select count(*) from mysql.user where User not in ('root', 'mysql', 'mariadb.sys'))" 2> /dev/null) == 0 ]]
}

install_databases() {
  local password memory_mb pool network hosts
  if [[ -f $database_marker ]]; then open_database_port; return 0; fi
  $with_database || return 0
  prepare_database
  hosts=$(sql -d nexus -c 'select count(*) from database_hosts') || fail 'base du panel illisible'
  ((hosts == 0)) || return 0
  if [[ ! -f $mariadb_config ]] && ! mariadb_is_empty && { command -v mysqld mariadbd > /dev/null || [[ -n $(ss -Hltn 'sport = :3306') ]]; }; then
    say 'Un MySQL ou MariaDB est déjà en place, il reste intact : ajoutez-le dans Administration → Hôtes de bases'
    return 0
  fi
  memory_mb=$(awk '/^MemTotal/ {print int($2 / 1024)}' /proc/meminfo)
  pool=$((memory_mb / 16)) pool=$((pool < 64 ? 64 : pool > 1024 ? 1024 : pool))
  install -d -m 0755 /etc/mysql /etc/mysql/mariadb.conf.d
  cat > "$mariadb_config" <<TXT
# Écrit par Nexus Panel, pour les bases des serveurs de jeu.
[mariadbd]
bind-address = 127.0.0.1
port = 3306
skip-name-resolve
local-infile = 0
max_connections = 300
innodb_buffer_pool_size = ${pool}M
TXT
  apt_install mariadb-server
  systemctl enable --quiet mariadb
  systemctl restart mariadb
  wait_for MariaDB mariadb mariadb-admin ping
  password=$(secret 24)
  mariadb <<< "create or replace user 'nexus'@'127.0.0.1' identified by '$password'; grant all privileges on *.* to 'nexus'@'127.0.0.1' with grant option;"
  network=$(setting NEXUS_NETWORK "$node_config/engine.env")
  NEXUS_DATABASE_PASSWORD=$password panel_cli create-database-host --name local --host 127.0.0.1 --port 3306 \
    --public-host "${network:-10.213}.0.1" --username nexus
  open_database_port
  touch "$database_marker"
}

open_database_port() {
  touch "$node_config/engine.env"
  grep -q '^NEXUS_DATABASE_PORT=' "$node_config/engine.env" || echo NEXUS_DATABASE_PORT=3306 >> "$node_config/engine.env"
}

# Réglages du noyau pour des serveurs de jeu : rien n'est jamais baissé, sauf l'envie d'utiliser le swap.
sysctl_file=/etc/sysctl.d/60-nexus.conf
tune_system() {
  local key wanted current lines=''
  [[ ! -f $sysctl_file ]] || return 0
  while read -r key wanted; do
    current=$(sysctl -n "$key" 2> /dev/null) || continue
    if [[ $key == vm.swappiness ]]; then ((current >= wanted)) || continue; else ((current <= wanted)) || continue; fi
    lines+="-$key = $wanted"$'\n'
    sysctl -q -w "$key=$wanted" 2> /dev/null || true
  done <<'TXT'
net.core.rmem_default 524288
net.core.wmem_default 524288
net.core.rmem_max 4194304
net.core.wmem_max 4194304
net.core.netdev_max_backlog 5000
net.netfilter.nf_conntrack_max 262144
vm.swappiness 10
TXT
  printf '# Écrit par Nexus Panel. Supprimez une ligne pour revenir au réglage de la machine.\n%s' "$lines" > "$sysctl_file"
}

install_node() {
  local token='' agent_url
  check_kernel
  [[ (-n $cert && -n $key) || (-z $cert && -z $key) ]] || fail '--cert et --key vont ensemble'
  install_release
  apt_install iproute2 iptables nftables conntrack tar gzip unzip
  make_user nexus
  install -d -m 0750 -o root -g nexus "$node_config"
  install -d -m 0750 -o nexus -g nexus "$data_dir"
  install -d -m 0700 "$engine_store"
  install -d -m 0755 "$base/bin"

  if $is_local; then
    [[ -f $panel_config/panel.env ]] || fail "aucun panel installé sans Docker sur cette machine"
    bind=127.0.0.1 port=${port:-$(setting NEXUS_AGENT_PORT "$node_config/agent.env")}
    port=${port:-8443}
    agent_url=http://127.0.0.1:$port
    token=${NEXUS_AGENT_TOKEN:-$(cat "$node_config/agent.token" 2> /dev/null || secret 32)}
    public_host=${public_host:-$(hostname -I | awk '{print $1}')}
    # Sans --memory ni --disk, le panel mesure la machine dès que l'agent se connecte.
    size=()
    [[ -z $memory$disk ]] || size=(--memory "$memory" --disk "$disk")
    NEXUS_AGENT_TOKEN=$token panel_cli create-node --name "$name" --url "$agent_url" --public-host "$public_host" \
      "${size[@]}" --ports "$ports" || fail "un autre node s'appelle déjà « $name »"
    write_token "$token"
  elif [[ -n ${NEXUS_AGENT_TOKEN:-} ]]; then
    write_token "$NEXUS_AGENT_TOKEN"
  elif [[ ! -s $node_config/agent.token ]]; then
    [[ -t 0 ]] || fail 'précisez NEXUS_AGENT_TOKEN'
    read -rsp 'Jeton du node (affiché par le panel) : ' token; echo
    write_token "$token"
  fi
  if [[ -n $cert ]]; then
    install -m 0640 -o root -g nexus "$cert" "$node_config/tls.crt"
    install -m 0640 -o root -g nexus "$key" "$node_config/tls.key"
  fi
  bind=${bind:-$(setting NEXUS_AGENT_HOST "$node_config/agent.env")}
  port=${port:-$(setting NEXUS_AGENT_PORT "$node_config/agent.env")}
  sftp_port=${sftp_port:-$(setting NEXUS_SFTP_PORT "$node_config/agent.env")}
  [[ ${sftp_port:-2022} =~ ^[0-9]{1,5}$ ]] || fail '--sftp-port attend un numéro de port'
  printf 'NEXUS_AGENT_HOST=%s\nNEXUS_AGENT_PORT=%s\nNEXUS_SFTP_PORT=%s\nTZ=%s\n' "${bind:-0.0.0.0}" "${port:-8443}" "${sftp_port:-2022}" "$(timedatectl show --property Timezone --value 2> /dev/null || echo UTC)" > "$node_config/agent.env"

  [[ $(readlink -f "$base/current") == "$release" ]] || activate_release
  install -m 0755 "$release/nexus-cell" "$base/bin/nexus-cell"
  write_node_units
  tune_system
  ! $is_local || { install_databases; warn_private_databases; }
  systemctl enable --quiet nexus-engine nexus-agent
  systemctl restart nexus-engine
  wait_for 'le moteur Nexus' nexus-engine curl -fsS --unix-socket /run/nexus/engine.sock http://engine/version
  systemctl restart nexus-agent
  wait_for "l'agent" nexus-agent bash -c "exec 3<> /dev/tcp/$([[ ${bind:-0.0.0.0} == 0.0.0.0 ]] && echo 127.0.0.1 || echo "$bind")/${port:-8443}"
  echo "Agent prêt, sans Docker. Les serveurs de jeu déjà lancés n'ont pas été interrompus."
}

### Reprise depuis Docker

from_docker() {
  local project=com.docker.compose.project=nexus compose_dir env panel=false node=false import_dump='' import_app_key='' stopped network ip
  command -v docker > /dev/null && docker info > /dev/null 2>&1 || fail 'Docker ne répond pas'
  [[ ! -f $panel_config/panel.env && ! -f $units/nexus-agent.service ]] || fail 'une installation sans Docker existe déjà ici'
  compose_dir=$(docker ps --all --filter "label=$project" --format '{{.Label "com.docker.compose.project.working_dir"}}' | head -n 1)
  [[ -z $compose_dir ]] || panel=true
  ! docker container inspect nexus-agent > /dev/null 2>&1 || node=true
  $panel || $node || fail 'aucune installation Docker de Nexus Panel ici'
  ! $node || check_kernel
  # Tout ce qui peut échouer sans conséquence se fait avant d'arrêter quoi que ce soit.
  install_release

  if $panel; then
    env=$compose_dir/.env
    [[ -f $env ]] || fail "$env est introuvable"
    install -d -m 0700 /var/backups/nexus
    (cd "$compose_dir" && docker compose up -d --wait postgres)
    import_app_key=$(setting APP_KEY "$env")
    url=$(setting APP_URL "$env") domain=$(setting NEXUS_DOMAIN "$env") bind=$(setting NEXUS_BIND "$env") acme_email=$(setting ACME_EMAIL "$env")
    say 'Arrêt du panel Docker'
    (cd "$compose_dir" && docker compose stop api worker web 2>&1)
    import_dump=/var/backups/nexus/docker-$(date +%Y%m%d-%H%M%S).sql.gz
    (umask 077; cd "$compose_dir" && docker compose exec -T postgres pg_dump --no-owner --no-privileges -U nexus nexus | gzip > "$import_dump")
    say "Base copiée : $import_dump"
    (cd "$compose_dir" && docker compose stop 2>&1)
    prepare_database
    [[ $(sql -c "select 1 from pg_database where datname = 'nexus'") != 1 ]] || fail 'une base PostgreSQL « nexus » existe déjà sur cette machine'
  fi
  if $node; then
    network=$(docker container inspect --format '{{.HostConfig.NetworkMode}}' nexus-agent)
    if [[ $network == nexus-panel ]]; then
      is_local=true
    else
      read -r port bind_ip < <(docker container inspect --format '{{with index .HostConfig.PortBindings "8443/tcp"}}{{(index . 0).HostPort}} {{(index . 0).HostIp}}{{end}}' nexus-agent) || true
    fi
    say 'Arrêt des serveurs de jeu sous Docker, 60 secondes au plus'
    docker stop nexus-agent > /dev/null
    docker update --restart no nexus-agent > /dev/null
    mapfile -t stopped < <(docker ps --quiet --filter label=nexus.server; docker ps --quiet --filter label=nexus.installer)
    ((${#stopped[@]} == 0)) || docker stop --time 60 "${stopped[@]}" > /dev/null
  fi

  if $panel; then
    install_panel
  fi
  if $node; then
    if $is_local; then
      $panel || fail 'le node local dépend du panel, absent de cette machine'
      sql -d nexus -c "update nodes set url = 'http://127.0.0.1:${port:-8443}' where url = 'http://nexus-agent:8443'"
      bind=''
    else
      bind=${bind_ip:-0.0.0.0}
    fi
    install_node
  fi
  echo
  echo 'Reprise terminée. Les conteneurs, images et volumes Docker de Nexus sont arrêtés mais conservés :'
  echo 'vérifiez que tout fonctionne avant de les supprimer.'
  ! $node || echo 'Les serveurs de jeu sont éteints : relancez-les depuis le panel (Administration → Tous les serveurs, tout cocher, Démarrer).'
}

### Retrait

remove_units() {
  local unit
  for unit in "$@"; do
    systemctl disable --quiet --now "$unit" 2> /dev/null || true
    rm -f "$units/$unit.service"
  done
  systemctl daemon-reload
}

# Un dossier de données est souvent un disque monté : on le vide, sans pouvoir retirer le point de montage.
wipe() {
  local path
  for path in "$@"; do
    rm -rf "${path:?}" 2> /dev/null || [[ -z $(ls -A "$path") ]] || fail "impossible de vider $path"
  done
}

remove_program_if_unused() {
  [[ ! -f $units/nexus-api.service && ! -f $units/nexus-agent.service ]] || return 0
  rm -rf "${base:?}"
}

# Un arrêt normal enregistre les mondes : on laisse une minute aux serveurs avant de les couper.
stop_cells() {
  local cell deadline=$((SECONDS + 60))
  [[ -d /run/nexus/cells ]] || return 0
  for cell in /run/nexus/cells/*/; do
    [[ -d $cell ]] || continue
    curl -fsS --unix-socket /run/nexus/engine.sock -X POST -d '{"signal":"SIGTERM"}' "http://engine/cells/$(basename "$cell")/signal" > /dev/null || true
  done
  while ((SECONDS < deadline)) && grep -qs 'populated 1' /sys/fs/cgroup/nexus/nexus-*/cgroup.events; do sleep 1; done
  for cell in /run/nexus/cells/*/; do
    [[ -d $cell ]] || continue
    curl -fsS --unix-socket /run/nexus/engine.sock -X DELETE "http://engine/cells/$(basename "$cell")" > /dev/null || true
  done
}

remove_node() {
  systemctl stop nexus-agent 2> /dev/null || true
  stop_cells
  remove_units nexus-agent nexus-engine
  ip link delete nexus0 2> /dev/null || true
  nft delete table ip nexus0 2> /dev/null || true
  nft delete table bridge nexus0 2> /dev/null || true
  iptables -w -D FORWARD -i nexus0 -j ACCEPT 2> /dev/null || true
  iptables -w -D INPUT -i nexus0 -d 127.0.0.1 -p tcp --dport 3306 -j ACCEPT 2> /dev/null || true
  iptables -w -D FORWARD -o nexus0 -m conntrack --ctstate DNAT,RELATED,ESTABLISHED -j ACCEPT 2> /dev/null || true
  rm -f "$sysctl_file"
  wipe /run/nexus "$engine_store"
  ! $purge || { wipe "$data_dir" "$node_config"; userdel nexus 2> /dev/null || true; }
  remove_program_if_unused
  echo 'Node retiré.'
}

# MariaDB peut servir à autre chose : seules partent les bases créées par le panel.
drop_server_databases() {
  local name username
  [[ -f $database_marker ]] && systemctl is-active --quiet mariadb || return 0
  while IFS='|' read -r name username; do
    [[ $name =~ ^[A-Za-z0-9_]+$ && $username =~ ^[A-Za-z0-9_]+$ ]] || continue
    mariadb <<< "drop database if exists \`$name\`;"
    mariadb --skip-column-names <<< "select concat('drop user ', quote(User), '@', quote(Host), ';') from mysql.user where User = '$username'" | mariadb
  done < <(sql -d nexus -c "select d.name, d.username from databases d join database_hosts h on h.id = d.host_id where h.name = 'local'")
  mariadb <<< "drop user if exists 'nexus'@'127.0.0.1';"
  rm -f "$mariadb_config"
  systemctl restart mariadb
}

remove_panel() {
  systemctl disable --quiet --now nexus-address.path 2> /dev/null || true
  rm -f "$units/nexus-address.path"
  remove_units nexus-address nexus-api nexus-worker nexus-redis
  rm -f /etc/nginx/sites-enabled/nexus-panel /etc/nginx/sites-available/nexus-panel /etc/nginx/nexus-headers.conf
  rm -f /etc/nginx/sites-enabled/nexus-site-* /etc/nginx/sites-available/nexus-site-*
  ! systemctl is-active --quiet nginx || systemctl reload nginx || true
  if $purge; then
    prepare_database
    drop_server_databases
    sql -c 'drop database if exists nexus'
    sql -c 'drop role if exists nexus'
    wipe "$panel_config" "$panel_data" /var/backups/nexus
    userdel nexus-panel 2> /dev/null || true
  fi
  remove_program_if_unused
  echo 'Panel retiré. PostgreSQL, MariaDB, Redis et nginx restent installés.'
}

install_licence() {
  [[ -f $panel_config/panel.env && -d $base/current ]] || fail "aucun panel installé sans Docker sur cette machine"
  [[ -n $key ]] || fail 'précisez --key'
  release=$(realpath "$base/current")
  panel_cli licence --key "$key"
}

create_admin() {
  [[ -f $units/nexus-api.service ]] || fail 'aucun panel installé sans Docker sur cette machine'
  [[ -n $admin_email ]] || fail 'précisez --admin-email'
  release=$(readlink -f "$base/current")
  panel_cli create-admin --email "$admin_email" --username "$admin_name"
}

### Adresse du panel

old_domains() { setting NEXUS_OLD_DOMAINS "$panel_config/panel.env" | tr ',' '\n' | sed '/^$/d'; }

only_root_writes() {
  local path=$1 file
  for file in "$path/install" "$path/docker" "$path/install/"* "$path/docker/"*.conf; do
    [[ $(stat -Lc '%u %A' "$file") =~ ^0\ .....-..-.$ ]] || return 1
  done
  while [[ $(stat -Lc '%u %A' "$path") =~ ^0\ .....-..-.$ ]]; do
    [[ $path != / ]] || return 0
    path=$(dirname "$path")
  done
  return 1
}

# Le panel n'a aucun droit sur le système. Il dépose une demande, et ce service n'en lit qu'un domaine et un e-mail.
write_address_units() {
  cat > "$units/nexus-address.path" <<TXT
[Unit]
Description=Nexus Panel, demandes de changement d'adresse

[Path]
PathExists=$address_requests/address

[Install]
WantedBy=multi-user.target
TXT
  cat > "$units/nexus-address.service" <<TXT
[Unit]
Description=Nexus Panel, changement d'adresse
After=network-online.target nexus-api.service

[Service]
Type=oneshot
ExecStart=/usr/bin/env bash $source_dir/install/native.sh apply-address
TimeoutStartSec=15min
TXT
}

# Lu par le panel pour montrer l'avancement.
report_address() {
  step=${2:-$step} announced=true
  printf 'state=%s\nstep=%s\nurl=%s\nat=%s\nerror=%s\n' "$1" "$step" "$url" "$(date +%s)" "$(tr -d '\000-\037' <<< "${3:-}")" > "$address_status.new"
  chmod 0644 "$address_status.new"
  mv "$address_status.new" "$address_status"
}

restore_address() {
  trap - EXIT INT TERM
  set +e
  rm -f "$acme_site" "${acme_site/available/enabled}"
  if [[ -f $kept/panel.env ]]; then
    say "Retour à l'adresse précédente"
    cp -p "$kept/panel.env" "$panel_config/panel.env"
    cp -p "$kept/site" /etc/nginx/sites-available/nexus-panel
    cp -p "$kept/headers" /etc/nginx/nexus-headers.conf
    systemctl restart nexus-api nexus-worker
  fi
  systemctl reload-or-restart nginx
  rm -rf "$kept"
  # Une faute de frappe en ligne de commande ne concerne pas la page du panel.
  ! $announced && [[ $command != apply-address ]] || report_address failed '' "${failure:-changement interrompu, voir : journalctl -u nexus-address}"
  exit 1
}

# Le panel répond-il à sa nouvelle adresse, certificat compris ?
panel_answers() {
  local local_bind=$bind arguments=()
  [[ $local_bind != 0.0.0.0:* ]] || local_bind=127.0.0.1:${bind#*:}
  if [[ -n $domain ]]; then
    arguments=(--resolve "$domain:443:127.0.0.1" --cacert "/etc/letsencrypt/live/$domain/fullchain.pem" "https://$domain/api/v1/branding")
  else arguments=("http://$local_bind/api/v1/branding"); fi
  curl -fsS --noproxy '*' --max-time 5 "${arguments[@]}"
}

change_address() {
  local config=$panel_config/panel.env old_domain old_bind token olds busy
  [[ -f $config && -f $units/nexus-api.service ]] || fail 'aucun panel installé sans Docker sur cette machine'
  exec 9> /run/nexus-address.lock
  flock --nonblock 9 || fail 'un changement est déjà en cours'
  old_url=$(setting APP_URL "$config") old_domain=$(setting NEXUS_DOMAIN "$config") old_bind=$(setting NEXUS_BIND "$config")
  domain=${domain,,} url=${url,,} bind=${bind:-${old_bind:-127.0.0.1:8080}}
  url=${url%/}
  kept=$(mktemp -d)
  trap 'url=$old_url; restore_address' EXIT
  trap 'exit 130' INT TERM

  [[ -z $domain || -z $url ]] || fail '--domain et --url ne vont pas ensemble'
  check_bind "$bind"
  if [[ -n $domain ]]; then check_domain_name "$domain"; url=https://$domain; else check_panel_url "$url"; fi
  trap restore_address EXIT
  [[ $url != "$old_url" || $domain != "$old_domain" || $bind != "$old_bind" ]] || fail "$url est déjà l'adresse du panel"
  [[ -z $acme_email ]] || check_email "$acme_email"
  report_address running check

  if [[ -n $domain ]]; then
    say "Vérification de $domain"
    [[ ! -f /etc/nginx/sites-available/nexus-site-$domain ]] || fail "$domain sert déjà un site : retirez-le d'abord avec ./install/domain.sh $domain --remove"
    busy=$(ss -Hltnp '( sport = :80 or sport = :443 )' | grep -v '"nginx"' || true)
    [[ -z $busy ]] || fail 'le port 80 ou 443 est utilisé par un autre programme que nginx'
    check_domain_resolves "$domain"
    free_default_site
    # Le temps d'obtenir le certificat, l'adresse actuelle continue de servir le panel.
    printf 'server {\n  listen 80;\n  listen [::]:80;\n  server_name %s;\n  server_tokens off;\n  location /.well-known/acme-challenge/ { root %s; }\n  location / { return 404; }\n}\n' "$domain" "$panel_data/acme" > "$acme_site"
    ln -sfn "$acme_site" "${acme_site/available/enabled}"
    nginx -t -q || fail 'configuration nginx refusée'
    systemctl reload-or-restart nginx
    if ! grep -qx "$domain" <(old_domains); then
      token=$(secret 16)
      install -d -m 0755 "$panel_data/acme/.well-known" "$panel_data/acme/.well-known/acme-challenge"
      install -m 0644 /dev/null "$panel_data/acme/.well-known/acme-challenge/$token"
      echo "$token" > "$panel_data/acme/.well-known/acme-challenge/$token"
      sleep 1
      check_domain_answers "$domain" ".well-known/acme-challenge/$token" "$token"
      rm -f "$panel_data/acme/.well-known/acme-challenge/$token"
    fi
    report_address running certificate
    request_certificate
  fi

  say "Passage à $url"
  report_address running switch
  cp -p /etc/nginx/sites-available/nexus-panel "$kept/site"
  cp -p /etc/nginx/nexus-headers.conf "$kept/headers"
  cp -p "$config" "$kept/panel.env"
  olds=$(printf '%s\n%s\n' "$(old_domains)" "$old_domain" | awk -v current="$domain" '$0 != "" && $0 != current && !seen[$0]++' | paste -sd, -)
  set_setting APP_URL "$url" "$config"
  set_setting NEXUS_DOMAIN "$domain" "$config"
  set_setting NEXUS_BIND "$bind" "$config"
  set_setting NEXUS_OLD_DOMAINS "$olds" "$config"
  # nginx d'abord : les pages ouvertes à l'ancienne adresse sont renvoyées, sans voir le panel changer sous elles.
  rm -f "$acme_site" "${acme_site/available/enabled}"
  write_nginx
  systemctl restart nexus-api nexus-worker
  wait_for "l'API" nexus-api curl -fsS "http://127.0.0.1:$api_port/healthz"
  report_address running verify
  wait_for "$url" nginx panel_answers

  trap - EXIT INT TERM
  rm -rf "$kept"
  report_address 'done'
  echo
  echo "Nouvelle adresse du panel : $url"
  [[ -z $old_domain ]] || echo "Gardez le DNS de $old_domain vers cette machine : il renvoie vers la nouvelle adresse."
  echo "Tout le monde se reconnecte. La licence est liée à l'adresse : activez-la pour la nouvelle depuis le panel."
}

apply_address() {
  local request=$address_requests/address lines=()
  if [[ -f $request && ! -L $request ]]; then mapfile -t lines < <(timeout 5 head -c 600 "$request" | tr -d '\000'); fi
  rm -f "$request"
  domain=${lines[0]:-} acme_email=${lines[1]:-} url='' bind=''
  [[ -n $domain ]] || fail 'demande vide'
  change_address
}

### Réseau privé

setting_networks() { setting NEXUS_ALLOWED_NETWORKS "$node_config/engine.env" | tr ',' '\n' | sed '/^$/d'; }

change_private() {
  local networks octet
  [[ -f $units/nexus-engine.service ]] || fail 'aucun moteur Nexus sur cette machine'
  [[ $address =~ ^(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})(/([89]|[12][0-9]|3[0-2]))?$ ]] || fail 'précisez --address, par exemple 192.168.1.20 ou 10.0.0.0/24'
  for octet in "${BASH_REMATCH[@]:1:4}"; do ((octet <= 255)) || fail "adresse invalide : $address"; done
  networks=$(setting_networks | { grep -vxF -- "$address" || true; })
  if [[ $1 == allow ]]; then networks+=$'\n'$address
  elif [[ $networks == "$(setting_networks)" ]]; then fail "$address n'est pas autorisée"; fi
  networks=$(sed '/^$/d' <<< "$networks" | paste -sd, -)
  touch "$node_config/engine.env"
  sed -i '/^NEXUS_ALLOWED_NETWORKS=/d' "$node_config/engine.env"
  [[ -z $networks ]] || echo "NEXUS_ALLOWED_NETWORKS=$networks" >> "$node_config/engine.env"
  systemctl restart nexus-engine
  wait_for 'le moteur Nexus' nexus-engine curl -fsS --unix-socket /run/nexus/engine.sock http://engine/version
  echo "Adresses privées ouvertes aux serveurs de jeu : ${networks:-aucune}"
}

number_of() { local a b c d; IFS=. read -r a b c d <<< "$1"; echo $(((a << 24) + (b << 16) + (c << 8) + d)); }

network_allowed() {
  local network size
  while IFS=/ read -r network size; do
    (($(number_of "$1") >> (32 - ${size:-32}) != $(number_of "$network") >> (32 - ${size:-32}))) || return 0
  done < <(setting_networks)
  return 1
}

# Les bases déclarées sur le réseau privé ne répondent plus aux serveurs tant qu'elles ne sont pas autorisées.
warn_private_databases() {
  local host
  prepare_database
  while read -r host; do
    [[ $host =~ ^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.|100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.)[0-9.]+$ ]] || continue
    [[ $host != "$(setting NEXUS_NETWORK "$node_config/engine.env" | grep . || echo 10.213).0.1" ]] || continue
    network_allowed "$host" || echo "Base à autoriser : $host"
  done < <(sql -d nexus -c 'select distinct public_host from database_hosts')
}

### Domaines des sites

check_site_domain() {
  [[ -f $panel_config/panel.env ]] || fail 'aucun panel installé sans Docker sur cette machine'
  [[ $domain =~ ^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}$ ]] || fail 'précisez --domain, en minuscules, par exemple exemple.fr'
  [[ $domain != "$(setting NEXUS_DOMAIN "$panel_config/panel.env")" ]] || fail "$domain est l'adresse du panel"
  site=/etc/nginx/sites-available/nexus-site-$domain
}

write_site_nginx() {
  local certificate=/etc/letsencrypt/live/$domain
  local proxy="location / { proxy_pass http://127.0.0.1:$api_port; proxy_set_header Host \$host; proxy_set_header X-Forwarded-For \$remote_addr; }"
  local plain=$proxy
  [[ ! -f $certificate/fullchain.pem ]] || plain='location / { return 301 https://$host$request_uri; }'
  {
    printf 'server {\n  listen 80;\n  listen [::]:80;\n  server_name %s;\n  server_tokens off;\n  location /.well-known/acme-challenge/ { root %s; }\n  %s\n}\n' "$domain" "$panel_data/acme" "$plain"
    [[ ! -f $certificate/fullchain.pem ]] || printf 'server {\n  listen 443 ssl;\n  listen [::]:443 ssl;\n  server_name %s;\n  server_tokens off;\n  ssl_certificate %s/fullchain.pem;\n  ssl_certificate_key %s/privkey.pem;\n  ssl_protocols TLSv1.2 TLSv1.3;\n  %s\n}\n' "$domain" "$certificate" "$certificate" "$proxy"
  } > "$site"
  ln -sfn "$site" "/etc/nginx/sites-enabled/nexus-site-$domain"
  nginx -t -q || { rm -f "$site" "/etc/nginx/sites-enabled/nexus-site-$domain"; fail 'configuration nginx refusée'; }
  systemctl reload-or-restart nginx
}

add_domain() {
  local site
  check_site_domain
  ! grep -qx "$domain" <(old_domains) || fail "$domain est une ancienne adresse du panel : retirez-la d'abord avec drop-domain"
  write_site_nginx
  request_certificate
  write_site_nginx
  echo "https://$domain est prêt. Reliez-le au site depuis le panel : Mes sites → Adresse."
}

drop_domain() {
  local site
  local dropped=$domain
  check_site_domain
  rm -f "$site" "/etc/nginx/sites-enabled/nexus-site-$domain"
  if grep -qx "$dropped" <(old_domains); then
    set_setting NEXUS_OLD_DOMAINS "$(old_domains | { grep -vx "$dropped" || true; } | paste -sd, -)" "$panel_config/panel.env"
    domain=$(setting NEXUS_DOMAIN "$panel_config/panel.env") bind=$(setting NEXUS_BIND "$panel_config/panel.env") url=$(setting APP_URL "$panel_config/panel.env")
    write_nginx
  fi
  systemctl reload-or-restart nginx
  [[ ! -d /etc/letsencrypt/live/$dropped ]] || certbot delete --quiet --non-interactive --cert-name "$dropped"
  echo "$dropped n'est plus servi."
}

release=''
case $command in
  panel) install_panel ;;
  licence) install_licence ;;
  admin) create_admin ;;
  add-domain) add_domain ;;
  drop-domain) drop_domain ;;
  change-address) change_address ;;
  apply-address) apply_address ;;
  node) install_node ;;
  allow-private) change_private allow ;;
  block-private) change_private block ;;
  from-docker) from_docker ;;
  remove-panel) remove_panel ;;
  remove-node) remove_node ;;
  *) usage >&2; fail "commande inconnue : $command" ;;
esac
