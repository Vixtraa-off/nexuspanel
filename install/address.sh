#!/usr/bin/env bash
# Change l'adresse du panel et reconfigure tout. En cas d'échec, l'adresse précédente est rétablie.
set -euo pipefail
export LC_ALL=C.UTF-8
cd "$(dirname "$0")/.."

usage() {
  cat <<'TXT'
Usage : sudo ./install/address.sh --domain <nom> [options]
        sudo ./install/address.sh --url <adresse> [--bind <ip:port>]

  --domain <nom>      HTTPS automatique : faites d'abord pointer le domaine ici, ports 80 et 443 ouverts
  --acme-email <e>    contact transmis à Let's Encrypt, facultatif
  --url <adresse>     retour à une adresse IP, ou domaine servi par votre propre proxy
  --bind <ip:port>    adresse d'écoute (inchangée par défaut)

  Avec --domain, le certificat vient de Let's Encrypt : cette option vaut acceptation de ses conditions.
  Une fois sur un domaine, l'ancienne adresse renvoie vers la nouvelle.
TXT
}
fail() { echo "Erreur : $*" >&2; exit 1; }
say() { echo "→ $*"; }
# shellcheck source=install/reach.sh
source ./install/reach.sh

arguments=("$@") domain='' acme_email='' url='' bind=''
while (($#)); do
  case $1 in
    -h | --help) usage; exit ;;
    --domain | --acme-email | --url | --bind)
      [[ -n ${2:-} ]] || fail "valeur manquante pour $1"
      name=${1#--}; printf -v "${name//-/_}" '%s' "$2"; shift 2 ;;
    *) usage >&2; fail "option inconnue : $1" ;;
  esac
done
[[ -n $domain || -n $url ]] || { usage >&2; exit 1; }
[[ ! -f /etc/nexus-panel/panel.env ]] || exec ./install/native.sh change-address "${arguments[@]}"

setting() { sed -n "s/^$1=//p" .env | head -n 1; }
{ [[ -f .env ]] && grep -q '^POSTGRES_PASSWORD=' .env; } || fail 'aucun panel installé dans ce dossier'
docker info > /dev/null 2>&1 || fail "Docker ne répond pas, ou ce compte n'y a pas accès"
exec 9< docker-compose.yml
flock --nonblock 9 || fail 'un changement est déjà en cours'

domain=${domain,,} url=${url,,}
url=${url%/}
old_url=$(setting APP_URL) old_domain=$(setting NEXUS_DOMAIN) old_bind=$(setting NEXUS_BIND)
bind=${bind:-${old_bind:-127.0.0.1:8080}}
[[ -z $domain || -z $url ]] || fail '--domain et --url ne vont pas ensemble'
check_bind "$bind"
if [[ -n $domain ]]; then check_domain_name "$domain"; url=https://$domain; else check_panel_url "$url"; fi
[[ $url != "$old_url" || $domain != "$old_domain" || $bind != "$old_bind" ]] || fail "$url est déjà l'adresse du panel"
[[ -z $acme_email ]] || check_email "$acme_email"

route=docker/sites/$domain.yml redirect=docker/sites/ancienne-adresse.yml
with_https=(-f docker-compose.yml -f docker/compose.https.yml)
kept=$(mktemp -d) probe='' switched=false routed=false proxied=false

restore() {
  trap - EXIT INT TERM
  set +e
  [[ -z $probe ]] || docker rm --force "$probe" > /dev/null
  ! $routed || rm -f "$route"
  if $switched; then
    say "Retour à l'adresse précédente"
    cp -p "$kept/env" .env
    if [[ -f $kept/redirect ]]; then cp -p "$kept/redirect" "$redirect"; else rm -f "$redirect"; fi
  fi
  if $proxied && [[ -z $old_domain ]]; then NEXUS_DOMAIN=$domain docker compose "${with_https[@]}" rm --stop --force proxy; fi
  if $switched; then docker compose up -d --force-recreate; elif $proxied && [[ -n $old_domain ]]; then docker compose restart proxy; fi
  rm -rf "$kept"
  exit 1
}
trap restore EXIT
trap 'exit 130' INT TERM

wait_until() {
  local label=$1 deadline=$((SECONDS + $2))
  shift 2
  until "$@" > /dev/null 2>&1; do
    ((SECONDS < deadline)) || fail "$label"
    sleep 2
  done
}
panel_answers() {
  if [[ -n $domain ]]; then curl -fsS --noproxy '*' --max-time 5 --resolve "$domain:443:127.0.0.1" "https://$domain/api/v1/branding"
  else curl -fsS --noproxy '*' --max-time 5 "http://${bind/#0.0.0.0:/127.0.0.1:}/api/v1/branding"; fi
}

if [[ -n $domain ]]; then
  say "Vérification de $domain"
  [[ ! -f $route ]] || fail "$domain sert déjà un site : retirez-le d'abord avec ./install/domain.sh $domain --remove"
  check_domain_resolves "$domain"
  if [[ -z $old_domain ]]; then
    [[ -z $(ss -Hltn '( sport = :80 or sport = :443 )') ]] || fail 'le port 80 ou 443 est déjà utilisé par un autre programme'
    token=$(openssl rand -hex 16)
    mkdir "$kept/web"
    echo "$token" > "$kept/web/$token"
    chmod -R a+rX "$kept"
    probe=$(docker run --rm --detach --publish 80:8080 --volume "$kept/web:/usr/share/nginx/html:ro" nexus-web)
    sleep 2
    check_domain_answers "$domain" "$token" "$token"
    docker rm --force "$probe" > /dev/null
    probe=''
    chmod 0700 "$kept"
  fi

  # Le certificat s'obtient pendant que le panel sert encore son adresse actuelle.
  say "Certificat de $domain"
  routed=true proxied=true
  cat > "$route" <<TXT
http:
  routers:
    futur-panel:
      rule: Host(\`$domain\`)
      entryPoints: [https]
      service: panel
      tls:
        certResolver: acme
TXT
  chmod 0644 "$route"
  NEXUS_DOMAIN=${old_domain:-$domain} ACME_EMAIL=${acme_email:-$(setting ACME_EMAIL)} docker compose "${with_https[@]}" up -d --force-recreate --no-deps proxy
  wait_until "Let's Encrypt n'a pas donné de certificat : le domaine pointe-t-il bien ici, port 80 ouvert ?" 120 panel_answers
fi

say "Passage à $url"
cp -p .env "$kept/env"
[[ ! -f $redirect ]] || cp -p "$redirect" "$kept/redirect"
switched=true
set_setting APP_URL "$url" .env
set_setting NEXUS_BIND "$bind" .env
if [[ -n $domain ]]; then
  rm -f "$route"
  routed=false
  set_setting COMPOSE_FILE docker-compose.yml:docker/compose.https.yml .env
  set_setting NEXUS_DOMAIN "$domain" .env
  [[ -z $acme_email ]] || set_setting ACME_EMAIL "$acme_email" .env
  # Une adresse IP publique renvoie vers le domaine. Une adresse locale ne sert à personne d'autre que cette machine.
  set_setting NEXUS_WEB_PORT "$([[ $bind == 127.* ]] && echo 8080 || echo 8081)" .env
  if [[ -n $old_domain && $old_domain != "$domain" ]]; then
    cat > "$redirect" <<TXT
http:
  routers:
    ancienne-adresse:
      rule: Host(\`$old_domain\`)
      entryPoints: [https]
      service: panel
      middlewares: [ancienne-adresse]
      tls:
        certResolver: acme
  middlewares:
    ancienne-adresse:
      redirectRegex:
        regex: ^https?://[^/]+(.*)
        replacement: $url\${1}
TXT
    chmod 0644 "$redirect"
  fi
  docker compose up -d --force-recreate proxy api worker web
else
  sed -i '/^\(COMPOSE_FILE\|NEXUS_DOMAIN\|NEXUS_WEB_PORT\)=/d' .env
  rm -f "$redirect"
  [[ -z $old_domain ]] || NEXUS_DOMAIN=$old_domain docker compose "${with_https[@]}" rm --stop --force proxy
  docker compose up -d --force-recreate api worker web
fi
wait_until "le panel ne répond pas sur $url" 120 panel_answers

trap - EXIT INT TERM
rm -rf "$kept"
echo
echo "Nouvelle adresse du panel : $url"
[[ -z $old_domain || -z $domain ]] || echo "Gardez le DNS de $old_domain vers cette machine : il renvoie vers la nouvelle adresse."
echo "Tout le monde se reconnecte. La licence est liée à l'adresse : activez-la pour la nouvelle depuis le panel."
