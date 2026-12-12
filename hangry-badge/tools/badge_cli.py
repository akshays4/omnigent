#!/usr/bin/env python3
"""Test the Hangry Badge from a laptop, without the watch.

Install:  pip install bleak
Examples:
  python badge_cli.py status
  python badge_cli.py fed 90          # WELL FED for 90 minutes, then HANGRY
  python badge_cli.py hangry          # HANGRY now
  python badge_cli.py window 240      # button press = 240 minutes FED
  python badge_cli.py --key 2B1D4E7A fed 1
"""

from __future__ import annotations

import argparse
import asyncio
import sys

import badge_protocol as bp


async def find_badge(timeout: float):
    from bleak import BleakScanner

    def is_badge(_device, adv) -> bool:
        return bp.SERVICE_UUID in [u.lower() for u in adv.service_uuids]

    return await BleakScanner.find_device_by_filter(is_badge, timeout=timeout)


async def run(args: argparse.Namespace) -> int:
    from bleak import BleakClient

    key = int(args.key, 16)
    device = await find_badge(args.timeout)
    if device is None:
        print("No badge found. Is it on, near you, and not connected to the watch?")
        return 1
    print(f"Found {device.name or 'badge'} ({device.address})")

    async with BleakClient(device) as client:
        command = None
        if args.action == "fed":
            command = bp.encode_command(bp.OP_SET_FED_FOR, key, int(args.minutes * 60))
        elif args.action == "hangry":
            command = bp.encode_command(bp.OP_SET_FED_FOR, key, 0)
        elif args.action == "window":
            command = bp.encode_command(bp.OP_SET_BUTTON_WINDOW, key, int(args.minutes * 60))
        if command is not None:
            await client.write_gatt_char(bp.COMMAND_UUID, command, response=True)
            await asyncio.sleep(0.5)  # the badge updates its status within 50 ms
        status = bp.decode_status(bytes(await client.read_gatt_char(bp.STATUS_UUID)))
        print(status.describe())
        if command is not None and status.last_result != 0:
            return 2
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--key", default="2B1D4E7A", help="badge key, 8 hex digits (see firmware config.h)")
    parser.add_argument("--timeout", type=float, default=10.0, help="scan time in seconds")
    sub = parser.add_subparsers(dest="action", required=True)
    sub.add_parser("status", help="show the badge status")
    fed = sub.add_parser("fed", help="WELL FED for N minutes")
    fed.add_argument("minutes", type=float)
    sub.add_parser("hangry", help="HANGRY now")
    window = sub.add_parser("window", help="minutes of FED after a button press")
    window.add_argument("minutes", type=float)
    return asyncio.run(run(parser.parse_args()))


if __name__ == "__main__":
    sys.exit(main())
