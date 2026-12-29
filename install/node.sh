#!/usr/bin/env bash
# Installe ou met à jour l'agent, sous Docker, sur la machine qui exécutera les serveurs.
# Une installation sans Docker déjà en place est reconnue et confiée à native.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ ! -f /etc/nexus-panel/panel.env && ! -f /etc/systemd/system/nexus-agent.service ]] || exec ./install/native.sh node "$@"

usage() {
  cat <<'TXT'
Usage : sudo ./install/node.sh [options]
  --local                 node sur la machine du panel : déclaré tout seul, agent invisible du réseau
  --bind <ip>             adresse d'écoute de l'agent (défaut 0.0.0.0, ou celle déjà en place)
  --port <port>           port de l'agent (défaut 8443)
  --sftp-port <port>      accès SFTP aux fichiers des serveurs (défaut 2022, 0 pour le fermer)
  --cert <f> --key <f>    certificat et clé TLS (PEM). Sans eux, réservez l'agent à un réseau privé
  --data-dir <dossier>    données des serveurs (défaut /var/lib/nexus)
Avec --local uniquement :
  --name <nom>            nom du node (défaut local)
  --public-host <hôte>    adresse donnée aux joueurs (défaut : première IP de la machine)
  --memory <Mo> --disk <Mo>  capacité allouable (défaut : mesurée sur la machine et suivie)
  --ports <plage>         ports des serveurs (défaut 25565-25600)

Le jeton du node est demandé, ou lu dans NEXUS_AGENT_TOKEN. Une mise à jour garde le jeton en place.
TXT
}
fail() { echo "Erreur : $*" >&2; exit 1; }
source ./install/release.sh

is_local=false bind='' port='' sftp_port='' cert='' key='' data_dir=/var/lib/nexus
name=local public_host='' memory='' disk='' ports=25565-25600
while (($#)); do
  case $1 in
    -h | --help) usage; exit ;;
    --local) is_local=true; shift ;;
    --bind | --port | --sftp-port | --cert | --key | --data-dir | --name | --public-host | --memory | --disk | --ports)
      [[ -n ${2:-} ]] || fail "valeur manquante pour $1"
      option=${1#--}; printf -v "${option//-/_}" '%s' "$2"; shift 2 ;;
    *) usage >&2; fail "option inconnue : $1" ;;
  esac
done

((EUID == 0)) || fail 'lancez ce script avec sudo'
docker info >/dev/null 2>&1 || fail 'Docker est requis : https://docs.docker.com/engine/install/'
[[ $data_dir == /* ]] || fail '--data-dir doit être un chemin absolu'
[[ (-n $cert && -n $key) || (-z $cert && -z $key) ]] || fail '--cert et --key vont ensemble'

config_dir=${NEXUS_CONFIG_DIR:-/etc/nexus}
if ! id nexus >/dev/null 2>&1; then
  useradd --system --no-create-home --shell /usr/sbin/nologin nexus
fi
uid=$(id -u nexus) gid=$(id -g nexus)
install -d -m 0750 -o root -g "$gid" "$config_dir"
install -d -m 0750 -o "$uid" -g "$gid" "$data_dir"

write_token() {
  ((${#1} >= 32)) || fail 'jeton invalide : copiez-le en entier depuis le panel'
  install -m 0640 -o root -g "$gid" /dev/null "$config_dir/agent.token"
  printf '%s' "$1" > "$config_dir/agent.token"
}

fetch_release build
docker build --quiet --target agent --tag nexus-agent --file docker/Dockerfile . >/dev/null

if $is_local; then
  token=${NEXUS_AGENT_TOKEN:-$(cat "$config_dir/agent.token" 2> /dev/null || openssl rand -hex 32)}
  public_host=${public_host:-$(hostname -I | awk '{print $1}')}
  # Sans --memory ni --disk, le panel mesure la machine dès que l'agent se connecte.
  size=()
  [[ -z $memory$disk ]] || size=(--memory "$memory" --disk "$disk")
  # Déclare le node, ou lui rend son jeton si le panel le connaît déjà.
  NEXUS_AGENT_TOKEN=$token docker compose exec -T --env NEXUS_AGENT_TOKEN api node dist/cli.js create-node --name "$name" --url http://nexus-agent:8443 \
    --public-host "$public_host" "${size[@]}" --ports "$ports" || fail "le panel de cette machine ne répond pas, ou un autre node s'appelle déjà « $name »"
  write_token "$token"
elif [[ -n ${NEXUS_AGENT_TOKEN:-} ]]; then
  write_token "$NEXUS_AGENT_TOKEN"
elif [[ ! -s $config_dir/agent.token ]]; then
  [[ -t 0 ]] || fail 'précisez NEXUS_AGENT_TOKEN'
  read -rsp 'Jeton du node (affiché par le panel) : ' token; echo
  write_token "$token"
fi

if ! $is_local && docker container inspect nexus-agent > /dev/null 2>&1; then
  read -r current_port current_bind < <(docker container inspect --format \
    '{{with index .HostConfig.PortBindings "8443/tcp"}}{{(index . 0).HostPort}} {{(index . 0).HostIp}}{{end}}' nexus-agent) || true
  port=${port:-$current_port} bind=${bind:-$current_bind}
fi

current_sftp=$(docker container inspect --format '{{range .Config.Env}}{{println .}}{{end}}' nexus-agent 2> /dev/null | sed -n 's/^NEXUS_SFTP_PORT=//p' || true)
if [[ -z $sftp_port ]]; then
  sftp_port=${current_sftp:-2022}
  # Wings occupe souvent ce port : mieux vaut un node sans SFTP que pas de node.
  if [[ $sftp_port != 0 && $sftp_port != "$current_sftp" && -n $(ss -Hltn "sport = :$sftp_port") ]]; then
    echo "Port $sftp_port déjà pris : accès SFTP fermé. Choisissez-en un autre avec --sftp-port." >&2
    sftp_port=0
  fi
fi
[[ $sftp_port =~ ^[0-9]{1,5}$ ]] || fail '--sftp-port attend un numéro de port'

arguments=(-e "NEXUS_SFTP_PORT=$sftp_port")
((sftp_port == 0)) || arguments+=(--publish "$sftp_port:$sftp_port")
if [[ -n $cert ]]; then
  install -m 0640 -o root -g "$gid" "$cert" "$config_dir/tls.crt"
  install -m 0640 -o root -g "$gid" "$key" "$config_dir/tls.key"
fi
if [[ -f $config_dir/tls.crt ]]; then
  arguments+=(-e "NEXUS_TLS_CERT=$config_dir/tls.crt" -e "NEXUS_TLS_KEY=$config_dir/tls.key")
fi
if $is_local; then
  arguments+=(--network nexus-panel)
else
  arguments+=(--publish "${bind:-0.0.0.0}:${port:-8443}:8443")
fi

docker rm --force nexus-agent >/dev/null 2>&1 || true
docker run --detach --name nexus-agent --restart unless-stopped \
  --user "$uid:$gid" --group-add "$(stat -c %g /var/run/docker.sock)" \
  --read-only --tmpfs /tmp --cap-drop ALL --security-opt no-new-privileges \
  --volume /var/run/docker.sock:/var/run/docker.sock \
  --volume "$data_dir:$data_dir" --volume "$config_dir:$config_dir:ro" \
  -e "NEXUS_DATA_DIR=$data_dir" -e "NEXUS_AGENT_TOKEN_FILE=$config_dir/agent.token" -e "TZ=${TZ:-UTC}" \
  -e "NEXUS_COMMIT=$(git -c safe.directory='*' rev-parse HEAD 2> /dev/null || true)" \
  "${arguments[@]}" nexus-agent >/dev/null

for _ in {1..30}; do
  status=$(docker inspect --format '{{.State.Health.Status}}' nexus-agent)
  [[ $status == healthy ]] && break
  sleep 1
done
if [[ $status != healthy ]]; then
  docker logs --tail 20 nexus-agent >&2
  fail "l'agent ne démarre pas"
fi
echo "Agent prêt. Les conteneurs de jeu déjà lancés n'ont pas été interrompus."
