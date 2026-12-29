# shellcheck shell=bash
# Chargé par les scripts d'installation. L'empreinte attendue vient de release.env : une archive altérée ou incomplète est refusée.

# Télécharge la version compilée décrite par release.env, puis la déplie dans le dossier indiqué.
fetch_release() {
  local destination=$1 archive arch work
  local NEXUS_VERSION='' NEXUS_SHA256='' NEXUS_ARCHIVE_URL=''
  [[ -f release.env ]] || fail 'release.env est absent : installez depuis le dépôt public, pas depuis les sources'
  case $(uname -m) in
    x86_64) arch=x64 ;;
    aarch64) arch=arm64 ;;
    *) fail "architecture $(uname -m) non prise en charge" ;;
  esac
  # shellcheck disable=SC1091
  source ./release.env
  work=$(mktemp -d)
  archive=${NEXUS_ARCHIVE:-}
  if [[ -z $archive ]]; then
    archive=$work/nexus.tar.gz
    echo "→ Téléchargement de la version $NEXUS_VERSION"
    curl -fsSL --retry 3 "$NEXUS_ARCHIVE_URL" -o "$archive" || { rm -rf "$work"; fail "la version $NEXUS_VERSION est introuvable : $NEXUS_ARCHIVE_URL"; }
  fi
  echo "$NEXUS_SHA256  $archive" | sha256sum --check --status || { rm -rf "$work"; fail 'archive altérée ou incomplète, rien n’a été installé'; }
  rm -rf "$destination"
  mkdir -p "$destination"
  tar --extract --gzip --no-same-owner --file "$archive" --directory "$destination"
  rm -rf "$work"
  mv "$destination/nexus-cell-$arch" "$destination/nexus-cell"
  rm -f "$destination"/nexus-cell-*
  chmod -R u=rwX,go=rX "$destination"
}
