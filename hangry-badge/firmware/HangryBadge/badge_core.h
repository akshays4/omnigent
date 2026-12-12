// badge_core.h - Hangry Badge logic with no Arduino dependency.
//
// This file holds the BLE protocol, the mood state machine, the button
// tracker and the battery curve. The firmware (HangryBadge.ino) and the
// desktop unit tests (firmware/test) both include it.
//
// Keep the protocol in sync with docs/SPEC.md section 7 and
// protocol/vectors.txt.

#pragma once

#include <stddef.h>
#include <stdint.h>

namespace hangry {

// ---------------------------------------------------------------- Protocol

constexpr uint8_t kProtocolVersion = 1;
constexpr size_t kCommandLen = 10;
constexpr size_t kStatusLen = 13;

constexpr uint32_t kMaxFedSeconds = 86400UL;          // 24 h
constexpr uint32_t kMinButtonWindowSeconds = 600UL;   // 10 min
constexpr uint32_t kMaxButtonWindowSeconds = 86400UL; // 24 h
constexpr uint32_t kNoValue = 0xFFFFFFFFUL;
constexpr uint32_t kLocalEventMaxAgeSeconds = 7UL * 86400UL;  // 7 days

enum class Mood : uint8_t { Fed = 0, Hangry = 1 };

enum Opcode : uint8_t {
  kOpSetFedFor = 0x01,        // arg = seconds of FED, then HANGRY. 0 = HANGRY now.
  kOpSetButtonWindow = 0x02,  // arg = FED seconds used when the button is pressed.
};

enum Result : uint8_t {
  kOk = 0,
  kBadLength = 1,
  kBadVersion = 2,
  kBadKey = 3,
  kBadOpcode = 4,
  kBadArg = 5,
  kNoCommandYet = 0xFF,
};

enum LocalEvent : uint8_t {
  kEventNone = 0,
  kEventMeal = 1,    // short press: "I just ate"
  kEventHangry = 2,  // long press: "I am hangry now"
};

inline uint32_t readLE32(const uint8_t* p) {
  return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) |
         ((uint32_t)p[3] << 24);
}

inline void writeLE32(uint8_t* p, uint32_t v) {
  p[0] = (uint8_t)(v & 0xFF);
  p[1] = (uint8_t)((v >> 8) & 0xFF);
  p[2] = (uint8_t)((v >> 16) & 0xFF);
  p[3] = (uint8_t)((v >> 24) & 0xFF);
}

struct Command {
  uint8_t opcode;
  uint32_t key;
  uint32_t arg;
};

// Command layout (10 bytes, little endian):
//   [0] version  [1] opcode  [2..5] key  [6..9] arg
inline void encodeCommand(uint8_t opcode, uint32_t key, uint32_t arg,
                          uint8_t out[kCommandLen]) {
  out[0] = kProtocolVersion;
  out[1] = opcode;
  writeLE32(out + 2, key);
  writeLE32(out + 6, arg);
}

// Checks length, version and key. Does not check the opcode or the arg.
inline Result parseCommand(const uint8_t* data, size_t len,
                           uint32_t expectedKey, Command* out) {
  if (data == nullptr || len != kCommandLen) return kBadLength;
  if (data[0] != kProtocolVersion) return kBadVersion;
  const uint32_t key = readLE32(data + 2);
  if (key != expectedKey) return kBadKey;
  out->opcode = data[1];
  out->key = key;
  out->arg = readLE32(data + 6);
  return kOk;
}

struct StatusFields {
  Mood mood;
  uint8_t batteryPercent;   // 0..100, 255 = unknown
  uint8_t lastResult;       // Result of the last command
  uint32_t secondsUntilHangry;  // 0 when HANGRY or when no timer runs
  uint8_t localEvent;       // LocalEvent
  uint32_t secondsSinceLocalEvent;  // kNoValue when localEvent == kEventNone
};

// Status layout (13 bytes, little endian):
//   [0] version  [1] mood  [2] battery %  [3] last result
//   [4..7] seconds until hangry  [8] local event  [9..12] seconds since event
inline void encodeStatus(const StatusFields& s, uint8_t out[kStatusLen]) {
  out[0] = kProtocolVersion;
  out[1] = (uint8_t)s.mood;
  out[2] = s.batteryPercent;
  out[3] = s.lastResult;
  writeLE32(out + 4, s.secondsUntilHangry);
  out[8] = s.localEvent;
  writeLE32(out + 9, s.secondsSinceLocalEvent);
}

// ----------------------------------------------------------- State machine
//
// All times are millis() values. They wrap after 49.7 days. The code uses
// unsigned subtraction, so the wrap is safe while each interval stays below
// 24.8 days. Timers are at most 24 h. Local events expire after 7 days.

class BadgeCore {
 public:
  BadgeCore(uint32_t key, uint32_t defaultButtonWindowS, Mood bootMood)
      : key_(key),
        buttonWindowS_(clampWindow(defaultButtonWindowS)),
        mood_(bootMood),
        timerArmed_(false),
        deadlineMs_(0),
        localEvent_(kEventNone),
        localEventMs_(0),
        lastResult_(kNoCommandYet) {}

  // Applies one command from the watch. Returns the result, which the
  // status characteristic also reports.
  Result handleCommand(const uint8_t* data, size_t len, uint32_t nowMs) {
    Command cmd;
    Result r = parseCommand(data, len, key_, &cmd);
    if (r == kOk) {
      switch (cmd.opcode) {
        case kOpSetFedFor:
          setFedFor(cmd.arg, nowMs);
          break;
        case kOpSetButtonWindow:
          if (cmd.arg < kMinButtonWindowSeconds ||
              cmd.arg > kMaxButtonWindowSeconds) {
            r = kBadArg;
          } else {
            buttonWindowS_ = cmd.arg;
          }
          break;
        default:
          r = kBadOpcode;
          break;
      }
    }
    lastResult_ = (uint8_t)r;
    return r;
  }

  // Short press: "I just ate".
  void buttonMeal(uint32_t nowMs) {
    setFedFor(buttonWindowS_, nowMs);
    localEvent_ = kEventMeal;
    localEventMs_ = nowMs;
  }

  // Long press: "I am hangry now".
  void buttonHangry(uint32_t nowMs) {
    setFedFor(0, nowMs);
    localEvent_ = kEventHangry;
    localEventMs_ = nowMs;
  }

  // Call often. Returns true when the timer changed the mood.
  bool tick(uint32_t nowMs) {
    if (localEvent_ != kEventNone &&
        (uint32_t)(nowMs - localEventMs_) / 1000UL > kLocalEventMaxAgeSeconds) {
      localEvent_ = kEventNone;
    }
    if (timerArmed_ && (int32_t)(nowMs - deadlineMs_) >= 0) {
      timerArmed_ = false;
      if (mood_ != Mood::Hangry) {
        mood_ = Mood::Hangry;
        return true;
      }
    }
    return false;
  }

  Mood mood() const { return mood_; }
  uint8_t lastResult() const { return lastResult_; }
  uint32_t buttonWindowSeconds() const { return buttonWindowS_; }

  uint32_t secondsUntilHangry(uint32_t nowMs) const {
    if (!timerArmed_ || mood_ == Mood::Hangry) return 0;
    const int32_t leftMs = (int32_t)(deadlineMs_ - nowMs);
    if (leftMs <= 0) return 0;
    return ((uint32_t)leftMs + 999UL) / 1000UL;  // round up
  }

  StatusFields status(uint32_t nowMs, uint8_t batteryPercent) const {
    StatusFields s;
    s.mood = mood_;
    s.batteryPercent = batteryPercent;
    s.lastResult = lastResult_;
    s.secondsUntilHangry = secondsUntilHangry(nowMs);
    s.localEvent = localEvent_;
    s.secondsSinceLocalEvent =
        localEvent_ == kEventNone ? kNoValue
                                  : (uint32_t)(nowMs - localEventMs_) / 1000UL;
    return s;
  }

 private:
  static uint32_t clampWindow(uint32_t s) {
    if (s < kMinButtonWindowSeconds) return kMinButtonWindowSeconds;
    if (s > kMaxButtonWindowSeconds) return kMaxButtonWindowSeconds;
    return s;
  }

  void setFedFor(uint32_t seconds, uint32_t nowMs) {
    if (seconds == 0) {
      mood_ = Mood::Hangry;
      timerArmed_ = false;
      return;
    }
    if (seconds > kMaxFedSeconds) seconds = kMaxFedSeconds;
    mood_ = Mood::Fed;
    timerArmed_ = true;
    deadlineMs_ = nowMs + seconds * 1000UL;
  }

  uint32_t key_;
  uint32_t buttonWindowS_;
  Mood mood_;
  bool timerArmed_;
  uint32_t deadlineMs_;
  uint8_t localEvent_;
  uint32_t localEventMs_;
  uint8_t lastResult_;
};

// ---------------------------------------------------------- Button tracker

enum class Press : uint8_t { None, Short, Long };

// Call update() about every 50 ms with the raw button level.
// Short = press and release before kLongMs. Long fires once at kLongMs,
// while the button is still down.
class ButtonTracker {
 public:
  static constexpr uint32_t kDebounceMs = 30;
  static constexpr uint32_t kLongMs = 1500;
  static constexpr uint32_t kRearmMs = 200;

  Press update(bool pressed, uint32_t nowMs) {
    if (pressed) {
      if (!rawPressed_) {
        rawPressed_ = true;
        rawSinceMs_ = nowMs;
      }
      const bool rearmed = (uint32_t)(nowMs - lastReleaseMs_) >= kRearmMs;
      if (!down_ && rearmed && (uint32_t)(nowMs - rawSinceMs_) >= kDebounceMs) {
        down_ = true;
        longFired_ = false;
      }
      if (down_ && !longFired_ && (uint32_t)(nowMs - rawSinceMs_) >= kLongMs) {
        longFired_ = true;
        return Press::Long;
      }
      return Press::None;
    }
    const bool wasDown = down_;
    const bool wasLong = longFired_;
    if (rawPressed_) lastReleaseMs_ = nowMs;
    rawPressed_ = false;
    down_ = false;
    longFired_ = false;
    return (wasDown && !wasLong) ? Press::Short : Press::None;
  }

 private:
  bool rawPressed_ = false;
  bool down_ = false;
  bool longFired_ = false;
  uint32_t rawSinceMs_ = 0;
  uint32_t lastReleaseMs_ = 0 - kRearmMs;  // allow a press right after boot
};

// --------------------------------------------------------------- Battery

// Approximate charge of a 1-cell LiPo at rest, from millivolts.
// Accuracy is about +/-10 %. Under load or while charging it reads high/low.
inline uint8_t lipoPercentFromMillivolts(uint32_t mv) {
  static const uint16_t kMv[] = {3300, 3500, 3600, 3700, 3750, 3800,
                                 3850, 3900, 4000, 4100, 4200};
  static const uint8_t kPct[] = {0, 5, 10, 20, 30, 40, 50, 60, 75, 90, 100};
  const size_t n = sizeof(kMv) / sizeof(kMv[0]);
  if (mv <= kMv[0]) return 0;
  if (mv >= kMv[n - 1]) return 100;
  for (size_t i = 1; i < n; ++i) {
    if (mv <= kMv[i]) {
      const uint32_t span = kMv[i] - kMv[i - 1];
      const uint32_t pos = mv - kMv[i - 1];
      return (uint8_t)(kPct[i - 1] + (kPct[i] - kPct[i - 1]) * pos / span);
    }
  }
  return 100;
}

}  // namespace hangry
