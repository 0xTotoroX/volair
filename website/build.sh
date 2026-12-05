#!/bin/sh
set -eu
cd "$(dirname "$0")"
mkdir -p dist/assets/fonts dist/scenes
cp index.html site.css dark.css guide.css locale.js guide.js download.js dist/
cp scenes/*.js scenes/*.css dist/scenes/
cp assets/rc003.png assets/app-icon.png assets/wing.svg assets/coast.webp assets/lighthouse.webp assets/instrument-serif.woff2 assets/Instrument-Serif-OFL.txt dist/assets/
cp assets/fonts/*.woff2 assets/fonts/*-OFL.txt dist/assets/fonts/
rm -f dist/stories.css dist/hero.js dist/appearance.js dist/panel.css dist/panel.js dist/highlights.js dist/clock.js
