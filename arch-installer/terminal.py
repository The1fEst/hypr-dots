from dataclasses import dataclass

from rich.text import Text
from textual.scrollbar import ScrollBarRender
from textual.widgets import Input

import answers as rules


@dataclass(frozen=True)
class Glyphs:
    check: str
    pointer: str
    separator: str
    vertical_arrows: str
    bar: str


UNICODE_GLYPHS = Glyphs("√", "►", "·", "↑↓", "█▒░")
ASCII_GLYPHS = Glyphs("ok", ">", "-", "Up/Down", "#=.")


class PlainScrollBarRender(ScrollBarRender):
    # The font of the Linux console lacks the eighth blocks that the default one draws.
    VERTICAL_BARS = [" "]
    HORIZONTAL_BARS = [" "]


def create_text(text: str, style: str = "") -> Text:
    return Text(text, style=style)


def format_bytes(size: int) -> str:
    if size >= rules.GIB:
        return f"{size // rules.GIB} GiB"
    return f"{size // 1024**2} MiB"


class PlainInput(Input):
    @property
    def _value(self) -> Text:
        if self.password and self.app.glyphs is ASCII_GLYPHS:
            return Text("*" * len(self.value), no_wrap=True, overflow="ignore", end="")
        return super()._value
