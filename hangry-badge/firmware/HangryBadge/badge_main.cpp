// badge_main.cpp - Firmware for the Hangry Badge (setup() and loop() live here).
//
// Board:   Seeed Studio XIAO nRF52840 (or XIAO nRF52840 Sense)
//          Arduino board package "Seeed nRF52 Boards" (NOT the "mbed-enabled" one)
// Display: Waveshare 1.54" e-Paper module V2, 200 x 200, SSD1681
// Libs:    GxEPD2, Adafruit GFX Library (and its dependency Adafruit BusIO)
//
// What it does:
//   - Shows "I'M WELL FED" or "I'M HANGRY" on the e-paper screen.
//   - Counts down on its own. When the FED time ends, it shows HANGRY.
//     It does not need the watch for this.
//   - The watch app sets the FED time over Bluetooth LE.
//   - Short button press = "I just ate". Long press (1.5 s) = "I am hangry".
//
// See docs/SPEC.md for the protocol and docs/BUILD.md for wiring.

#include <Arduino.h>
#include <SPI.h>
#include <bluefruit.h>
#include <GxEPD2_BW.h>

#include "badge_core.h"
#include "badge_draw.h"
#include "config.h"

#define DEBUG_SERIAL 0  // 1 = print debug text on USB serial (115200 baud)

#if DEBUG_SERIAL
#define DBG(...) Serial.printf(__VA_ARGS__)
#else
#define DBG(...) \
  do {           \
  } while (0)
#endif

using hangry::Mood;

// ------------------------------------------------------------- BLE UUIDs
// Must match watch/Shared/BadgeProtocol.swift and tools/badge_protocol.py.
// String literals: BLEUuid keeps the pointer, so they must stay in memory.
static const char* const kServiceUuid = "D136EF53-2A69-4708-A247-0301F92957E6";
static const char* const kCommandUuid = "D136EF54-2A69-4708-A247-0301F92957E6";
static const char* const kStatusUuid = "D136EF55-2A69-4708-A247-0301F92957E6";

BLEService badgeService(kServiceUuid);
BLECharacteristic commandChr(kCommandUuid);
BLECharacteristic statusChr(kStatusUuid);
BLEDis bleDis;
BLEBas bleBas;

// --------------------------------------------------------------- Display
GxEPD2_BW<GxEPD2_154_D67, GxEPD2_154_D67::HEIGHT> display(
    GxEPD2_154_D67(PIN_EPD_CS, PIN_EPD_DC, PIN_EPD_RST, PIN_EPD_BUSY));

// ----------------------------------------------------------------- State
static hangry::BadgeCore core(BADGE_KEY, DEFAULT_BUTTON_WINDOW_SECONDS,
                              BOOT_MOOD_HANGRY ? Mood::Hangry : Mood::Fed);
static hangry::ButtonTracker button;

// BLE callbacks run in the Bluefruit task. They only put data in this
// queue. loop() does all the work, so the state needs no locks.
struct CommandMsg {
  uint8_t len;
  uint8_t data[20];
};
static QueueHandle_t commandQueue = nullptr;
static volatile bool connectedFlag = false;
static volatile bool statusDirty = true;

static const uint32_t kLoopMs = 50;                       // button poll period
static const uint32_t kBatteryPeriodMs = 10UL * 60UL * 1000UL;  // 10 min
static const uint32_t kStatusRefreshMs = 5000;            // while connected

static uint8_t batteryPercent = 255;  // 255 = unknown
static bool shownValid = false;
static Mood shownMood = Mood::Fed;
static bool shownLowBattery = false;
static uint32_t lastBatteryMs = 0;
static uint32_t lastStatusMs = 0;

// ------------------------------------------------------------- Battery
// XIAO nRF52840: BAT -> 1 M -> P0.31 (PIN_VBAT) -> 510 k -> P0.14 (VBAT_ENABLE).
// VBAT_ENABLE stays LOW. Seeed advises this: with P0.14 HIGH, P0.31 can see
// more than its 3.6 V limit. The divider then draws about 3 uA all the time.
static uint8_t readBatteryPercent() {
  analogReference(AR_INTERNAL_2_4);  // 0..2.4 V
  analogReadResolution(12);          // 0..4095
  delay(2);
  uint32_t sum = 0;
  for (int i = 0; i < 8; ++i) sum += analogRead(PIN_VBAT);
  analogReference(AR_DEFAULT);
  analogReadResolution(10);
  const float vPin = (sum / 8.0f) * 2.4f / 4096.0f;
  const float vBat = vPin * (1000.0f + 510.0f) / 510.0f;
  const uint32_t mv = (uint32_t)(vBat * 1000.0f);
  DBG("battery %lu mV\n", (unsigned long)mv);
  return hangry::lipoPercentFromMillivolts(mv);
}

static bool lowBattery() {
  return batteryPercent != 255 && batteryPercent < LOW_BATTERY_PERCENT;
}

// ------------------------------------------------------------- Drawing
static void drawScreen(Mood mood, bool lowBatt) {
  display.setFullWindow();
  display.firstPage();
  do {
    hangry::drawBadge(display, mood, lowBatt, GxEPD_BLACK, GxEPD_WHITE);
  } while (display.nextPage());
  display.hibernate();  // the panel keeps the image with no power
}

static void redrawIfNeeded() {
  const Mood mood = core.mood();
  const bool low = lowBattery();
  if (shownValid && mood == shownMood && low == shownLowBattery) return;
  DBG("draw mood=%d low=%d\n", (int)mood, (int)low);
  drawScreen(mood, low);
  shownValid = true;
  shownMood = mood;
  shownLowBattery = low;
}

// ------------------------------------------------------------------ BLE
static void onCommandWrite(uint16_t /*connHandle*/, BLECharacteristic* /*chr*/,
                           uint8_t* data, uint16_t len) {
  CommandMsg msg;
  // A length over 20 cannot happen (max len is 20). Mark it as bad anyway.
  msg.len = len > sizeof(msg.data) ? 0xFF : (uint8_t)len;
  memcpy(msg.data, data, len > sizeof(msg.data) ? sizeof(msg.data) : len);
  xQueueSend(commandQueue, &msg, 0);
}

static void onConnect(uint16_t /*connHandle*/) {
  connectedFlag = true;
  statusDirty = true;
}

static void onDisconnect(uint16_t /*connHandle*/, uint8_t /*reason*/) {
  connectedFlag = false;
}

static void publishStatus(uint32_t now) {
  uint8_t buf[hangry::kStatusLen];
  hangry::encodeStatus(core.status(now, batteryPercent), buf);
  statusChr.write(buf, sizeof(buf));
  if (connectedFlag && statusChr.notifyEnabled()) statusChr.notify(buf, sizeof(buf));
}

static void setupBle() {
  Bluefruit.autoConnLed(false);
  Bluefruit.begin();
  Bluefruit.setTxPower(0);  // dBm. The watch is less than 1 m away.
  Bluefruit.setName(BADGE_BLE_NAME);
  Bluefruit.Periph.setConnectCallback(onConnect);
  Bluefruit.Periph.setDisconnectCallback(onDisconnect);

  bleDis.setManufacturer("DIY");
  bleDis.setModel("Hangry Badge");
  bleDis.begin();

  bleBas.begin();
  bleBas.write(batteryPercent == 255 ? 0 : batteryPercent);

  badgeService.begin();

  commandChr.setProperties(CHR_PROPS_WRITE | CHR_PROPS_WRITE_WO_RESP);
  commandChr.setPermission(SECMODE_NO_ACCESS, SECMODE_OPEN);
  commandChr.setMaxLen(20);  // variable length; the core checks for 10
  commandChr.setWriteCallback(onCommandWrite);
  commandChr.begin();

  statusChr.setProperties(CHR_PROPS_READ | CHR_PROPS_NOTIFY);
  statusChr.setPermission(SECMODE_OPEN, SECMODE_NO_ACCESS);
  statusChr.setFixedLen(hangry::kStatusLen);
  statusChr.begin();

  Bluefruit.Advertising.addFlags(BLE_GAP_ADV_FLAGS_LE_ONLY_GENERAL_DISC_MODE);
  Bluefruit.Advertising.addTxPower();
  Bluefruit.Advertising.addService(badgeService);
  Bluefruit.ScanResponse.addName();
  Bluefruit.Advertising.restartOnDisconnect(true);
  // Units of 0.625 ms: 244 = 152.5 ms (fast), 1636 = 1022.5 ms (slow).
  // Both are intervals that Apple recommends for accessories.
  Bluefruit.Advertising.setInterval(244, 1636);
  Bluefruit.Advertising.setFastTimeout(30);  // seconds of fast mode
  Bluefruit.Advertising.start(0);            // 0 = advertise forever
}

// ---------------------------------------------------------- Arduino entry
void setup() {
#if DEBUG_SERIAL
  Serial.begin(115200);
  delay(1500);
#endif
  DBG("Hangry Badge boot\n");

  pinMode(PIN_BUTTON, INPUT_PULLUP);
  pinMode(VBAT_ENABLE, OUTPUT);
  digitalWrite(VBAT_ENABLE, LOW);

  commandQueue = xQueueCreate(8, sizeof(CommandMsg));

  batteryPercent = readBatteryPercent();
  lastBatteryMs = millis();

  display.init(0, true, 2, false);  // 2 ms reset pulse: Waveshare boards
  display.setRotation(DISPLAY_ROTATION);
  redrawIfNeeded();

  setupBle();
  publishStatus(millis());
}

void loop() {
  CommandMsg msg;
  if (xQueueReceive(commandQueue, &msg, pdMS_TO_TICKS(kLoopMs)) == pdTRUE) {
    const hangry::Result r = core.handleCommand(msg.data, msg.len, millis());
    DBG("command op=%u result=%u\n", msg.len >= 2 ? msg.data[1] : 0, (unsigned)r);
    (void)r;
    statusDirty = true;
  }

  const uint32_t now = millis();

  switch (button.update(digitalRead(PIN_BUTTON) == LOW, now)) {
    case hangry::Press::Short:
      DBG("button: meal\n");
      core.buttonMeal(now);
      statusDirty = true;
      break;
    case hangry::Press::Long:
      DBG("button: hangry\n");
      core.buttonHangry(now);
      statusDirty = true;
      break;
    case hangry::Press::None:
      break;
  }

  if (core.tick(now)) statusDirty = true;

  if ((uint32_t)(now - lastBatteryMs) >= kBatteryPeriodMs) {
    lastBatteryMs = now;
    const uint8_t pct = readBatteryPercent();
    if (pct != batteryPercent) {
      batteryPercent = pct;
      bleBas.write(pct);
      statusDirty = true;
    }
  }

  // Publish first: a screen refresh blocks this loop for about 2-3 s.
  if (statusDirty ||
      (connectedFlag && (uint32_t)(millis() - lastStatusMs) >= kStatusRefreshMs)) {
    statusDirty = false;
    lastStatusMs = millis();
    publishStatus(lastStatusMs);
  }

  redrawIfNeeded();
}
