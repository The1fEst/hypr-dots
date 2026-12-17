# hypr-dots

Configs for a Hyprland desktop on Arch Linux with the [proscenio](https://github.com/The1fEst/proscenio)
shell, and an installer for the packages they need.

![Dolphin, Mission Center and fish in kitty, tiled on the first workspace](screenshots/desktop.webp)

| | |
|---|---|
| ![The proscenio sidebar](screenshots/sidebar.webp) | ![The proscenio overview](screenshots/overview.webp) |
| ![Floating windows with title bars, in dark mode](screenshots/floating-dark.webp) | ![Floating windows with title bars, in light mode](screenshots/floating-light.webp) |

## Install on Arch Linux

On a system that is already installed:

```bash
sudo pacman -Syu git && git clone https://github.com/The1fEst/hypr-dots.git && ./hypr-dots/install.sh
```

Without arguments, in a terminal, `install.sh` asks its questions, shows a summary and then works
without further questions:

| Question | Answers |
|---|---|
| What to install | `dots`: the shell with these configs and the apps they use. `shell`: the shell's package and its user unit `proscenio.service`, without the other configs |
| How to log in | `proscenio`: the shell's own login screen on greetd asks for the password, which also unlocks the keyring if one is installed, as `dots` does. `keep`: the login stays as it is, the default when a display manager is enabled |
| Make fish the login shell | `yes` or `no` |

`proscenio` takes the place of the display manager in use. That one is disabled, its package and settings
stay, and its automatic login ends, because the login screen always asks for the password. When
`launchOnStartup` is on under `[lock]` in `~/.config/proscenio/config.toml`, the session asks for the
password again: the installer says so, and the switch is in the shell's settings. To return to SDDM, run
`sudo systemctl disable greetd && sudo systemctl enable sddm`. If SDDM logs in by itself, turn
`launchOnStartup` on first, or the session starts without asking for a password.

In the clone, each step also runs on its own, and running one again is safe:

| Command | What it does |
|---|---|
| `./install.sh all` | runs `packages`, `configs`, `system` and `shell` without questions |
| `./install.sh packages` | installs `paru` if it is missing, builds and installs the shell from proscenio's `packaging/PKGBUILD`, mayido from `packaging/arch` of its clone in `~/.cache/mayido/source`, and the `hypr-dots` meta package from `pkg/`, which also makes `prefer-dark` the system's default color scheme, removes the `illogical-impulse-*` packages it replaces, and removes `gnome-keyring` unless another package or a PAM rule that is not `optional` needs it |
| `./install.sh configs` | copies the configs in `home/` into `$HOME`, enables the session's user units, masks the user units of `gnome-keyring` if it is installed, and registers the clone with the shell for updates |
| `./install.sh update` | rebuilds and installs the `hypr-dots` meta package when the installed one is not the `pkgver-pkgrel` of `pkg/hypr-dots/PKGBUILD`, adds `pam_oo7.so` to the PAM files as `system` does, removes `gnome-keyring` unless another package or a PAM rule that is not `optional` needs it, removes the Google Sans copies in `~/.local/share/fonts` once the shell's package has installed them, runs `configs`, then, when `/etc/greetd/config.toml` starts the proscenio login screen, replaces it, `/etc/tmpfiles.d/proscenio-greeter.conf` and `/etc/systemd/system/greetd.service.d/proscenio.conf` after a backup when they differ from the files of the shell's package, and reloads systemd after the drop-in |
| `./install.sh system` | adds the user to `video` and `i2c`, loads `i2c-dev`, enables `mayidod.service`, Bluetooth and NetworkManager, sets the default apps, the GTK font and dark scheme and the Darkly Qt style, does the same Google Sans removal, and adds `pam_oo7.so` to the PAM files that use `pam_gnome_keyring.so` |
| `./install.sh shell` | makes fish the login shell, which kitty starts |
| `./install.sh login` | installs greetd, copies the files of the login screen from `/usr/share/proscenio/greeter` to `/etc` after a backup of those that differ, adds `pam_oo7.so` to the PAM files as `system` does and to that of greetd, disables the display manager in use and enables greetd |
| `./install.sh diff` | shows how the configs in `$HOME` differ from `home/` |

The shell's PKGBUILD is downloaded into `~/.cache/proscenio/package` and builds `main` of
`The1fEst/proscenio`, the same way the shell's own Shell update button does.

## Install Arch Linux with hypr-dots

From the [Arch Linux ISO](https://archlinux.org/download/), started in UEFI mode and connected to the
network, as root:

```bash
curl -fsSLO https://raw.githubusercontent.com/The1fEst/hypr-dots/main/install-arch.sh && bash install-arch.sh
```

A menu lists everything that can be chosen, with a value filled in wherever there is a sensible one. Only
the disk and the user are required. `/` searches the keyboard layouts, languages, time zones and drivers;
time zones are also found by their offset, such as `+5`. Nothing is written before the recovery key and
the summary are confirmed, the summary with the name of the disk to erase or with `yes` for free space.

| Option | What it does |
|---|---|
| `--dry-run` | shows the whole menu on any Arch Linux computer with `python-textual`, then prints the commands of each step without running them |
| `--ascii` | draws the menu without line and block characters |
| `--answers FILE` | installs or encrypts in place without the menu; `--help` describes the file |

The installer reads `main` of this repository, clones it into `~/.local/share/hypr-dots` of the new user
and runs `install.sh` from there. `HYPR_DOTS_URL` and `HYPR_DOTS_BRANCH` in the environment name another
source. The log is `/var/log/install-arch.log`, on the ISO and in the new system. An installation
from the menu goes on when the connection to the terminal is lost.

Before the disk is touched it ranks the mirrors with `rate-mirrors`, and `pacstrap` is tried three times.

It installs to a whole disk or into the largest free space of a GPT disk, where it leaves the existing
partitions as they are. Either needs 41 GiB, 31 GiB without a home partition. The system beside it starts
from the boot menu of the firmware, not from that of systemd-boot. If the installation into free space
fails, it removes the partitions it added.

| Part | Setup |
|---|---|
| EFI system partition | 1 GiB on `/efi`, with systemd-boot and a unified kernel image, `EFI/Linux/arch-<kernel>.efi` |
| Kernel | `linux`, or one of the [others](#kernels) |
| System partition | btrfs on LUKS2: `@` on `/`, `@log` on `/var/log`, `@pkg` on `/var/cache/pacman/pkg` and `@swap` with the swap file. 100 GiB, or half of a disk smaller than 200 GiB, and 30 GiB at least |
| Home partition | btrfs on LUKS2, the home of the user on the rest of the disk |
| Firmware | `linux-firmware`, and its Marvell, Mellanox, Netronome, LiquidIO or QLogic package when a kernel module of the ISO asks for it |
| Login | the proscenio login screen on greetd |
| Applications | [what the menu offers](#applications), such as printing and the firewall |
| Hibernation | works, except with `linux-hardened` and `linux-cachyos-eac`, when the swap file holds the memory in use, with an NVIDIA card also its video memory |
| Users | the user is in `wheel` and uses sudo with a password; root is locked unless it gets a password |

A Wi-Fi hotspot needs two more rules, with the name of the Wi-Fi device for `wlan0`:
`sudo ufw allow in on wlan0 proto udp to any port 53,67` and `sudo ufw route allow in on wlan0`.

The table shows the partitions of `home with your password`. The other choices of
[encryption](#what-the-encryption-protects) have one partition for everything, with `@home` on `/home` as
another subvolume.

### Applications

The menu row `Applications` and the names `APPLICATIONS` and `FONTS` of the answers file choose these:

| Choice | On by default | What it adds |
|---|---|---|
| Bluetooth | yes | the service of `bluez` runs; without it, it stays off |
| Print service | yes | `cups`, started when something prints, with `system-config-printer` and `cups-pk-helper` to add a printer; `avahi` and `nss-mdns` find printers that need no driver |
| Firewall | yes | `ufw` on, which denies incoming connections apart from its default exceptions, such as ping and the replies of the printer search; `sudo ufw allow <port>` lets more in. Without it `ufw` stays installed and off |
| Additional fonts | none | `ttf-liberation` and `ttf-dejavu`, each on its own |

Sound (PipeWire) and `noto-fonts` are always installed.

### Kernels

| Kernel | What it is for | NVIDIA driver |
|---|---|---|
| `linux` | every computer | `nvidia-open` |
| `linux-lts` | few changes and long support | `nvidia-open-lts` |
| `linux-zen` | a desktop that answers quickly, games | `nvidia-open-dkms`, built on the computer at each update |
| `linux-hardened` | more protection against attacks, at some speed | `nvidia-open-dkms`, built on the computer at each update |
| `linux-cachyos` | a desktop and games, with the patches of CachyOS | `linux-cachyos-nvidia-open` |
| `linux-cachyos-eac` | games with [Easy Anti-Cheat](#easy-anti-cheat) | `linux-cachyos-eac-nvidia-open` |
| `linux-cachyos-lts` | the same patches on the long-term kernel | `linux-cachyos-lts-nvidia-open` |

`linux-hardened` is built without hibernation and lets only root create user namespaces, which the sandboxes
of Flatpak and Steam need. `kernel.unprivileged_userns_clone=1` in a file in `/etc/sysctl.d` allows them.

The kernels of CachyOS come from its repositories, which the installer also adds to the new system, above
those of Arch Linux. They replace many packages of Arch Linux, `pacman` among them, with builds for the CPU:

| CPU | Repositories |
|---|---|
| AMD with AVX-512, Zen 4 and newer | `cachyos-znver4`, `cachyos-core-znver4`, `cachyos-extra-znver4`, `cachyos` |
| x86-64-v4 | `cachyos-v4`, `cachyos-core-v4`, `cachyos-extra-v4`, `cachyos` |
| x86-64-v3 | `cachyos-v3`, `cachyos-core-v3`, `cachyos-extra-v3`, `cachyos` |
| older | `cachyos` |

The packages have to be signed. The key that the installer trusts for them is
`882DCFE48E2051D48E2562ABF3B607488DB35A47`. `Architecture` in
`/etc/pacman.conf` names the architectures of these repositories. A disk moved to a computer with an older CPU
does not start there.

### Easy Anti-Cheat

`linux-cachyos-eac` is for games that only accept a computer with Secure Boot, a TPM 2, the IOMMU and a kernel
and boot loader signed by CachyOS. The installer refuses it without a TPM 2 and turns Secure Boot on with it.
When the IOMMU is off in the firmware, it says so at the end.

| Part | Setup |
|---|---|
| EFI system partition | on `/boot`, with the kernel and the initramfs as separate files and the entry `loader/entries/linux-cachyos-eac.conf`, where the kernel parameters are |
| Boot loader | `systemd-boot-cachyos-signed`, also for later updates |
| Secure Boot keys | those of this computer, Microsoft's and that of CachyOS, enrolled with `sbctl enroll-keys --microsoft --custom` |
| Kernel | lockdown, only modules signed by CachyOS, so no DKMS, and no hibernation |

`sbctl verify` lists the kernel and the boot loader as not signed, since it looks for the keys of this
computer. Do not sign them with `sbctl`, Easy Anti-Cheat then refuses them.

The initramfs and the boot entry are not signed. A thief who has the whole computer can change them, and the
TPM then opens to them what it opens without a password, even with Secure Boot on. With
`home with your password` the home stays closed, but the hash of the password can be read and tried out.

`systemd-boot-cachyos-signed` needs exactly the release of systemd that it was built from. When Arch Linux has a
newer one, `pacman -Syu` refuses the update until CachyOS has built the boot loader again.

### What the encryption protects

| Encryption | `ENCRYPTION` | Partitions beside the ESP | What opens them |
|---|---|---|---|
| home with your password | `home` | system and home, both LUKS2 | the TPM 2 the system at the start, the password of the user with the TPM 2 the home at the login |
| whole disk, opens by itself | `tpm` | one, LUKS2 | the TPM 2 at the start |
| whole disk, password at every start | `password` | one, LUKS2 | the disk password, which is that of the user unless another one is set |
| none | `none` | one, not encrypted | nothing is needed |

The first two need a TPM 2. With one, `home with your password` is the default, without one
`whole disk, password at every start`.

| Who has | home with your password | opens by itself | password at every start | none |
|---|---|---|---|---|
| the disk alone | reads nothing | reads nothing | has to guess the disk password | reads everything |
| the whole computer, Secure Boot on, but not with `linux-cachyos-eac` | gets as far as the login screen | gets as far as the login screen | has to guess the disk password | reads everything |
| the whole computer, Secure Boot off or `linux-cachyos-eac` | reads the system, not the home | reads everything | has to guess the disk password | reads everything |

- **The system partition** has the programs, the logs, the saved Wi-Fi passwords, the hash of the password and
  the swap file. Without Secure Boot a thief can start something else that asks the TPM for its key. The
  TPM slows down guessing the password of the home, but the hash of it can be tried out at full speed.
- **Replaced boot files**: without Secure Boot, and with `linux-cachyos-eac` even with it, someone who had the
  computer for a while can leave boot files there that record the password.
- **Hibernated**: the swap file holds the memory, with the key of an open home in it, and opens with the rest of
  the system. Where the TPM does that, shut the computer down or log out where it matters.
- **Not protected while running or asleep**: the keys of the open partitions are in memory. The lock screen
  guards the session, not the keys.

The recovery key opens every encrypted partition without the password and the TPM: the disk at the start,
when the TPM refuses, and the home at the login screen. It cannot be shown after the installation, so write
it down and keep it away from the computer.

The home is opened by `pam_proscenio_home.so` in `/etc/pam.d/greetd`, `/etc/pam.d/login` and
`/etc/pam.d/passwd`, which also moves it to a new password. pacman keeps these edited files on an update
and puts a changed packaged one beside them as `.pacnew`: keep the `pam_proscenio_home.so` lines when
merging it, and remove them before removing proscenio.

The kernel parameters are in `/etc/kernel/cmdline`, for `linux-cachyos-eac` in the `options` line of
`/boot/loader/entries/linux-cachyos-eac.conf` instead.

A partition that the TPM opens by itself is pinned to its volume key by the parameter `fixate-volume-key=`,
so that the TPM opens nothing after someone has put another partition in its place. After
`cryptsetup reencrypt` the value is another one.

Discards stay off on an encrypted disk: the SSD is not told which blocks are free, since that would show an
attacker how full the disk is. To turn them on for the system, edit the kernel parameters and run
`sudo mkinitcpio -P`: append `,discard` to the value of `rd.luks.options`, or add `rd.luks.options=discard` where
there is none. Without encryption btrfs turns them on by itself.

### Encrypt an installed Arch Linux in place

On the same menu a disk with an installed Arch Linux also offers `encrypt in place`. It gives that system
the partitions and the login described above, with `home with your password`, and keeps its packages,
settings and files. Copy the files you cannot lose to another disk first, and detach that disk if it is a
clone.

Everything else is refused with the reason:

- UEFI, a TPM 2, and a GPT disk with two partitions: the EFI system partition on `/boot`, with
  systemd-boot and unified kernel images, and btrfs on this one partition with `@`, `@home`, `@log` and `@pkg`
- one mkinitcpio preset and one user, with a password and the home in `/home`
- no other disk that needs a file of the home or a kernel parameter to open: use `/etc/crypttab` with a key
  outside the home
- the proscenio login screen: run `./install.sh packages` and `./install.sh login` first
- no hibernated system

To use Secure Boot, run `sudo pacman -S sbctl` before. No package is installed on the way.

| Step | What happens | After an interruption |
|---|---|---|
| Reading every block of the old system | a btrfs scrub and a read of the whole partition, which stop at a damaged file or sector | the old system starts, the installer begins anew |
| Making room, encrypting the new system partition | the old swap file is deleted, btrfs and its partition shrink, a LUKS2 partition is added behind them and cleared of old contents | the same, the old system has no swap |
| Copying, comparing and setting up the system | `@`, `@log` and `@pkg` are copied and compared by checksum, a kernel image is built for a test | the same |
| Preparing the home | a snapshot of `@home` becomes `@home-<user>`, with the files of the user at its root | the same |
| Encrypting the home | the old boot files are deleted, then `cryptsetup reencrypt` encrypts the partition where it is. **From here there is no way back** | only the ISO starts: run the installer again, it goes on with the recovery key, or begins anew if the encryption had not started |
| Checking the encrypted home, installing the boot loader | the keys are enrolled and tried, the home is scrubbed and compared. If that finds damage, the old subvolumes stay | the same |
| Setting up Secure Boot, removing the old system | `@`, `@home`, `@log` and `@pkg` are deleted | run the installer again, it finishes with the recovery key and the first answer about Secure Boot |

What differs afterwards:

- The EFI system partition is on `/efi`, the kernels are in `/boot` on the encrypted system partition.
- `/etc/fstab` and `/etc/kernel/cmdline` keep the entries and parameters that do not concern the old
  partitions. The hooks of mkinitcpio are in `/etc/mkinitcpio.conf.d/zz-install-arch.conf`; the modules,
  binaries and files of `/etc/mkinitcpio.conf` stay.
- Disks mounted inside the home are in `/mnt/<name>`, with links at their old places.
- Lingering is off for the user, since nothing can run from a closed home.
- The subvolumes `/var/lib/machines` and `/var/lib/portables` are plain directories.

To give up while the old system still starts, delete the partition named `System (copying)`, grow the second
partition to the end of the disk and run `sudo btrfs filesystem resize max /`. The swap file has to be
made again, and a subvolume `@home-<user>` can be deleted.

Without the menu the answers file has these lines, and the same file goes on after an interruption:

```
DISK=nvme0n1
DISK_SPACE=installed
SYSTEM_GIB=230
SWAP_GIB=64
USER_PASSWORD=the present password of the user
RECOVERY_KEY=eight groups of eight letters of cbdefghijklnrtuv, joined by hyphens
SECURE_BOOT=no
```

### Secure Boot

When asked for, the installer creates keys with `sbctl` and signs the boot loader and the kernel image,
which pacman hooks repeat after updates. Those of `linux-cachyos-eac` keep the signature of CachyOS. If the
firmware is in setup mode, it enrolls the keys together with Microsoft's. Otherwise two steps are left:

1. Delete the Secure Boot keys in the firmware settings, which puts it into setup mode.
2. Run `sudo sbctl enroll-keys --microsoft` in the new system, with `--custom` added for
   `linux-cachyos-eac`. Reboot and turn Secure Boot on in the firmware if it is still off. If `sbctl` names
   immutable files, run `sudo chattr -i` on them first.

When the TPM opens the system, `secure-boot-binding.service` then binds the key of the system partition to
PCR 7, the state of Secure Boot, at the first start with Secure Boot on. From then on the TPM refuses the
key when Secure Boot is off or its keys change, and the start asks for the recovery key. After a wanted
change, such as an update of the firmware or of its list of revoked boot loaders, bind it again with the
recovery key:

```bash
sudo systemd-cryptenroll --tpm2-device=auto --tpm2-pcrs=7 --tpm2-public-key= --tpm2-pcrlock= \
  --wipe-slot=tpm2 "$(sudo cryptsetup status cryptroot | awk '$1 == "device:" { print $2 }')"
```

The same command binds it when Secure Boot was not chosen in the installer and is turned on later.

The unsigned boot loader of another Linux on the machine stops starting once Secure Boot is on. New
Secure Boot keys can make BitLocker ask for its recovery key at the next start of Windows.

## Configs

`configs` copies two kinds of file:

- **Managed**: Hyprland, hyprlock, fish, kitty, starship, the Hyprland portal choice and the
  session's systemd user units. A copy in `$HOME` that differs from `home/` is saved under
  `~/.local/state/hypr-dots/backup/<time>/` first, then replaced. Directories are mirrored, so a
  file removed from `home/` goes from `$HOME` too, except the colors the shell writes into
  `~/.config/hypr/hyprland/colors.lua` and `~/.config/hypr/hyprlock/colors.conf`.
- **Seeded**: `~/.config/hypr/custom`, `hypridle.conf`, `~/.config/hypr/settings/hyprlock.conf`,
  `fontconfig/fonts.conf`, `kdeglobals`, `dolphinrc`, `darklyrc`,
  `~/.local/share/dolphin/view_properties/global/.directory`, `~/.local/share/kxmlgui5/dolphin/dolphinui.rc`
  and `~/.local/state/dolphinstaterc` are copied only when they do not exist yet, since the apps, the
  shell's settings and the machine's own Hyprland tweaks change them. `settings/hyprlock.conf` holds
  the lock screen clock's format, `$TIME12` until the shell's 12h/24h setting writes it.
  `view_properties/global/.directory` makes Dolphin open folders in the details view, and `dolphinui.rc`
  gives its toolbar back, forward, the location bar, search and the menu.

A change made in `home/` reaches `$HOME` on the next `./install.sh configs`. A change made in
`$HOME` shows in `./install.sh diff` and is overwritten by the next `configs`, after its backup.

`hyprland.lua` loads each `~/.config/hypr/custom/*.lua` after the matching part of the shared config,
so that folder is the place for one machine's monitors, binds and rules.

The app variables in `hyprland/variables.lua` start their programs through
`hyprland/scripts/launch_first_available.sh`. Four of them follow the defaults chosen in the
shell's Settings → Apps, looked up when the key is pressed:

| Variable | Bind | Default |
|---|---|---|
| `terminal` | `SUPER + Return`, `SUPER + T` | `terminal` under `[apps]` in `~/.config/proscenio/config.toml` |
| `fileManager` | `SUPER + E` | the app for `inode/directory` |
| `textEditor` | `SUPER + X` | the app for `text/plain` |
| `browser` | none | the app for `x-scheme-handler/https` |

When no default is set, or its program or desktop file is missing, the script starts the first
installed program of the list in the variable. The other app variables only use their lists. Each
app starts in its own `app-<desktop id>-<random>.scope`, the unit Plasma System Monitor lists
under Applications.

The shell writes what its settings change into `~/.config/hypr/settings/`, which `hyprland.lua`
loads last. The shell writes the Super and Super + Alt number-key binds and the Ctrl + Super arrow
binds of the focused display's group of workspaces into `settings/binds.lua`, so this config binds
none of them. Gamescope opens on the display chosen as Main display in the shell's Settings →
Displays, which `settings/displays.lua` holds as `WAYLANDDRV_PRIMARY_MONITOR`. Which windows are
games and where they open is set in the shell's Settings → Apps → Games.

The keys of the shell's own features, such as its panels, search, screenshots and recording, volume,
media, brightness, the keyboard layout, the lock screen and its settings, are not in this config
either. The shell writes them into `settings/binds.lua` and leaves out every key that something else
binds, so a bind in `custom/keybinds.lua` replaces the shell's on the same key. An `unbind`, `rebind`
or `alsobind` there runs before the shell's binds and does not reach them; the Keyboard page of the
shell's settings changes and removes them. proscenio's
[documentation](https://github.com/The1fEst/proscenio/blob/main/docs/docs/shortcuts.md#default-keys)
lists the keys.

The session's units are `proscenio` and `hypridle`, both wanted by `hyprland-session.target`, and
`oo7-daemon`, wanted by `default.target`.

## Keyring

[oo7](https://github.com/linux-credentials/oo7) serves the Secret Service, `org.freedesktop.secrets`.
`configs` enables its `oo7-daemon.service` without starting it, so a running GNOME Keyring serves the
session until the next login.

For unlocking the keyring at login, `system`, `update` and `login` repeat each `optional`
`pam_gnome_keyring.so` line in `/etc/pam.d` below itself with `pam_oo7.so`, and `login` adds the module to
`/etc/pam.d/greetd`. The original of each
changed file is saved under `~/.local/state/hypr-dots/backup/<time>/etc/pam.d/`. A file that has
such a line with another control, a numeric jump such as `[success=1 default=ignore]` or a line
continued with `\` is left as it is, and so are a symlink and, while any PAM file has both such a
jump and an `include`, an included file. They name the files they leave.

## Window bars

The window bars are drawn by the `proscenio_hyprland` Hyprland plugin from the
[proscenio](https://github.com/The1fEst/proscenio) repository. The shell installs and updates it from
Settings → Appearance → Windows → Title bars (Install/Update), rebuilds it after a Hyprland update and loads it at
session start. Which windows get a bar, the buttons, the colors, the window rules and the fullscreen toggle
are documented in proscenio's `docs/docs/title-bars.md`. The dots set none of them.

Super + F toggles fullscreen through the plugin when it is loaded, and monocle through the dots' own layout otherwise.

## Opening files

`~/.local/bin/xdg-open` shadows `/usr/bin/xdg-open`. When the file it is given has no default program
for its MIME type, such as an executable or an ISO image, it opens Dolphin with the file selected
instead of letting xdg-open's fallback start a browser. Everything else goes to `/usr/bin/xdg-open`.

## Updates

The shell lists hypr-dots on Settings → System → Updates and in the sidebar. It checks the clone's upstream
branch and updates it: pulls the clone, builds and installs the `hypr-dots` meta package, then runs
`./install.sh configs`. `./install.sh configs` registers the clone by writing
`$XDG_STATE_HOME/proscenio/dotfiles.toml` (`~/.local/state/proscenio/dotfiles.toml` by default) with the clone's
path and the installed commit.

`./install.sh update` does the package and configs steps from a terminal, sets up
[unlocking the keyring at login](#keyring) and updates the greetd files of the proscenio login
screen. The shell's update leaves out the last two.

## License

GPL-3.0. Much of `home/.config/hypr` started in
[end-4/dots-hyprland](https://github.com/end-4/dots-hyprland).
