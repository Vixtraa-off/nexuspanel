# shellcheck shell=bash
# Chargé par les scripts qui changent l'adresse du panel : tout ce qui se vérifie avant de toucher à quoi que ce soit.

check_domain_name() {
  [[ $1 =~ ^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]([a-z0-9-]*[a-z0-9])$ && ${#1} -le 253 ]] || fail 'nom de domaine invalide : écrivez-le seul, par exemple panel.exemple.fr'
}

check_panel_url() {
  [[ $1 =~ ^https?://([a-z0-9]([a-z0-9.-]*[a-z0-9])?|\[[0-9a-f:]+\])(:[0-9]{1,5})?$ ]] || fail 'adresse invalide : attendu http://203.0.113.10:8080 ou https://panel.exemple.fr'
}

check_bind() {
  [[ $1 =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3}):([0-9]{1,5})$ ]] || fail "adresse d'écoute invalide : $1"
  ((BASH_REMATCH[1] <= 255 && BASH_REMATCH[2] <= 255 && BASH_REMATCH[3] <= 255 && BASH_REMATCH[4] <= 255 && 10#${BASH_REMATCH[5]} >= 1 && 10#${BASH_REMATCH[5]} <= 65535)) || fail "adresse d'écoute invalide : $1"
}

check_email() {
  [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9._%+-]*@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]] || fail 'adresse e-mail invalide'
}

check_domain_resolves() {
  getent ahosts "$1" > /dev/null || fail "$1 ne pointe vers aucune adresse : créez d'abord l'enregistrement DNS, puis patientez quelques minutes"
}

# Demande à $1, depuis Internet si possible, le fichier $2 qui doit contenir $3.
# Certaines machines ne peuvent pas se joindre par leur propre adresse publique : seule une mauvaise réponse est un refus.
check_domain_answers() {
  local answer code=0
  answer=$(curl -sSL --noproxy '*' --proto '=http,https' --insecure --max-redirs 5 --max-time 15 --max-filesize 4096 "http://$1/$2" 2>&1) || code=$?
  [[ $answer != "$3" ]] || return 0
  case $code in
    0 | 22 | 47 | 63) fail "$1 répond, mais ce n'est pas cette machine : corrigez l'enregistrement DNS, et coupez le proxy Cloudflare le temps du changement" ;;
    *) echo "→ $1 ne se joint pas depuis cette machine, Let's Encrypt tranchera" ;;
  esac
}

set_setting() {
  local file=$3 rest
  rest=$(grep -v "^$1=" "$file" || true)
  (umask 077; printf '%s\n%s=%s\n' "$rest" "$1" "$2" > "$file.new")
  chown --reference="$file" "$file.new"
  chmod --reference="$file" "$file.new"
  mv "$file.new" "$file"
}
