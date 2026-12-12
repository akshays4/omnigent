// badge_draw.h - Draws the badge screen on any Adafruit_GFX surface.
//
// The firmware draws on the e-paper display. The desktop test
// (firmware/test/render_screens.cpp) draws the same screens into an image,
// so the layout can be checked without hardware.

#pragma once

#include <Adafruit_GFX.h>
#include <Fonts/FreeSansBold12pt7b.h>
#include <Fonts/FreeSansBold18pt7b.h>
#include <Fonts/FreeSansBold24pt7b.h>
#include <math.h>

#include "badge_core.h"

namespace hangry {

// Prints text centred on x = width/2 with its top edge at y = top.
// Returns the text height.
inline int16_t printCentered(Adafruit_GFX& g, const char* text, int16_t top) {
  int16_t x1, y1;
  uint16_t w, h;
  g.getTextBounds(text, 0, 0, &x1, &y1, &w, &h);
  const int16_t x = (g.width() - (int16_t)w) / 2 - x1;
  g.setCursor(x, top - y1);
  g.print(text);
  return (int16_t)h;
}

// Selects the biggest font with which the text fits in maxWidth.
inline void setBiggestFont(Adafruit_GFX& g, const char* text, int16_t maxWidth) {
  static const GFXfont* const kFonts[] = {&FreeSansBold24pt7b, &FreeSansBold18pt7b,
                                          &FreeSansBold12pt7b};
  for (const GFXfont* f : kFonts) {
    g.setFont(f);
    int16_t x1, y1;
    uint16_t w, h;
    g.getTextBounds(text, 0, 0, &x1, &y1, &w, &h);
    if ((int16_t)w <= maxWidth) return;
  }
}

// Draws a round "pen" stroke along a circle arc. Angles in degrees,
// 0 = right, 90 = down (screen y grows downward).
inline void penArc(Adafruit_GFX& g, int16_t cx, int16_t cy, int16_t r, int16_t fromDeg,
                   int16_t toDeg, int16_t pen, uint16_t color) {
  for (int16_t d = fromDeg; d <= toDeg; d += 2) {
    const float a = d * 0.017453292f;
    g.fillCircle(cx + (int16_t)lroundf(r * cosf(a)), cy + (int16_t)lroundf(r * sinf(a)), pen, color);
  }
}

// Draws a round "pen" stroke along a straight line.
inline void penLine(Adafruit_GFX& g, int16_t x0, int16_t y0, int16_t x1, int16_t y1,
                    int16_t pen, uint16_t color) {
  const int16_t steps = 24;
  for (int16_t i = 0; i <= steps; ++i) {
    g.fillCircle(x0 + (x1 - x0) * i / steps, y0 + (y1 - y0) * i / steps, pen, color);
  }
}

inline void drawFace(Adafruit_GFX& g, int16_t cx, int16_t cy, int16_t r, bool hangryFace,
                     uint16_t fg, uint16_t bg) {
  g.fillCircle(cx, cy, r, fg);  // solid ring, 4 px wide
  g.fillCircle(cx, cy, r - 4, bg);
  const int16_t ex = r * 38 / 100;  // eye x offset
  const int16_t ey = r * 22 / 100;  // eye y offset (up)
  const int16_t er = r / 9 + 1;     // eye radius
  g.fillCircle(cx - ex, cy - ey, er, fg);
  g.fillCircle(cx + ex, cy - ey, er, fg);
  if (hangryFace) {
    // Brows slope down toward the nose.
    const int16_t by = cy - ey - er - 4;
    penLine(g, cx - ex - 2 * er, by - 2 * er, cx - ex + 2 * er, by, 2, fg);
    penLine(g, cx + ex + 2 * er, by - 2 * er, cx + ex - 2 * er, by, 2, fg);
    // Frown: upper arc of a circle below the face centre.
    penArc(g, cx, cy + r * 62 / 100, r * 34 / 100, 200, 340, 2, fg);
  } else {
    // Smile: lower arc.
    penArc(g, cx, cy + r * 5 / 100, r * 53 / 100, 20, 160, 2, fg);
  }
}

inline void drawBatteryMark(Adafruit_GFX& g, uint16_t fg) {
  const int16_t w = 22, h = 11;
  const int16_t x = g.width() - w - 9, y = 6;
  g.drawRect(x, y, w, h, fg);
  g.fillRect(x + w, y + 3, 2, h - 6, fg);
  g.fillRect(x + 2, y + 2, 4, h - 4, fg);  // almost empty
}

// WELL FED: black on white, smiling face.
// HANGRY:   white on black, angry face.
inline void drawBadge(Adafruit_GFX& g, Mood mood, bool lowBattery, uint16_t black,
                      uint16_t white) {
  const bool isHangry = (mood == Mood::Hangry);
  const uint16_t bg = isHangry ? black : white;
  const uint16_t fg = isHangry ? white : black;
  const char* word = isHangry ? "HANGRY" : "WELL FED";

  const int16_t W = g.width();
  const int16_t H = g.height();
  const int16_t r = (W < H ? W : H) * 22 / 100;
  const int16_t faceCy = r + 12;

  g.fillScreen(bg);
  g.setTextColor(fg);
  g.setTextWrap(false);
  drawFace(g, W / 2, faceCy, r, isHangry, fg, bg);
  if (lowBattery) drawBatteryMark(g, fg);

  const int16_t textTop = faceCy + r + 14;
  g.setFont(&FreeSansBold12pt7b);
  const int16_t h1 = printCentered(g, "I'M", textTop);
  setBiggestFont(g, word, W - 12);
  printCentered(g, word, textTop + h1 + 12);
}

}  // namespace hangry
