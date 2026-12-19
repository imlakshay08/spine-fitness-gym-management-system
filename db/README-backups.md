# Database backups

## Automatic nightly backups (since 2026-12-19)

The Railway service in [ops/db-backup](../ops/db-backup/README.md) copies the
whole database every night at **02:00 IST** to the private Cloudflare R2
bucket `spine-db-backups`, which keeps 30 nights. First run: 30 tables,
744 KB compressed. **Restore tested the same night**: the R2 copy loaded
into a scratch local database with no errors and held that evening's
entries, payments, WhatsApp messages and 219 fingerprint templates.

To restore: download the newest `.sql.gz` from Cloudflare → R2 →
`spine-db-backups` → Objects, unpack it (`gzip -d`), and load it into a
**test** database first. Keep one copy a month in `C:\spine-backups` as an
independent copy.

The manual procedure below still works and is the fallback.

## The situation before automatic backups

**Railway's own backups are not available on this plan.** The Backups tab on the
MySQL service reads *"Backups and point-in-time recovery (PITR) are only
available for customers on the Pro plan"*, and the service shows **No Backups**.

Nothing else takes a copy either. Until either the plan is upgraded or the
script below is running on a schedule, a lost volume means a lost gym: every
member, subscription, payment, WhatsApp thread and stored fingerprint template.

Upgrading to Pro needs no configuration — volume snapshots and PITR simply turn
on. Keep taking local dumps anyway; a provider backing up its own disk is not
an independent copy.

## Taking a backup

Two values come from Railway, from the **MySQL service** (not the app service):

| Where | Value |
|---|---|
| Variables tab | `MYSQL_ROOT_PASSWORD`, `MYSQLDATABASE` (usually `railway`) |
| Settings → Networking → Public Networking | host and port, e.g. `zephyr.proxy.rlwy.net:31443` |

Then, in PowerShell:

```powershell
$env:SPINE_DB_PASSWORD = "<MYSQL_ROOT_PASSWORD>"
& "C:\spine-backups\backup-spine-db.ps1"
```

The host, port and database already default to the values above; override with
`-DbHost`, `-Port`, `-Database` if Railway reassigns the proxy.

A good run prints the file and **31 tables**. A much smaller table count, or an
`INCOMPLETE DUMP` error, means the file cannot be trusted.

To confirm the dump really came from production rather than a local copy, look
for a member code that only exists on the server:

```powershell
Select-String -Path "C:\spine-backups\spine-railway-*.sql" -Pattern "M00421" -Quiet
```

## Restoring

```powershell
& "C:\spine-backups\restore-spine-db.ps1" -Database spine_from_prod
```

Takes the newest `.sql` in `C:\spine-backups`, creates the database if needed
and loads it. Use `-File` to pick a specific dump.

**The dump contains `DROP TABLE` for every table.** Whatever database it is
aimed at loses its matching tables. Always restore into a new name such as
`spine_from_prod` — never into `spinefitness_bckup5`, the working development
database.

## Why these particular flags

`--lock-all-tables`, **not** `--single-transaction`. Every guide recommends the
latter; here it would produce a silently inconsistent backup, because
`--single-transaction` only gives a consistent snapshot for InnoDB and 20 of the
31 tables are MyISAM — you would get attendance from one moment and payments
from another. The database is a few MB, so the lock lasts under a second.

`--default-character-set=utf8mb4`. Without it the dump is written as utf8mb3 and
mangles the 4-byte emoji stored in `trn_whatsapp_inbox` — the same bug that was
fixed in `config/database.yml`.

Password passed through `MYSQL_PWD`, never `--password=`. Anything on a command
line is visible to every other process and lands in shell history.

Both scripts refuse a file without the `Dump completed` trailer that
`mysqldump` writes only on a clean finish, so a half-written dump is rejected
rather than half-restored.

## Scheduling it

A backup that has to be remembered is not a backup.

```powershell
[Environment]::SetEnvironmentVariable("SPINE_DB_PASSWORD", "<password>", "User")

$a = New-ScheduledTaskAction -Execute "powershell.exe" `
     -Argument '-ExecutionPolicy Bypass -File "C:\spine-backups\backup-spine-db.ps1"'
$t = New-ScheduledTaskTrigger -Daily -At 11pm
Register-ScheduledTask -TaskName "Spine DB backup" -Action $a -Trigger $t
```

The script keeps the most recent 14 dumps and deletes older ones (`-KeepLast`).

## Handling the files

A dump holds member phone numbers, stored fingerprint templates and bcrypt
password hashes. Treat it as sensitive: keep `C:\spine-backups` out of the
repository and off shared drives, and do not mail it around.

Restore one into a scratch database occasionally. A backup nobody has ever
restored is a file, not a backup — the round trip has been verified once
(31 tables, and members, subscriptions, payments, attendance, biometric
mappings and WhatsApp logs all matching row for row), but that proves the
procedure, not any particular file.
