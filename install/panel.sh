#!/usr/bin/env bash
# Installe le panel sous Docker, ou le met à jour s'il est déjà installé (la base est sauvegardée avant).
# Une installation sans Docker déjà en place est reconnue et confiée à native.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ ! -f /etc/nexus-panel/panel.env ]] || exec ./install/native.sh panel "$@"

usage() {
  cat <<'TXT'
Usage : ./install/panel.sh [options]
  --domain <nom>        HTTPS automatique sur ce domaine (ports 80 et 443, DNS déjà en place)
  --acme-email <e>      contact transmis à Let's Encrypt, facultatif
  --url <adresse>       sans --domain : adresse d'accès, par exemple http://192.168.1.10:8080
  --bind <ip:port>      sans --domain : adresse d'écoute (défaut 127.0.0.1:8080)
  --admin-email <e>     adresse du premier administrateur (demandée sinon)
  --admin-name <nom>    identifiant du premier administrateur (défaut admin)
TXT
}
fail() { echo "Erreur : $*" >&2; exit 1; }
source ./install/release.sh

domain='' acme_email='' url='' bind='127.0.0.1:8080' admin_email='' admin_name=admin
while (($#)); do
  case $1 in
    -h | --help) usage; exit ;;
    --domain | --acme-email | --url | --bind | --admin-email | --admin-name)
      [[ -n ${2:-} ]] || fail "valeur manquante pour $1"
      name=${1#--}; printf -v "${name//-/_}" '%s' "$2"; shift 2 ;;
    *) usage >&2; fail "option inconnue : $1" ;;
  esac
done

command -v openssl >/dev/null || fail 'openssl est requis'
docker compose version >/dev/null 2>&1 || fail 'Docker et Docker Compose v2 sont requis : https://docs.docker.com/engine/install/'
docker info >/dev/null 2>&1 || fail "Docker ne répond pas, ou ce compte n'y a pas accès"

if [[ ! -f .env ]]; then
  [[ -z $domain || $domain =~ ^[A-Za-z0-9.-]+$ ]] || fail 'domaine invalide'
  if [[ -n $domain ]]; then url="https://$domain"; else url=${url:-http://$bind}; fi
  [[ $url =~ ^https?://[^[:space:]/]+$ ]] || fail "adresse invalide : $url"
  (
    umask 077
    {
      echo "APP_URL=$url"
      echo "APP_KEY=$(openssl rand -hex 32)"
      echo "POSTGRES_PASSWORD=$(openssl rand -hex 24)"
      echo "REDIS_PASSWORD=$(openssl rand -hex 24)"
      echo "NEXUS_BIND=$bind"
      if [[ -n $domain ]]; then
        echo 'COMPOSE_FILE=docker-compose.yml:docker/compose.https.yml'
        echo "NEXUS_DOMAIN=$domain"
        echo "ACME_EMAIL=$acme_email"
      fi
    } > .env
  )
  echo 'Configuration écrite dans .env. Gardez-en une copie : sans APP_KEY, les secrets de la base sont perdus.'
elif ! grep -q '^POSTGRES_PASSWORD=' .env; then
  fail 'le .env présent est celui du développement : installez la production dans une autre copie du projet'
elif [[ -n $domain$url ]]; then
  fail "déjà installé : modifiez l'adresse dans .env, puis relancez sans --domain ni --url"
fi

# La version installée est inscrite dans .env : le panel s'en sert pour signaler les mises à jour.
if commit=$(git -c safe.directory='*' rev-parse HEAD 2> /dev/null); then
  sed -i '/^NEXUS_COMMIT\(_DATE\)\?=/d' .env
  printf 'NEXUS_COMMIT=%s\nNEXUS_COMMIT_DATE=%s\n' "$commit" "$(git -c safe.directory='*' show -s --format=%cI HEAD)" >> .env
fi

fetch_release build
docker compose build
docker compose up -d --wait postgres
sql() { docker compose exec -T postgres psql -U nexus -d nexus -tAc "$1"; }

if [[ $(sql "select to_regclass('public.users') is not null") == t ]]; then
  mkdir -p backups
  dump="backups/nexus-$(date +%Y%m%d-%H%M%S).sql.gz"
  (umask 077; docker compose exec -T postgres pg_dump -U nexus nexus | gzip > "$dump")
  echo "Base sauvegardée : $dump"
fi
docker compose up -d

if [[ $(sql 'select count(*) from users') == 0 ]]; then
  if [[ -z $admin_email ]]; then
    [[ -t 0 ]] || fail 'précisez --admin-email'
    read -rp "Adresse e-mail de l'administrateur : " admin_email
  fi
  docker compose exec -T api node dist/cli.js create-admin --email "$admin_email" --username "$admin_name"
fi

echo
echo "Panel prêt : $(sed -n 's/^APP_URL=//p' .env)"
echo "Pour ajouter un node sur cette machine : cd $PWD && sudo ./install/node.sh --local"
