#!/bin/sh
# Backs up VI:MP's shared SQLite database (every LCore table) with sqlite3's online backup,
# checks the copy, and keeps the newest KEEP copies. Run it from cron every few hours:
#   0 */6 * * * /opt/vimp-server/tools/backup-db.sh /opt/vimp-server/vimp.db /opt/vimp-server/backups 14
# Restore: stop the server, copy a backup over vimp.db, start the server.
# From Dashing's dashing_utils (tools/backup-vimp-db.sh), used with his permission.
set -e
DB="${1:-/opt/vimp-server/vimp.db}"
OUT="${2:-/opt/vimp-server/backups}"
KEEP="${3:-14}"
mkdir -p "$OUT"
TARGET="$OUT/vimp-$(date +%Y-%m-%d_%H%M).db"
sqlite3 "$DB" ".timeout 10000" ".backup '$TARGET'"
[ "$(sqlite3 "$TARGET" 'PRAGMA integrity_check;')" = "ok" ] || { echo "integrity check failed: $TARGET"; exit 1; }
ls -1t "$OUT"/vimp-*.db | tail -n +$((KEEP + 1)) | xargs -r rm --
echo "Backed up to $TARGET"
