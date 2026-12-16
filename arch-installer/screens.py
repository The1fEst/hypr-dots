import time
from collections.abc import Callable
from enum import Enum

from rich.text import Text
from textual.app import ComposeResult
from textual.binding import Binding
from textual.containers import Horizontal, Vertical, VerticalScroll
from textual.screen import Screen
from textual.widgets import Input, Log, OptionList, Static

import answers as rules
from backend import Installation
from editors import Editor, SystemSizeEditor, SwapEditor
from items import ITEMS, LABEL_WIDTH, Item
from terminal import Field, Glyphs, PlainInput, PlainOptionList, create_text

OUTPUT_LINE_COUNT = 7


class ExitAction(Enum):
    QUIT = "quit"
    PRINT_COMMANDS = "print commands"
    RESTART = "restart"


class Hints(Static):
    def show(self, text: str, glyphs: Glyphs) -> None:
        self.update(create_text(text.replace("{arrows}", glyphs.vertical_arrows)))


class Header(Horizontal):
    def compose(self) -> ComposeResult:
        yield Static(create_text(f"hypr-dots {self.app.glyphs.separator} Arch Linux", "bold"), id="title")
        yield Static(create_text(self.app.describe_status()), id="status")


class MenuScreen(Screen):
    BINDINGS = [
        Binding("escape", "leave_editor", show=False),
        Binding("slash", "search", show=False),
    ]

    def compose(self) -> ComposeResult:
        yield Header()
        with Horizontal(id="content"):
            yield PlainOptionList(id="items", compact=True)
            yield Vertical(id="pane")
        yield Hints()

    def on_mount(self) -> None:
        self.show_items(0)
        self.query_one("#items").focus()

    def on_screen_resume(self) -> None:
        self.show_status()
        self.show_items(self.query_one("#items", OptionList).highlighted or 0)
        self.show_explanation()

    def show_status(self) -> None:
        self.query_one("#status", Static).update(create_text(self.app.describe_status()))

    def show_items(self, highlighted_index: int) -> None:
        missing_items = rules.find_missing_items(self.app.answers)
        options = self.query_one("#items", OptionList)
        rows = []
        for item in ITEMS:
            value = item.read_value(self.app)
            is_missing = item.name in missing_items or (item.name == "Install" and missing_items)
            row = create_text(f"{item.name:<{LABEL_WIDTH}}", "bold")
            row.append(value, "bold red" if is_missing else "not bold")
            rows.append(row)
        options.set_options(rows)
        options.highlighted = highlighted_index

    @property
    def highlighted_item(self) -> Item:
        return ITEMS[self.query_one("#items", OptionList).highlighted or 0]

    def is_editing(self) -> bool:
        return bool(self.query(Editor))

    def explain(self, item: Item) -> Text:
        app = self.app
        if item.name == "Install":
            missing_items = rules.find_missing_items(app.answers)
            if missing_items:
                return create_text(f"Still missing: {', '.join(missing_items)}.")
            text = "Shows the recovery key and a summary before anything is changed."
            if app.network_error:
                text = f"{app.network_error}\n\nEnter checks the network again."
            return create_text(text)
        if item.name == "Secure Boot":
            return create_text(app.explain_secure_boot())
        if item.name == "System size" and not app.computer.has_tpm:
            return create_text("Without a TPM 2 the system, the home and the swap share one encrypted partition.")
        choice = app.answers.disk_choice
        if item.name in ("System size", "Swap") and choice is None:
            return create_text(f"Choose the disk first.\n\n{item.explanation}")
        if item.name in ("System size", "Swap", "Disk") and choice is not None:
            drawing = app.draw_disk(choice, app.answers.system_gib, app.answers.swap_gib)
            return Text("\n\n").join([create_text(item.explanation), drawing])
        return create_text(item.explanation)

    def show_explanation(self) -> None:
        if self.is_editing():
            return
        pane = self.query_one("#pane")
        pane.remove_children()
        pane.mount(Static(self.explain(self.highlighted_item)))
        self.query_one(Hints).show(
            "{arrows} choose   Enter change   / search   Ctrl+C quit, nothing is changed", self.app.glyphs
        )

    def on_option_list_option_highlighted(self, event: OptionList.OptionHighlighted) -> None:
        if event.option_list.id == "items":
            self.show_explanation()

    async def on_option_list_option_selected(self, event: OptionList.OptionSelected) -> None:
        if event.option_list.id == "items":
            await self.open_item(ITEMS[event.option_index])

    async def action_search(self) -> None:
        if self.highlighted_item.has_search and not self.is_editing():
            await self.open_item(self.highlighted_item)

    async def open_item(self, item: Item) -> None:
        app = self.app
        await self.action_leave_editor()
        if item.name == "Install":
            if app.network_error:
                app.repeat_network_check()
            elif not rules.find_missing_items(app.answers):
                app.push_screen(RecoveryKeyScreen())
            return
        needs_disk = item.editor in (SystemSizeEditor, SwapEditor)
        if needs_disk and app.answers.disk_choice is None:
            return
        if item.editor is SystemSizeEditor and not app.computer.has_tpm:
            return
        pane = self.query_one("#pane")
        await pane.remove_children()
        editor = item.editor()
        await pane.mount(editor)
        self.query_one("#items").can_focus = False
        self.query_one(Hints).show(editor.HINTS, app.glyphs)

    async def action_leave_editor(self) -> None:
        if not self.is_editing():
            return
        await self.query_one("#pane").remove_children()
        items = self.query_one("#items", OptionList)
        items.can_focus = True
        items.focus()
        self.show_items(items.highlighted or 0)
        self.show_explanation()

    async def on_editor_closed(self) -> None:
        await self.action_leave_editor()


class PageScreen(Screen):
    BINDINGS = [
        Binding("pageup", "scroll_page('up')", show=False),
        Binding("pagedown", "scroll_page('down')", show=False),
    ]

    def action_scroll_page(self, direction: str) -> None:
        getattr(self.query_one(".page"), f"scroll_page_{direction}")()


class RecoveryKeyScreen(PageScreen):
    BINDINGS = [Binding("escape", "app.pop_screen", show=False)]

    def compose(self) -> ComposeResult:
        groups = self.app.answers.recovery_key.split("-")
        yield Header()
        with VerticalScroll(classes="page"):
            yield Static(create_text("Recovery key", "bold"))
            yield Static(
                create_text(
                    "Write this down and keep it away from this computer. It opens the encrypted disk when the "
                    "password or the TPM cannot, for example after a firmware update. "
                    "It cannot be shown after the installation."
                )
            )
            yield Static(create_text(f"{'-'.join(groups[:4])}-\n{'-'.join(groups[4:])}", "bold"), id="recovery-key")
        with Vertical(classes="question"):
            yield Static(create_text("To go on, type its last group:"))
            yield Field(PlainInput())
            yield Static(classes="error")
        yield Hints()

    def on_mount(self) -> None:
        self.query_one(Hints).show("Enter go on   Esc back to the menu", self.app.glyphs)
        self.query_one(Input).focus()

    def on_input_submitted(self, event: Input.Submitted) -> None:
        if event.value.strip().lower() != self.app.answers.recovery_key.rpartition("-")[2]:
            self.query_one(".error", Static).update(create_text("That is not the last group."))
            return
        self.app.switch_screen(SummaryScreen())


class SummaryScreen(PageScreen):
    BINDINGS = [Binding("escape", "app.pop_screen", show=False)]

    @property
    def expected_word(self) -> str:
        choice = self.app.answers.disk_choice
        return choice.disk.name if choice.is_whole else "yes"

    def compose(self) -> ComposeResult:
        app = self.app
        choice = app.answers.disk_choice
        rows = [f"{item.name:<{LABEL_WIDTH}}{item.read_value(app)}" for item in ITEMS[:-1]]
        yield Header()
        with VerticalScroll(classes="page"):
            yield Static(app.describe_erasure(choice), classes="gap")
            yield Static(app.draw_disk(choice, app.answers.system_gib, app.answers.swap_gib), classes="gap")
            yield Static(create_text("\n".join(rows)))
        with Vertical(classes="question"):
            question = f"Type {self.expected_word} to "
            question += f"erase {choice.disk.name} and install:" if choice.is_whole else "install:"
            yield Static(create_text(question))
            yield Field(PlainInput())
            yield Static(classes="error")
        yield Hints()

    def on_mount(self) -> None:
        self.query_one(Hints).show("Enter install   PgUp PgDn scroll   Esc back to the menu", self.app.glyphs)
        self.query_one(Input).focus()

    def on_input_submitted(self, event: Input.Submitted) -> None:
        if event.value.strip() != self.expected_word:
            self.query_one(".error", Static).update(create_text(f"That is not {self.expected_word}."))
            return
        self.app.start_installation()


class ProgressScreen(Screen):
    BINDINGS = [Binding("l", "open_log", show=False)]

    def __init__(self, installation: Installation, steps: list[str]) -> None:
        super().__init__()
        self.installation = installation
        self.steps = steps
        self.start_time = time.monotonic()
        self.is_interrupt_pending = False

    def compose(self) -> ComposeResult:
        yield Header()
        yield Static(id="steps")
        yield Static(id="output")
        yield Hints()

    def on_mount(self) -> None:
        self.show_hints()
        self.progress_timer = self.set_interval(0.5, self.update_progress)
        self.update_progress()

    def show_hints(self) -> None:
        self.query_one(Hints).show("l the full log   Ctrl+C stop", self.app.glyphs)

    def describe_steps(self) -> Text:
        glyphs = self.app.glyphs
        done_titles = [title for title in self.installation.log.titles if title in self.steps]
        seconds = int(time.monotonic() - self.start_time)
        text = create_text(f"Installing, {seconds // 60}:{seconds % 60:02}\n\n", "bold")
        for step in self.steps:
            is_current = bool(done_titles) and step == done_titles[-1]
            marker = glyphs.pointer if is_current else glyphs.check if step in done_titles else ""
            text.append(f"{marker:<3}{step}\n", "bold" if is_current else "")
        return text

    def update_progress(self) -> None:
        return_code = self.installation.poll()
        self.installation.log.read()
        self.query_one("#steps", Static).update(self.describe_steps())
        output = [line for line in self.installation.log.lines if line][-OUTPUT_LINE_COUNT:]
        width = max(self.size.width - 2, 20)
        self.query_one("#output", Static).update(create_text("\n".join(line[:width] for line in output)))
        if return_code is not None:
            self.progress_timer.stop()
            self.app.finish_installation(self.installation, return_code)

    def action_open_log(self) -> None:
        self.app.push_screen(LogScreen(self.installation))

    def interrupt(self) -> None:
        if not self.is_interrupt_pending:
            self.is_interrupt_pending = True
            self.query_one(Hints).show(
                "Ctrl+C again stops the installation and leaves the disk unfinished", self.app.glyphs
            )
            self.interrupt_timer = self.set_timer(5, self.forget_interrupt)
            return
        self.interrupt_timer.stop()
        self.query_one(Hints).show("Stopping, this takes a moment", self.app.glyphs)
        self.installation.interrupt()

    def forget_interrupt(self) -> None:
        self.is_interrupt_pending = False
        self.show_hints()


class LogScreen(Screen):
    BINDINGS = [Binding("escape,l,q", "app.pop_screen", show=False)]

    def __init__(self, installation: Installation) -> None:
        super().__init__()
        self.installation = installation
        self.line_count = 0

    def compose(self) -> ComposeResult:
        yield Header()
        yield Log()
        yield Hints()

    def on_mount(self) -> None:
        self.query_one(Hints).show("{arrows} PgUp PgDn scroll   Esc back", self.app.glyphs)
        self.query_one(Log).focus()
        self.update_log()
        self.set_interval(0.5, self.update_log)

    def update_log(self) -> None:
        lines = self.installation.log.lines[self.line_count :]
        self.line_count += len(lines)
        self.query_one(Log).write_lines(lines)


class ActionList(PlainOptionList):
    BINDINGS = [
        Binding("pageup", "screen.scroll_page('up')", show=False),
        Binding("pagedown", "screen.scroll_page('down')", show=False),
    ]


class OutcomeScreen(PageScreen):
    BINDINGS = [Binding("l", "open_log", show=False)]

    def __init__(self, installation: Installation, return_code: int) -> None:
        super().__init__()
        self.installation = installation
        self.return_code = return_code

    def compose(self) -> ComposeResult:
        log = self.installation.log
        has_failed = self.return_code != 0
        yield Header()
        with VerticalScroll(classes="page"):
            yield Static(create_text("The installation failed" if has_failed else "Arch Linux is installed", "bold"))
            yield Static(create_text(self.installation.read_outcome()), classes="gap", id="outcome")
            if has_failed:
                last_lines = log.lines[: log.lines.index("==> Failed")] if "==> Failed" in log.lines else log.lines
                last_lines = [line for line in last_lines if line][-OUTPUT_LINE_COUNT:]
                yield Static(create_text("\n".join(last_lines)), classes="gap")
        yield ActionList(*(create_text(label) for label, _ in self.list_actions()), compact=True, id="actions")
        yield Hints()

    def list_actions(self) -> list[tuple[str, Callable[[], object]]]:
        leave_action = ("Leave to the shell", lambda: self.app.exit(ExitAction.QUIT))
        if self.return_code:
            return [("Back to the menu, with the same answers", self.return_to_menu), leave_action]
        return [("Restart the computer", lambda: self.app.exit(ExitAction.RESTART)), leave_action]

    def on_mount(self) -> None:
        self.show_hints()

    def show_hints(self) -> None:
        self.query_one(Hints).show("{arrows} choose   Enter do it   PgUp PgDn scroll   l the full log", self.app.glyphs)
        self.query_one("#actions").focus()

    def on_option_list_option_selected(self, event: OptionList.OptionSelected) -> None:
        if not event.option_list.disabled:
            self.list_actions()[event.option_index][1]()

    def action_open_log(self) -> None:
        if not self.query_one("#actions").disabled:
            self.app.push_screen(LogScreen(self.installation))

    def return_to_menu(self) -> None:
        self.query_one("#actions").disabled = True
        self.query_one(Hints).show("Looking at the disks again", self.app.glyphs)
        self.app.return_to_menu(self)

    def show_error(self, error: str) -> None:
        self.query_one("#outcome", Static).update(create_text(error))
        self.query_one("#actions").disabled = False
        self.show_hints()
