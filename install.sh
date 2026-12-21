#!/usr/bin/env bash
set -euo pipefail

REPO=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)
STATE=$HOME/.local/state/hypr-dots
INSTALLED_COMMIT=$STATE/installed-commit
CLONE_FILE=$STATE/clone
REGISTRATION=${XDG_STATE_HOME:-$HOME/.local/state}/proscenio/dotfiles.toml
BACKUP=$STATE/backup/$(date +%Y%m%d-%H%M%S)
SHELL_PKGBUILD=https://raw.githubusercontent.com/The1fEst/proscenio/main/packaging/PKGBUILD
SHELL_PACKAGE=$HOME/.cache/proscenio/package
MAYIDO_REPOSITORY=https://github.com/The1fEst/mayido.git
MAYIDO_CHECKOUT=$HOME/.cache/mayido/source
DISPLAY_MANAGER=/etc/systemd/system/display-manager.service

MANAGED=(
  .config/fish/config.fish
  .config/hypr/hyprland
  .config/hypr/hyprland.lua
  .config/hypr/hyprlock
  .config/hypr/hyprlock.conf
  .config/kitty
  .config/starship.toml
  .config/systemd/user/hypridle.service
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
  .local/share/dolphin/view_properties/global/.directory
  .local/share/kxmlgui5/dolphin/dolphinui.rc
  .local/state/dolphinstaterc
)

RETIRED_PATHS=(
  .config/code-flags.conf
  .config/systemd/user/cliphist-image.service
  .config/systemd/user/cliphist-text.service
  .config/systemd/user/hypr-dots-check.service
  .config/systemd/user/hypr-dots-check.timer
  .config/systemd/user/wl-clip-persist.service
  .local/bin/hypr-dots-check
  .local/state/hypr-dots/installed
  .local/state/hypr-dots/notified
)

RETIRED_UNITS=(
  cliphist-image.service
  cliphist-text.service
  hypr-dots-check.timer
  wl-clip-persist.service
  ydotool.service
)

UNITS=(
  hypridle.service
  oo7-daemon.service
)

usage() {
  echo "usage: $0 [all|packages|configs|system|shell|update|diff]"
  echo "  without arguments, in a terminal: asks what to install"
  echo "  all       packages, configs, system and shell, without questions"
  echo "  packages  paru, the proscenio and mayido packages and the hypr-dots meta package"
  echo "  configs   copies the configs in home/ into \$HOME, enables the session units"
  echo "  system    services, default apps, GTK and Qt settings, fonts"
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
  remove_google_sans_copies
  configs
}

install_shell() {
  install_paru
  fetch_shell_pkgbuild
  install_depends "$SHELL_PACKAGE"
  build_pkgbuild "$SHELL_PACKAGE"
}

packages() {
  install_paru
  if ! pacman -Q fEst-proscenio >/dev/null 2>&1; then
    install_shell
  fi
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
  local installed_units=()
  for unit in "${UNITS[@]}"; do
    for wanted in "$HOME"/.config/systemd/user/*.wants/"$unit"; do
      if [[ -L $wanted ]]; then
        rm "$wanted"
      fi
    done
  done
  systemctl --user daemon-reload
  for unit in "${UNITS[@]}"; do
    if systemctl --user cat "$unit" >/dev/null 2>&1; then
      installed_units+=("$unit")
    else
      echo "$unit is not installed, skipping it"
    fi
  done
  systemctl --user enable "${installed_units[@]}"
}

retire_user_unit_copy() {
  local unit=$1
  local path=.config/systemd/user/$unit
  [[ -e /usr/lib/systemd/user/$unit ]] || return 0
  if [[ -e $HOME/$path || -L $HOME/$path ]]; then
    [[ -L $HOME/$path ]] || back_up "$path"
    rm -f "$HOME/$path"
    echo "removed ~/$path"
  fi
  rm -f "$HOME/.config/systemd/user/hyprland-session.target.wants/$unit"
}

retire() {
  local path unit
  for unit in "${RETIRED_UNITS[@]}"; do
    if systemctl --user cat "$unit" >/dev/null 2>&1; then
      systemctl --user disable --now "$unit" >/dev/null 2>&1 || true
    fi
  done
  retire_user_unit_copy proscenio.service
  retire_user_unit_copy hyprland-session.target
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
  mkdir -p "$STATE"
  echo "$REPO" >"$CLONE_FILE"
  for path in "${MANAGED[@]}"; do
    copy "$path"
  done
  for path in "${SEEDED[@]}"; do
    seed "$path"
  done
  retire
  enable_units
  if pgrep -x Hyprland >/dev/null; then
    hyprctl reload >/dev/null || true
  fi
  if ((changed_count == 0)); then
    echo "configs already match the repository"
  fi
  report_commits "$previous"
  record_installed_commit
  remove_registration
}

read_installed_commit() {
  if [[ -r $INSTALLED_COMMIT ]]; then
    cat "$INSTALLED_COMMIT"
    return
  fi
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

record_installed_commit() {
  local commit
  commit=$(git -C "$REPO" rev-parse HEAD 2>/dev/null) || return 0
  mkdir -p "$STATE"
  echo "$commit" >"$INSTALLED_COMMIT"
}

remove_registration() {
  if grep -qxs 'name = "hypr-dots"' "$REGISTRATION"; then
    rm -f "$REGISTRATION"
  fi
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
  gio mime text/plain dev.zed.Zed.desktop
  for mime in image/jpeg image/png image/gif image/webp image/tiff image/bmp; do
    gio mime "$mime" satty.desktop
  done
  for mime in video/mp4 video/x-matroska video/webm video/quicktime audio/mpeg audio/flac; do
    gio mime "$mime" vlc.desktop
  done
}

remove_google_sans_copies() {
  local directory
  [ -d /usr/share/fonts/proscenio ] || return 0
  for directory in hypr-dots-google-sans hypr-dots-google-sans-flex; do
    [ -d "$HOME/.local/share/fonts/$directory" ] || continue
    rm -rf "$HOME/.local/share/fonts/$directory"
    fc-cache -f
  done
}

system() {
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
  remove_google_sans_copies
}

shell() {
  sudo chsh -s /usr/bin/fish "$(whoami)"
}

fail() {
  echo "$*" >&2
  exit 1
}

ask_choice() {
  local question=$1
  local default=$2
  local answer option
  shift 2
  while true; do
    read -rp "$question ($(IFS=/ && echo "$*")) [$default]: " answer || exit 1
    answer=${answer:-$default}
    for option in "$@"; do
      if [[ $answer == "$option" ]]; then
        echo "$answer"
        return
      fi
    done
    echo "Answer with one of: $*" >&2
  done
}

keep_sudo_authenticated() {
  sudo -v
  while sleep 60 && kill -0 $$ 2>/dev/null; do
    sudo -nv
  done &>/dev/null &
  trap "kill $! 2>/dev/null" EXIT
}

install_interactively() {
  local edition should_use_fish
  ((EUID)) || fail "run this as the user who gets the desktop, not as root"
  echo "dots is the shell with the hypr-dots configs and the apps they use, shell is the shell alone."
  edition=$(ask_choice "What to install" dots dots shell)
  should_use_fish=$(ask_choice "Make fish the login shell" yes yes no)

  echo
  if [[ $edition == dots ]]; then
    echo "Installs the shell, mayido, the hypr-dots package and its configs, and sets up the system."
    echo "Configs that differ are backed up under $STATE/backup."
  else
    echo "Installs the shell's package."
  fi
  echo "Fish as the login shell: $should_use_fish."
  [[ $(ask_choice "Continue" yes yes no) == yes ]] || exit 0

  keep_sudo_authenticated
  if [[ $edition == dots ]]; then
    packages
    configs
    system
  else
    install_shell
  fi
  if [[ $should_use_fish == yes ]]; then
    sudo pacman -S --needed --noconfirm fish
    shell
  fi
  if [[ -e $DISPLAY_MANAGER ]]; then
    echo "Done. Reboot to start the desktop."
  else
    echo "Done. No display manager is enabled. After a reboot, log in and run start-hyprland."
  fi
  echo "The login screen, the keyring and the brightness of monitors are set up in proscenio's"
  echo "Settings, System, Optional features."
}

case ${1:-} in
  '')
    if [[ ! -t 0 ]]; then
      usage
      exit 1
    fi
    install_interactively
    ;;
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
