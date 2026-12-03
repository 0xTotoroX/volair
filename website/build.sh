#!/bin/sh
set -eu
cd "$(dirname "$0")"
mkdir -p dist/assets
cp index.html site.css stories.css panel.css clock.js panel.js dist/
cp assets/app-icon.png assets/wing.svg assets/coast.webp assets/instrument-serif.woff2 assets/Instrument-Serif-OFL.txt dist/assets/
