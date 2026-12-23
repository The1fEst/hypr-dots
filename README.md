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
| What to install | `dots`: the shell with these configs and the apps they use. `shell`: the shell's package, without the other configs |
| Make fish the login shell | `yes` or `no` |

The login screen, unlocking the keyring at login and the brightness of external monitors are set up in
the shell's Settings → System → Optional features.

In the clone, each step also runs on its own, and running one again is safe:

| Command | What it does |
|---|---|
| `./install.sh all` | runs `packages`, `configs`, `system` and `shell` without questions |
| `./install.sh packages` | installs `paru` if it is missing, builds and installs the shell from proscenio's `packaging/PKGBUILD`, mayido from `packaging/arch` of its clone in `~/.cache/mayido/source`, and the `hypr-dots` meta package from `pkg/`, which also makes `prefer-dark` the system's default color scheme, and removes the `illogical-impulse-*` packages it replaces |
| `./install.sh configs` | copies the configs in `home/` into `$HOME`, enables the session's user units and records the installed commit in `~/.local/state/hypr-dots/installed-commit` |
| `./install.sh update` | rebuilds and installs the `hypr-dots` meta package, and mayido first when it is missing, when the installed one is not the `pkgver-pkgrel` of `pkg/hypr-dots/PKGBUILD`, removes the Google Sans copies in `~/.local/share/fonts` once the shell's package has installed them, then runs `configs` |
| `./install.sh system` | enables `mayidod.service`, Bluetooth and NetworkManager, sets the default apps, the GTK font and dark scheme and the Darkly Qt style, and does the same Google Sans removal |
| `./install.sh shell` | makes fish the login shell, which kitty starts |
| `./install.sh diff` | shows how the configs in `$HOME` differ from `home/` |

The shell's PKGBUILD is downloaded into `~/.cache/proscenio/package` and builds `main` of
`The1fEst/proscenio`, the same way the shell's own Shell update button does.

## Install Arch Linux with hypr-dots

The [installer of proscenio](https://the1fest.github.io/proscenio/docs/installer) installs Arch Linux with
the shell from the Arch Linux ISO. Its `Dotfiles` choice `hypr-dots`, `DOTFILES=hypr-dots` in an answers
file, clones this repository into `~/.local/share/hypr-dots` of the new user and runs `install.sh all` from
there. That page also has the command that binds the system partition to Secure Boot again.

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
none of them. Which windows are games and where they open is set in the shell's Settings → Apps →
Games.

The keys of the shell's own features, such as its panels, search, screenshots and recording, volume,
media, brightness, the keyboard layout, the lock screen and its settings, are not in this config
either. The shell writes them into `settings/binds.lua` and leaves out every key that something else
binds, so a bind in `custom/keybinds.lua` replaces the shell's on the same key. An `unbind`, `rebind`
or `alsobind` there runs before the shell's binds and does not reach them; the Keyboard page of the
shell's settings changes and removes them. proscenio's
[documentation](https://github.com/The1fEst/proscenio/blob/main/docs/docs/shortcuts.md#default-keys)
lists the keys.

The session's units are `proscenio`, which the shell's package wants from `hyprland-session.target`, and `hypridle`, wanted by the same target, and
`oo7-daemon`, wanted by `default.target`.

## Keyring

[oo7](https://github.com/linux-credentials/oo7) serves the Secret Service, `org.freedesktop.secrets`.
`configs` enables its `oo7-daemon.service` without starting it. While GNOME Keyring is installed and its
units are not masked, it can still take the name at login. Switching from GNOME Keyring and unlocking oo7
at login are set up in the shell's Settings → System → Optional features.

## Window bars

The window bars are drawn by the `proscenio_hyprland` Hyprland plugin from the
[proscenio](https://github.com/The1fEst/proscenio) repository. The shell installs and updates it from
Settings → Appearance → Windows → Title bars (Install/Update), rebuilds it after a Hyprland update and loads it at
session start. Which windows get a bar, the buttons, the colors, the window rules and the fullscreen toggle
are documented in proscenio's `docs/docs/title-bars.md`. The dots set none of them.

## Opening files

`~/.local/bin/xdg-open` shadows `/usr/bin/xdg-open`. When the file it is given has no default program
for its MIME type, such as an executable or an ISO image, it opens Dolphin with the file selected
instead of letting xdg-open's fallback start a browser. Everything else goes to `/usr/bin/xdg-open`.

## Updates

hypr-dots updates from a terminal, from any directory:

```sh
hypr-dots-update
```

The command pulls the clone that `install.sh` last installed from and runs `./install.sh update` in it. `install.sh`
records that clone in `~/.local/state/hypr-dots/clone`.

If the command is missing or reports that no clone is recorded, run this once in the clone. It installs the
command and records the clone:

```sh
git pull --ff-only && ./install.sh update
```

`./install.sh update` lists the commits installed since the previous run. The shell's own buttons update the
shell and the system packages, not hypr-dots.

## License

GPL-3.0. Much of `home/.config/hypr` started in
[end-4/dots-hyprland](https://github.com/end-4/dots-hyprland).
