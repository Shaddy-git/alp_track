param(
    [Parameter(Mandatory = $true)]
    [string]$BackupFile
)

$ErrorActionPreference = "Stop"

$ProjectRoot = Split-Path -Parent $PSScriptRoot
Set-Location $ProjectRoot

# Поиск последнего бекапа
# $BackupDir = Join-Path $ProjectRoot "backups"

# $Backup = Get-ChildItem "$BackupDir\*.dump" |
#     Sort-Object LastWriteTime -Descending |
#     Select-Object -First 1

# if (-not $Backup) {
#     throw "No backup files found"
# }

$Backup = Get-Item -LiteralPath $BackupFile -ErrorAction Stop

if (-not $Backup.Exists -or $Backup.Extension -ne ".dump") {
    throw "Backup file not found or invalid"
}

# Restore only to the isolated database
$Database = "alptrack_restore_test"
$User = "alptrack_test_user"
$HostName = "localhost"
$Port = 5432

Write-Host "Backup: $($Backup.FullName)"
Write-Host "Target database: $Database"

# Verify archive readability
pg_restore --list "$($Backup.FullName)" | Out-Null

if ($LASTEXITCODE -ne 0) {
    throw "Invalid PostgreSQL backup"
}

Write-Warning "Existing objects in $Database will be replaced!"

$Confirmation = Read-Host "Type RESTORE to continue"

if ($Confirmation -cne "RESTORE") {
    Write-Host "Restore cancelled"
    exit 0
}

# Восстановление таблиц БД
pg_restore `
    -h $HostName `
    -p $Port `
    -U $User `
    -d $Database `
    --clean `
    --if-exists `
    --no-owner `
    --no-privileges `
    --single-transaction `
    --exit-on-error `
    "$($Backup.FullName)"

if ($LASTEXITCODE -ne 0) {
    throw "Restore failed"
}

Write-Host "Database restored successfully"