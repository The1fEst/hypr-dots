#!/usr/bin/env bash
set -euo pipefail

REPO=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)
STATE=$HOME/.local/state/hypr-dots
REGISTRATION=${XDG_STATE_HOME:-$HOME/.local/state}/proscenio/dotfiles.toml
BACKUP=$STATE/backup/$(date +%Y%m%d-%H%M%S)
SHELL_PKGBUILD=https://raw.githubusercontent.com/The1fEst/proscenio/main/packaging/PKGBUILD
SHELL_PACKAGE=$HOME/.cache/proscenio/package
MAYIDO_REPOSITORY=https://github.com/The1fEst/mayido.git
MAYIDO_CHECKOUT=$HOME/.cache/mayido/source

MANAGED=(
  .config/fish/config.fish
  .config/fuzzel/fuzzel.ini
  .config/hypr/hyprland
  .config/hypr/hyprland.lua
  .config/hypr/hyprlock
  .config/hypr/hyprlock.conf
  .config/kitty
  .config/matugen
  .config/starship.toml
  .config/systemd/user/cliphist-image.service
  .config/systemd/user/cliphist-text.service
  .config/systemd/user/hypridle.service
  .config/systemd/user/hyprland-session.target
  .config/systemd/user/proscenio.service
  .config/systemd/user/wl-clip-persist.service
  .config/wlogout
  .config/xdg-desktop-portal/hyprland-portals.conf
  .local/bin/xdg-open
)

GENERATED=(
  .config/hypr/hyprland/colors.lua
  .config/hypr/hyprlock/colors.conf
)

SEEDED=(
  .config/darklyrc
  .config/dolphinrc
  .config/fontconfig/fonts.conf
  .config/hypr/custom
  .config/hypr/hypridle.conf
  .config/hypr/settings/hyprlock.conf
  .config/kdeglobals
  .local/state/dolphinstaterc
)

RETIRED_PATHS=(
  .config/code-flags.conf
  .config/systemd/user/hypr-dots-check.service
  .config/systemd/user/hypr-dots-check.timer
  .local/bin/hypr-dots-check
  .local/state/hypr-dots/installed
  .local/state/hypr-dots/notified
)

RETIRED_UNITS=(
  hypr-dots-check.timer
  ydotool.service
)

UNITS=(
  cliphist-image.service
  cliphist-text.service
  hypridle.service
  proscenio.service
  wl-clip-persist.service
)

usage() {
  echo "usage: $0 [all|packages|configs|system|shell|update|diff]"
  echo "  packages  paru, the proscenio and mayido packages and the hypr-dots meta package"
  echo "  configs   copies the configs in home/ into \$HOME, enables the session units and"
  echo "            registers this clone with the shell for updates"
  echo "  system    groups, services, default apps, GTK and Qt settings, fonts"
  echo "  shell     makes fish the login shell"
  echo "  update    rebuilds the meta package when the installed one is not the version"
  echo "            pkg/hypr-dots builds, then runs configs"
  echo "  diff      shows how the configs in \$HOME differ from home/"
}

install_paru() {
  command -v paru >/dev/null && return
  sudo pacman -S --needed --noconfirm base-devel git
  local build
  build=$(mktemp -d)
  git clone https://aur.archlinux.org/paru.git "$build"
  (cd "$build" && makepkg -si --noconfirm)
  rm -rf "$build"
}

install_depends() {
  local depends provides name missing
  local assumed=()
  mapfile -t depends < <(source "$1/PKGBUILD" && printf '%s\n' "${depends[@]}")
  mapfile -t provides < <(source "$1/PKGBUILD" && printf '%s\n' "${provides[@]}")
  for name in "${provides[@]}"; do
    if [[ -n $name ]]; then
      assumed+=(--assume-installed "$name")
    fi
  done
  mapfile -t missing < <(pacman -T "${depends[@]}")
  if ((${#missing[@]})); then
    paru -S --needed --noconfirm --asdeps "${assumed[@]}" "${missing[@]}"
  fi
}

build_pkgbuild() {
  (cd "$1" && makepkg -Acfsi --noconfirm)
}

fetch_shell_pkgbuild() {
  mkdir -p "$SHELL_PACKAGE"
  curl -fsSL -o "$SHELL_PACKAGE/PKGBUILD" "$SHELL_PKGBUILD"
}

fetch_mayido() {
  if [[ -d $MAYIDO_CHECKOUT/.git ]]; then
    git -C "$MAYIDO_CHECKOUT" pull --ff-only
  else
    mkdir -p "$(dirname "$MAYIDO_CHECKOUT")"
    git clone "$MAYIDO_REPOSITORY" "$MAYIDO_CHECKOUT"
  fi
}

install_mayido() {
  fetch_mayido
  install_depends "$MAYIDO_CHECKOUT/packaging/arch"
  build_pkgbuild "$MAYIDO_CHECKOUT/packaging/arch"
}

remove_fork_packages() {
  local old
  mapfile -t old < <(pacman -Qq | grep '^illogical-impulse-' || true)
  if ((${#old[@]})); then
    sudo pacman -Rdd --noconfirm "${old[@]}"
  fi
}

is_meta_package_outdated() {
  local installed wanted
  installed=$(pacman -Q hypr-dots 2>/dev/null | cut -d' ' -f2) || true
  wanted=$(source "$REPO/pkg/hypr-dots/PKGBUILD" && echo "${epoch:+$epoch:}$pkgver-$pkgrel")
  [[ $installed != "$wanted" ]]
}

update() {
  if is_meta_package_outdated; then
    if ! pacman -Q mayido >/dev/null 2>&1; then
      install_mayido
    fi
    install_depends "$REPO/pkg/hypr-dots"
    build_pkgbuild "$REPO/pkg/hypr-dots"
  fi
  configs
}

packages() {
  install_paru
  fetch_shell_pkgbuild
  install_depends "$SHELL_PACKAGE"
  build_pkgbuild "$SHELL_PACKAGE"
  install_mayido
  install_depends "$REPO/pkg/hypr-dots"
  remove_fork_packages
  build_pkgbuild "$REPO/pkg/hypr-dots"
}

generated_names() {
  local path=$1
  local entry
  for entry in "${GENERATED[@]}"; do
    if [[ $(dirname "$entry") == "$path" ]]; then
      basename "$entry"
    fi
  done
}

differs() {
  local path=$1
  local name
  local exclude=()
  while read -r name; do
    exclude+=(--exclude="$name")
  done < <(generated_names "$path")
  ! diff -rq "${exclude[@]}" "$REPO/home/$path" "$HOME/$path" >/dev/null 2>&1
}

unlink_into_copy() {
  local target=$1
  local resolved
  resolved=$(readlink -f "$target")
  rm "$target"
  if [[ -e $resolved ]]; then
    cp -a "$resolved" "$target"
  fi
}

back_up() {
  local path=$1
  mkdir -p "$(dirname "$BACKUP/$path")"
  cp -a "$HOME/$path" "$BACKUP/$path"
  echo "backed up ~/$path to $BACKUP/$path"
}

copy() {
  local path=$1
  local source=$REPO/home/$path
  local target=$HOME/$path
  mkdir -p "$(dirname "$target")"
  if [[ -L $target ]]; then
    unlink_into_copy "$target"
  fi
  if [[ -e $target ]]; then
    differs "$path" || return 0
    back_up "$path"
  fi
  if [[ -d $source ]]; then
    local name
    local exclude=()
    while read -r name; do
      exclude+=(--exclude="/$name")
    done < <(generated_names "$path")
    rsync -a --delete "${exclude[@]}" "$source/" "$target/"
  else
    cp "$source" "$target"
  fi
  echo "copied ~/$path"
  changed_count=$((changed_count + 1))
}

seed() {
  local path=$1
  local target=$HOME/$path
  if [[ -e $target ]]; then
    return
  fi
  mkdir -p "$(dirname "$target")"
  cp -r "$REPO/home/$path" "$target"
  echo "created ~/$path"
  changed_count=$((changed_count + 1))
}

enable_units() {
  local unit wanted
  for unit in "${UNITS[@]}"; do
    for wanted in "$HOME"/.config/systemd/user/*.wants/"$unit"; do
      if [[ -L $wanted ]]; then
        rm "$wanted"
      fi
    done
  done
  systemctl --user daemon-reload
  systemctl --user enable "${UNITS[@]}"
}

retire() {
  local path unit
  for unit in "${RETIRED_UNITS[@]}"; do
    if systemctl --user cat "$unit" >/dev/null 2>&1; then
      systemctl --user disable --now "$unit" >/dev/null 2>&1 || true
    fi
  done
  for path in "${RETIRED_PATHS[@]}"; do
    if [[ -e $HOME/$path || -L $HOME/$path ]]; then
      rm -f "$HOME/$path"
      echo "removed ~/$path"
    fi
  done
}

configs() {
  local path previous
  local changed_count=0
  previous=$(read_installed_commit)
  for path in "${MANAGED[@]}"; do
    copy "$path"
  done
  for path in "${SEEDED[@]}"; do
    seed "$path"
  done
  retire
  enable_units
  register_with_shell
  if pgrep -x Hyprland >/dev/null; then
    hyprctl reload >/dev/null || true
  fi
  if ((changed_count == 0)); then
    echo "configs already match the repository"
  fi
  report_commits "$previous"
}

read_installed_commit() {
  [[ -r $REGISTRATION ]] || return 0
  sed -n 's/^commit = "\(.*\)"$/\1/p' "$REGISTRATION"
}

report_commits() {
  local previous=$1
  local current
  current=$(git -C "$REPO" rev-parse HEAD 2>/dev/null) || return 0
  if [[ $previous == "$current" ]]; then
    echo "hypr-dots was already at $(git -C "$REPO" log -1 --format='%h %s')"
  elif git -C "$REPO" merge-base --is-ancestor "$previous" "$current" 2>/dev/null; then
    echo "installed hypr-dots commits:"
    git --no-pager -C "$REPO" log --format='  %h %s' "$previous..$current"
  elif [[ -n $previous ]]; then
    echo "hypr-dots is now at $(git -C "$REPO" log -1 --format='%h %s')," \
      "which does not follow the previously installed ${previous:0:7}"
  fi
  if [[ -n $(git -C "$REPO" status --porcelain -- home) ]]; then
    echo "$REPO has uncommitted changes under home/; configs follow the files as they are"
  fi
}

quote_toml_string() {
  local value=${1//\\/\\\\}
  printf '"%s"' "${value//\"/\\\"}"
}

register_with_shell() {
  local commit temporary_file
  commit=$(git -C "$REPO" rev-parse HEAD 2>/dev/null) || return 0
  mkdir -p "$(dirname "$REGISTRATION")"
  temporary_file=$(mktemp "$REGISTRATION.XXXXXX")
  {
    echo 'name = "hypr-dots"'
    echo "repository = $(quote_toml_string "$REPO")"
    echo "commit = $(quote_toml_string "$commit")"
    echo 'package = "pkg/hypr-dots"'
    echo 'install = ["./install.sh", "configs"]'
  } >"$temporary_file"
  mv "$temporary_file" "$REGISTRATION"
}

show_diff() {
  local path name
  for path in "${MANAGED[@]}"; do
    local exclude=()
    while read -r name; do
      exclude+=(--exclude="$name")
    done < <(generated_names "$path")
    diff -ru "${exclude[@]}" "$REPO/home/$path" "$HOME/$path" || true
  done
}

network_managed_elsewhere() {
  local service
  for service in systemd-networkd iwd connman netctl dhcpcd; do
    systemctl is-enabled --quiet "$service" 2>/dev/null && return 0
  done
  return 1
}

set_default_apps() {
  local mime
  gio mime inode/directory org.kde.dolphin.desktop
  for mime in x-scheme-handler/http x-scheme-handler/https text/html; do
    gio mime "$mime" brave-origin.desktop
  done
  gio mime x-scheme-handler/mailto org.mozilla.Thunderbird.desktop
  gio mime text/calendar org.gnome.Calendar.desktop
  gio mime text/plain dev.zed.Zed.desktop
  for mime in image/jpeg image/png image/gif image/webp image/tiff image/bmp; do
    gio mime "$mime" satty.desktop
  done
  for mime in video/mp4 video/x-matroska video/webm video/quicktime audio/mpeg audio/flac; do
    gio mime "$mime" vlc.desktop
  done
}

font_installed() {
  fc-list : family | tr ',' '\n' | grep -qx "$1"
}

install_google_sans() {
  font_installed "Google Sans" && return
  local url=https://raw.githubusercontent.com/google/fonts/main/ofl/googlesans
  local target=$HOME/.local/share/fonts/hypr-dots-google-sans
  local file
  mkdir -p "$target"
  for file in 'GoogleSans[GRAD,opsz,wght].ttf' 'GoogleSans-Italic[GRAD,opsz,wght].ttf' 'OFL.txt'; do
    curl -fgLo "$target/$file" "$url/$file"
  done
  fc-cache -f
}

install_google_sans_flex() {
  font_installed "Google Sans Flex" && return
  local target=$HOME/.local/share/fonts/hypr-dots-google-sans-flex
  git clone --depth 1 --recurse-submodules https://github.com/end-4/google-sans-flex "$target"
  rm -rf "$target/.git"
  fc-cache -f
}

system() {
  if ! getent group i2c >/dev/null; then
    sudo groupadd i2c
  fi
  sudo usermod -aG video,i2c "$(whoami)"
  echo i2c-dev | sudo tee /etc/modules-load.d/i2c-dev.conf >/dev/null
  sudo systemctl enable --now mayidod.service
  sudo systemctl enable --now bluetooth
  if network_managed_elsewhere; then
    echo "another network manager is enabled, leaving NetworkManager alone"
  else
    sudo systemctl enable --now NetworkManager
  fi
  set_default_apps
  gsettings set org.gnome.desktop.interface font-name 'Google Sans Medium 11 @opsz=11,wght=500'
  gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark'
  kwriteconfig6 --file kdeglobals --group KDE --key widgetStyle Darkly
  install_google_sans
  install_google_sans_flex
}

shell() {
  sudo chsh -s /usr/bin/fish "$(whoami)"
}

case ${1:-all} in
  all)
    packages
    configs
    system
    shell
    ;;
  packages | configs | system | shell | update)
    "$1"
    ;;
  diff)
    show_diff
    ;;
  *)
    usage
    exit 1
    ;;
esac
