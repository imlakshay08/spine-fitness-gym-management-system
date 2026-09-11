<#
    Spine Fitness — database backup to a local .sql dump.

    Railway's own Backups tab needs the Pro plan, so until that is paid for
    there is no backup of this database anywhere. This script is it.

    Usage (production):
        $env:SPINE_DB_PASSWORD = "<MYSQL_ROOT_PASSWORD from Railway>"
        .\backup-spine-db.ps1

    Usage (local WAMP copy):
        .\backup-spine-db.ps1 -DbHost 127.0.0.1 -Port 3306 -User root -Database spinefitness_bckup5 -NoPassword

    The password is read from $env:SPINE_DB_PASSWORD, never passed on the
    command line — anything typed after --password= is visible to every other
    process on the machine and lands in your PowerShell history.
#>

param(
    [string] $DbHost     = "zephyr.proxy.rlwy.net",
    [int]    $Port       = 31443,
    [string] $User       = "root",
    [string] $Database   = "railway",
    [string] $OutDir     = "C:\spine-backups",
    [int]    $KeepLast   = 14,
    [switch] $NoPassword,
    [string] $MysqldumpPath = "C:\wamp64\bin\mysql\mysql8.2.0\bin\mysqldump.exe"
)

$ErrorActionPreference = "Stop"

if (-not (Test-Path $MysqldumpPath)) {
    throw "mysqldump not found at $MysqldumpPath"
}
if (-not (Test-Path $OutDir)) {
    New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
}

$stamp = Get-Date -Format "yyyy-MM-dd_HHmm"
$file  = Join-Path $OutDir "spine-$Database-$stamp.sql"

# --lock-all-tables, NOT --single-transaction.
#   20 of the 31 tables are MyISAM. --single-transaction only gives a
#   consistent snapshot for InnoDB and silently produces a torn backup for
#   MyISAM — attendance rows from one moment, payments from another.
# --default-character-set=utf8mb4
#   the WhatsApp inbox stores 4-byte emoji; a utf8mb3 dump mangles them.
$dumpArgs = @(
    "--host=$DbHost"
    "--port=$Port"
    "--user=$User"
    "--default-character-set=utf8mb4"
    "--lock-all-tables"
    "--routines"
    "--triggers"
    "--events"
    "--hex-blob"
    "--add-drop-table"
    "--result-file=$file"
    $Database
)

if (-not $NoPassword) {
    if (-not $env:SPINE_DB_PASSWORD) {
        throw 'Set $env:SPINE_DB_PASSWORD first (Railway -> MySQL -> Variables -> MYSQL_ROOT_PASSWORD)'
    }
    $env:MYSQL_PWD = $env:SPINE_DB_PASSWORD   # read by mysqldump, not visible in the process list
}

Write-Output "Dumping $Database from $DbHost`:$Port ..."
& $MysqldumpPath @dumpArgs
$code = $LASTEXITCODE
$env:MYSQL_PWD = $null

if ($code -ne 0) { throw "mysqldump failed with exit code $code" }

# A dump that fails halfway still leaves a file behind, so check the trailer
# mysqldump writes only after a clean finish.
$size = (Get-Item $file).Length
$tail = Get-Content $file -Tail 3 | Out-String

if ($tail -notmatch "Dump completed") {
    throw "INCOMPLETE DUMP - '$file' has no completion marker. Do not trust it."
}

$tables = (Select-String -Path $file -Pattern "^CREATE TABLE" -AllMatches).Count
Write-Output ("OK  {0}  ({1:N0} bytes, {2} tables)" -f $file, $size, $tables)

# Keep the last N, delete older ones.
$old = Get-ChildItem $OutDir -Filter "spine-$Database-*.sql" |
       Sort-Object LastWriteTime -Descending |
       Select-Object -Skip $KeepLast
if ($old) {
    $old | Remove-Item -Force
    Write-Output ("Removed {0} backup(s) older than the last {1}." -f $old.Count, $KeepLast)
}
