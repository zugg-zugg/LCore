#!/bin/sh
# Copies the shared LCore UI kit (lcore-ui/) into each resource's web/kit/ folder.
# VI:MP serves a resource's page only from its own files, so each resource carries a copy.
# Edit the kit in lcore-ui/, then run this from anywhere:  sh tools/sync-lcore-ui.sh
set -e
root=$(cd "$(dirname "$0")/.." && pwd)
for res in lcore-rpchat; do
  dest="$root/$res/web/kit"
  mkdir -p "$dest/fonts"
  cp "$root/lcore-ui/kit.css" "$root/lcore-ui/kit.js" "$dest/"
  cp "$root/lcore-ui/fonts/"* "$dest/fonts/"
  echo "lcore-ui -> $res/web/kit"
done
