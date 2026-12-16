SCRATCH=
TARGET=/nonexistent
LOG=/dev/null

print_command() {
  local argument
  local line=
  for argument in "$@"; do
    argument=${argument//"$TARGET"//mnt}
    case $argument in
      /dev/fd/*) argument=KEY ;;
      *[!A-Za-z0-9_./:=,@+-]*) printf -v argument %q "$argument" ;;
    esac
    line+=" $argument"
  done
  echo " $line" >&2
}

print_command_with_input() {
  print_command "$@"
  sed 's/^/      /' >&2
}

print_command_with_secret() {
  print_command "$@"
  cat >/dev/null
}

for name in bootctl btrfs chattr efibootmgr mkfs.btrfs mkfs.fat mount pacman pacstrap swapon systemctl \
  systemd-cryptenroll systemd-cryptsetup udevadm umount; do
  eval "$name() { print_command $name \"\$@\"; }"
done

sfdisk() {
  if [[ $1 == --dump ]]; then
    command sfdisk "$@"
  else
    print_command_with_input sfdisk "$@"
  fi
}

cryptsetup() {
  if [[ $1 == luksUUID ]]; then
    echo "UUID_OF_${2##*/}"
  else
    print_command_with_secret cryptsetup "$@"
  fi
}

find_volume_key_id() {
  echo VOLUME_KEY_ID
}

blkid() {
  echo "UUID_OF_${*: -1}"
}

run_in_target() {
  print_command arch-chroot "$TARGET" "$@"
  cat >/dev/null
}

run_as_user() {
  print_command "$@"
  cat >/dev/null
  [[ $1 != sudo ]]
}

require_key() {
  echo "  check: $3 opens $1" >&2
}

reject_key() {
  echo "  check: $3 does not open $1" >&2
}

add_home_to_pam() {
  echo "  add pam_proscenio_home.so to ${1#"$TARGET"}" >&2
}

find_boot_entries() {
  echo 0000
}

check_machine() { :; }
wait_for_partitions() { :; }
has_only_new_partitions() { :; }
require_file() { :; }
are_boot_files_signed() { :; }
is_disk_in_use() { return 1; }
getent() { :; }

has_usable_tpm() {
  [[ -e /dev/tpmrm0 ]]
}

read_partition_table() {
  local disk=${1##*/}
  local partition size start
  sfdisk --dump "$1" 2>/dev/null && return
  echo "label: $(lsblk -dnro PTTYPE "$1")"
  echo "first-lba: 2048"
  echo "last-lba: $(($(read_disk_bytes "$1") / $(read_sector_size "$1") - 34))"
  echo "sector-size: $(read_sector_size "$1")"
  for partition in "/sys/class/block/$disk/$disk"*; do
    if [[ -e $partition/start ]]; then
      start=$(($(<"$partition/start") * 512 / $(read_sector_size "$1")))
      size=$(($(<"$partition/size") * 512 / $(read_sector_size "$1")))
      echo "/dev/${partition##*/} : start= $start, size= $size"
    fi
  done
}

check_computer() {
  SCRATCH=$(mktemp -d)
  TARGET=$SCRATCH/target
  HOME_DIRECTORY=$TARGET/home/$USER_NAME
  TABLE_BACKUP=$SCRATCH/partition-table.dump
  mkdir -p "$TARGET"/etc/{pam.d,skel,sudoers.d,systemd/system} "$TARGET/var/log"
}

release_target() {
  if [[ -z $SCRATCH ]]; then
    return
  fi
  printf '\n==> Files the installer writes\n'
  find "$TARGET" -type f -printf '  /mnt/%P\n' | sort
  rm -r "$SCRATCH"
}

print_outcome() {
  echo "Nothing was changed, the commands above were only printed."
}
