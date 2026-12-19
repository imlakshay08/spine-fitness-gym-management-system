# Nightly database backup

A separate Railway service that runs once a night (02:00 IST), copies the
whole MySQL database over Railway's private network, compresses it, checks
it, uploads it to the Cloudflare R2 bucket `spine-db-backups`, reads it back
to confirm, and exits. The bucket deletes copies after 30 days, so it holds
about 30 nights. It never touches the website service.

No secrets live in this folder. Everything comes from Railway variables.

## Railway service settings

| Setting | Value |
|---|---|
| Source | this GitHub repo |
| Root Directory | `/ops/db-backup` |
| Watch Paths | `/ops/db-backup/**` (so website pushes don't rebuild it) |
| Cron Schedule | `30 20 * * *` (UTC = 02:00 IST) |
| Restart Policy | Never |

## Railway variables

```
MYSQLHOST=${{MySQL.MYSQLHOST}}
MYSQLPORT=${{MySQL.MYSQLPORT}}
MYSQLUSER=${{MySQL.MYSQLUSER}}
MYSQLPASSWORD=${{MySQL.MYSQLPASSWORD}}
MYSQLDATABASE=${{MySQL.MYSQLDATABASE}}
R2_BUCKET=spine-db-backups
R2_ENDPOINT=<the S3 endpoint from the R2 token page, without the bucket name>
R2_ACCESS_KEY_ID=<from the R2 token page>
R2_SECRET_ACCESS_KEY=<from the R2 token page>
```

The `${{MySQL.…}}` lines are Railway references: they read the database
service's own values, so no password is copied by hand, and `MYSQLHOST` is
the private address (`mysql.railway.internal`), so the database's public
door does not need to be open.

The R2 token has **Object Read & Write on `spine-db-backups` only**, so it
cannot touch any other bucket in the Cloudflare account.

## Checking it worked

Railway → the backup service → latest run → logs end with
`DONE: spine-db-backups/spine-YYYY-MM-DD_0200-IST.sql.gz`. Any problem ends
with a `FAILED:` line saying what went wrong, and the run shows as failed.
The file also appears in Cloudflare → R2 → `spine-db-backups` → Objects.

## Restoring

Download the `.sql.gz` from R2, then restore it into a **test** database
first with `C:\spine-backups\restore-spine-db.ps1` (see
[db/README-backups.md](../../db/README-backups.md)). Never restore over the
live database without a fresh copy of it.
