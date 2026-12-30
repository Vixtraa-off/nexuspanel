#!/usr/bin/env bash
# Installe, met à jour ou désinstalle Nexus Panel sur Ubuntu ou Debian :
#   curl -fsSL https://raw.githubusercontent.com/Vixtraa-off/nexuspanel/main/install.sh | sudo bash
# shellcheck disable=SC1091,SC1112
set -euo pipefail
export LC_ALL=C.UTF-8 GIT_TERMINAL_PROMPT=0

REPO=${NEXUS_REPO:-https://github.com/Vixtraa-off/nexuspanel.git}
DIR=${NEXUS_DIR:-/opt/nexus-panel}
TERMS=https://github.com/Vixtraa-off/nexuspanel/blob/main/LICENSE
CONFIG_DIR=/etc/nexus
DATA_DIR=/var/lib/nexus
PANEL_ENV=/etc/nexus-panel/panel.env
UNITS=/etc/systemd/system
LOG=/var/log/nexus-install.log
PORTS=25565-25600

RESET=$'\e[0m' BOLD=$'\e[1m' DIM=$'\e[38;5;245m' ACCENT=$'\e[38;5;141m'
GREEN=$'\e[38;5;78m' YELLOW=$'\e[38;5;221m' RED=$'\e[38;5;203m'

work='' step_pid='' panel_arguments=() node_arguments=() admin_password='' admin_name='' node_token='' mode=native private_databases=''

### Affichage

fail() { printf '\n  %s✖ %s%s\n\n' "$RED" "$*" "$RESET"; exit 1; }
cancel() { printf '\n  %sAnnulé, rien n’a été modifié.%s\n\n' "$DIM" "$RESET"; exit 0; }
warn() { printf '  %s! %s%s\n' "$YELLOW" "$*" "$RESET"; }
note() { printf '  %s%s%s\n' "$DIM" "$*" "$RESET"; }
title() { printf '\n  %s%s%s\n\n' "$BOLD$ACCENT" "$*" "$RESET"; }

cleanup() {
  [[ -z $step_pid ]] || kill -- "-$step_pid" 2> /dev/null || true
  [[ -z $work ]] || rm -rf "$work"
  printf '\e[?25h%s' "$RESET"
  stty sane < /dev/tty 2> /dev/null || true
}

banner() {
  local rows line shade colors=(63 99 105 141 147 183)
  read -r rows _ < <(stty size <&3)
  printf '\e[H\e[2J\n'
  if ((rows >= 36)); then
    shade=0
    while IFS= read -r line; do
      printf '  \e[38;5;%sm%s%s\n' "${colors[shade]}" "$line" "$RESET"
      shade=$((shade + 1))
    done << 'TXT'
███╗   ██╗███████╗██╗  ██╗██╗   ██╗███████╗
████╗  ██║██╔════╝╚██╗██╔╝██║   ██║██╔════╝
██╔██╗ ██║█████╗   ╚███╔╝ ██║   ██║███████╗
██║╚██╗██║██╔══╝   ██╔██╗ ██║   ██║╚════██║
██║ ╚████║███████╗██╔╝ ██╗╚██████╔╝███████║
╚═╝  ╚═══╝╚══════╝╚═╝  ╚═╝ ╚═════╝ ╚══════╝
TXT
    echo
  else
    printf '  %sNEXUS PANEL%s\n\n' "$BOLD$ACCENT" "$RESET"
  fi
}

### Saisie. Avec « curl | bash », l'entrée standard est le script lui-même : tout est lu sur le terminal (descripteur 3).

menu_reset() { groups=() labels=() hints=() enabled=(); }
menu_add() { groups+=("$1") labels+=("$2") hints+=("$3") enabled+=("${4:-true}"); }

menu_draw() {
  local index line padding
  drawn=0
  for index in "${!labels[@]}"; do
    if [[ -n ${groups[index]} ]]; then
      printf '\e[K\n  %s%s%s\e[K\n' "$DIM" "${groups[index]}" "$RESET"
      drawn=$((drawn + 2))
    fi
    padding=$((26 - ${#labels[index]}))
    printf -v line '%s%*s' "${labels[index]}" "$((padding > 1 ? padding : 1))" ''
    ((columns >= 78)) && line+="  ${hints[index]}"
    line=${line:0:columns-6}
    if ((index == selected)); then
      printf '  %s❯ %s%s%s\e[K\n' "$ACCENT" "$BOLD" "$line" "$RESET"
    elif ${enabled[index]}; then
      printf '    %s%s%s%s\e[K\n' "${line:0:28}" "$DIM" "${line:28}" "$RESET"
    else
      printf '    \e[38;5;239m%s%s\e[K\n' "$line" "$RESET"
    fi
    drawn=$((drawn + 1))
  done
  printf '\e[K\n  %s↑ ↓ choisir   Entrée valider   q annuler%s\e[K\n' "$DIM" "$RESET"
  drawn=$((drawn + 2))
}

# Affiche les entrées ajoutées par menu_add et place dans « selected » celle qui est validée.
menu_run() {
  local key rest drawn columns count=${#labels[@]} move
  selected=${1:-0}
  read -r _ columns < <(stty size <&3)
  ((columns > 20)) || columns=80
  stty -echo <&3
  printf '\e[?25l'
  while true; do
    menu_draw
    move=0
    IFS= read -rsn1 key <&3 || exit 1
    if [[ $key == $'\e' ]]; then
      rest=''
      IFS= read -rsn2 -t 0.1 rest <&3 || true
      key+=$rest
    fi
    case $key in
      $'\e[A' | $'\eOA' | k) move=-1 ;;
      $'\e[B' | $'\eOB' | j) move=1 ;;
      '') break ;;
      q | $'\e') stty echo <&3; printf '\e[?25h'; cancel ;;
    esac
    if ((move)); then
      selected=$(((selected + move + count) % count))
      while ! ${enabled[selected]}; do selected=$(((selected + move + count) % count)); done
    fi
    printf '\e[%dA' "$drawn"
  done
  stty echo <&3
  printf '\e[?25h\n'
}

confirm() {
  printf '  %s%s%s\n\n' "$BOLD" "$1" "$RESET"
  menu_reset
  menu_add '' 'Non' ''
  menu_add '' 'Oui' ''
  menu_run 0
  ((selected == 1))
}

ask() {
  local answer
  read -rp "  $ACCENT?$RESET $1${2:+ ${DIM}[$2]$RESET} : " answer <&3
  REPLY=${answer:-${2:-}}
}
ask_file() {
  while ask "$1"; [[ ! -f $REPLY || ! -r $REPLY ]]; do warn "Fichier introuvable : $REPLY"; done
  REPLY=$(realpath "$REPLY")
}

### Exécution

# Lance une étape avec un indicateur d'attente. Sa sortie n'est montrée, et conservée dans $LOG, qu'en cas d'échec.
run_step() {
  local label=$1 started=$SECONDS frames=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏) frame=0 code=0 columns last
  shift
  read -r _ columns < <(stty size <&3)
  ((columns > 20)) || columns=80
  step_output=$work/step.log
  set -m
  (set -e; "$@") < /dev/null > "$step_output" 2>&1 &
  step_pid=$!
  set +m
  stty -echo <&3
  printf '\e[?25l'
  while kill -0 "$step_pid" 2> /dev/null; do
    last=$(tail -n 1 "$step_output" 2> /dev/null | tr -d '\000-\037' || true)
    [[ $last != 'Mot de passe'* ]] || last=''
    printf '\r\e[K  %s%s%s %s %s%ds%s' "$ACCENT" "${frames[frame]}" "$RESET" "$label" "$DIM" "$((SECONDS - started))" "$RESET"
    ((columns - ${#label} - 16 < 12)) || printf '  %s%s%s' "$DIM" "${last:0:columns-${#label}-16}" "$RESET"
    frame=$(((frame + 1) % ${#frames[@]}))
    sleep 0.15
  done
  wait "$step_pid" || code=$?
  step_pid=''
  while IFS= read -rsn1 -t 0.01 _ <&3; do :; done
  stty echo <&3
  printf '\r\e[K\e[?25h'
  if ((code)); then
    install -m 0600 "$step_output" "$LOG"
    printf '  %s✖%s %s\n\n' "$RED" "$RESET" "$label"
    tail -n 25 "$step_output" | sed 's/^/    /'
    fail "Étape échouée. Journal complet : $LOG. Relancez la même commande avec le même choix pour reprendre."
  fi
  printf '  %s✔%s %s %s%ds%s\n' "$GREEN" "$RESET" "$label" "$DIM" "$((SECONDS - started))" "$RESET"
}

install_requirements() {
  export DEBIAN_FRONTEND=noninteractive
  apt-get -o DPkg::Lock::Timeout=300 update -qq
  apt-get -o DPkg::Lock::Timeout=300 install -y -qq ca-certificates curl git openssl
  [[ $mode == docker ]] || return 0
  if ! docker compose version > /dev/null 2>&1; then
    curl -fsSL https://get.docker.com -o "$work/get-docker.sh"
    sh "$work/get-docker.sh"
  fi
  if ! docker info > /dev/null 2>&1; then
    systemctl enable --now docker || true
    docker info
  fi
}

fetch_project() {
  if [[ -d $DIR/.git ]]; then
    git -C "$DIR" fetch --quiet "$REPO" main
    if git -C "$DIR" merge-base --is-ancestor HEAD FETCH_HEAD; then
      git -C "$DIR" merge --ff-only --quiet FETCH_HEAD
    elif [[ -d $DIR/apps ]]; then
      # Installation d'avant les versions compilées. Les fichiers modifiés sur place restent dans « git stash ».
      git -C "$DIR" -c user.name=nexus -c user.email=nexus@localhost stash --quiet
      git -C "$DIR" reset --hard --quiet FETCH_HEAD
    else
      echo "Le dossier $DIR a été modifié et ne suit plus les versions publiées"
      return 1
    fi
  elif [[ -e $DIR ]]; then
    echo "$DIR existe déjà et ne vient pas de cet installateur"
    return 1
  else
    git clone --quiet "$REPO" "$DIR"
  fi
}

prepare() {
  run_step "$([[ $mode == docker ]] && echo 'Prérequis et Docker' || echo 'Prérequis')" install_requirements
  run_step 'Téléchargement de Nexus Panel' fetch_project
  cd "$DIR"
}

### État de la machine

panel_containers() {
  docker ps "$@" --filter label=com.docker.compose.project=nexus --filter "label=com.docker.compose.project.working_dir=$DIR" 2> /dev/null || true
}
has_agent() { docker container inspect nexus-agent > /dev/null 2>&1; }

# Le moteur Nexus demande des bind mounts à correspondance d'identifiants (Linux 5.12) et cgroup v2.
native_ready() {
  local major minor
  IFS=. read -r major minor _ < <(uname -r)
  minor=${minor%%[!0-9]*}
  ((major > 5 || (major == 5 && minor >= 12))) && [[ -f /sys/fs/cgroup/cgroup.controllers && -d /run/systemd/system ]]
}

# absent, kept (désinstallé, données gardées), stopped ou running. « mode » suit l'installation en place, sinon le moteur Nexus.
read_state() {
  panel_state=absent node_state=absent
  if [[ -f $UNITS/nexus-api.service ]]; then
    panel_state=stopped
    ! systemctl is-active --quiet nexus-api || panel_state=running
  elif [[ -f $PANEL_ENV ]]; then panel_state=kept
  elif [[ -n $(panel_containers -q --filter label=com.docker.compose.service=api) ]]; then panel_state=running mode=docker
  elif [[ -n $(panel_containers -aq) ]]; then panel_state=stopped mode=docker
  elif [[ -f $DIR/.env ]]; then panel_state=kept mode=docker; fi
  if [[ -f $UNITS/nexus-agent.service ]]; then
    node_state=stopped
    ! systemctl is-active --quiet nexus-agent || node_state=running
  elif has_agent; then
    node_state=stopped mode=docker
    [[ $(docker container inspect --format '{{.State.Running}}' nexus-agent) != true ]] || node_state=running
  elif [[ -s $CONFIG_DIR/agent.token || -d $DATA_DIR/volumes ]]; then node_state=kept; fi
}
installed() { [[ $1 == running || $1 == stopped ]]; }
panel_config() { if [[ $mode == docker ]]; then echo "$DIR/.env"; else echo "$PANEL_ENV"; fi; }
panel_url() { sed -n 's/^APP_URL=//p' "$(panel_config)"; }

print_state() {
  local text
  case $2 in
    running) text="$GREEN●$RESET en marche" ;;
    stopped) text="$YELLOW●$RESET arrêté" ;;
    kept) text="$DIM○ désinstallé, données gardées$RESET" ;;
    *) text="$DIM○ non installé$RESET" ;;
  esac
  printf '  %-7s %s  %s%s%s\n' "$1" "$text" "$DIM" "$3" "$RESET"
}

### Questions

check_memory() {
  local available
  available=$(awk '/^(MemTotal|SwapTotal)/ {sum += $2} END {print int(sum / 1024)}' /proc/meminfo)
  ((available >= 900)) && return
  warn "Seulement $available Mo de mémoire (swap compris) : le panel risque d'en manquer."
  confirm 'Continuer quand même ?' || cancel
}

ask_admin() {
  while ask 'E-mail de l’administrateur'; [[ $REPLY != ?*@?*.?* ]]; do warn 'Adresse e-mail invalide'; done
  panel_arguments+=(--admin-email "$REPLY")
  while ask 'Identifiant de l’administrateur' admin; [[ ! $REPLY =~ ^[A-Za-z0-9_.-]{3,32}$ ]]; do warn 'De 3 à 32 lettres, chiffres, points ou tirets'; done
  admin_name=$REPLY
  panel_arguments+=(--admin-name "$REPLY")
}

# Remplit panel_arguments avec l'adresse choisie. Un panel Docker déjà sur un domaine occupe lui-même les ports.
ask_address() {
  local taken
  title "$1"
  menu_reset
  menu_add '' 'Avec un domaine' 'HTTPS automatique, conseillé'
  menu_add '' 'Avec l’adresse IP' 'sans chiffrement, pour un essai'
  menu_run 0
  if ((selected == 0)); then
    # Sans Docker, le panel passe par le nginx du système : celui-ci peut déjà occuper ces ports.
    taken=$(ss -Hltnp '( sport = :80 or sport = :443 )')
    if [[ $mode != docker ]]; then taken=$(grep -v '"nginx"' <<< "$taken" || true)
    elif [[ -f $(panel_config) ]] && grep -q '^NEXUS_DOMAIN=.' "$(panel_config)"; then taken=''; fi
    [[ -z $taken ]] || fail 'Le port 80 ou 443 est déjà utilisé par un autre programme (apache ?)'
    while true; do
      ask 'Domaine, par exemple panel.exemple.fr'
      if [[ ! $REPLY =~ ^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$ ]]; then warn 'Domaine invalide'
      elif ! getent ahosts "$REPLY" > /dev/null; then warn "$REPLY ne pointe vers aucune adresse : créez d'abord l'enregistrement DNS"
      else break; fi
    done
    panel_arguments+=(--domain "$REPLY")
    echo
    note 'Le certificat vient de Let’s Encrypt : https://letsencrypt.org/repository/'
    confirm 'Acceptez-vous ses conditions d’utilisation ?' || cancel
  else
    warn 'Tout circulera en clair, mots de passe compris : à réserver à un essai.'
    while ask 'Adresse IPv4 du serveur' "$(hostname -I | awk '{print $1}')"; [[ ! $REPLY =~ ^[0-9]+(\.[0-9]+){3}$ ]]; do warn 'Adresse IPv4 invalide'; done
    panel_arguments+=(--url "http://$REPLY:8080" --bind 0.0.0.0:8080)
  fi
}

ask_panel() {
  check_memory
  [[ -f $(panel_config) ]] && return
  ask_address 'Adresse du panel'
  ask_admin
}

ask_remote_node() {
  local kept=''
  [[ ! -s $CONFIG_DIR/agent.token ]] || kept=' (vide : garder l’actuel)'
  installed "$node_state" && return
  title 'Node relié à un panel distant'
  note 'Son jeton s’obtient dans le panel : Administration → Nodes → Ajouter.'
  while true; do
    read -rsp "  $ACCENT?$RESET Jeton du node, saisie invisible$kept : " node_token <&3
    echo
    ((${#node_token} >= 32)) && break
    [[ -z $node_token && -n $kept ]] && break
    warn 'Jeton invalide : copiez-le en entier'
  done
  [[ -f $CONFIG_DIR/tls.crt ]] && return
  echo
  menu_reset
  menu_add '' 'Certificat TLS' 'fichiers fullchain.pem et privkey.pem'
  menu_add '' 'VPN' 'l’agent n’écoute que sur l’adresse du VPN'
  menu_run 0
  if ((selected == 0)); then
    ask_file 'Chemin du fullchain.pem'
    node_arguments+=(--cert "$REPLY")
    ask_file 'Chemin du privkey.pem'
    node_arguments+=(--key "$REPLY")
  else
    while ask 'Adresse IP du VPN sur cette machine'; [[ ! " $(hostname -I) " == *" $REPLY "* || -z $REPLY ]]; do warn 'Cette machine ne porte pas cette adresse'; done
    node_arguments+=(--bind "$REPLY")
  fi
}

### Installation et mise à jour

database_port() { sed -n 's#^DATABASE_URL=.*:\([0-9]*\)/nexus$#\1#p' "$PANEL_ENV"; }
start_database() {
  if [[ $mode == docker ]]; then docker compose up -d --wait postgres; else systemctl start postgresql; fi
}
count_admins() {
  if [[ $mode == docker ]]; then
    docker compose exec -T postgres psql -U nexus -d nexus -tAc 'select count(*) from users'
  else
    runuser -u postgres -- psql --port "$(database_port)" -d nexus -tAc 'select count(*) from users'
  fi 2> /dev/null || echo 0
}
install_command() { if [[ $mode == docker ]]; then echo "./install/$1.sh"; else echo "./install/native.sh $1"; fi; }

install_panel() {
  local command
  read -ra command < <(install_command panel)
  if [[ -f $(panel_config) && ${#panel_arguments[@]} -eq 0 ]]; then
    run_step 'Démarrage de la base' start_database
    [[ $(count_admins) != 0 ]] || ask_admin
  fi
  run_step 'Panel : installation et démarrage' "${command[@]}" "${panel_arguments[@]}"
  admin_password=$(sed -n 's/^Mot de passe : //p' "$step_output")
}

install_local_node() {
  local host command
  read -ra command < <(install_command node)
  host=$(panel_url | sed -E 's#^https?://([^:/]+).*#\1#')
  run_step 'Node : installation et démarrage' "${command[@]}" --local --public-host "$host" --ports "$PORTS"
  private_databases=$(sed -n 's/^Base à autoriser : //p' "$step_output")
}

install_remote_node() {
  local command
  read -ra command < <(install_command node)
  [[ -z $node_token ]] || export NEXUS_AGENT_TOKEN=$node_token
  run_step 'Node : installation et démarrage' "${command[@]}" "${node_arguments[@]}"
}

leave_docker() {
  title 'Passer au moteur Nexus'
  note 'Le panel, sa base et les serveurs de jeu quittent Docker pour le moteur Nexus et des services du système.'
  warn 'Les serveurs de jeu seront arrêtés proprement, puis à relancer depuis le panel.'
  note 'Les conteneurs, images et volumes Docker actuels sont arrêtés mais conservés.'
  echo
  confirm 'Continuer ?' || cancel
  ! installed "$panel_state" || require_agreement
  prepare
  run_step 'Passage au moteur Nexus' ./install/native.sh from-docker
  mode=native
}

### Licence

has_licence() {
  local query="select 1 from settings where key = 'licence'" found=''
  [[ -f $(panel_config) ]] || return 1
  if [[ $mode == docker ]]; then
    found=$(docker compose --project-directory "$DIR" exec -T postgres psql -U nexus -d nexus -tAc "$query" 2> /dev/null) || true
  else
    found=$(runuser -u postgres -- psql --port "$(database_port)" -d nexus -tAc "$query" 2> /dev/null) || true
  fi
  [[ $found == 1 ]]
}

# Rien n'est téléchargé ni modifié avant cet accord.
require_agreement() {
  ! has_licence || return 0
  title 'Licence obligatoire'
  note 'Nexus Panel s’utilise avec une licence, liée à l’adresse du panel.'
  note 'Sans elle, le panel reste fermé. Les serveurs de jeu déjà lancés continuent de tourner.'
  note "Conditions : $TERMS"
  echo
  confirm 'Acceptez-vous ces conditions et l’obligation d’avoir une licence ?' || cancel
}

install_key() {
  if [[ $mode == docker ]]; then docker compose --project-directory "$DIR" exec -T api node dist/cli.js licence --key "$1"
  else "$DIR/install/native.sh" licence --key "$1"; fi < /dev/null 2>&1
}

# Attend la licence, activée depuis le panel ou collée ici. Quitter laisse le panel fermé.
activate_panel() {
  local key code answer
  title 'Dernière étape : la licence'
  note 'Le panel reste fermé tant qu’il n’a pas de licence.'
  printf '  Connectez-vous sur %s%s%s, puis « Activer avec la boutique ».\n' "$BOLD" "$(panel_url)" "$RESET"
  note 'Cette fenêtre se termine toute seule une fois la licence installée. Ctrl+C pour quitter.'
  trap 'printf "\n\n"; warn "Le panel est installé mais fermé : il s’ouvrira avec une licence."; echo; exit 0' INT
  echo
  printf '  %s?%s En attente. Vous avez déjà une clé ? Collez-la ici : ' "$ACCENT" "$RESET"
  while ! has_licence; do
    key='' code=0
    read -r -t 5 key <&3 || code=$?
    ((code <= 128)) || continue
    ((code == 0)) || return 0
    if [[ -z ${key//[[:space:]]/} ]]; then
      warn 'Aucune licence pour le moment.'
    elif answer=$(install_key "$key"); then
      continue
    else
      warn "$(tail -n 1 <<< "$answer" | sed -E 's/^([A-Za-z]*Error|Erreur)( : |: )//')"
    fi
    printf '  %s?%s Clé de licence : ' "$ACCENT" "$RESET"
  done
  printf '\r\e[K  %s✔%s Licence installée, le panel est ouvert.\n\n' "$GREEN" "$RESET"
}

update_all() {
  ! installed "$panel_state" || require_agreement
  prepare
  ! installed "$panel_state" || install_panel
  if installed "$node_state"; then
    if installed "$panel_state"; then install_local_node; else install_remote_node; fi
  fi
}

### Adresse

change_address() {
  local old
  [[ -x $DIR/install/address.sh ]] || fail 'Mettez d’abord le panel à jour, avec « Tout mettre à jour »'
  old=$(panel_url)
  ask_address 'Nouvelle adresse du panel'
  echo
  note 'Le panel est coupé quelques secondes. Les serveurs de jeu continuent de tourner.'
  note "En cas de problème, $old reste en place."
  note 'Ensuite, tout le monde se reconnecte et la licence est à activer pour la nouvelle adresse.'
  echo
  confirm 'Changer l’adresse maintenant ?' || cancel
  run_step 'Changement d’adresse' "$DIR/install/address.sh" "${panel_arguments[@]}"
  title '✔ Terminé'
  printf '  Panel   %s%s%s\n\n' "$BOLD" "$(panel_url)" "$RESET"
  note 'Licence : le panel la demande à la première connexion à cette adresse.'
  if [[ $(panel_url) == https:* ]]; then
    note 'Clés d’accès : chacun ajoute la sienne à nouveau, elles sont liées à l’adresse.'
    note "Google ou Discord : ajoutez chez eux $(panel_url)/api/v1/auth/oauth/google/callback (ou discord)."
  fi
  echo
}

### Désinstallation

# Répond « true » dans « purge » si les données doivent aussi disparaître.
ask_purge() {
  local item
  title "Désinstaller $1"
  shift
  menu_reset
  menu_add '' 'Garder les données' 'une réinstallation reprendra où vous en étiez'
  menu_add '' 'Tout effacer' 'définitif, sans retour possible'
  menu_run 0
  purge=false
  if ((selected == 0)); then
    confirm 'Désinstaller en gardant les données ?' || cancel
    return
  fi
  purge=true
  warn 'Seront effacés définitivement :'
  for item in "$@"; do printf '    • %s\n' "$item"; done
  echo
  ask "Tapez EFFACER pour confirmer"
  [[ $REPLY == EFFACER ]] || cancel
}

set_panel_losses() {
  panel_losses=('la base du panel : comptes, serveurs déclarés, réglages, journal d’audit')
  [[ ! -f ${PANEL_ENV%/*}/databases ]] || panel_losses+=('les bases MariaDB des serveurs de jeu')
  if [[ $mode == docker ]]; then panel_losses+=("le dossier $DIR, avec .env et les copies de la base (backups/)")
  else panel_losses+=("sa configuration (${PANEL_ENV%/*}) et les copies de la base (/var/backups/nexus)"); fi
}
node_losses=("tous les fichiers des serveurs de jeu et leurs sauvegardes locales ($DATA_DIR)" "le jeton et les certificats du node ($CONFIG_DIR)")

# L'agent part en premier : sinon il relancerait les serveurs comme après un plantage.
remove_node() {
  local servers
  ! has_agent || docker rm --force nexus-agent
  mapfile -t servers < <(docker ps -aq --filter label=nexus.server; docker ps -aq --filter label=nexus.installer)
  if ((${#servers[@]})); then
    docker stop --time 60 "${servers[@]}"
    docker rm --force "${servers[@]}"
  fi
  docker network rm nexus || true
  docker rmi nexus-agent || true
}
purge_node() {
  rm -rf "$DATA_DIR" "$CONFIG_DIR"
  local uid shell
  IFS=: read -r _ _ uid _ _ _ shell < <(getent passwd nexus) || return 0
  [[ $uid -ge 1000 || $shell != */nologin ]] || userdel nexus
}
remove_panel() {
  cd "$DIR"
  if $purge; then docker compose down --volumes --timeout 30; else docker compose down --timeout 30; fi
  docker rmi nexus-api nexus-web || true
}
purge_panel() {
  cd /
  [[ -f $DIR/install/panel.sh ]] || { echo "$DIR ne ressemble pas à Nexus Panel"; return 1; }
  rm -rf "$DIR"
}

remove_native() {
  [[ -x $DIR/install/native.sh ]] || { echo "$DIR/install/native.sh est introuvable"; return 1; }
  if $purge; then "$DIR/install/native.sh" "$1" --purge; else "$DIR/install/native.sh" "$1"; fi
}

uninstall_node() {
  if [[ $mode == native ]]; then
    run_step 'Arrêt des serveurs et retrait du node' remove_native remove-node
    return
  fi
  run_step 'Arrêt des serveurs et retrait du node' remove_node
  ! $purge || run_step 'Effacement des données du node' purge_node
}
uninstall_panel() {
  if [[ $mode == native ]]; then
    run_step 'Retrait du panel' remove_native remove-panel
    return
  fi
  run_step 'Retrait du panel' remove_panel
  ! $purge || run_step 'Effacement des données du panel' purge_panel
}

### Conclusion

summary() {
  local host
  title '✔ Terminé'
  if installed "$panel_state"; then
    printf '  Panel         %s%s%s\n' "$BOLD" "$(panel_url)" "$RESET"
    if [[ -n $admin_password ]]; then
      printf '  Identifiant   %s%s%s\n' "$BOLD" "$admin_name" "$RESET"
      printf '  Mot de passe  %s%s%s  %saffiché une seule fois%s\n' "$BOLD" "$admin_password" "$RESET" "$YELLOW" "$RESET"
    fi
    echo
    note "Gardez une copie de $(panel_config) ailleurs que sur ce serveur."
  fi
  [[ ! -f ${PANEL_ENV%/*}/databases ]] || note "Bases de données : $(panel_url)/sql"
  if [[ -n $private_databases ]]; then
    echo
    warn 'Le réseau privé est fermé aux serveurs de jeu. Pour leur rendre ces bases :'
    while read -r host; do note "sudo $DIR/install/native.sh allow-private --address $host"; done <<< "$private_databases"
  fi
  ! installed "$node_state" || note "Ports à ouvrir chez l'hébergeur : $PORTS par défaut, TCP et UDP."
  echo
}

main() {
  ((EUID == 0)) || fail 'Lancez ce script en root (sudo)'
  { exec 3< /dev/tty; } 2> /dev/null || fail 'Un terminal est nécessaire pour répondre aux questions'
  local distro action selected purge=false any=false both=false panel_known=false node_known=false
  local groups labels hints enabled panel_losses
  distro=$(. /etc/os-release 2> /dev/null && echo "$ID $PRETTY_NAME") || true
  [[ $distro == ubuntu* || $distro == debian* ]] || fail 'Ubuntu ou Debian est nécessaire'
  trap cleanup EXIT
  trap 'echo; exit 130' INT TERM
  umask 022
  work=$(mktemp -d)

  read_state
  if [[ $mode == native && $panel_state == absent && $node_state == absent ]] && ! native_ready; then
    mode=docker
    warn 'Ce système est trop ancien pour le moteur Nexus (Linux 5.12 et cgroup v2) : Docker sera utilisé.'
  fi
  set_panel_losses
  ! installed "$panel_state" && ! installed "$node_state" || any=true
  [[ $panel_state == absent ]] || panel_known=true
  [[ $node_state == absent ]] || node_known=true
  ! $panel_known || ! $node_known || both=true

  banner
  print_state Panel "$panel_state" "$($panel_known && panel_url)"
  print_state Node "$node_state" ''
  ! $any || printf '  %-7s %s\n' Moteur "$([[ $mode == docker ]] && echo Docker || echo 'Nexus, sans Docker')"
  note "${distro#* }"
  menu_reset
  menu_add 'INSTALLER' 'Panel et node' 'tout sur cette machine, base de données comprise'
  menu_add '' 'Panel' 'l’interface seule'
  menu_add '' 'Node' "$(installed "$panel_state" && echo 'relié au panel de cette machine' || echo 'relié à un panel distant')"
  menu_add 'METTRE À JOUR' 'Tout mettre à jour' 'panel et node, sans couper les serveurs de jeu' "$any"
  menu_add '' 'Quitter Docker' 'passer au moteur Nexus, serveurs arrêtés quelques minutes' "$($any && [[ $mode == docker ]] && native_ready && echo true || echo false)"
  menu_add '' 'Changer l’adresse du panel' 'passer sur un nom de domaine, ou en changer' "$(installed "$panel_state" && echo true || echo false)"
  menu_add 'DÉSINSTALLER' 'Désinstaller le node' 'agent et serveurs de jeu' "$node_known"
  menu_add '' 'Désinstaller le panel' 'interface et base' "$panel_known"
  menu_add '' 'Désinstaller les deux' 'tout Nexus Panel' "$both"
  menu_run "$($any && echo 3 || echo 0)"
  action=$selected

  case $action in
    0) require_agreement; ask_panel; echo; prepare; install_panel; install_local_node ;;
    1) require_agreement; ask_panel; echo; prepare; install_panel ;;
    2)
      if installed "$panel_state"; then
        require_agreement
        prepare
        install_panel
        install_local_node
      else
        ask_remote_node
        echo
        prepare
        install_remote_node
      fi ;;
    3) update_all ;;
    4) leave_docker ;;
    5) change_address; return ;;
    6) ask_purge 'le node' "${node_losses[@]}"; uninstall_node ;;
    7)
      ! installed "$node_state" || warn 'Le node restera en place, mais plus rien ne pourra le piloter sans panel.'
      ask_purge 'le panel' "${panel_losses[@]}"
      uninstall_panel ;;
    8) ask_purge 'le panel et le node' "${panel_losses[@]}" "${node_losses[@]}"; uninstall_node; uninstall_panel ;;
  esac

  read_state
  if ((action < 5)); then
    summary
    ! installed "$panel_state" || has_licence || activate_panel
  else
    title '✔ Désinstallé'
    $purge || note 'Données gardées : relancez cette commande pour réinstaller et reprendre.'
    if [[ $mode == docker ]]; then note 'Docker reste installé, au cas où autre chose l’utilise.'
    else note "PostgreSQL, MariaDB, Redis et nginx restent installés, au cas où autre chose les utilise. Le programme d’installation est dans $DIR."; fi
    echo
  fi
}

main
