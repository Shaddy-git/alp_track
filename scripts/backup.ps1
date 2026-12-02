$ErrorActionPreference = "Stop"

$ProjectRoot = Split-Path -Parent $PSScriptRoot
Set-Location $ProjectRoot

# Тест URL базы данных
$line = Get-Content ".env.test" |
    Where-Object { $_ -match '^\s*TEST_DATABASE_URL\s*=' } |
    Select-Object -First 1

if (-not $line) {
    throw "TEST_DATABASE_URL not found in .env.test"
}

$DatabaseUrl = ($line -split '=', 2)[1].Trim().Trim('"', "'")

$Python = Join-Path $ProjectRoot ".venv\Scripts\python.exe"

$DatabaseName = & $Python -c "from sqlalchemy.engine import make_url; import sys; print(make_url(sys.argv[1]).database)" $DatabaseUrl

if ($LASTEXITCODE -ne 0) {
    throw "Invalid databse URL"
}

if ($DatabaseName -ne "alptrack_test") {
    throw "Backup is allowed only for alptrack_test"
}

# директрория для backup
$BackupDir = Join-Path $ProjectRoot "backups"
New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null

$Timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
$BackupFile = Join-Path $BackupDir "alptrack_test_$Timestamp.dump"

Write-Host "Creating backup of alptrack_test...."

pg_dump `
    -h localhost `
    -p 5432 `
    -U alptrack_test_user `
    -d alptrack_test `
    -Fc `
    -f $BackupFile

if ($LASTEXITCODE -ne 0) {
    throw "Backup failed"
}

Write-Host "Backup created: $BackupFile"
