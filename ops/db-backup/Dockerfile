# Nightly database backup for Spine Fitness.
#
# Runs as its own Railway service (cron), separate from the website: it starts,
# copies the MySQL database over Railway's private network, compresses it,
# uploads it to the Cloudflare R2 bucket "spine-db-backups", and exits.
#
# No passwords or keys live here — every value comes from Railway variables.
# See README.md in this folder.

# rclone: a single program that talks to R2 (and any S3-style storage).
FROM rclone/rclone:1.68 AS rclone

# The official MySQL image, so mysqldump matches the server's version.
FROM mysql:9.4

COPY --from=rclone /usr/local/bin/rclone /usr/local/bin/rclone
COPY backup.sh /usr/local/bin/backup.sh
RUN chmod +x /usr/local/bin/backup.sh

# Replace the image's own start-up (which would start a MySQL server).
ENTRYPOINT ["/usr/local/bin/backup.sh"]
