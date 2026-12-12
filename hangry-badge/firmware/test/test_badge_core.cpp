// Desktop unit tests for badge_core.h. Run: make -C firmware/test
#include <stdio.h>
#include <string.h>

#include <fstream>
#include <sstream>
#include <string>
#include <vector>

#include "../HangryBadge/badge_core.h"

using namespace hangry;

static int g_failures = 0;
static int g_checks = 0;

#define CHECK(cond)                                                    \
  do {                                                                 \
    ++g_checks;                                                        \
    if (!(cond)) {                                                     \
      ++g_failures;                                                    \
      fprintf(stderr, "%s:%d: CHECK failed: %s\n", __FILE__, __LINE__, \
              #cond);                                                  \
    }                                                                  \
  } while (0)

static const uint32_t kKey = 0x2B1D4E7AUL;

static std::string toHex(const uint8_t* p, size_t n) {
  static const char* d = "0123456789abcdef";
  std::string s;
  for (size_t i = 0; i < n; ++i) {
    s += d[p[i] >> 4];
    s += d[p[i] & 0xF];
  }
  return s;
}

static std::vector<uint8_t> cmd(uint8_t op, uint32_t key, uint32_t arg) {
  std::vector<uint8_t> b(kCommandLen);
  encodeCommand(op, key, arg, b.data());
  return b;
}

static void testVectors(const char* path) {
  std::ifstream in(path);
  CHECK(in.good());
  std::string line;
  int cmdCount = 0, statusCount = 0;
  while (std::getline(in, line)) {
    if (line.empty() || line[0] == '#') continue;
    std::istringstream ss(line);
    std::string kind;
    ss >> kind;
    if (kind == "cmd") {
      unsigned op;
      std::string keyStr, hex;
      unsigned long arg;
      ss >> op >> keyStr >> arg >> hex;
      const uint32_t key = (uint32_t)strtoul(keyStr.c_str(), nullptr, 16);
      uint8_t b[kCommandLen];
      encodeCommand((uint8_t)op, key, (uint32_t)arg, b);
      CHECK(toHex(b, sizeof(b)) == hex);
      Command c;
      CHECK(parseCommand(b, sizeof(b), key, &c) == kOk);
      CHECK(c.opcode == op && c.key == key && c.arg == (uint32_t)arg);
      ++cmdCount;
    } else if (kind == "status") {
      unsigned mood, batt, result, event;
      unsigned long secsUntil, secsSince;
      std::string hex;
      ss >> mood >> batt >> result >> secsUntil >> event >> secsSince >> hex;
      StatusFields s;
      s.mood = (Mood)mood;
      s.batteryPercent = (uint8_t)batt;
      s.lastResult = (uint8_t)result;
      s.secondsUntilHangry = (uint32_t)secsUntil;
      s.localEvent = (uint8_t)event;
      s.secondsSinceLocalEvent = (uint32_t)secsSince;
      uint8_t b[kStatusLen];
      encodeStatus(s, b);
      CHECK(toHex(b, sizeof(b)) == hex);
      ++statusCount;
    }
  }
  CHECK(cmdCount >= 5);
  CHECK(statusCount >= 4);
}

static void testParseErrors() {
  auto good = cmd(kOpSetFedFor, kKey, 60);
  Command c;
  CHECK(parseCommand(good.data(), 9, kKey, &c) == kBadLength);
  std::vector<uint8_t> longer = good;
  longer.push_back(0);
  CHECK(parseCommand(longer.data(), longer.size(), kKey, &c) == kBadLength);
  CHECK(parseCommand(nullptr, 10, kKey, &c) == kBadLength);
  auto badVer = good;
  badVer[0] = 2;
  CHECK(parseCommand(badVer.data(), badVer.size(), kKey, &c) == kBadVersion);
  CHECK(parseCommand(good.data(), good.size(), kKey + 1, &c) == kBadKey);
}

static void testTimer() {
  BadgeCore core(kKey, 4 * 3600, Mood::Hangry);
  CHECK(core.mood() == Mood::Hangry);
  CHECK(core.lastResult() == kNoCommandYet);

  const uint32_t t0 = 1000;
  auto c = cmd(kOpSetFedFor, kKey, 3600);
  CHECK(core.handleCommand(c.data(), c.size(), t0) == kOk);
  CHECK(core.mood() == Mood::Fed);
  CHECK(core.secondsUntilHangry(t0) == 3600);
  CHECK(core.secondsUntilHangry(t0 + 500) == 3600);   // 3599.5 s rounds up
  CHECK(core.secondsUntilHangry(t0 + 3599001) == 1);
  CHECK(!core.tick(t0 + 3599999));
  CHECK(core.mood() == Mood::Fed);
  CHECK(core.tick(t0 + 3600000));  // changes exactly once
  CHECK(core.mood() == Mood::Hangry);
  CHECK(!core.tick(t0 + 3600050));
  CHECK(core.secondsUntilHangry(t0 + 3600050) == 0);

  // 0 = hangry now
  auto now0 = cmd(kOpSetFedFor, kKey, 3600);
  core.handleCommand(now0.data(), now0.size(), t0);
  auto h = cmd(kOpSetFedFor, kKey, 0);
  CHECK(core.handleCommand(h.data(), h.size(), t0 + 10) == kOk);
  CHECK(core.mood() == Mood::Hangry);
  CHECK(!core.tick(t0 + 4000000));  // no stale timer fires later

  // Clamp to 24 h
  auto big = cmd(kOpSetFedFor, kKey, 10 * 86400);
  CHECK(core.handleCommand(big.data(), big.size(), t0) == kOk);
  CHECK(core.secondsUntilHangry(t0) == kMaxFedSeconds);
}

static void testRejectedCommandsKeepState() {
  BadgeCore core(kKey, 4 * 3600, Mood::Fed);
  auto bad = cmd(kOpSetFedFor, kKey + 1, 0);  // wrong key, would be hangry
  CHECK(core.handleCommand(bad.data(), bad.size(), 0) == kBadKey);
  CHECK(core.mood() == Mood::Fed);
  CHECK(core.lastResult() == kBadKey);
  auto op = cmd(0x7F, kKey, 0);
  CHECK(core.handleCommand(op.data(), op.size(), 0) == kBadOpcode);
  CHECK(core.mood() == Mood::Fed);
  auto ok = cmd(kOpSetFedFor, kKey, 60);
  CHECK(core.handleCommand(ok.data(), ok.size(), 0) == kOk);
  CHECK(core.lastResult() == kOk);
}

static void testButtonWindow() {
  BadgeCore core(kKey, 4 * 3600, Mood::Hangry);
  CHECK(core.buttonWindowSeconds() == 4 * 3600);
  auto low = cmd(kOpSetButtonWindow, kKey, 599);
  CHECK(core.handleCommand(low.data(), low.size(), 0) == kBadArg);
  auto high = cmd(kOpSetButtonWindow, kKey, 86401);
  CHECK(core.handleCommand(high.data(), high.size(), 0) == kBadArg);
  CHECK(core.buttonWindowSeconds() == 4 * 3600);
  auto ok = cmd(kOpSetButtonWindow, kKey, 600);
  CHECK(core.handleCommand(ok.data(), ok.size(), 0) == kOk);
  CHECK(core.buttonWindowSeconds() == 600);
  CHECK(core.mood() == Mood::Hangry);  // window change does not change mood

  // Constructor clamps the default
  BadgeCore tiny(kKey, 5, Mood::Fed);
  CHECK(tiny.buttonWindowSeconds() == kMinButtonWindowSeconds);
}

static void testButtonEvents() {
  BadgeCore core(kKey, 2 * 3600, Mood::Hangry);
  StatusFields s = core.status(0, 50);
  CHECK(s.localEvent == kEventNone);
  CHECK(s.secondsSinceLocalEvent == kNoValue);

  const uint32_t t = 5000;
  core.buttonMeal(t);
  CHECK(core.mood() == Mood::Fed);
  CHECK(core.secondsUntilHangry(t) == 2 * 3600);
  s = core.status(t + 61000, 50);
  CHECK(s.localEvent == kEventMeal);
  CHECK(s.secondsSinceLocalEvent == 61);
  CHECK(s.mood == Mood::Fed);
  CHECK(s.batteryPercent == 50);

  core.buttonHangry(t + 100000);
  CHECK(core.mood() == Mood::Hangry);
  s = core.status(t + 100000, 50);
  CHECK(s.localEvent == kEventHangry);
  CHECK(s.secondsSinceLocalEvent == 0);
  CHECK(s.secondsUntilHangry == 0);
  CHECK(!core.tick(t + 2 * 3600 * 1000 + 10));  // old meal timer is gone

  // Local events expire after 7 days (tick runs often in the firmware).
  const uint32_t day = 86400UL * 1000UL;
  core.tick(t + 100000 + 7 * day);
  CHECK(core.status(t + 100000 + 7 * day, 50).localEvent == kEventHangry);
  core.tick(t + 100000 + 7 * day + 2000);
  CHECK(core.status(t + 100000 + 7 * day + 2000, 50).localEvent == kEventNone);
}

static void testMillisWrap() {
  BadgeCore core(kKey, 3600, Mood::Hangry);
  const uint32_t t0 = 0xFFFFFFFFUL - 1000UL;  // 1 s before wrap
  auto c = cmd(kOpSetFedFor, kKey, 10);
  core.handleCommand(c.data(), c.size(), t0);
  CHECK(core.secondsUntilHangry(t0) == 10);
  CHECK(core.secondsUntilHangry(t0 + 5000) == 5);  // after wrap
  CHECK(!core.tick(t0 + 9999));
  CHECK(core.mood() == Mood::Fed);
  CHECK(core.tick(t0 + 10000));
  CHECK(core.mood() == Mood::Hangry);

  core.buttonMeal(t0);
  CHECK(core.status(t0 + 3000, 0).secondsSinceLocalEvent == 3);
}

static Press feed(ButtonTracker& b, bool pressed, uint32_t& t) {
  Press p = b.update(pressed, t);
  t += 50;
  return p;
}

static void testButtonTracker() {
  ButtonTracker b;
  uint32_t t = 0;
  // Short press: 200 ms held.
  int shorts = 0, longs = 0;
  for (int i = 0; i < 4; ++i) {
    Press p = feed(b, true, t);
    shorts += p == Press::Short;
    longs += p == Press::Long;
  }
  CHECK(shorts == 0 && longs == 0);
  CHECK(feed(b, false, t) == Press::Short);
  CHECK(feed(b, false, t) == Press::None);

  // One sample glitch (< debounce) is ignored.
  t += 1000;
  CHECK(feed(b, true, t) == Press::None);
  CHECK(feed(b, false, t) == Press::None);

  // Long press: Long fires once at 1.5 s, no Short on release.
  t += 1000;
  shorts = longs = 0;
  for (int i = 0; i < 60; ++i) {  // 3 s
    Press p = feed(b, true, t);
    shorts += p == Press::Short;
    longs += p == Press::Long;
  }
  CHECK(longs == 1);
  CHECK(shorts == 0);
  CHECK(feed(b, false, t) == Press::None);

  // Bounce right after release (inside re-arm time) does not count.
  CHECK(feed(b, true, t) == Press::None);
  CHECK(feed(b, true, t) == Press::None);
  CHECK(feed(b, false, t) == Press::None);

  // Press right after boot works (t = 0 start).
  ButtonTracker fresh;
  uint32_t t2 = 0;
  feed(fresh, true, t2);
  feed(fresh, true, t2);
  CHECK(feed(fresh, false, t2) == Press::Short);
}

static void testBattery() {
  CHECK(lipoPercentFromMillivolts(0) == 0);
  CHECK(lipoPercentFromMillivolts(3300) == 0);
  CHECK(lipoPercentFromMillivolts(3800) == 40);
  CHECK(lipoPercentFromMillivolts(3775) == 35);
  CHECK(lipoPercentFromMillivolts(4200) == 100);
  CHECK(lipoPercentFromMillivolts(5000) == 100);
  uint8_t prev = 0;
  bool monotonic = true;
  for (uint32_t mv = 3000; mv <= 4400; ++mv) {
    const uint8_t p = lipoPercentFromMillivolts(mv);
    if (p < prev || p > 100) monotonic = false;
    prev = p;
  }
  CHECK(monotonic);
}

int main(int argc, char** argv) {
  const char* vectors = argc > 1 ? argv[1] : "../../protocol/vectors.txt";
  testVectors(vectors);
  testParseErrors();
  testTimer();
  testRejectedCommandsKeepState();
  testButtonWindow();
  testButtonEvents();
  testMillisWrap();
  testButtonTracker();
  testBattery();
  if (g_failures) {
    fprintf(stderr, "FAILED: %d of %d checks\n", g_failures, g_checks);
    return 1;
  }
  printf("OK: %d checks passed\n", g_checks);
  return 0;
}
