#!/bin/sh
# Copies the shared LCore UI kit (ui-kit/) into each resource's web/kit/ folder.
# VI:MP serves a resource's page only from its own files, so each resource carries a copy.
# Edit the kit in ui-kit/, then run this from anywhere:  sh tools/sync-ui-kit.sh
set -e
root=$(cd "$(dirname "$0")/.." && pwd)
for res in lcore-rpchat; do
  dest="$root/$res/web/kit"
  mkdir -p "$dest/fonts"
  cp "$root/ui-kit/kit.css" "$root/ui-kit/kit.js" "$dest/"
  cp "$root/ui-kit/fonts/"* "$dest/fonts/"
  echo "ui-kit -> $res/web/kit"
done
