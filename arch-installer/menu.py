import argparse
import locale
import os
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

from rich.text import Text
from textual import work
from textual.app import App
from textual.binding import Binding
from textual.scrollbar import ScrollBar
from textual.widgets import Static

import answers as rules
from answers import Answers, Computer, DiskChoice
from backend import Backend, BackendError, Installation
from catalog import (
    KeymapRow,
    Layout,
    Locale,
    TimeZone,
    find_console_keymap,
    parse_keymap_rows,
    parse_layouts,
    read_locales,
    read_time_zones,
)
from screens import ExitAction, MenuScreen, OutcomeScreen, ProgressScreen
from terminal import ASCII_GLYPHS, UNICODE_GLYPHS, Glyphs, PlainScrollBarRender, create_text, format_bytes

LOG_PATH = Path("/var/log/install-arch.log")
BAR_WIDTH = 38


@dataclass(frozen=True)
class Catalog:
    layouts: list[Layout]
    keymap_rows: list[KeymapRow]
    keymaps: list[str]
    locales: list[Locale]
    time_zones: list[TimeZone]


class InstallerApp(App[ExitAction]):
    ENABLE_COMMAND_PALETTE = False
    BINDINGS = [Binding("ctrl+c,ctrl+q", "interrupt", show=False, priority=True)]
    CSS = """
    * {
        scrollbar-size-vertical: 1;
        scrollbar-size-horizontal: 0;
        scrollbar-color: ansi_white;
        scrollbar-color-hover: ansi_white;
        scrollbar-color-active: ansi_white;
    }
    Header { height: 1; }
    #title { width: 1fr; }
    #status { width: auto; }
    #content { height: 1fr; }
    #items { width: 35; height: 1fr; max-height: 100%; }
    #pane { width: 1fr; padding: 0 0 0 1; border-left: solid ansi_bright_black; }
    .-ascii #pane { border-left: ascii ansi_bright_black; }
    Hints { height: 1; dock: bottom; text-style: reverse; }
    Editor { height: 1fr; }
    SearchList { height: 1fr; }
    OptionList { border: none; height: auto; max-height: 50%; text-wrap: nowrap; text-overflow: clip; }
    OptionList:focus { border: none; }
    SearchList OptionList { height: 1fr; max-height: 100%; }
    SearchList .option-list--option-highlighted { background: ansi_white; color: ansi_black; }
    Field { height: 1; margin: 0 0 1 0; }
    Field Static { width: 1; }
    Input { border: none; width: 1fr; height: 1; padding: 0; }
    Input:focus { border: none; }
    Input .input--selection { background: ansi_white; color: ansi_black; }
    .note, .gap, .layouts { margin: 0 0 1 0; }
    .error { color: ansi_red; text-style: bold; }
    .page { height: 1fr; padding: 1 2 0 2; }
    .question { height: auto; padding: 1 2 0 2; }
    #recovery-key { margin: 1 0; }
    #steps { height: auto; padding: 1 1 0 1; }
    #output { height: 1fr; padding: 0 1; }
    #actions { max-height: 3; margin: 0 2 1 2; }
    Log { height: 1fr; border: none; }
    """

    def __init__(
        self, backend: Backend, computer: Computer, catalog: Catalog, steps: list[str], glyphs: Glyphs
    ) -> None:
        super().__init__(ansi_color=True)
        self.backend = backend
        self.computer = computer
        self.catalog = catalog
        self.steps = steps
        self.glyphs = glyphs
        self.answers = Answers(
            video_drivers=list(computer.video_drivers),
            has_secure_boot=computer.is_in_setup_mode,
            recovery_key=rules.create_recovery_key(),
        )
        self.has_exact_keymap = True
        self.is_console = os.environ.get("TERM") == "linux" and not backend.is_dry_run
        self.network_status = "..."
        self.network_error = ""
        self.installation: Installation | None = None
        self.installation_code = 0

    async def on_mount(self) -> None:
        self.theme = "ansi-dark"
        self.set_class(self.glyphs is ASCII_GLYPHS, "-ascii")
        self.set_layouts(self.answers.layouts)
        await self.push_screen(MenuScreen())
        self.check_network()

    @work(exclusive=True, group="network")
    async def check_network(self) -> None:
        try:
            await self.backend.check_network()
        except BackendError as error:
            self.network_error = str(error)
        self.network_status = "no" if self.network_error else self.glyphs.check
        self.show_network()

    def repeat_network_check(self) -> None:
        self.network_error = ""
        self.network_status = "..."
        self.show_network()
        self.check_network()

    def show_network(self) -> None:
        for screen in self.screen_stack:
            for status in screen.query("#status").results(Static):
                status.update(create_text(self.describe_status()))
        if isinstance(self.screen, MenuScreen):
            self.screen.show_explanation()

    def describe_status(self) -> str:
        tpm_status = self.glyphs.check if self.computer.has_tpm else "no"
        return f"TPM 2 {tpm_status}   UEFI {self.glyphs.check}   net {self.network_status}"

    def explain_secure_boot(self) -> str:
        reason = (
            "Without Secure Boot a thief who has the whole computer can read the system partition and try out "
            "passwords on the hash of yours."
        )
        if not self.computer.has_tpm:
            reason = "Secure Boot keeps others from replacing the boot files that ask for the disk password."
        if self.computer.is_in_setup_mode:
            return f"{reason}\n\nThe firmware is in setup mode, so the installer can enroll the keys."
        return (
            f"{reason}\n\nThe firmware is not in setup mode. With yes the boot files are signed, and the two steps "
            "that are left are shown at the end."
        )

    def set_layouts(self, layouts: list[Layout]) -> None:
        self.answers.layouts = rules.arrange_layouts(layouts)
        self.answers.keymap, self.has_exact_keymap = find_console_keymap(
            self.answers.layouts[0], self.catalog.keymap_rows, self.catalog.keymaps
        )
        if self.is_console:
            try:
                self.backend.load_keymap(self.answers.keymap)
            except BackendError:
                self.is_console = False

    def choose_sizes(self, choice: DiskChoice) -> tuple[int, int]:
        if choice == self.answers.disk_choice:
            return self.answers.system_gib, self.answers.swap_gib
        return rules.choose_default_sizes(choice.volume_gib, self.computer.memory_gib, self.computer.has_tpm)

    def describe_erasure(self, choice: DiskChoice) -> Text:
        disk = choice.disk
        if not choice.is_whole:
            return create_text(f"The partitions on {disk.name} stay as they are. Only its largest free space is used.")
        if not disk.partitions:
            return create_text(
                f"Everything on {disk.name} is erased. It has no partitions or file systems that were recognized.",
                "bold red",
            )
        rows = [
            f"  {partition.name}  {format_bytes(partition.size_bytes)}  {partition.content}"
            for partition in disk.partitions
        ]
        return create_text("\n".join([f"Everything on {disk.name} is erased:", *rows]), "bold red")

    def draw_disk(self, choice: DiskChoice, system_gib: int, swap_gib: int) -> Text:
        parts = [("ESP", rules.ESP_GIB), ("system", system_gib)]
        if self.computer.has_tpm:
            parts.append(("home", choice.volume_gib - system_gib))
        bar = rules.draw_bar(parts, BAR_WIDTH, self.glyphs.bar)
        rows = [
            f"{glyph} {name:<7}{size} GiB{f', {swap_gib} GiB of it swap' if name == 'system' and swap_gib else ''}"
            for (name, size), glyph in zip(parts, self.glyphs.bar, strict=False)
        ]
        return create_text("\n".join([bar, *rows]))

    def start_installation(self) -> None:
        if self.backend.is_dry_run:
            self.exit(ExitAction.PRINT_COMMANDS)
            return
        if self.installation is None:
            self.installation = self.backend.install(rules.format_answers(self.answers, self.computer))
            self.switch_screen(ProgressScreen(self.installation, self.steps))

    def finish_installation(self, installation: Installation, return_code: int) -> None:
        self.installation_code = return_code
        while not isinstance(self.screen, ProgressScreen):
            self.pop_screen()
        self.switch_screen(OutcomeScreen(installation, return_code))

    @work(thread=True, exclusive=True)
    def return_to_menu(self, outcome_screen: OutcomeScreen) -> None:
        try:
            computer = self.backend.describe_computer()
        except BackendError as error:
            self.call_from_thread(outcome_screen.show_error, str(error))
            return
        self.call_from_thread(self.replace_computer, computer)

    def replace_computer(self, computer: Computer) -> None:
        answers = self.answers
        choice = answers.disk_choice
        self.computer = computer
        self.installation = None
        self.installation_code = 0
        answers.disk_choice = next(
            (
                offered_choice
                for offered_choice in rules.list_disk_choices(computer)
                if (offered_choice.disk.name, offered_choice.is_whole) == (choice.disk.name, choice.is_whole)
            ),
            None,
        )
        if answers.disk_choice and answers.system_gib not in rules.find_system_range(
            answers.disk_choice.volume_gib, answers.swap_gib, computer.has_tpm
        ):
            answers.system_gib, answers.swap_gib = rules.choose_default_sizes(
                answers.disk_choice.volume_gib, computer.memory_gib, computer.has_tpm
            )
        self.pop_screen()

    def action_interrupt(self) -> None:
        progress = next((screen for screen in self.screen_stack if isinstance(screen, ProgressScreen)), None)
        if progress is None:
            self.exit(ExitAction.QUIT)
            return
        if self.screen is not progress:
            self.pop_screen()
        progress.interrupt()


def choose_glyphs(is_ascii_forced: bool) -> Glyphs:
    terminal = os.environ.get("TERM", "")
    has_unicode = locale.getpreferredencoding(False).upper() in ("UTF-8", "UTF8")
    if is_ascii_forced or not has_unicode or terminal in ("", "dumb") or terminal.startswith("vt"):
        return ASCII_GLYPHS
    return UNICODE_GLYPHS


def read_catalog(directory: Path, backend: Backend) -> Catalog:
    i18n = Path("/usr/share/i18n")
    return Catalog(
        parse_layouts((directory / "xkb-layouts.tsv").read_text()),
        parse_keymap_rows(Path("/usr/share/systemd/kbd-model-map").read_text()),
        backend.list_keymaps(),
        read_locales(i18n / "SUPPORTED", i18n / "locales"),
        read_time_zones(Path("/usr/share/zoneinfo")),
    )


def main() -> int:
    parser = argparse.ArgumentParser(prog="install-arch.sh")
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--ascii", action="store_true")
    options = parser.parse_args()
    directory = Path(__file__).resolve().parent
    backend = Backend(directory, LOG_PATH, options.dry_run)
    ScrollBar.renderer = PlainScrollBarRender
    print("Looking at the computer, this takes a few seconds.", flush=True)
    try:
        app = InstallerApp(
            backend,
            backend.describe_computer(),
            read_catalog(directory, backend),
            backend.list_steps(),
            choose_glyphs(options.ascii),
        )
    except (BackendError, OSError) as error:
        print(error, file=sys.stderr)
        return 1
    action = app.run()
    if action is ExitAction.PRINT_COMMANDS:
        return backend.print_commands(rules.format_answers(app.answers, app.computer))
    if action is ExitAction.RESTART:
        return subprocess.run(["systemctl", "reboot"], check=False).returncode
    return app.return_code or app.installation_code


if __name__ == "__main__":
    sys.exit(main())
