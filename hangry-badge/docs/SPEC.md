# Hangry Badge: specification

A badge that she wears. It shows **I'M WELL FED** or **I'M HANGRY**. Her Apple Watch sets it.

![Badge screens: well fed, hangry, low battery](screens.png)

## 1. Can the Apple Watch detect hunger?

**Not directly.** No sensor on the Apple Watch measures hunger or blood sugar (December 2026). The watch can only show glucose from a separate CGM sensor. [eWeek](https://www.eweek.com/news/apple-watch-blood-sugar-tracking-timeline-patents/)

**Yes, as a good estimate**, if we combine:

1. Time since her last meal and the size of that meal (one tap to log).
2. Exercise since the meal (the watch measures this well).
3. Her own feedback ("I'm hangry", "Not hungry"). The app learns from it.
4. Optional: live glucose from a CGM, if it reaches Apple Health quickly.

## 2. What each watch metric can and cannot tell

| Metric | Used? | Why |
|---|---|---|
| Time since meal (logged) | **Yes, main input** | Hunger rises in a steady way after a meal. This is the strongest signal we have. |
| Meal size (logged) | **Yes** | A bigger meal keeps her fed longer. |
| Active energy (watch) | **Yes** | Exercise uses energy, so hunger comes sooner. |
| Food log in Apple Health (other apps) | **Yes, optional** | Counts as a meal. No extra tap. |
| Blood glucose (CGM, via Apple Health) | **Yes, optional** | Low or quickly falling glucose often comes with hunger. Only readings less than 20 min old count. **Dexcom G7 sends data to Apple Health 3 hours late**, so it cannot help live. [Dexcom FAQ](https://www.dexcom.com/en-us/faqs/how-do-i-share-my-glucose-data-with-the-apple-health-app) |
| Heart rate, HRV, resting HR | **Logged only** | They change with stress, coffee, sleep, illness and exercise. They do not show hunger on their own. The app records them with each label, so you can test them on her data (section 5). |
| Sleep, temperature, SpO2, noise | No | No clear, fast link to hunger. |

## 3. System

```mermaid
flowchart LR
  subgraph Watch[Apple Watch app]
    UI[Buttons: I ate / I'm hangry / Not hungry]
    HK[Apple Health: active energy, glucose, food log, HR, HRV]
    ENG[Hunger engine + learning]
    UI --> ENG
    HK --> ENG
  end
  ENG -- "BLE: FED for N seconds" --> BADGE
  BADGE -- "BLE: status, button presses" --> ENG
  subgraph BADGE[Badge]
    TIMER[Own countdown timer]
    EPD[E-paper screen]
    BTN[Button]
    TIMER --> EPD
    BTN --> TIMER
  end
```

Key design choice: **the badge keeps its own timer.** The watch sends "stay WELL FED for N seconds". The badge flips to HANGRY at the end by itself. So the badge is correct even when the watch app does not run. watchOS limits background work, so this matters.

## 4. Inference rules (v1)

The engine runs on the watch. Code: `watch/Shared/HungerEngine.swift`.

1. **Override.** "I'm hangry" → HANGRY until her next meal. "Not hungry" → WELL FED for at least 1 more hour.
2. **No meal logged** → HANGRY.
3. **Fed window** after each meal. Defaults: snack 2 h, meal 4 h, big meal 5.5 h.
4. **Exercise.** Active energy above 30 kcal per hour (normal movement) makes the window shorter: 15 min per 100 kcal. The cut is at most half the window.
   Example: 2 h after a meal, 400 kcal active. Normal = 60 kcal. Extra = 340 kcal. Cut = 51 min. Window 4 h → 3 h 09 min.
5. **Glucose (optional).** HANGRY if the latest reading (max 20 min old) is below 70 mg/dL, or below 90 mg/dL and falling at 1 mg/dL per min or faster. Not used in the first 30 min after a meal (glucose needs time to rise).
6. **Learning.** The app replaces the default windows with learned ones (section 5).

All values are in Settings on the watch.

## 5. Learning from her presses, and accuracy

This is your "train it by pressing" idea. Code: `watch/Shared/Personalizer.swift`.

**Labels.** Every press is a label:

| Press | Where | Meaning |
|---|---|---|
| I ate (snack / meal / big meal) | watch, or badge short press | A fed period starts. |
| I'm hangry | watch, or badge long press (1.5 s) | The fed period ended at this time. |
| Not hungry (+1 h) | watch | The badge said HANGRY too early. |

Each label also saves a snapshot: heart rate, HRV, resting heart rate, active energy since the meal, glucose and the time.

**How it learns (on the watch).** For each meal size, it collects the time from meal to "I'm hangry". It starts after 3 presses for that size. Then:

`learned window = w × (her median) + (1 − w) × (default)`, with `w = n / (n + 5)`

So 5 presses move the window half the way to her own median. 20 presses move it 80 % of the way. One odd day cannot break it.

**How accuracy is measured.** At each "I'm hangry" press, the app stores the time it predicted. The watch screen shows:

- median error in minutes, and
- the share of presses within 30 minutes of the prediction.

**What accuracy to expect.** Nobody has a proven number for this. I do not know of any validated method that predicts hunger from wrist data. So the app measures accuracy on her own data. Before learning, expect errors of about an hour, because the default windows are guesses. Learning reduces the error only if her hunger timing is regular. A median error under about 30–45 minutes after 2 weeks is a good result for a fun badge.

**Rules for good labels (tell her):**

1. Log every meal and snack.
2. Press "I'm hangry" when she first feels it, **also when the badge already says HANGRY**.
3. Press "Not hungry" when the badge says HANGRY and she is not.

Known bias: if she forgets presses, the learned windows are off. Labels are only as good as the presses.

**Testing heart rate and HRV (a real model).** Export the log (watch: Settings → Share log (CSV)). Then run:

```
python tools/analyze_log.py hangry_log.csv
```

For each value (time since meal, time of day, heart rate, HRV, active energy, glucose) it finds the best cut-off and tests it with leave-one-out. It compares each score with a baseline guess. A value helps only if it beats the baseline clearly, with 10 or more labels of each kind. If heart rate or HRV win on her data, add them to the engine. If not, the data says to leave them out.

## 6. Hardware

| Part | Example | Note |
|---|---|---|
| MCU + BLE | Seeed Studio XIAO nRF52840 | Tiny (21 × 17.5 mm). Low-power BLE. LiPo charger on board (USB-C). |
| Screen | Waveshare 1.54" e-Paper Module **V2**, 200 × 200, black/white (SSD1681) | Keeps the image with no power. Easy to read in sunlight. |
| Battery | 3.7 V LiPo, 400–500 mAh, with protection circuit | Solder to the BAT+ / BAT− pads on the XIAO. |
| Button | 6 × 6 mm tactile switch | Short = I ate. Long = I'm hangry. |
| Power switch | small slide switch in the BAT+ wire | Optional. |
| Case | 3D-printed or small project box, brooch pin or magnet back | About 55 × 40 × 15 mm. |

Wiring: see [BUILD.md](BUILD.md).

**Power budget (estimate, not measured).** The screen uses power only to change the image (about 2–3 s, a few mA, a few times a day). BLE advertising at 1 s uses tens of µA. The board, the screen in sleep and the battery divider add more. Expect 0.1–1 mA average, so 500 mAh lasts **about 3 weeks to several months**. Measure your own build; charge weekly at first.

## 7. BLE protocol, version 1

Code: `firmware/HangryBadge/badge_core.h`, `watch/Shared/BadgeProtocol.swift`, `tools/badge_protocol.py`. Test vectors: `protocol/vectors.txt`. All numbers are little endian.

| Item | UUID |
|---|---|
| Service | `D136EF53-2A69-4708-A247-0301F92957E6` |
| Command (write, write without response) | `D136EF54-2A69-4708-A247-0301F92957E6` |
| Status (read, notify) | `D136EF55-2A69-4708-A247-0301F92957E6` |

The badge also has the standard Battery Service and Device Information Service.

**Command, 10 bytes**

| Byte | Field | Value |
|---|---|---|
| 0 | version | 1 |
| 1 | opcode | `0x01` SET_FED_FOR, `0x02` SET_BUTTON_WINDOW |
| 2–5 | key | UInt32. Must match `BADGE_KEY` in `config.h`. |
| 6–9 | arg | UInt32, seconds |

- `SET_FED_FOR`: WELL FED for `arg` seconds, then HANGRY. `arg = 0` → HANGRY now. Max 86 400 (24 h); larger values are cut to 24 h.
- `SET_BUTTON_WINDOW`: seconds of WELL FED after a short press on the badge. Range 600 … 86 400.

**Status, 13 bytes**

| Byte | Field | Value |
|---|---|---|
| 0 | version | 1 |
| 1 | mood | 0 = fed, 1 = hangry |
| 2 | battery | 0–100 %, 255 = unknown |
| 3 | last result | 0 ok, 1 bad length, 2 bad version, 3 bad key, 4 bad opcode, 5 bad arg, 255 no command yet |
| 4–7 | seconds until hangry | 0 when hangry |
| 8 | local event | 0 none, 1 meal (short press), 2 hangry (long press) |
| 9–12 | seconds since local event | `0xFFFFFFFF` when none |

The watch reads the status at each connection. It imports badge button presses as labels. Events within 2 minutes of a known event count as the same event, so nothing is counted twice.

## 8. Badge behaviour

- Power on → HANGRY (the badge has no clock and cannot know). Change with `BOOT_MOOD_HANGRY`.
- The screen changes only when the mood or the low-battery mark changes.
- Short press → WELL FED for the button window (the watch sets it to her learned meal window).
- Long press (1.5 s) → HANGRY.
- BLE: advertises all the time. Fast (152.5 ms) for 30 s after start or disconnect, then 1022.5 ms.

## 9. Watch app behaviour

- Watch-only app, watchOS 10 or later. No iPhone app needed.
- Main screen: mood, "hangry at" time, reason, meal buttons, "I'm hangry", "Not hungry", badge state and battery, learning and accuracy.
- Complication: shows the mood and flips to HANGRY at the right time by itself.
- Background: watchOS wakes the app about every 15–30 min, mainly when the complication is on the active watch face. Each wake reads Health, decides, and updates the badge over BLE. watchOS allows BLE in background app refresh from watchOS 8, with the `bluetooth-central` background mode. Background time is not guaranteed. The badge timer covers the gaps.
- Data stays on the watch. The badge gets only "fed for N seconds".

## 10. Limits and risks

- **Not a medical device.** If she has diabetes, do not use the badge for treatment decisions.
- The model is an estimate. It is only as good as her meal logs and presses.
- CGM data in Apple Health can be late (Dexcom G7: 3 h). Late data is ignored.
- Health data from iPhone apps (food logs, CGM) reaches the watch with a delay.
- The badge key stops pranks from other phones. It is not strong security. BLE traffic is not encrypted.
- She can always override the badge with its button. Respect her choice to wear it or not.

## 11. Verification status

| Part | Status |
|---|---|
| Badge logic (`badge_core.h`) | 101 unit checks pass (desktop, with sanitizers). |
| Badge firmware | Compiles for Seeed XIAO nRF52840 (Seeed nRF52 core 1.1.13, GxEPD2 1.6.9, Adafruit GFX 2.0.1). 19 % flash. **Not yet run on hardware.** |
| Screen layout | Rendered with the real drawing code (image above). |
| Watch logic (engine, learning, protocol) | 20 Swift tests pass (Swift 5.10, Linux). |
| Watch app UI, HealthKit, Bluetooth | Written for watchOS 10. **Not compiled here** (no Mac). Expect small fixes in Xcode. |
| Python tools | 8 tests pass. |
| Protocol | Same test vectors pass in C++, Swift and Python. |
