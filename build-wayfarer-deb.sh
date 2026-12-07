#!/usr/bin/env bash
#
# build-wayfarer-deb.sh
# Compila o Wayfarer (gravador de tela GNOME/Wayland/PipeWire) e gera um
# pacote .deb para Debian 13 (trixie).
#
# Fonte: https://codeberg.org/stronnag/wayfarer
#
# Uso:
#   ./build-wayfarer-deb.sh                # compila o master
#   REF=v1.3.0 ./build-wayfarer-deb.sh     # compila uma tag/branch/commit
#   WORKDIR=/tmp/wf ./build-wayfarer-deb.sh
#   SKIP_DEPS=1 ./build-wayfarer-deb.sh    # nao roda apt-get
#   ALLOW_ROOT=1 ./build-wayfarer-deb.sh   # permite root (containers / CI)

set -euo pipefail

PKG_NAME="wayfarer"
REPO_URL="https://codeberg.org/stronnag/wayfarer.git"
REF="${REF:-master}"
WORKDIR="${WORKDIR:-$HOME/deb/wayfarer-deb-build}"
MAINTAINER="${MAINTAINER:-$(git config user.name 2>/dev/null || echo "${USER}") <$(git config user.email 2>/dev/null || echo "${USER}@localhost")>}"
SKIP_DEPS="${SKIP_DEPS:-0}"
ALLOW_ROOT="${ALLOW_ROOT:-0}" # use ALLOW_ROOT=1 em containers/CI

SRC_DIR="$WORKDIR/src"
BUILD_DIR="$WORKDIR/build"
STAGE_DIR="$WORKDIR/stage"

log() { printf '\n\033[1;34m==>\033[0m \033[1m%s\033[0m\n' "$*"; }
die() {
  printf '\033[1;31merro:\033[0m %s\n' "$*" >&2
  exit 1
}

# --- verificacoes ------------------------------------------------------------

SUDO=(sudo)
if [[ "$(id -u)" -eq 0 ]]; then
  [[ "$ALLOW_ROOT" == "1" ]] ||
    die "nao rode como root; o script usa sudo apenas para instalar dependencias (ou use ALLOW_ROOT=1 em containers)."
  SUDO=()
fi

if [[ -r /etc/os-release ]]; then
  # shellcheck disable=SC1091
  . /etc/os-release
  if [[ "${VERSION_CODENAME:-}" != "trixie" ]]; then
    echo "aviso: este script foi feito para Debian trixie (detectado: ${PRETTY_NAME:-desconhecido})." >&2
  fi
fi

# --- dependencias de build ---------------------------------------------------

BUILD_DEPS=(
  git
  ca-certificates
  file
  build-essential
  meson
  ninja-build
  pkg-config
  valac
  blueprint-compiler
  gettext
  desktop-file-utils
  libglib2.0-dev
  libgtk-4-dev
  libgstreamer1.0-dev
  libgstreamer-plugins-base1.0-dev
  libpulse-dev
  libportal-dev
  libportal-gtk4-dev
  libx11-dev
  libxrandr-dev
  libjson-glib-dev
  libgee-0.8-dev
  gir1.2-gtk-4.0
  dpkg-dev
  fakeroot
)

if [[ "$SKIP_DEPS" != "1" ]]; then
  log "Instalando dependencias de build"
  "${SUDO[@]}" apt-get update
  # Pacotes opcionais que podem nao existir: instala um a um sem abortar.
  for p in "${BUILD_DEPS[@]}"; do
    if apt-cache show "$p" >/dev/null 2>&1; then
      "${SUDO[@]}" apt-get install -y --no-install-recommends "$p"
    else
      echo "aviso: pacote '$p' nao encontrado no apt, ignorando." >&2
    fi
  done
fi

# --- codigo-fonte ------------------------------------------------------------

mkdir -p "$WORKDIR"

if [[ -d "$SRC_DIR/.git" ]]; then
  log "Atualizando fonte em $SRC_DIR"
  git -C "$SRC_DIR" fetch --tags --prune origin
else
  log "Clonando $REPO_URL"
  git clone "$REPO_URL" "$SRC_DIR"
fi

git -C "$SRC_DIR" checkout --force "$REF"
# Se REF for um branch, avanca para o ultimo commit remoto.
if git -C "$SRC_DIR" show-ref --verify --quiet "refs/remotes/origin/$REF"; then
  git -C "$SRC_DIR" reset --hard "origin/$REF"
fi

COMMIT="$(git -C "$SRC_DIR" rev-parse --short HEAD)"
LAST_TAG="$(git -C "$SRC_DIR" describe --tags --abbrev=0 2>/dev/null || true)"
LAST_TAG="${LAST_TAG#v}"
if ! [[ "$LAST_TAG" =~ ^[0-9] ]]; then
  LAST_TAG="0.0"
fi

# Se o checkout esta exatamente numa tag, usa a versao limpa.
if git -C "$SRC_DIR" describe --tags --exact-match >/dev/null 2>&1; then
  VERSION="$LAST_TAG-1"
else
  VERSION="${LAST_TAG}+git$(date +%Y%m%d).${COMMIT}-1"
fi

ARCH="$(dpkg --print-architecture)"
DEB_FILE="$WORKDIR/${PKG_NAME}_${VERSION}_${ARCH}.deb"

log "Versao do pacote: $VERSION ($ARCH)"

# --- compilacao --------------------------------------------------------------

log "Configurando com meson"
rm -rf "$BUILD_DIR" "$STAGE_DIR"
meson setup "$BUILD_DIR" "$SRC_DIR" \
  --buildtype=release \
  --prefix=/usr \
  --libdir=lib

log "Compilando"
ninja -C "$BUILD_DIR"

log "Instalando em diretorio temporario (DESTDIR)"
DESTDIR="$STAGE_DIR" ninja -C "$BUILD_DIR" install

# O cache compilado dos schemas e gerado pelos triggers do dpkg/glib no
# sistema de destino; nao deve ir dentro do pacote.
rm -f "$STAGE_DIR/usr/share/glib-2.0/schemas/gschemas.compiled"

# Remove binarios de simbolos para reduzir tamanho.
find "$STAGE_DIR" -type f -perm /111 -exec sh -c \
  'file -b "$1" | grep -q "^ELF" && strip --strip-unneeded "$1" 2>/dev/null || true' _ {} \;

# --- dependencias de runtime -------------------------------------------------

log "Calculando dependencias de runtime (dpkg-shlibdeps)"
SHLIBS_TMP="$WORKDIR/shlibs"
rm -rf "$SHLIBS_TMP"
mkdir -p "$SHLIBS_TMP/debian"
cat >"$SHLIBS_TMP/debian/control" <<EOF
Source: $PKG_NAME
Section: video
Priority: optional
Maintainer: $MAINTAINER

Package: $PKG_NAME
Architecture: any
Description: temporario
EOF

mapfile -t ELF_FILES < <(
  find "$STAGE_DIR" -type f -perm /111 -exec sh -c \
    'file -b "$1" | grep -q "^ELF" && echo "$1"' _ {} \;
)

AUTO_DEPS=""
if [[ ${#ELF_FILES[@]} -gt 0 ]]; then
  # shellcheck disable=SC2046
  AUTO_DEPS="$(cd "$SHLIBS_TMP" && dpkg-shlibdeps -O -e"${ELF_FILES[0]}" \
    $(printf -- '-e%s ' "${ELF_FILES[@]:1}") 2>/dev/null |
    sed -n 's/^shlibs:Depends=//p')"
fi

# Dependencias que o dpkg-shlibdeps nao enxerga (plugins em tempo de execucao).
RUNTIME_DEPS="xdg-desktop-portal, pipewire, gstreamer1.0-pipewire, gstreamer1.0-plugins-base, gstreamer1.0-plugins-good, gstreamer1.0-plugins-ugly, gstreamer1.0-plugins-bad, gstreamer1.0-libav, gstreamer1.0-pulseaudio, libglib2.0-bin, gsettings-desktop-schemas"

if [[ -n "$AUTO_DEPS" ]]; then
  DEPENDS="$AUTO_DEPS, $RUNTIME_DEPS"
else
  DEPENDS="$RUNTIME_DEPS"
fi

RECOMMENDS="wireplumber, xdg-desktop-portal-gnome | xdg-desktop-portal-wlr | xdg-desktop-portal-gtk"

# --- montagem do .deb --------------------------------------------------------

log "Montando pacote .deb"
mkdir -p "$STAGE_DIR/DEBIAN"

INSTALLED_SIZE="$(du -sk --exclude=DEBIAN "$STAGE_DIR" | cut -f1)"

cat >"$STAGE_DIR/DEBIAN/control" <<EOF
Package: $PKG_NAME
Version: $VERSION
Section: video
Priority: optional
Architecture: $ARCH
Maintainer: $MAINTAINER
Installed-Size: $INSTALLED_SIZE
Depends: $DEPENDS
Recommends: $RECOMMENDS
Homepage: https://codeberg.org/stronnag/wayfarer
Description: gravador de tela para GNOME / Wayland / PipeWire
 Wayfarer e um gravador de tela para GNOME (e outros ambientes), com
 suporte a Wayland via XDG Desktop Portal e PipeWire, e a Xorg (obsoleto).
 Grava em MKV, MP4 e WebM com audio Opus ou MP3, oferecendo os codecs de
 video (inclusive VAAPI) detectados no sistema.
EOF

# Copyright simples com referencia a licenca (GPL-3+).
DOC_DIR="$STAGE_DIR/usr/share/doc/$PKG_NAME"
mkdir -p "$DOC_DIR"
cat >"$DOC_DIR/copyright" <<EOF
Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/
Upstream-Name: wayfarer
Source: https://codeberg.org/stronnag/wayfarer

Files: *
Copyright: Jonathan Hudson
License: GPL-3+
 Este programa é software livre; veja a licença completa em: /usr/share/common-licenses/GPL-3
EOF

# Permissoes padrao Debian
find "$STAGE_DIR" -type d -exec chmod 0755 {} +
chmod 0644 "$STAGE_DIR/DEBIAN/control"

fakeroot dpkg-deb --build --root-owner-group "$STAGE_DIR" "$DEB_FILE"

# --- resultado ---------------------------------------------------------------

log "Pacote gerado: $DEB_FILE"
dpkg-deb --info "$DEB_FILE"
echo
echo "Para instalar:"
echo "  sudo apt install $DEB_FILE"
