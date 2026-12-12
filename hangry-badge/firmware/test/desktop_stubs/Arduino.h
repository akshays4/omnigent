// Minimal Arduino stand-in so Adafruit GFX builds on a desktop (tests only).
#pragma once
#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#define PROGMEM
#define pgm_read_byte(addr) (*(const uint8_t *)(addr))
#define pgm_read_word(addr) (*(const uint16_t *)(addr))
#define pgm_read_dword(addr) (*(const uint32_t *)(addr))
#define DEG_TO_RAD 0.017453292519943295
#define radians(deg) ((deg) * DEG_TO_RAD)

class __FlashStringHelper;

class String {
 public:
  String(const char *s = "") : s_(s) {}
  const char *c_str() const { return s_; }
  unsigned int length() const { return (unsigned int)strlen(s_); }

 private:
  const char *s_;
};

#include "Print.h"
