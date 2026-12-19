# Backs up VI:MP's shared SQLite database (every LCore table) with sqlite3's online backup,
# checks the copy, and keeps the newest -Keep copies. Run it every few hours (Task Scheduler).
# Restore: stop the server, copy a backup over vimp.db, start the server.
# From Dashing's dashing_utils (tools/backup-vimp-db.ps1), used with his permission.

param(
    [string]$Database = "C:\vimp-server\vimp.db",
    [string]$Output = "C:\vimp-server\backups",
    [string]$Sqlite = "C:\vimp-server\tools\sqlite3.exe",
    [int]$Keep = 14
)

$ErrorActionPreference = "Stop"
if (-not (Test-Path $Database)) { throw "No database at $Database" }
if (-not (Test-Path $Sqlite)) { throw "No sqlite3.exe at $Sqlite (download the 'sqlite-tools' zip from sqlite.org)" }
New-Item -ItemType Directory -Force -Path $Output | Out-Null

$stamp = Get-Date -Format "yyyy-MM-dd_HHmm"
$target = Join-Path $Output "vimp-$stamp.db"
& $Sqlite $Database ".timeout 10000" ".backup '$($target -replace '\\', '/')'"
if ($LASTEXITCODE -ne 0) { throw "sqlite3 failed with exit code $LASTEXITCODE" }

$check = & $Sqlite $target "PRAGMA integrity_check;"
if ($check -ne "ok") { throw "Backup $target failed its integrity check: $check" }

Get-ChildItem -Path $Output -Filter "vimp-*.db" | Sort-Object LastWriteTime -Descending | Select-Object -Skip $Keep | Remove-Item
Write-Output "Backed up to $target"
