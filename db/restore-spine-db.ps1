<#
    Spine Fitness — restore a .sql dump into a local WAMP database.

    A backup nobody has ever restored is not a backup, it is a file. Run this
    against a THROWAWAY database now and then to prove the dump really works.

    Usage (restore the newest backup into a scratch database):
        .\restore-spine-db.ps1 -Database spine_from_prod

    Usage (a specific file):
        .\restore-spine-db.ps1 -Database spine_from_prod -File "C:\spine-backups\spine-railway-2026-09-10_1105.sql"

    WARNING: the dump contains DROP TABLE statements. Whatever database you
    point this at gets its matching tables destroyed and rebuilt. Never aim it
    at spinefitness_bckup5 (your working dev database) unless you mean it.
#>

param(
    [Parameter(Mandatory = $true)]
    [string] $Database,

    [string] $File     = "",
    [string] $DbHost   = "127.0.0.1",
    [int]    $Port     = 3306,
    [string] $User     = "root",
    [switch] $WithPassword,
    [string] $BackupDir = "C:\spine-backups",
    [string] $MysqlPath = "C:\wamp64\bin\mysql\mysql8.2.0\bin\mysql.exe"
)

$ErrorActionPreference = "Stop"

if (-not (Test-Path $MysqlPath)) { throw "mysql.exe not found at $MysqlPath" }

if (-not $File) {
    $newest = Get-ChildItem $BackupDir -Filter "*.sql" -ErrorAction SilentlyContinue |
              Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $newest) { throw "No .sql backups found in $BackupDir" }
    $File = $newest.FullName
}
if (-not (Test-Path $File)) { throw "Backup file not found: $File" }

# Refuse a dump that never finished writing.
$tail = Get-Content $File -Tail 3 | Out-String
if ($tail -notmatch "Dump completed") {
    throw "'$File' has no completion marker - it is a partial dump. Refusing to restore it."
}

if ($WithPassword) {
    if (-not $env:SPINE_DB_PASSWORD) { throw 'Set $env:SPINE_DB_PASSWORD first' }
    $env:MYSQL_PWD = $env:SPINE_DB_PASSWORD
}

$common = @("--host=$DbHost", "--port=$Port", "--user=$User", "--default-character-set=utf8mb4")

Write-Output "Creating database '$Database' if it does not exist ..."
& $MysqlPath @common -e "CREATE DATABASE IF NOT EXISTS ``$Database`` CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci;"
if ($LASTEXITCODE -ne 0) { $env:MYSQL_PWD = $null; throw "Could not create database" }

# PowerShell has no '<' input redirection, so the file is fed to the client
# with its own `source` command instead of piping it in line by line.
$escaped = $File -replace '\\', '/'
Write-Output "Restoring $File into '$Database' ..."
& $MysqlPath @common --database=$Database -e "source $escaped"
$code = $LASTEXITCODE
$env:MYSQL_PWD = $null

if ($code -ne 0) { throw "Restore failed with exit code $code" }

$count = (& $MysqlPath @common --skip-column-names -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='$Database';")
Write-Output ("OK  restored into '{0}'  ({1} tables)" -f $Database, $count.Trim())
Write-Output "Point TablePlus or phpMyAdmin at '$Database' to look around."
