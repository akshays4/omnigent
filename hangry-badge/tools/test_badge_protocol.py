"""Checks badge_protocol.py against protocol/vectors.txt. Run: python -m unittest -v (in tools/)."""

import pathlib
import unittest

import badge_protocol as bp

VECTORS = pathlib.Path(__file__).resolve().parent.parent / "protocol" / "vectors.txt"


class ProtocolTest(unittest.TestCase):
    def test_vectors(self) -> None:
        cmds = statuses = 0
        for line in VECTORS.read_text().splitlines():
            if not line or line.startswith("#"):
                continue
            f = line.split()
            if f[0] == "cmd":
                self.assertEqual(bp.encode_command(int(f[1]), int(f[2], 16), int(f[3])).hex(), f[4])
                cmds += 1
            elif f[0] == "status":
                s = bp.decode_status(bytes.fromhex(f[7]))
                self.assertEqual(
                    (s.version, s.mood, s.battery_percent, s.last_result,
                     s.seconds_until_hangry, s.local_event, s.seconds_since_local_event),
                    (1, *map(int, f[1:7])),
                )
                statuses += 1
        self.assertGreaterEqual(cmds, 5)
        self.assertGreaterEqual(statuses, 4)

    def test_bad_status_length(self) -> None:
        with self.assertRaises(ValueError):
            bp.decode_status(b"\x01\x00")

    def test_describe(self) -> None:
        s = bp.decode_status(bytes.fromhex("010057003930000000ffffffff"))
        text = s.describe()
        self.assertIn("mood:            fed", text)
        self.assertIn("hangry in:       3h 25m 45s", text)

    def test_uuids_match_firmware_and_swift(self) -> None:
        root = VECTORS.parent.parent
        fw = (root / "firmware" / "HangryBadge" / "badge_main.cpp").read_text().lower()
        swift = (root / "watch" / "Shared" / "BadgeProtocol.swift").read_text().lower()
        for uuid in (bp.SERVICE_UUID, bp.COMMAND_UUID, bp.STATUS_UUID):
            self.assertIn(uuid, fw)
            self.assertIn(uuid, swift)

    def test_default_key_matches(self) -> None:
        root = VECTORS.parent.parent
        cfg = (root / "firmware" / "HangryBadge" / "config.h").read_text()
        swift = (root / "watch" / "Shared" / "BadgeProtocol.swift").read_text()
        self.assertIn("#define BADGE_KEY 0x2B1D4E7AUL", cfg)
        self.assertIn("defaultKey: UInt32 = 0x2B1D_4E7A", swift)


if __name__ == "__main__":
    unittest.main()
