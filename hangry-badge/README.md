# Hangry Badge

An e-paper badge that shows **I'M WELL FED** or **I'M HANGRY**. Her Apple Watch sets it.

![Badge screens](docs/screens.png)

## How it works

- The Apple Watch cannot measure hunger. No watch sensor does that.
- The watch app estimates hunger from:
  - time since her last meal and the meal size (one tap to log),
  - exercise (active energy),
  - optional live glucose from a CGM.
- She "trains" it: "I'm hangry" and "Not hungry" presses teach the app her own timing. The app shows its accuracy on her data.
- The badge has its own timer. It flips to HANGRY on time, also when the watch app is not running.

## Folders

| Folder | What |
|---|---|
| `docs/SPEC.md` | Feasibility, inference rules, learning, accuracy, protocol, hardware |
| `docs/BUILD.md` | Parts, wiring, flashing, Xcode setup, checks |
| `firmware/HangryBadge/` | Badge firmware (Arduino, Seeed XIAO nRF52840 + 1.54" e-paper) |
| `firmware/test/` | Desktop tests for the badge logic and screen layout |
| `watch/` | watchOS app, complication, shared logic and its Swift tests |
| `tools/` | Laptop test tool (BLE), log analysis, Python tests |
| `protocol/vectors.txt` | Protocol test vectors used by all three languages |

Start with [docs/BUILD.md](docs/BUILD.md).

Not a medical device.
