#!/bin/zsh
# Builds the web tracker and copies it into the camo-track-site checkout
# beside the CamoTracker checkout (camo-track-site/track/). Commit and push that repo
# to publish it at camo-track.app/track/.
set -e
cd "$(dirname "$0")/.."
SITE="${SITE:-$(cd ../.. && pwd)/camo-track-site}"
export JAVA_HOME="${JAVA_HOME:-$(/usr/libexec/java_home -v 17)}"
./gradlew -q :web:jsBrowserDistribution
OUT=web/build/dist/js/productionExecutable
STAMP=$(date +%Y%m%d%H%M)
mkdir -p "$SITE/track"
rsync -a --delete --exclude '*.map' --exclude '*.LICENSE.txt' "$OUT/" "$SITE/track/"
# Cache-bust the script and stylesheet on each build
sed -i '' "s/track\.js?v=[0-9]*/track.js?v=$STAMP/; s/track\.css?v=[0-9]*/track.css?v=$STAMP/" "$SITE/track/index.html"
echo "Built into $SITE/track (v=$STAMP)"
