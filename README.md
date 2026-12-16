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
| How to log in | `automatic`: SDDM logs in by itself and the shell's lock screen asks for the password, which also unlocks the keyring if one is installed, as `dots` does. `password`: SDDM asks for it. `keep`: the login stays as it is, which is the only answer when another display manager than SDDM is enabled |
| Make fish the login shell | `yes` or `no` |

Automatic login depends on the shell's lock at start. The installer first writes `launchOnStartup = true`
under `[lock]` into `~/.config/proscenio/config.toml` and reads it back, and only then writes
`/etc/sddm.conf.d/90-hypr-dots-login.conf`. When the setting cannot be written, the shell's unit is not
enabled or another SDDM file names another session, SDDM asks for the password. When another SDDM file
names the user to log in, the installer stops and asks to remove that section. Turning the lock at start
off in the shell's settings later leaves the session open to anyone who starts the machine, so run
`./install.sh login password` first.

In the clone, each step also runs on its own, and running one again is safe:

| Command | What it does |
|---|---|
| `./install.sh all` | runs `packages`, `configs`, `system` and `shell` without questions |
| `./install.sh packages` | installs `paru` if it is missing, builds and installs the shell from proscenio's `packaging/PKGBUILD`, mayido from `packaging/arch` of its clone in `~/.cache/mayido/source`, and the `hypr-dots` meta package from `pkg/`, removes the `illogical-impulse-*` packages it replaces, and removes `gnome-keyring` unless another package or a PAM rule that is not `optional` needs it |
| `./install.sh configs` | copies the configs in `home/` into `$HOME`, enables the session's user units, masks the user units of `gnome-keyring` if it is installed, and registers the clone with the shell for updates |
| `./install.sh update` | rebuilds and installs the `hypr-dots` meta package when the installed one is not the `pkgver-pkgrel` of `pkg/hypr-dots/PKGBUILD`, adds `pam_oo7.so` to the PAM files as `system` does, removes `gnome-keyring` unless another package or a PAM rule that is not `optional` needs it, removes the Google Sans copies in `~/.local/share/fonts` once the shell's package has installed them, then runs `configs` |
| `./install.sh system` | adds the user to `video` and `i2c`, loads `i2c-dev`, enables `mayidod.service`, Bluetooth and NetworkManager, sets the default apps, the GTK font and dark scheme and the Darkly Qt style, does the same Google Sans removal, and adds `pam_oo7.so` to the PAM files that use `pam_gnome_keyring.so` |
| `./install.sh shell` | makes fish the login shell, which kitty starts |
| `./install.sh login automatic` | installs and enables SDDM, adds `pam_oo7.so` to the PAM files as `system` does, turns on the shell's lock at start and makes SDDM log the user in by itself |
| `./install.sh login password` | installs and enables SDDM, adds `pam_oo7.so` to the PAM files as `system` does, and makes SDDM ask for the password |
| `./install.sh diff` | shows how the configs in `$HOME` differ from `home/` |

The shell's PKGBUILD is downloaded into `~/.cache/proscenio/package` and builds `main` of
`The1fEst/proscenio`, the same way the shell's own Shell update button does.

## Install Arch Linux with hypr-dots

From the [Arch Linux ISO](https://archlinux.org/download/), started in UEFI mode and connected to the
network, as root:

```bash
curl -fsSLO https://raw.githubusercontent.com/The1fEst/hypr-dots/main/install-arch.sh && bash install-arch.sh
```

`install-arch.sh` asks everything first, shows what it erases and then works unattended. It clones `main`
of this repository into `~/.local/share/hypr-dots` of the new user and runs `install.sh` from there.
`HYPR_DOTS_URL` and `HYPR_DOTS_BRANCH` in the environment name another source. The log is
`/var/log/install-arch.log`, on the ISO and in the new system.

It installs to a whole disk, after its name is typed, or into the largest free space of a GPT disk,
where it leaves the existing partitions as they are. Either needs 31 GiB plus the swap. The system beside
it starts from the boot menu of the firmware, not from that of systemd-boot. If the installation into
free space fails, it removes the two partitions it added.

| Part | Setup |
|---|---|
| Partitions | a 1 GiB EFI system partition on `/efi`, and LUKS2 with btrfs |
| Subvolumes | `@` on `/`, `@home`, `@log` on `/var/log`, `@pkg` on `/var/cache/pacman/pkg` and `@swap` with the swap file |
| Boot | systemd-boot and a unified kernel image, `EFI/Linux/arch-linux.efi` |
| Hibernation | works when the swap file holds the memory in use, with an NVIDIA card also its video memory |
| Users | the user is in `wheel` and uses sudo with a password; root is locked |

### What the encryption protects

With a TPM 2, the disk opens with the TPM and the disk password together, so a copy of the disk cannot be
attacked by guessing the password. The boot prompt calls the password a "LUKS2 token PIN" or
"TPM2 PIN". Without a TPM 2, the password alone opens the disk, and its strength is what protects a
stolen disk.

The recovery key opens the disk in either case, without the password and the TPM. The installer shows it
once; it belongs somewhere other than the machine. With a TPM, Ctrl+D at the password prompt leads to the
prompt for the recovery key.

- **Protected**: everything but the EFI system partition, the swap file and a hibernated session
  included, while the machine is off or hibernated.
- **Not protected while running or asleep**: after the disk is opened, its key is in memory until the
  machine is off. The lock screen guards the session, not the key.
- **Not protected without Secure Boot**: the EFI system partition is not encrypted. Someone with access to
  the machine can replace the boot files with ones that record the password. The TPM does not notice
  this, since the key is not bound to the boot files.

Discards stay off: the SSD is not told which blocks are free, since that would show an attacker how full
the disk is. To turn them on, edit `/etc/kernel/cmdline` and run `sudo mkinitcpio -P`: with a TPM, append
`,discard` to the value of `rd.luks.options`, and without one, add `rd.luks.options=discard`.

### Secure Boot

When asked for, the installer creates keys with `sbctl` and signs the boot loader and the kernel image,
which pacman hooks repeat after updates. If the firmware is in setup mode, it enrolls the keys together
with Microsoft's. Otherwise two steps are left:

1. Delete the Secure Boot keys in the firmware settings, which puts it into setup mode.
2. Run `sudo sbctl enroll-keys --microsoft` in the new system, reboot and turn Secure Boot on in the
   firmware if it is still off. If `sbctl` names immutable files, run `sudo chattr -i` on them first.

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
`pam_gnome_keyring.so` line in `/etc/pam.d` below itself with `pam_oo7.so`. The original of each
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

`./install.sh update` does the package and configs steps from a terminal and sets up
[unlocking the keyring at login](#keyring), which the shell's update leaves out.

## License

GPL-3.0. Much of `home/.config/hypr` started in
[end-4/dots-hyprland](https://github.com/end-4/dots-hyprland).
