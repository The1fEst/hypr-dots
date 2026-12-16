from collections.abc import Callable
from dataclasses import dataclass
from typing import TYPE_CHECKING

import answers as rules
from editors import (
    DiskEditor,
    Editor,
    HostNameEditor,
    KeyboardEditor,
    LocaleEditor,
    SecureBootEditor,
    SwapEditor,
    SystemSizeEditor,
    TimeZoneEditor,
    UserEditor,
    VideoDriverEditor,
)

if TYPE_CHECKING:
    from menu import InstallerApp

LABEL_WIDTH = 14


@dataclass(frozen=True)
class Item:
    name: str
    read_value: Callable[["InstallerApp"], str]
    explanation: str
    editor: type[Editor] | None
    has_search: bool = False


def read_disk(app: "InstallerApp") -> str:
    choice = app.answers.disk_choice
    if choice is None:
        return "required"
    return f"{choice.disk.name}, {'whole disk' if choice.is_whole else 'free space'}"


def read_system_size(app: "InstallerApp") -> str:
    if not app.computer.has_tpm:
        return "everything"
    if app.answers.disk_choice is None:
        return "after the disk"
    return f"{app.answers.system_gib} GiB"


def read_swap(app: "InstallerApp") -> str:
    return "after the disk" if app.answers.disk_choice is None else f"{app.answers.swap_gib} GiB"


def read_installation(app: "InstallerApp") -> str:
    missing_count = len(rules.find_missing_items(app.answers))
    return f"{missing_count} missing" if missing_count else "ready"


ITEMS = [
    Item(
        "Keyboard",
        lambda app: ", ".join(layout.label for layout in app.answers.layouts),
        "The keyboard layouts of the desktop in their order. The first one is used at once here, so set it "
        "before typing a password.",
        KeyboardEditor,
        has_search=True,
    ),
    Item(
        "Language",
        lambda app: app.answers.locale,
        "The language of the system, and how it writes dates and numbers.",
        LocaleEditor,
        has_search=True,
    ),
    Item(
        "Time zone",
        lambda app: app.answers.time_zone,
        "Found by city, region, country or offset, such as +5.",
        TimeZoneEditor,
        has_search=True,
    ),
    Item("Disk", read_disk, "Where Arch Linux goes: a whole disk or the free space of one.", DiskEditor),
    Item("System size", read_system_size, SystemSizeEditor.EXPLANATION, SystemSizeEditor),
    Item("Swap", read_swap, SwapEditor.EXPLANATION, SwapEditor),
    Item(
        "User",
        lambda app: app.answers.user_name or "required",
        "Your name and password. Root stays locked, sudo asks for your password.",
        UserEditor,
    ),
    Item(
        "Host name",
        lambda app: app.answers.host_name,
        "The name of this computer in the network.",
        HostNameEditor,
    ),
    Item(
        "Video drivers",
        lambda app: " ".join(app.answers.video_drivers),
        "The drivers for the graphics cards that were found.",
        VideoDriverEditor,
        has_search=True,
    ),
    Item(
        "Secure Boot", lambda app: "yes" if app.answers.has_secure_boot else "no", "", SecureBootEditor
    ),
    Item("Install", read_installation, "", None),
]
