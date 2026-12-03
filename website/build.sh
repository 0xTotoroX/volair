#!/bin/sh
set -eu
cd "$(dirname "$0")"
mkdir -p dist/assets dist/scenes
cp index.html site.css stories.css guide.css hero.js locale.js guide.js dist/
cp scenes/*.js scenes/*.css dist/scenes/
cp assets/app-icon.png assets/wing.svg assets/coast.webp assets/instrument-serif.woff2 assets/Instrument-Serif-OFL.txt dist/assets/
# These three files belonged to the original three-scene guide.
rm -f dist/clock.js dist/panel.js dist/panel.css
