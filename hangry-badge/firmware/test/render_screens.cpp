// Draws the badge screens with the real drawing code (badge_draw.h) into
// 200 x 200 images (PBM files), so the layout can be checked on a computer.
// Run: make render GFX=/path/to/Adafruit_GFX_Library/src
#include <stdio.h>

#include "../HangryBadge/badge_draw.h"

static bool writePbm(GFXcanvas1& c, const char* path) {
  FILE* f = fopen(path, "w");
  if (!f) return false;
  fprintf(f, "P1\n%d %d\n", c.width(), c.height());
  for (int16_t y = 0; y < c.height(); ++y) {
    for (int16_t x = 0; x < c.width(); ++x) fputs(c.getPixel(x, y) ? "1 " : "0 ", f);
    fputc('\n', f);
  }
  return fclose(f) == 0;
}

// Checks that nothing was drawn in the outer `margin` pixels except the
// background, i.e. the text is not cut at the edges.
static bool edgesClean(GFXcanvas1& c, int16_t margin, bool bgBit) {
  for (int16_t y = 0; y < c.height(); ++y)
    for (int16_t x = 0; x < c.width(); ++x) {
      const bool edge = x < margin || y < margin || x >= c.width() - margin || y >= c.height() - margin;
      if (edge && c.getPixel(x, y) != bgBit) return false;
    }
  return true;
}

int main() {
  int failures = 0;
  struct Case {
    hangry::Mood mood;
    bool low;
    const char* file;
  } cases[] = {
      {hangry::Mood::Fed, false, "screen_fed.pbm"},
      {hangry::Mood::Hangry, false, "screen_hangry.pbm"},
      {hangry::Mood::Fed, true, "screen_fed_low_battery.pbm"},
  };
  for (const Case& k : cases) {
    // Canvas bit 1 = black pixel.
    GFXcanvas1 canvas(200, 200);
    hangry::drawBadge(canvas, k.mood, k.low, /*black=*/1, /*white=*/0);
    if (!writePbm(canvas, k.file)) ++failures;
    const bool bgBit = (k.mood == hangry::Mood::Hangry);
    // The battery mark sits 6 px from the edge, so check 5 px.
    if (!edgesClean(canvas, 5, bgBit)) {
      fprintf(stderr, "%s: drawing reaches the screen edge\n", k.file);
      ++failures;
    }
  }
  if (failures) return 1;
  printf("OK: screens rendered\n");
  return 0;
}
