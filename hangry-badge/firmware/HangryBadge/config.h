// config.h - Settings for your badge. Change these values, then flash.

#pragma once

#include <stdint.h>

// ---------------------------------------------------------------- Security
// The watch app must send the same key (Settings > Badge key on the watch).
// Commands with a different key are refused. Change it to your own 8 hex
// digits. This stops pranks from other phones. It is not strong security.
#define BADGE_KEY 0x2B1D4E7AUL

// ------------------------------------------------------------------ Name
// BLE name. The watch finds the badge by its service UUID, not by this name.
#define BADGE_BLE_NAME "HangryBadge"

// ------------------------------------------------------------- Behaviour
// FED time after a short button press, until the watch sends its own value.
#define DEFAULT_BUTTON_WINDOW_SECONDS (4UL * 3600UL)  // 4 h

// Mood after power-on. The badge has no clock, so it cannot know.
// 1 = HANGRY (default: press the button when you eat). 0 = WELL FED.
#define BOOT_MOOD_HANGRY 1

// ------------------------------------------------------------------- Pins
// Seeed Studio XIAO nRF52840 -> Waveshare 1.54" e-Paper module (V2, 200x200).
// SPI uses the board defaults: SCK = D8, MOSI = D10. MISO (D9) is not used.
#define PIN_EPD_RST D0
#define PIN_EPD_CS D1
#define PIN_EPD_BUSY D2
#define PIN_EPD_DC D3
#define PIN_BUTTON D6  // momentary button to GND. Internal pull-up is used.

// ---------------------------------------------------------------- Display
// 0, 1, 2 or 3 (x 90 degrees). Change it to match how you mount the screen.
#define DISPLAY_ROTATION 0

// Show a small battery mark below this charge.
#define LOW_BATTERY_PERCENT 15
