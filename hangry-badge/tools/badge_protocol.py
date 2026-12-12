"""Hangry Badge BLE protocol, version 1 (pure Python, no BLE code).

Keep in sync with firmware/HangryBadge/badge_core.h, watch/Shared/BadgeProtocol.swift
and docs/SPEC.md section 7.
"""

from __future__ import annotations

import struct
from dataclasses import dataclass

VERSION = 1

SERVICE_UUID = "d136ef53-2a69-4708-a247-0301f92957e6"
COMMAND_UUID = "d136ef54-2a69-4708-a247-0301f92957e6"
STATUS_UUID = "d136ef55-2a69-4708-a247-0301f92957e6"

OP_SET_FED_FOR = 0x01
OP_SET_BUTTON_WINDOW = 0x02

MAX_FED_SECONDS = 86_400
NO_VALUE = 0xFFFFFFFF

MOODS = {0: "fed", 1: "hangry"}
RESULTS = {
    0: "ok",
    1: "bad length",
    2: "bad version",
    3: "bad key",
    4: "bad opcode",
    5: "bad arg",
    0xFF: "no command yet",
}
EVENTS = {0: "none", 1: "meal (button)", 2: "hangry (button)"}


def encode_command(opcode: int, key: int, arg: int) -> bytes:
    """10 bytes: version, opcode, key (u32 LE), arg (u32 LE)."""
    return struct.pack("<BBII", VERSION, opcode, key & 0xFFFFFFFF, arg & 0xFFFFFFFF)


@dataclass(frozen=True)
class Status:
    version: int
    mood: int
    battery_percent: int
    last_result: int
    seconds_until_hangry: int
    local_event: int
    seconds_since_local_event: int

    def describe(self) -> str:
        battery = "unknown" if self.battery_percent == 255 else f"{self.battery_percent}%"
        lines = [
            f"mood:            {MOODS.get(self.mood, self.mood)}",
            f"battery:         {battery}",
            f"last command:    {RESULTS.get(self.last_result, self.last_result)}",
        ]
        if self.mood == 0 and self.seconds_until_hangry:
            m, s = divmod(self.seconds_until_hangry, 60)
            h, m = divmod(m, 60)
            lines.append(f"hangry in:       {h}h {m:02d}m {s:02d}s")
        if self.local_event:
            lines.append(
                f"button event:    {EVENTS.get(self.local_event, self.local_event)}, "
                f"{self.seconds_since_local_event} s ago"
            )
        return "\n".join(lines)


def decode_status(data: bytes) -> Status:
    """13 bytes: version, mood, battery, result, secs until hangry (u32),
    local event, secs since local event (u32)."""
    if len(data) != 13:
        raise ValueError(f"status must be 13 bytes, got {len(data)}")
    return Status(*struct.unpack("<BBBBIBI", data))
