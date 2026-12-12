CXX ?= g++
CXXFLAGS ?= -std=c++11 -Wall -Wextra -Werror -O1 -fsanitize=address,undefined

# Path to the "src" folder of Adafruit GFX Library, for `make render`.
GFX ?= $(HOME)/Arduino/libraries/Adafruit_GFX_Library/src

test: test_badge_core
	./test_badge_core ../../protocol/vectors.txt

test_badge_core: test_badge_core.cpp ../HangryBadge/badge_core.h
	$(CXX) $(CXXFLAGS) -o $@ test_badge_core.cpp

# Draws the screens into PBM images with the real drawing code.
render: render_screens.cpp ../HangryBadge/badge_draw.h ../HangryBadge/badge_core.h
	$(CXX) -std=c++11 -O1 -DARDUINO=100 -Idesktop_stubs -I$(GFX) \
		-o render_screens render_screens.cpp $(GFX)/Adafruit_GFX.cpp
	./render_screens

clean:
	rm -f test_badge_core render_screens *.pbm

.PHONY: test render clean
