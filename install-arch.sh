#!/usr/bin/env bash
set -euo pipefail

export HYPR_DOTS_URL=${HYPR_DOTS_URL:-https://github.com/The1fEst/hypr-dots.git}
export HYPR_DOTS_BRANCH=${HYPR_DOTS_BRANCH:-main}
OPTIONS=" $* "
INSTALLER=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/arch-installer

fail() {
  echo "$*" >&2
  exit 1
}

install_git() {
  [[ $OPTIONS != *" --dry-run "* && -d /run/archiso ]] || fail "git is needed to read $HYPR_DOTS_URL."
  systemctl start pacman-init.service &&
    pacman -Sy --needed --noconfirm git
}

download_installer() {
  local directory
  directory=$(mktemp -d) || return
  trap "rm -r '$directory'" EXIT
  if [[ $HYPR_DOTS_URL == https://github.com/* ]]; then
    curl -fsSL "${HYPR_DOTS_URL%.git}/archive/$HYPR_DOTS_BRANCH.tar.gz" |
      tar -xz -C "$directory" --strip-components=1 --wildcards '*/arch-installer' || return
  else
    command -v git >/dev/null || install_git || return
    git clone --quiet --depth 1 --branch "$HYPR_DOTS_BRANCH" "$HYPR_DOTS_URL" "$directory/repository" &&
      mv "$directory/repository/arch-installer" "$directory/" || return
  fi
  INSTALLER=$directory/arch-installer
}

if [[ ! -d $INSTALLER ]]; then
  download_installer || fail "The installer could not be read from branch $HYPR_DOTS_BRANCH of $HYPR_DOTS_URL."
fi

if [[ $OPTIONS == *" --help "* || $OPTIONS == *" --answers "* ]]; then
  bash "$INSTALLER/installation.sh" "$@"
else
  python3 -c 'import textual' 2>/dev/null ||
    fail "The menu needs python-textual, which the Arch Linux ISO has. --answers works without it."
  python3 -B "$INSTALLER/menu.py" "$@"
fi
