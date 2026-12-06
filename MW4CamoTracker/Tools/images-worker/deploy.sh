#!/bin/zsh
# Publishes the repo's tracked images (png, webp, jpg, svg under Images/) to
# camo-track.app/Images/, and the app's data (the json under Data/MW4/ and
# Data/CT/) to camo-track.app/Data/, as Workers Static Assets. Only files
# git tracks go out, so nothing stray gets published. Hard links, so no copy.
#
# Since app 1.0.12 the data is read from here first (GitHub when this
# fails); older builds read jsDelivr, so data still has to be pushed too.
set -eu
cd "$(dirname "$0")"
ROOT=$(git rev-parse --show-toplevel)
rm -rf public && mkdir -p public
python3 - "$ROOT" <<'PY'
import os, subprocess, sys
root = sys.argv[1]
def tracked(*paths):
    return subprocess.run(["git", "-C", root, "ls-files", *paths], capture_output=True, text=True, check=True).stdout.splitlines()
def stage(f, dst):
    src = os.path.join(root, f)
    if not os.path.exists(src) or os.path.exists(dst): return 0
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    os.link(src, dst)
    return 1
# The first tracker's Cold War guns are tracked as `images/` (lower case):
# served under Images/ like the rest
n = sum(stage(f, os.path.join("public", "Images" + f[6:])) for f in tracked("Images", "images")
        if os.path.splitext(f)[1].lower() in (".png", ".webp", ".jpg", ".jpeg", ".svg"))
d = sum(stage(f, os.path.join("public", f)) for f in tracked("Data/MW4", "Data/CT") if f.endswith(".json"))
print(f"{n} images and {d} data files staged")
PY
# Images: a week in the app's and browsers' caches, then a quiet
# revalidation. Data: asked every time (an ETag keeps it to a 304), so a
# deploy is live at once.
cat > public/_headers <<'H'
/Images/*
  Cache-Control: public, max-age=604800, stale-while-revalidate=86400
  Access-Control-Allow-Origin: *
/Data/*
  Cache-Control: no-cache
  Access-Control-Allow-Origin: *
H
npx --yes wrangler@4 deploy
