#!/bin/bash
# Copies the whole Spine Fitness database to Cloudflare R2, then exits.
# Every setting comes from Railway variables (see README.md). Nothing secret
# is printed: the password is passed to MySQL through a private options file.
set -euo pipefail

say() { echo "[db-backup] $(date -u '+%Y-%m-%d %H:%M:%S') UTC  $*"; }
fail() { say "FAILED: $*"; exit 1; }

for v in MYSQLHOST MYSQLPORT MYSQLUSER MYSQLPASSWORD MYSQLDATABASE \
         R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY R2_ENDPOINT R2_BUCKET; do
  [ -n "${!v:-}" ] || fail "Railway variable $v is not set"
done

# Password in a file only this process can read, never on the command line.
OPTS=$(mktemp)
chmod 600 "$OPTS"
cat > "$OPTS" <<EOF
[client]
host=$MYSQLHOST
port=$MYSQLPORT
user=$MYSQLUSER
password=$MYSQLPASSWORD
EOF
trap 'rm -f "$OPTS" /tmp/spine-*.sql.gz' EXIT

# A freshly started container can take a few seconds to see Railway's
# private network, so wait for the database before giving up.
for i in $(seq 1 12); do
  if mysqladmin --defaults-extra-file="$OPTS" ping --silent >/dev/null 2>&1; then
    break
  fi
  [ "$i" -eq 12 ] && fail "could not reach the database at $MYSQLHOST:$MYSQLPORT"
  sleep 5
done
say "database reachable ($(mysql --defaults-extra-file="$OPTS" -N -e 'SELECT VERSION()'))"

STAMP=$(TZ=Asia/Kolkata date '+%Y-%m-%d_%H%M')
FILE="/tmp/spine-${STAMP}-IST.sql.gz"

# --single-transaction: a consistent copy for InnoDB tables without locking.
# MyISAM tables are copied as they are at that moment; at 2 AM nothing is
# writing to them. --hex-blob keeps fingerprint templates byte-exact.
mysqldump --defaults-extra-file="$OPTS" \
  --single-transaction --quick --routines --triggers --events \
  --hex-blob --no-tablespaces --set-gtid-purged=OFF \
  --default-character-set=utf8mb4 \
  "$MYSQLDATABASE" | gzip -9 > "$FILE"

# Check the copy before trusting it.
gzip -t "$FILE" || fail "the compressed file is damaged"
LAST=$(gzip -dc "$FILE" | tail -n 1)
case "$LAST" in
  *"Dump completed"*) ;;
  *) fail "the copy stopped part-way (no 'Dump completed' line)" ;;
esac
TABLES=$(gzip -dc "$FILE" | grep -c '^CREATE TABLE' || true)
MIN_TABLES=${MIN_TABLES:-25}
[ "$TABLES" -ge "$MIN_TABLES" ] || fail "only $TABLES tables in the copy (expected at least $MIN_TABLES)"
SIZE=$(du -h "$FILE" | cut -f1)
say "copy made: $TABLES tables, $SIZE compressed"

# Upload. The R2 key may only write to this one bucket, so don't let rclone
# try to create or list buckets.
export RCLONE_CONFIG_R2_TYPE=s3
export RCLONE_CONFIG_R2_PROVIDER=Cloudflare
export RCLONE_CONFIG_R2_ACCESS_KEY_ID="$R2_ACCESS_KEY_ID"
export RCLONE_CONFIG_R2_SECRET_ACCESS_KEY="$R2_SECRET_ACCESS_KEY"
export RCLONE_CONFIG_R2_ENDPOINT="$R2_ENDPOINT"
export RCLONE_CONFIG_R2_NO_CHECK_BUCKET=true

NAME=$(basename "$FILE")
rclone copyto "$FILE" "r2:${R2_BUCKET}/${NAME}" --s3-no-check-bucket --retries 5 \
  || fail "upload to R2 did not work"

# Read it back from R2 to be sure it is really there, at the right size.
LOCAL_BYTES=$(stat -c %s "$FILE")
REMOTE_BYTES=$(rclone size "r2:${R2_BUCKET}/${NAME}" --json | sed -E 's/.*"bytes":([0-9]+).*/\1/')
[ "$LOCAL_BYTES" = "$REMOTE_BYTES" ] || fail "R2 has $REMOTE_BYTES bytes, expected $LOCAL_BYTES"

say "DONE: ${R2_BUCKET}/${NAME} ($SIZE, $TABLES tables). R2 deletes it after 30 days."
