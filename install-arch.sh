#!/usr/bin/env bash
set -euo pipefail

REPOSITORY_URL=${HYPR_DOTS_URL:-https://github.com/The1fEst/hypr-dots.git}
REPOSITORY_BRANCH=${HYPR_DOTS_BRANCH:-main}
TARGET=/mnt
MAPPING=cryptroot
LOG=/var/log/install-arch.log
TABLE_BACKUP=/run/install-arch-partition-table.dump
EFI_VARIABLES=/sys/firmware/efi/efivars
NETWORK_CHECK_URL=http://ping.archlinux.org/nm-check.txt
GIB=$((1024 * 1024 * 1024))
MIB=$((1024 * 1024))
MIN_SYSTEM_GIB=30
ESP_TYPE=c12a7328-f81f-11d2-ba4b-00a0c93ec93b
LUKS_TYPE=ca7d7ccb-63ed-4c53-861c-1742536059cc
TEMPORARY_SUDO_RULE=/etc/sudoers.d/zz-install-arch
KERNEL_IMAGE=/efi/EFI/Linux/arch-linux.efi
BOOT_LOADER=/usr/lib/systemd/boot/efi/systemd-bootx64.efi
MOUNT_OPTIONS=noatime,compress=zstd
XKB_LAYOUTS=/usr/share/X11/xkb/rules/base.lst
VIDEO_DRIVERS=(amd intel nvidia nouveau virtual)
PACKAGE_ACCOUNTS=(avahi geoclue git i2c nvidia-persistenced pcscd sddm seat)

STEP=
HAS_TPM=0
HAS_NEW_PARTITIONS=0
ESP_UUID=
NOTES=()

fail() {
  echo "$*" >&2
  exit 1
}

start_step() {
  STEP=$1
  printf '\n==> %s\n' "$STEP"
}

ask() {
  local -n answer_reference=$1
  local question=$2
  local default=$3
  local validator=$4
  while true; do
    printf '%s%s: ' "$question" "${default:+ [$default]}"
    IFS= read -r answer_reference || [[ -n $answer_reference ]] || fail "There is no more input."
    answer_reference=${answer_reference:-$default}
    if "$validator" "$answer_reference"; then
      return
    fi
  done
}

ask_password() {
  local -n password_reference=$1
  local question=$2
  local default=${3:-}
  local password_confirmation
  while true; do
    printf '%s: ' "$question"
    IFS= read -rs password_reference || fail "There is no more input."
    echo
    if [[ -z $password_reference ]]; then
      password_reference=$default
      [[ -z $password_reference ]] || return 0
      echo "The password cannot be empty."
      continue
    fi
    printf 'The same password again: '
    IFS= read -rs password_confirmation || fail "There is no more input."
    echo
    if [[ $password_reference == "$password_confirmation" ]]; then
      return
    fi
    echo "The two passwords differ."
  done
}

reject() {
  echo "$*"
  return 1
}

is_keymap() {
  localectl list-keymaps | grep -xF -- "$1" >/dev/null ||
    reject "There is no such layout, localectl list-keymaps lists them."
}

is_desktop_layout() {
  local layouts variants
  local hint="Name an XKB layout and, if it has one, the variant, such as: us colemak. Two layouts: us,ru"
  [[ $1 =~ ^[a-z]+(,[a-z]+)*( [A-Za-z0-9_,-]+)?$ ]] || reject "$hint" || return
  [[ -e $XKB_LAYOUTS ]] || return 0
  read -r layouts variants <<<"$1"
  awk -v layouts="$layouts" -v variants="$variants" '
    /^!/ { section = $2; next }
    section == "layout" { known[$1] = 1 }
    section == "variant" { known[$2 $1] = 1 }
    END {
      count = split(layouts, layout, ",")
      split(variants, variant, ",")
      for (i = 1; i <= count; i++) {
        if (!(layout[i] in known)) exit 1
        if (variant[i] != "" && !(layout[i] ":" variant[i] in known)) exit 1
      }
    }
  ' "$XKB_LAYOUTS" || reject "$hint"
}

is_locale() {
  grep -xF -- "$1 UTF-8" /usr/share/i18n/SUPPORTED >/dev/null ||
    reject "Name a UTF-8 locale from /usr/share/i18n/SUPPORTED, such as de_DE.UTF-8."
}

is_time_zone() {
  timedatectl list-timezones | grep -xF -- "$1" >/dev/null ||
    reject "Name a zone such as Europe/Berlin, timedatectl list-timezones lists them."
}

is_host_name() {
  [[ $1 =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] ||
    reject "Use up to 63 lowercase letters, digits and inner hyphens."
}

is_user_name() {
  [[ $1 =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] ||
    reject "Use up to 32 lowercase letters, digits, hyphens and underscores, not starting with a digit or a hyphen." || return
  if getent passwd "$1" >/dev/null || getent group "$1" >/dev/null ||
    [[ " ${PACKAGE_ACCOUNTS[*]} " == *" $1 "* ]]; then
    reject "The system uses that name itself."
  fi
}

is_yes_or_no() {
  [[ $1 == yes || $1 == no ]] || reject "Answer yes or no."
}

is_login_mode() {
  [[ $1 == automatic || $1 == password ]] || reject "Answer automatic or password."
}

is_disk_space() {
  [[ $1 == whole || $1 == free ]] || reject "Answer whole or free."
}

is_disk_name() {
  local disk
  for disk in "${DISKS[@]}"; do
    if [[ ${1#/dev/} == "$disk" ]]; then
      return
    fi
  done
  reject "Name one of: ${DISKS[*]}"
}

is_swap_size() {
  [[ $1 =~ ^(0|[1-9][0-9]{0,4})$ ]] && (($1 <= MAX_SWAP_GIB)) ||
    reject "Use a whole number from 0 to $MAX_SWAP_GIB."
}

is_video_driver_list() {
  local driver
  local drivers
  read -ra drivers <<<"$1"
  ((${#drivers[@]})) || reject "Name at least one of: ${VIDEO_DRIVERS[*]}" || return
  for driver in "${drivers[@]}"; do
    [[ " ${VIDEO_DRIVERS[*]} " == *" $driver "* ]] ||
      reject "Name one or more of these, separated by spaces: ${VIDEO_DRIVERS[*]}" || return
  done
  [[ " $1 " != *" nvidia "* || " $1 " != *" nouveau "* ]] ||
    reject "Name nvidia or nouveau, the nvidia driver blocks nouveau."
}

is_last_recovery_group() {
  [[ $1 == "${RECOVERY_KEY##*-}" ]] || reject "That is not the last group of the key."
}

is_disk_confirmation() {
  [[ $1 == "$DISK_NAME" ]] || reject "Type $DISK_NAME to erase it, or press Ctrl+C to stop."
}

has_repository_branch() {
  [[ $REPOSITORY_URL == http* ]] || return 0
  curl -fsSL --max-time 20 "$REPOSITORY_URL/info/refs?service=git-upload-pack" | tr '\0' '\n' |
    grep -ao 'refs/heads/.*' | grep -xF "refs/heads/$REPOSITORY_BRANCH" >/dev/null
}

is_clock_close_to_server() {
  local server_date clock_offset
  server_date=$(curl -fsSI --max-time 20 "$NETWORK_CHECK_URL" | tr -d '\r' | sed -n 's/^[Dd]ate: //p') || return
  clock_offset=$(($(date +%s) - $(date -d "${server_date:-1970-01-01}" +%s)))
  ((clock_offset > -300 && clock_offset < 300))
}

check_live_system() {
  local attempt
  ((EUID == 0)) || fail "Run this as root."
  [[ -d /run/archiso ]] || fail "Run this from the Arch Linux ISO, it does not touch an installed system."
  [[ -d $EFI_VARIABLES && $(</sys/firmware/efi/fw_platform_size) == 64 ]] ||
    fail "Start the ISO in 64-bit UEFI mode, this machine started it another way."
  if mountpoint -q "$TARGET" || [[ -e /dev/mapper/$MAPPING ]]; then
    fail "$TARGET or /dev/mapper/$MAPPING is in use. Unmount and close it, or restart the ISO."
  fi
  curl -fsS --noproxy '*' --max-time 20 -o /dev/null "$NETWORK_CHECK_URL" ||
    fail "There is no network, or only one behind a proxy. For Wi-Fi run: iwctl station wlan0 connect <network>"
  echo "Waiting for the clock to synchronize."
  for attempt in {1..60}; do
    if [[ $(timedatectl show --property=NTPSynchronized --value) == yes ]]; then
      break
    fi
    sleep 1
  done
  is_clock_close_to_server ||
    fail "The clock is wrong after $attempt seconds of waiting for it to synchronize. Set it in UTC with:" \
      "timedatectl set-ntp false && timedatectl set-time 'YYYY-MM-DD HH:MM:SS'"
  has_repository_branch || fail "No branch $REPOSITORY_BRANCH could be read from $REPOSITORY_URL."
}

is_disk_in_use() {
  lsblk -nro MOUNTPOINTS "$1" | grep . >/dev/null ||
    lsblk -nro FSTYPE "$1" | grep -x iso9660 >/dev/null ||
    lsblk -nro TYPE "$1" | grep -vxE 'disk|part' >/dev/null
}

find_disks() {
  local name type is_read_only
  while read -r name type is_read_only; do
    if [[ $type != disk || $is_read_only != 0 || $name =~ ^(zram|ram|fd) ]]; then
      continue
    fi
    if (($(blockdev --getsize64 "/dev/$name") < (MIN_SYSTEM_GIB + 1) * GIB)) || is_disk_in_use "/dev/$name"; then
      continue
    fi
    echo "$name"
  done < <(lsblk -dnro NAME,TYPE,RO)
}

find_largest_gap() {
  awk -v mib="$MIB" '
    /^first-lba:/ { candidates[0] = $2 }
    /^last-lba:/ { disk_end = $2 + 1 }
    /^sector-size:/ { alignment = mib / $2 }
    / : start=/ {
      count++
      match($0, / : start= *[0-9]+, size= *[0-9]+/)
      split(substr($0, RSTART, RLENGTH), fields, /[=,]/)
      starts[count] = fields[2] + 0
      candidates[count] = fields[2] + fields[4]
    }
    END {
      for (i = 0; i <= count; i++) {
        gap_start = int((candidates[i] + alignment - 1) / alignment) * alignment
        gap_end = disk_end
        for (j = 1; j <= count; j++) {
          if (starts[j] >= candidates[i] && starts[j] < gap_end) gap_end = starts[j]
          if (starts[j] < candidates[i] && candidates[j] > candidates[i]) gap_end = 0
        }
        gap_size = int(gap_end / alignment) * alignment - gap_start
        if (gap_size > largest_size) {
          largest_size = gap_size
          largest_start = gap_start
        }
      }
      print largest_start + 0, largest_size + 0
    }
  '
}

has_only_new_partitions() {
  local original_table=$1
  local new_table=$2
  local new_lines
  [[ -z $(comm -23 <(sort <<<"$original_table") <(sort <<<"$new_table")) ]] || return
  new_lines=$(comm -13 <(sort <<<"$original_table") <(sort <<<"$new_table"))
  [[ $(wc -l <<<"$new_lines") == 2 ]] &&
    grep -i "uuid=$ESP_UUID," <<<"$new_lines" >/dev/null &&
    grep -i "uuid=$ROOT_UUID," <<<"$new_lines" >/dev/null
}

detect_video_drivers() {
  local class id vendor
  local -A drivers=()
  while read -r _ class id _; do
    [[ $class == 03* ]] || continue
    vendor=${id%:*}
    case $vendor in
      1002) drivers[amd]=1 ;;
      8086) drivers[intel]=1 ;;
      10de)
        # nvidia-open drives Turing and newer, whose device IDs start at 1e00.
        if ((16#${id#*:} >= 16#1e00)); then
          drivers[nvidia]=1
        else
          drivers[nouveau]=1
        fi
        ;;
    esac
  done
  if [[ -n ${drivers[nvidia]:-} ]]; then
    unset 'drivers[nouveau]'
  fi
  if ((${#drivers[@]})); then
    echo "${!drivers[@]}"
  else
    echo virtual
  fi
}

find_desktop_layout() {
  local layout variant
  read -r layout variant < <(awk -v keymap="$1" '$1 == keymap { print $2, $4; exit }' \
    /usr/share/systemd/kbd-model-map) || return 0
  variant=${variant:--}
  case "$layout $variant" in
    "il -" | "rs -" | "tj -") layout+=,us ;;
  esac
  # All of these but cz have no Latin letters, and the password is typed in the first layout.
  if [[ $layout == *,us && $layout != cz,us ]]; then
    layout=us,${layout%,us}
  fi
  echo "$layout ${variant/#-/}"
}

is_in_setup_mode() {
  local variable=$EFI_VARIABLES/SetupMode-8be4df61-93ca-11d2-aa0d-00e098032b8c
  [[ -r $variable && $(od -An -j4 -N1 -tu1 "$variable") -eq 1 ]]
}

create_recovery_key() {
  od -An -N32 -vtx1 /dev/urandom | tr -d ' \n' | tr 0-9a-f cbdefghijklnrtuv | sed 's/.\{8\}/&-/g; s/-$//'
}

ask_disk() {
  local dump answer space_gib free_gib memory_gib swap_gib
  mapfile -t DISKS < <(find_disks)
  ((${#DISKS[@]})) || fail "No unused disk has at least $((MIN_SYSTEM_GIB + 1)) GiB." \
    "LVM and RAID keep a disk in use until it is released with vgchange -an or mdadm --stop --scan."
  echo
  lsblk -dno NAME,SIZE,MODEL "${DISKS[@]/#//dev/}"
  answer=
  if ((${#DISKS[@]} == 1)); then
    answer=${DISKS[0]}
  fi
  ask DISK_NAME "Disk" "$answer" is_disk_name
  DISK_NAME=${DISK_NAME#/dev/}
  DISK=/dev/$DISK_NAME
  SECTOR_SIZE=$(blockdev --getss "$DISK")

  DISK_SPACE=whole
  space_gib=$(($(blockdev --getsize64 "$DISK") / GIB))
  dump=$(sfdisk --dump "$DISK" 2>/dev/null) || true
  if [[ $dump == "label: gpt"* && $dump == *" : start="* ]]; then
    read -r FREE_START_SECTOR FREE_SECTOR_COUNT < <(find_largest_gap <<<"$dump")
    free_gib=$((FREE_SECTOR_COUNT * SECTOR_SIZE / GIB))
    if ((free_gib > MIN_SYSTEM_GIB)); then
      ask DISK_SPACE "The whole disk, or its largest free space of $free_gib GiB (whole/free)" free is_disk_space
    else
      echo "The largest free space, $free_gib GiB, is too small to install beside the other system."
    fi
  elif [[ $dump == *" : start="* ]]; then
    echo "Installing into free space needs a GPT disk, this one can only be erased."
  fi
  if [[ $DISK_SPACE == free ]]; then
    space_gib=$free_gib
  fi

  MAX_SWAP_GIB=$((space_gib - MIN_SYSTEM_GIB - 1))
  memory_gib=$(awk '/^MemTotal:/ { print int($2 / 1048576) + 1 }' /proc/meminfo)
  swap_gib=$((memory_gib < space_gib / 4 ? memory_gib : space_gib / 4))
  swap_gib=$((swap_gib < MAX_SWAP_GIB ? swap_gib : MAX_SWAP_GIB))
  ask SWAP_GIB "Swap in GiB, 0 for none, hibernation needs about $memory_gib" "$swap_gib" is_swap_size
}

ask_questions() {
  local answer desktop_layout
  ask KEYMAP "Keyboard layout" us is_keymap
  loadkeys "$KEYMAP" || echo "The layout could not be applied to this console."
  desktop_layout=$(find_desktop_layout "$KEYMAP")
  if [[ -z $desktop_layout ]]; then
    echo "The desktop has no layout of that name. The password is typed in its first layout, so without"
    echo "Latin letters name two, such as us,ru."
    ask desktop_layout "Desktop keyboard layout" "" is_desktop_layout
  fi
  read -r DESKTOP_LAYOUT DESKTOP_VARIANT <<<"$desktop_layout"
  DESKTOP_LAYOUT_SWITCH=
  if [[ $DESKTOP_LAYOUT == *,* ]]; then
    DESKTOP_LAYOUT_SWITCH=grp:shifts_toggle
  fi
  ask LOCALE "Language" en_US.UTF-8 is_locale
  ask TIME_ZONE "Time zone" UTC is_time_zone
  ask HOST_NAME "Host name" arch is_host_name
  ask USER_NAME "User name" "" is_user_name
  ask_password USER_PASSWORD "Password of $USER_NAME"
  ask_disk
  ask_password DISK_PASSWORD "Disk password (empty for the same as the user's)" "$USER_PASSWORD"
  ask VIDEO_DRIVER_LIST "Video drivers (${VIDEO_DRIVERS[*]})" "$(lspci -n | detect_video_drivers)" is_video_driver_list
  VIDEO_DRIVER_LIST=$(xargs -n 1 <<<"$VIDEO_DRIVER_LIST" | sort -u | xargs)
  ask SECURE_BOOT "Set up Secure Boot (yes/no)" no is_yes_or_no
  echo "With automatic, the desktop starts locked and its lock screen asks for the user's password."
  echo "With password, SDDM asks for it."
  ask LOGIN_MODE "Login (automatic/password)" automatic is_login_mode
  if [[ -e /dev/tpmrm0 ]]; then
    HAS_TPM=1
  fi

  RECOVERY_KEY=$(create_recovery_key)
  echo
  echo "The recovery key opens the disk without the disk password and without the TPM."
  echo "It is shown only here. Write it down and keep it away from this machine:"
  printf '\n    %s\n\n' "$RECOVERY_KEY"
  ask answer "Type its last group" "" is_last_recovery_group
}

confirm_summary() {
  local answer
  local unlock_method="the disk password, there is no TPM 2"
  if ((HAS_TPM)); then
    unlock_method="the TPM together with the disk password"
  fi
  echo
  if [[ $DISK_SPACE == whole ]]; then
    echo "ERASED: everything on $DISK:"
    lsblk -o NAME,SIZE,FSTYPE,LABEL,PARTLABEL "$DISK"
  else
    echo "Erased: nothing. Two partitions go into the free space on $DISK," \
      "$((FREE_SECTOR_COUNT * SECTOR_SIZE / GIB)) GiB."
  fi
  cat <<SUMMARY
Disk:      encrypted, opened by $unlock_method
Swap:      $SWAP_GIB GiB, encrypted
System:    $HOST_NAME, $LOCALE, $TIME_ZONE
Keyboard:  $KEYMAP, in the desktop $DESKTOP_LAYOUT $DESKTOP_VARIANT${DESKTOP_LAYOUT_SWITCH:+ (both Shift keys switch)}
User:      $USER_NAME, login: $LOGIN_MODE
Video:     $VIDEO_DRIVER_LIST
SUMMARY
  if [[ $SECURE_BOOT == no ]]; then
    echo "Secure Boot: not set up"
  elif is_in_setup_mode; then
    echo "Secure Boot: set up with new keys and Microsoft's. Unsigned boot loaders of other systems stop starting,"
    echo "             and BitLocker can ask for its recovery key, so have that key at hand."
  else
    echo "Secure Boot: prepared. The firmware is not in setup mode, two steps are left for afterward."
  fi
  echo
  if [[ $DISK_SPACE == whole ]]; then
    ask answer "Type $DISK_NAME to erase the disk and install" "" is_disk_confirmation
    return
  fi
  ask answer "Install (yes/no)" "" is_yes_or_no
  if [[ $answer == no ]]; then
    echo "Nothing was changed."
    exit 0
  fi
}

release_target() {
  local attempt
  rm -f "$TARGET$TEMPORARY_SUDO_RULE"
  if [[ -e $TARGET/swap/swapfile ]]; then
    swapoff "$TARGET/swap/swapfile" 2>/dev/null
  fi
  if [[ -d $TARGET/etc/pacman.d/gnupg ]]; then
    gpgconf --homedir "$TARGET/etc/pacman.d/gnupg" --kill all
  fi
  for attempt in {1..10}; do
    if mountpoint -q "$TARGET"; then
      umount -R "$TARGET" || sleep 1
    elif [[ -e /dev/mapper/$MAPPING ]]; then
      cryptsetup close "$MAPPING" || sleep 1
    else
      return 0
    fi
  done
  echo "$TARGET or /dev/mapper/$MAPPING is still in use after $attempt attempts. A restart releases it."
  return 1
}

find_boot_entries() {
  efibootmgr --verbose | awk -v uuid="$ESP_UUID" '
    /^Boot[0-9A-F][0-9A-F][0-9A-F][0-9A-F]/ && index(tolower($0), uuid) { print substr($0, 5, 4) }
  '
}

delete_boot_entries() {
  local number
  for number in $(find_boot_entries); do
    efibootmgr --quiet --bootnum "$number" --delete-bootnum
  done
}

delete_new_partitions() {
  local uuid number table
  table=$(sfdisk --dump "$DISK") || return
  for uuid in "$ROOT_UUID" "$ESP_UUID"; do
    number=$(awk -v uuid="uuid=$uuid," '
      index(tolower($0), uuid) && match($1, /[0-9]+$/) { print substr($1, RSTART) }
    ' <<<"$table")
    if [[ -n $number ]]; then
      sfdisk --delete "$DISK" "$number" || return
    fi
  done
}

finish() {
  local status=$?
  local note is_released
  trap - EXIT
  trap '' INT TERM HUP PIPE
  set +e
  unset USER_PASSWORD DISK_PASSWORD RECOVERY_KEY
  release_target
  is_released=$((!$?))
  if [[ -n $STEP && -n $ESP_UUID ]]; then
    delete_boot_entries
  fi
  if [[ -n $STEP ]] && ((HAS_NEW_PARTITIONS)) && { ((!is_released)) || ! delete_new_partitions; }; then
    echo "The new partitions on $DISK, ESP and Arch Linux, could not be deleted. Delete them after a restart."
  fi
  exec >&3 2>&4
  timeout 5 tail --pid="$LOG_WRITER_PID" -f /dev/null
  if [[ -n $STEP ]]; then
    printf '\nThe installation failed at this step: %s\nThe log is %s.\n' "$STEP" "$LOG" >&2
    exit $((status ? status : 1))
  fi
  print_outcome
  for note in "${NOTES[@]}"; do
    printf '\n%s\n' "$note"
  done
}

print_outcome() {
  printf '\nArch Linux with hypr-dots is installed. Remove the installation medium and run: reboot\n\n'
  if ((HAS_TPM)); then
    echo 'The first boot asks for the disk password, which it calls a "LUKS2 token PIN" or "TPM2 PIN".'
  else
    echo "The first boot asks for the disk password."
  fi
  if [[ $LOGIN_MODE == automatic ]]; then
    echo "Then the desktop starts with its lock screen, which asks for the password of $USER_NAME."
  else
    echo "Then SDDM asks for the password of $USER_NAME."
  fi
  if ((HAS_TPM)); then
    echo "To use the recovery key, press Ctrl+D at that question until it asks for a recovery key."
  else
    echo "The recovery key works in place of the disk password."
  fi
  echo "Keep the recovery key somewhere other than this machine."
  if [[ $DISK_SPACE == free ]]; then
    echo "The other system is not in the boot menu of this one, start it from the boot menu of the firmware."
  fi
}

partition_disk() {
  local original_table new_table esp_sector_count root_sector_count
  ESP_UUID=$(uuidgen)
  ROOT_UUID=$(uuidgen)
  ESP_PARTITION=/dev/disk/by-partuuid/$ESP_UUID
  ROOT_PARTITION=/dev/disk/by-partuuid/$ROOT_UUID
  if [[ $DISK_SPACE == whole ]]; then
    sfdisk --wipe always --wipe-partitions always "$DISK" <<TABLE
label: gpt
size=1GiB, type=$ESP_TYPE, uuid=$ESP_UUID, name="ESP"
type=$LUKS_TYPE, uuid=$ROOT_UUID, name="Arch Linux"
TABLE
  else
    original_table=$(sfdisk --dump "$DISK")
    echo "$original_table" >"$TABLE_BACKUP"
    [[ $(find_largest_gap <<<"$original_table") == "$FREE_START_SECTOR $FREE_SECTOR_COUNT" ]] ||
      fail "The partition table changed since the questions, nothing was written."
    esp_sector_count=$((GIB / SECTOR_SIZE))
    root_sector_count=$((FREE_SECTOR_COUNT - esp_sector_count))
    HAS_NEW_PARTITIONS=1
    sfdisk --append --wipe never --wipe-partitions always "$DISK" <<TABLE
start=$FREE_START_SECTOR, size=$esp_sector_count, type=$ESP_TYPE, uuid=$ESP_UUID, name="ESP"
size=$root_sector_count, type=$LUKS_TYPE, uuid=$ROOT_UUID, name="Arch Linux", start=$((FREE_START_SECTOR + esp_sector_count))
TABLE
    new_table=$(sfdisk --dump "$DISK")
    if ! has_only_new_partitions "$original_table" "$new_table"; then
      HAS_NEW_PARTITIONS=0
      fail "The partition table does not match what was expected. Nothing was formatted." \
        "To restore it: sfdisk $DISK < $TABLE_BACKUP"
    fi
  fi
  udevadm settle
  [[ -b $ESP_PARTITION && -b $ROOT_PARTITION ]] || fail "The new partitions did not appear."
}

add_key() {
  local existing_key=$1
  local new_key=$2
  local slot=$3
  printf '%s' "$existing_key" |
    cryptsetup luksAddKey --batch-mode --pbkdf argon2id --key-file=- --new-key-slot "$slot" \
      "$ROOT_PARTITION" <(printf '%s' "$new_key")
}

can_open_volume() {
  printf '%s' "$1" | cryptsetup open --test-passphrase --key-file=- "$ROOT_PARTITION"
}

enroll_and_open_with_tpm() {
  PASSWORD=$1 NEWPIN=$DISK_PASSWORD systemd-cryptenroll --tpm2-device=auto --tpm2-with-pin=yes \
    --tpm2-pcrs= --tpm2-public-key= --tpm2-pcrlock= "$ROOT_PARTITION" &&
    PIN=$DISK_PASSWORD systemd-cryptsetup attach "$MAPPING" "$ROOT_PARTITION" - tpm2-device=auto,headless=true
}

encrypt_volume() {
  local temporary_key
  temporary_key=$(od -An -N32 -vtx1 /dev/urandom | tr -d ' \n')
  printf '%s' "$temporary_key" |
    cryptsetup luksFormat --batch-mode --type luks2 --pbkdf argon2id --key-slot 0 --key-file=- "$ROOT_PARTITION"

  add_key "$temporary_key" "$RECOVERY_KEY" 1
  # systemd asks for a recovery key only when a token of this type names its slot.
  echo '{"type":"systemd-recovery","keyslots":["1"]}' | cryptsetup token import --json-file=- "$ROOT_PARTITION"
  can_open_volume "$RECOVERY_KEY" || fail "The recovery key does not open the volume."

  if ((HAS_TPM)) && ! enroll_and_open_with_tpm "$temporary_key"; then
    HAS_TPM=0
    NOTES+=("The TPM could not be used. The disk password alone opens the disk, as on a machine without a TPM.")
    systemd-cryptenroll --wipe-slot=tpm2 "$ROOT_PARTITION" || fail "The unusable TPM key could not be removed."
  fi
  if ((!HAS_TPM)); then
    add_key "$temporary_key" "$DISK_PASSWORD" 2
    printf '%s' "$DISK_PASSWORD" | cryptsetup open --key-file=- "$ROOT_PARTITION" "$MAPPING"
  fi

  systemd-cryptenroll --wipe-slot=0 "$ROOT_PARTITION"
  if can_open_volume "$temporary_key"; then
    fail "The temporary key still opens the volume."
  fi
  if ((HAS_TPM)) && can_open_volume "$DISK_PASSWORD"; then
    fail "The disk password opens the volume without the TPM."
  fi
}

create_file_systems() {
  local entry
  local device=/dev/mapper/$MAPPING
  SUBVOLUMES=(@:/ @home:/home @log:/var/log @pkg:/var/cache/pacman/pkg)
  if ((SWAP_GIB)); then
    SUBVOLUMES+=(@swap:/swap)
  fi
  mkfs.fat -F 32 -n ESP "$ESP_PARTITION"
  mkfs.btrfs --force "$device"
  mount "$device" "$TARGET"
  for entry in "${SUBVOLUMES[@]}"; do
    btrfs subvolume create "$TARGET/${entry%%:*}"
  done
  umount "$TARGET"
  for entry in "${SUBVOLUMES[@]}"; do
    mount --mkdir -o "$MOUNT_OPTIONS,subvol=/${entry%%:*}" "$device" "$TARGET${entry#*:}"
  done
  mount --mkdir -o umask=0077 "$ESP_PARTITION" "$TARGET/efi"
  if ((SWAP_GIB)); then
    btrfs filesystem mkswapfile --size "${SWAP_GIB}g" "$TARGET/swap/swapfile"
    swapon "$TARGET/swap/swapfile"
  fi
}

configure_boot_image() {
  local hooks="base systemd keyboard autodetect microcode modconf kms sd-vconsole block sd-encrypt filesystems"
  local modules=
  local volume_uuid options
  if [[ " $VIDEO_DRIVER_LIST " == *" nvidia "* ]]; then
    modules="nvidia nvidia_modeset nvidia_uvm nvidia_drm"
  fi
  if [[ $VIDEO_DRIVER_LIST == nvidia ]]; then
    hooks=${hooks/ kms/}
  fi
  mkdir -p "$TARGET"/etc/{kernel,mkinitcpio.conf.d,mkinitcpio.d} "$(dirname "$TARGET$KERNEL_IMAGE")"
  printf 'MODULES=(%s)\nHOOKS=(%s)\n' "$modules" "$hooks" >"$TARGET/etc/mkinitcpio.conf.d/install-arch.conf"
  cat >"$TARGET/etc/mkinitcpio.d/linux.preset" <<PRESET
ALL_kver="/boot/vmlinuz-linux"
PRESETS=('default')
default_uki="$KERNEL_IMAGE"
PRESET
  echo "KEYMAP=$KEYMAP" >"$TARGET/etc/vconsole.conf"
  volume_uuid=$(cryptsetup luksUUID "$ROOT_PARTITION")
  options="rd.luks.name=$volume_uuid=$MAPPING"
  if ((HAS_TPM)); then
    options+=" rd.luks.options=$volume_uuid=tpm2-device=auto"
  fi
  echo "$options root=/dev/mapper/$MAPPING rootflags=subvol=/@ rw quiet" >"$TARGET/etc/kernel/cmdline"
}

install_base() {
  local driver
  local packages=(
    base base-devel btrfs-progs dosfstools git linux linux-firmware networkmanager sddm sof-firmware
    sudo tpm2-tss
  )
  case $(awk '/^vendor_id/ { print $3; exit }' /proc/cpuinfo) in
    GenuineIntel) packages+=(intel-ucode) ;;
    AuthenticAMD) packages+=(amd-ucode) ;;
  esac
  for driver in $VIDEO_DRIVER_LIST; do
    case $driver in
      amd) packages+=(mesa vulkan-radeon) ;;
      intel) packages+=(mesa vulkan-intel intel-media-driver) ;;
      nvidia) packages+=(nvidia-open nvidia-utils libva-nvidia-driver) ;;
      nouveau) packages+=(mesa vulkan-nouveau) ;;
      virtual) packages+=(mesa vulkan-virtio) ;;
    esac
  done
  if [[ $SECURE_BOOT == yes ]]; then
    packages+=(sbctl)
  fi
  systemctl start pacman-init.service || true
  pacman -Sy --needed --noconfirm archlinux-keyring
  pacstrap -K "$TARGET" "${packages[@]}"
}

run_in_target() {
  SYSTEMD_IN_CHROOT=1 arch-chroot "$TARGET" "$@"
}

run_as_user() {
  # arch-chroot starts a PID namespace but mounts the /proc of the ISO, where no process finds itself.
  arch-chroot "$TARGET" unshare --mount bash -c 'mount -t proc -o nosuid,nodev,noexec proc /proc && exec "$@"' bash \
    setpriv --reuid "$USER_NAME" --regid "$USER_NAME" --init-groups \
    env -i HOME="/home/$USER_NAME" USER="$USER_NAME" LOGNAME="$USER_NAME" SHELL=/bin/bash \
    TERM="${TERM:-linux}" LANG=C.UTF-8 TMPDIR=/var/tmp SYSTEMD_IN_CHROOT=1 \
    /bin/bash -lc 'cd && "$@"' bash "$@"
}

write_fstab() {
  local entry file_system_uuid
  file_system_uuid=$(blkid -s UUID -o value "/dev/mapper/$MAPPING")
  for entry in "${SUBVOLUMES[@]}"; do
    echo "UUID=$file_system_uuid ${entry#*:} btrfs $MOUNT_OPTIONS,subvol=/${entry%%:*} 0 0"
  done
  echo "UUID=$(blkid -s UUID -o value "$ESP_PARTITION") /efi vfat umask=0077 0 2"
  if ((SWAP_GIB)); then
    echo "/swap/swapfile none swap defaults 0 0"
  fi
}

configure_system() {
  write_fstab >"$TARGET/etc/fstab"
  echo "$HOST_NAME" >"$TARGET/etc/hostname"
  printf '%s UTF-8\n' en_US.UTF-8 "$LOCALE" | sort -u >>"$TARGET/etc/locale.gen"
  echo "LANG=$LOCALE" >"$TARGET/etc/locale.conf"
  run_in_target locale-gen
  ln -sf "/usr/share/zoneinfo/$TIME_ZONE" "$TARGET/etc/localtime"
  mkdir -p "$TARGET/etc/X11/xorg.conf.d"
  cat >"$TARGET/etc/X11/xorg.conf.d/00-keyboard.conf" <<KEYBOARD
Section "InputClass"
  Identifier "system-keyboard"
  MatchIsKeyboard "on"
  Option "XkbLayout" "$DESKTOP_LAYOUT"
  Option "XkbVariant" "$DESKTOP_VARIANT"
  Option "XkbOptions" "$DESKTOP_LAYOUT_SWITCH"
EndSection
KEYBOARD

  run_in_target useradd --create-home --groups wheel --shell /bin/bash "$USER_NAME"
  printf '%s:%s\n' "$USER_NAME" "$USER_PASSWORD" | run_in_target chpasswd
  run_in_target passwd --lock root
  (umask 0337 && echo '%wheel ALL=(ALL:ALL) ALL' >"$TARGET/etc/sudoers.d/wheel")
  run_in_target systemctl enable NetworkManager.service systemd-timesyncd.service systemd-boot-update.service
}

install_desktop() {
  local clone=/home/$USER_NAME/.local/share/hypr-dots
  local rule=$TARGET$TEMPORARY_SUDO_RULE
  local unit
  # sudo drops the variable otherwise, and systemctl would then talk to the systemd of the ISO, whose
  # /run arch-chroot shares with the new system.
  (umask 0337 && cat >"$rule") <<RULE
Defaults:$USER_NAME env_keep += "SYSTEMD_IN_CHROOT"
$USER_NAME ALL=(ALL:ALL) NOPASSWD: ALL
RULE
  run_as_user git clone --branch "$REPOSITORY_BRANCH" "$REPOSITORY_URL" "$clone"
  # gsettings saves nothing without a session bus and still reports success.
  run_as_user dbus-run-session -- "$clone/install.sh" all
  run_as_user "$clone/install.sh" login "$LOGIN_MODE"
  if [[ $DESKTOP_LAYOUT != us || -n $DESKTOP_VARIANT ]]; then
    printf 'hl.config({ input = { %s = "%s" } })\n' kb_layout "$DESKTOP_LAYOUT" \
      kb_variant "$DESKTOP_VARIANT" kb_options "$DESKTOP_LAYOUT_SWITCH" |
      run_as_user tee .config/hypr/settings/keyboard.lua >/dev/null
  fi
  rm "$rule"
  if [[ -e $rule ]] || run_as_user sudo -k -n true 2>/dev/null; then
    fail "$USER_NAME can still use sudo without a password."
  fi
  for unit in NetworkManager.service sddm.service; do
    run_in_target systemctl is-enabled "$unit" || fail "$unit is not enabled."
  done
  if [[ $LOGIN_MODE == automatic ]] &&
    ! grep -x "User=$USER_NAME" "$TARGET/etc/sddm.conf.d/90-hypr-dots-login.conf"; then
    LOGIN_MODE=password
    NOTES+=("The lock at start could not be turned on, so SDDM asks for the password instead of logging in by itself.")
  fi
}

install_boot_loader() {
  local file
  if [[ $SECURE_BOOT == yes ]]; then
    run_in_target sbctl create-keys
    run_in_target sbctl sign --save --output "$BOOT_LOADER.signed" "$BOOT_LOADER"
  fi
  run_in_target mkinitcpio -P
  [[ -s $TARGET$KERNEL_IMAGE ]] || fail "$KERNEL_IMAGE is missing."
  bootctl install --root="$TARGET" --esp-path=/efi --variables=yes
  for file in /efi/EFI/systemd/systemd-bootx64.efi /efi/EFI/BOOT/BOOTX64.EFI; do
    [[ -s $TARGET$file ]] || fail "$file is missing."
  done
  if [[ -z $(find_boot_entries) ]]; then
    NOTES+=("The firmware did not take a boot entry. If another system starts, choose $DISK in the firmware's boot menu.")
  fi
}

enroll_secure_boot_keys() {
  local signed_count
  local files=("$KERNEL_IMAGE" /efi/EFI/systemd/systemd-bootx64.efi /efi/EFI/BOOT/BOOTX64.EFI)
  signed_count=$(SYSTEMD_ESP_PATH=/efi run_in_target sbctl verify --json "${files[@]}" |
    grep -c '"is_signed": 1') || true
  if [[ $signed_count != "${#files[@]}" ]]; then
    NOTES+=("Secure Boot is not set up: not every boot file is signed. See: sudo sbctl verify")
    return
  fi
  if is_in_setup_mode; then
    chattr -i "$EFI_VARIABLES"/{PK,KEK,db}-* 2>/dev/null || true
    if ! run_in_target sbctl enroll-keys --microsoft; then
      NOTES+=("The firmware did not accept the Secure Boot keys, so Secure Boot is not set up.
To try again, run in the new system: sudo sbctl enroll-keys --microsoft
If it names immutable files, run sudo chattr -i on them first.")
      return
    fi
    NOTES+=("Secure Boot: the keys are enrolled. If sudo sbctl status says it is off after the reboot,
turn it on in the firmware.")
    return
  fi
  NOTES+=("Secure Boot is prepared, two steps are left:
  1. In the firmware settings, delete the Secure Boot keys, which puts it into setup mode.
  2. In the new system, run: sudo sbctl enroll-keys --microsoft
     If it names immutable files, run sudo chattr -i on them first.
     Then reboot and turn Secure Boot on in the firmware if it is still off.")
}

check_live_system
ask_questions
confirm_summary

exec 3>&1 4>&2 </dev/null
(umask 0077 && : >"$LOG")
exec > >(trap '' HUP TERM && exec tee -i "$LOG") 2>&1
LOG_WRITER_PID=$!
trap finish EXIT

start_step "Partitioning $DISK"
partition_disk
start_step "Encrypting the disk"
encrypt_volume
start_step "Creating the file systems"
create_file_systems
start_step "Installing the base system"
configure_boot_image
install_base
start_step "Configuring the system"
configure_system
unset USER_PASSWORD DISK_PASSWORD RECOVERY_KEY
start_step "Installing the desktop, which builds packages and takes a while"
install_desktop
start_step "Installing the boot loader"
install_boot_loader
if [[ $SECURE_BOOT == yes ]]; then
  start_step "Setting up Secure Boot"
  enroll_secure_boot_keys
fi
STEP=
network_device=$({ ip route show default && ip -6 route show default; } |
  awk '{ for (i = 1; i < NF; i++) if ($i == "dev") device = $(i + 1) } END { print device }') || true
if [[ -e /sys/class/net/$network_device/phy80211 ]]; then
  NOTES+=("The new system does not know the Wi-Fi network yet, choose it in the desktop.")
fi
install -m 600 "$LOG" "$TARGET/var/log/install-arch.log" || true
