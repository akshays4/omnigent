# Build guide

Time: about 2–3 hours. Skills: simple soldering, Arduino IDE, Xcode.

## 1. Parts

- Seeed Studio XIAO nRF52840 (the "Sense" version also works)
- Waveshare 1.54" e-Paper Module, **V2**, 200 × 200, black/white (the module with a small PCB and a cable)
- 3.7 V LiPo battery, 400–500 mAh, **with protection circuit**
- 6 × 6 mm tactile button
- Optional: mini slide switch (power)
- Thin wire, heat-shrink tube, a case, a brooch pin or a magnet badge back

## 2. Wiring

| E-paper pin | XIAO pin |
|---|---|
| VCC | 3V3 |
| GND | GND |
| DIN | D10 (MOSI) |
| CLK | D8 (SCK) |
| CS | D1 |
| DC | D3 |
| RST | D0 |
| BUSY | D2 |
| PWR (only on some new boards) | 3V3 |

- Button: one leg to **D6**, the other leg to **GND**.
- Battery: red wire to the **BAT+** pad, black wire to the **BAT−** pad (bottom of the XIAO). Put the optional slide switch in the red wire.
- If the e-paper board has an SPI mode switch (BS), set it to 4-wire SPI.

**Caution:**
- Check the battery polarity two times before you solder. Wrong polarity destroys the board.
- Do not short the battery. Use a battery with a protection circuit.
- The e-paper panel needs 3.3 V. Do not connect it to 5 V.

## 3. Flash the badge

1. Install Arduino IDE 2.
2. File → Preferences → Additional boards manager URLs: add
   `https://files.seeedstudio.com/arduino/package_seeeduino_boards_index.json`
3. Tools → Board → Boards Manager: install **"Seeed nRF52 Boards"**. Do **not** use "Seeed nRF52 mbed-enabled Boards".
4. Tools → Manage Libraries: install **GxEPD2** and **Adafruit GFX Library** (accept its dependencies).
5. Open `firmware/HangryBadge/HangryBadge.ino`.
6. In `config.h`, change `BADGE_KEY` to your own 8 hex digits. Write it down.
7. Tools → Board → **Seeed XIAO nRF52840**. Select the port. Click Upload.
   - If upload fails: press the small reset button two times quickly, then upload again.
   - On Linux, also run `pip install adafruit-nrfutil`.
8. The screen shows **I'M HANGRY**. Press the button: it shows **I'M WELL FED**.

Tested build: Seeed nRF52 core 1.1.13, GxEPD2 1.6.9, Adafruit GFX 2.0.1.

**Optional bench test from a laptop** (before the watch app):

```
pip install bleak
cd tools
python badge_cli.py --key YOURKEY status
python badge_cli.py --key YOURKEY fed 1     # WELL FED now, HANGRY after 1 min
python badge_cli.py --key YOURKEY hangry
```

## 4. Build the watch app

You need a Mac with Xcode 15 or later, an iPhone paired with the Apple Watch, and an Apple ID. A paid Apple Developer account is best: with a free account, the app stops after 7 days and you must install it again.

1. Xcode → File → New → Project → **watchOS → App**. Name: `HangryBadge`. Select **Watch-only App**. Interface SwiftUI, language Swift.
2. Delete the template files `ContentView.swift` and `HangryBadgeApp.swift`.
3. Drag into the watch app target (tick "Copy items if needed"):
   - all files in `watch/WatchApp/`
   - all files in `watch/Shared/`
4. Watch app target → **Build Settings**:
   - watchOS Deployment Target: **10.0**
   - Swift Language Version: **Swift 5**
   - Strict Concurrency Checking: **Minimal**
   - Default Actor Isolation: **nonisolated** (only in Xcode 26 and later)
5. Watch app target → **Signing & Capabilities**:
   - Select your team.
   - Add **HealthKit**.
   - Add **App Groups**. Make a group, for example `group.yourname.hangrybadge`.
   - In `Shared/SharedState.swift`, set `appGroup` to the same text.
6. Watch app target → **Info** tab. Add these keys:
   - `Privacy - Health Share Usage Description`: "Reads activity, glucose and food logs to estimate hunger."
   - `Privacy - Health Update Usage Description`: "The app does not write health data."
   - `Privacy - Bluetooth Always Usage Description`: "Connects to the hangry badge."
   - `Required background modes` (UIBackgroundModes) → item: `App communicates using CoreBluetooth` (`bluetooth-central`).
7. **Complication:** File → New → Target → watchOS → **Widget Extension**. Name: `HangryWidget`. Do not include a configuration intent.
   - Delete the template Swift files of the widget.
   - Add `watch/Widget/HangryWidget.swift` to the widget target.
   - Also tick the widget target for `Shared/SharedState.swift` and `Shared/BadgeProtocol.swift`.
   - Widget target: deployment target 10.0, same Swift settings as step 4, add the **same App Group**.
8. On the iPhone and the watch, turn on **Developer Mode** (Settings → Privacy & Security).
9. Select the watch as the run destination. Click Run.
10. On the watch:
    - Allow Health and Bluetooth access.
    - Settings → Badge → enter the same key as `BADGE_KEY`.
    - Hold the badge near the watch. Tap "Find new badge". The status line says "Connected".
    - Add the **Hangry** complication to the watch face she uses. This gives the app background time.

## 5. Check that it works

| Test | Expected result |
|---|---|
| Tap 🍝 on the watch | Badge shows WELL FED in a few seconds. Watch shows "Hangry at …". |
| Settings → Meal 0.5 h, then tap 🍝 | Badge shows HANGRY after 30 min, with the watch app closed. |
| Tap "I'm hangry" | Badge shows HANGRY. |
| Short press on badge, then open the watch app | Watch shows a meal "a few min ago". |
| Long press on badge (1.5 s) | Badge shows HANGRY. Watch imports it as a label. |
| Wrong key on the watch | Watch shows "Wrong badge key". Badge does not change. |
| Walk away 20 m, log a meal, come back | Badge updates at the next connection. |

## 6. Run the tests (computer)

```
make -C firmware/test test                 # badge logic, C++
make -C firmware/test render GFX=<path to Adafruit_GFX_Library/src>   # screen images
cd watch && swift test                     # watch logic, Swift
cd tools && python -m unittest -v          # protocol + analysis, Python
```
