#!/usr/bin/env bash
# Sert en HTTPS un site du créateur de sites sur son propre domaine, avec un certificat renouvelé tout seul.
set -euo pipefail
cd "$(dirname "$0")/.."

usage() {
  cat <<'TXT'
Usage : sudo ./install/domain.sh <domaine> [--remove]
  Avant : faites pointer le domaine vers cette machine, ports 80 et 443 ouverts.
  Après : reliez-le au site depuis le panel, « Mes sites », onglet Adresse.
TXT
}
fail() { echo "Erreur : $*" >&2; exit 1; }

domain='' remove=false
while (($#)); do
  case $1 in
    -h | --help) usage; exit ;;
    --remove) remove=true; shift ;;
    -*) usage >&2; fail "option inconnue : $1" ;;
    *) [[ -z $domain ]] || fail 'un seul domaine à la fois'; domain=${1,,}; shift ;;
  esac
done
[[ $domain =~ ^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}$ ]] || { usage >&2; fail 'domaine invalide'; }

if [[ -f /etc/nexus-panel/panel.env ]]; then
  if $remove; then exec ./install/native.sh drop-domain --domain "$domain"; fi
  exec ./install/native.sh add-domain --domain "$domain"
fi

[[ -f .env ]] || fail 'aucun panel installé dans ce dossier'
panel=$(sed -n 's/^NEXUS_DOMAIN=//p' .env)
[[ -n $panel ]] || fail "ce panel est installé sans HTTPS automatique : reliez le domaine dans votre propre proxy, en gardant l'en-tête Host"
[[ $domain != "$panel" ]] || fail "$domain est l'adresse du panel"

file=docker/sites/$domain.yml
if $remove; then
  rm -f "$file"
else
  cat > "$file" <<TXT
http:
  routers:
    site-${domain//./-}:
      rule: Host(\`$domain\`)
      entryPoints: [https]
      service: panel
      tls:
        certResolver: acme
TXT
fi
docker compose restart proxy
if $remove; then
  echo "$domain n'est plus servi."
else
  echo "https://$domain sera prêt dans une minute. Reliez-le au site depuis le panel : Mes sites → Adresse."
fi
