import json
MIB = 1024**2
import re
import secrets
from dataclasses import dataclass, field

from catalog import Layout

GIB = 1024**3
ESP_GIB = 1
MIN_SYSTEM_GIB = 30
MIN_HOME_GIB = 10
SYSTEM_RESERVE_GIB = 5
MIN_SHRINK_RESERVE_GIB = 5
DEFAULT_SYSTEM_GIB = 100
RECOVERY_LETTERS = "cbdefghijklnrtuv"
MAX_LAYOUT_COUNT = 4
VIDEO_DRIVERS = {
    "amd": "AMD",
    "intel": "Intel",
    "nvidia": "NVIDIA, GTX 16 and RTX 20 or newer",
    "nouveau": "NVIDIA, older cards",
    "virtual": "a virtual machine",
}


@dataclass(frozen=True)
class Partition:
    name: str
    size_bytes: int
    content: str


@dataclass(frozen=True)
class InstalledSystem:
    reason: str = ""
    is_started: bool = False
    user_name: str = ""
    password_hash: str = ""
    space_bytes: int = 0
    used_bytes: int = 0
    system_bytes: int = 0
    swap_gib: int = 0
    has_sbctl: bool = False
    has_enrolled_keys: bool = False
    can_start: bool = True

    def find_system_minimum(self, swap_gib: int) -> int:
        return self.system_bytes // GIB + 1 + SYSTEM_RESERVE_GIB + swap_gib

    def find_system_maximum(self) -> int:
        # btrfs needs unused space to move the files out of the part that is cut off.
        reserve_bytes = max(MIN_SHRINK_RESERVE_GIB * GIB, self.space_bytes // 32)
        return (self.space_bytes - self.used_bytes - reserve_bytes) // GIB

    def find_system_range(self, swap_gib: int) -> range:
        return range(self.find_system_minimum(swap_gib), self.find_system_maximum() + 1)

    def choose_default_sizes(self) -> tuple[int, int]:
        swap_gib = min(self.swap_gib, self.find_system_maximum() - self.find_system_minimum(0))
        wanted_gib = self.find_system_minimum(swap_gib) + SYSTEM_RESERVE_GIB
        return min(-(-wanted_gib // 10) * 10, self.find_system_maximum()), swap_gib


@dataclass(frozen=True)
class Disk:
    name: str
    model: str
    size_bytes: int
    free_bytes: int
    partitions: tuple[Partition, ...]


@dataclass(frozen=True)
class Computer:
    has_tpm: bool = False
    is_in_setup_mode: bool = False
    memory_gib: int = 8
    account_names: tuple[str, ...] = ()
    video_drivers: tuple[str, ...] = ("virtual",)
    disks: tuple[Disk, ...] = ()


@dataclass(frozen=True)
class DiskChoice:
    disk: Disk
    is_whole: bool

    @property
    def size_bytes(self) -> int:
        return self.disk.size_bytes if self.is_whole else self.disk.free_bytes

    @property
    def volume_gib(self) -> int:
        return self.size_bytes // GIB - ESP_GIB


@dataclass
class Answers:
    layouts: list[Layout] = field(default_factory=lambda: [Layout("us", "", "English (US)")])
    keymap: str = "us"
    locale: str = "en_US.UTF-8"
    time_zone: str = "UTC"
    host_name: str = "arch"
    user_name: str = ""
    user_password: str = ""
    disk_password: str = ""
    disk_choice: DiskChoice | None = None
    system_gib: int = DEFAULT_SYSTEM_GIB
    swap_gib: int = 0
    video_drivers: list[str] = field(default_factory=list)
    has_secure_boot: bool = False
    recovery_key: str = ""


def describe_partition(partition: dict) -> str:
    label = partition.get("label") or partition.get("partlabel") or ""
    kind = partition.get("fstype") or "unknown"
    return f"{kind}, {label}" if label else kind


def parse_computer(description: str, lsblk_text: str, memory_text: str) -> Computer:
    devices = {device["name"]: device for device in json.loads(lsblk_text)["blockdevices"]}
    values = {}
    disks = []
    for line in description.splitlines():
        name, *fields = line.split("\t")
        if name != "disk":
            values[name] = fields[0]
            continue
        device = devices[fields[0]]
        contents = device.get("children", [device] if device["fstype"] else [])
        partitions = tuple(
            Partition(child["name"], child["size"], describe_partition(child)) for child in contents
        )
        disks.append(
            Disk(fields[0], (device["model"] or "").strip(), device["size"], int(fields[1]), partitions)
        )
    memory_kib = int(re.search(r"^MemTotal:\s+(\d+)", memory_text, re.MULTILINE)[1])
    return Computer(
        has_tpm=values["tpm"] == "yes",
        is_in_setup_mode=values["setup_mode"] == "yes",
        account_names=tuple(values["account_names"].split()),
        memory_gib=memory_kib // 1024**2 + 1,
        video_drivers=tuple(values["video_drivers"].split()),
        disks=tuple(disks),
    )


def find_minimum_volume_gib(has_tpm: bool) -> int:
    return MIN_SYSTEM_GIB + (MIN_HOME_GIB if has_tpm else 0)


def list_disk_choices(computer: Computer) -> list[DiskChoice]:
    minimum_gib = find_minimum_volume_gib(computer.has_tpm)
    choices = [DiskChoice(disk, is_whole) for disk in computer.disks for is_whole in (True, False)]
    return [choice for choice in choices if choice.volume_gib >= minimum_gib]


def find_system_range(volume_gib: int, swap_gib: int, has_tpm: bool) -> range:
    if not has_tpm:
        return range(volume_gib, volume_gib + 1)
    return range(MIN_SYSTEM_GIB + swap_gib, volume_gib - MIN_HOME_GIB + 1)


def choose_default_sizes(volume_gib: int, memory_gib: int, has_tpm: bool) -> tuple[int, int]:
    system_gib = volume_gib
    if has_tpm:
        system_gib = min(DEFAULT_SYSTEM_GIB, max(volume_gib // 2, MIN_SYSTEM_GIB))
    swap_gib = min(memory_gib, system_gib // 4, system_gib - MIN_SYSTEM_GIB)
    return system_gib, swap_gib


def create_recovery_key() -> str:
    groups = ("".join(secrets.choice(RECOVERY_LETTERS) for _ in range(8)) for _ in range(8))
    return "-".join(groups)


def check_user_name(name: str, account_names: tuple[str, ...]) -> str:
    if not re.fullmatch(r"[a-z_][a-z0-9_-]{0,31}", name):
        return "Use up to 32 lowercase letters, digits, - and _, starting with a letter or _."
    if name in account_names:
        return "The system uses that name itself."
    return ""


def check_host_name(name: str) -> str:
    if not re.fullmatch(r"[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?", name):
        return "Use up to 63 lowercase letters, digits and inner hyphens."
    return ""


def check_password(password: str, repeated_password: str) -> str:
    if not password:
        return "Type a password."
    if any(ord(character) < 32 or 127 <= ord(character) < 160 for character in password):
        return "A password cannot have control characters."
    if password != repeated_password:
        return "The two passwords differ."
    return ""


def arrange_layouts(layouts: list[Layout]) -> list[Layout]:
    if layouts and layouts[0].has_latin_letters:
        return layouts
    latin_layout = next((layout for layout in layouts if layout.has_latin_letters), None)
    if latin_layout is None:
        return [Layout("us", "", "English (US)"), *layouts]
    return [latin_layout, *(layout for layout in layouts if layout != latin_layout)]


def find_missing_items(answers: Answers) -> list[str]:
    missing_items = []
    if answers.disk_choice is None:
        missing_items.append("Disk")
    if not answers.user_name or not answers.user_password:
        missing_items.append("User")
    return missing_items


def format_answers(answers: Answers, computer: Computer) -> str:
    choice = answers.disk_choice
    values = {
        "KEYBOARD_LAYOUTS": ",".join(layout.name for layout in answers.layouts),
        "KEYBOARD_VARIANTS": ",".join(layout.variant for layout in answers.layouts),
        "KEYMAP": answers.keymap,
        "LOCALE": answers.locale,
        "TIME_ZONE": answers.time_zone,
        "HOST_NAME": answers.host_name,
        "USER_NAME": answers.user_name,
        "USER_PASSWORD": answers.user_password,
        "USE_TPM": "yes" if computer.has_tpm else "no",
        "DISK_PASSWORD": answers.disk_password,
        "DISK": choice.disk.name,
        "DISK_SPACE": "whole" if choice.is_whole else "free",
        "SYSTEM_GIB": answers.system_gib,
        "SWAP_GIB": answers.swap_gib,
        "VIDEO_DRIVERS": " ".join(answers.video_drivers),
        "SECURE_BOOT": "yes" if answers.has_secure_boot else "no",
        "RECOVERY_KEY": answers.recovery_key,
    }
    return "".join(f"{name}={value}\n" for name, value in values.items())


def draw_bar(parts: list[tuple[str, int]], width: int, glyphs: str) -> str:
    total = sum(size for _, size in parts)
    bar = ""
    end = 0
    for index, ((_, size), glyph) in enumerate(zip(parts, glyphs, strict=False), 1):
        end += size
        last_cell = min(round(end * width / total), width - len(parts) + index)
        bar += glyph * max(last_cell - len(bar), 1)
    return bar
