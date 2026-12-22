#!/usr/bin/env bash
set -euo pipefail

DB_PATH="${DB_PATH:-/opt/dreamspace/data/dreamspace.db}"
BACKUP_DIR="${BACKUP_DIR:-/opt/dreamspace/backups}"
mkdir -p "$BACKUP_DIR"

STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
TARGET="$BACKUP_DIR/dreamspace-$STAMP.db"

sqlite3 "$DB_PATH" "VACUUM INTO '$TARGET';"
gzip -9 "$TARGET"

# Keep last 14 daily backups
ls -1t "$BACKUP_DIR"/dreamspace-*.db.gz | tail -n +15 | xargs -r rm -f
echo "Backup saved: ${TARGET}.gz"
