
# ============================================================
# SharePoint Online - Library to Library Migration
# Recursive folder copy using PnP PowerShell
# ============================================================

# ---------------- CONFIGURATION ----------------

$ClientId = "YOUR-APPLICATION-CLIENT-ID"
$Tenant = "commlinksnorthern.onmicrosoft.com"

$CertificatePath = "C:\Certificates\SharePointMigration.pfx"
$CertificatePassword = Read-Host "Enter certificate password" -AsSecureString

$SourceSite = "https://commlinksnorthern.sharepoint.com/sites/Beacon"
$DestinationSite = "https://commlinksnorthern.sharepoint.com/sites/BeaconNew"

$SourceLibrary = "Shared Documents"
$DestinationLibrary = "Test"

$SourceRoot = "/sites/Beacon/Shared Documents"
$DestinationRoot = "/sites/BeaconNew/Test"

$LogFolder = "C:\Temp\SharePointMigration"

# ----------------------------------------------------------

New-Item -Path $LogFolder -ItemType Directory -Force | Out-Null

$LogFile = Join-Path $LogFolder "Migration_$(Get-Date -Format 'yyyyMMdd_HHmmss').csv"

$Log = [System.Collections.Generic.List[object]]::new()

$StartTime = Get-Date

# ---------------- LOGGING FUNCTION ----------------

function Write-MigrationLog {
    param (
        [string]$Item,
        [string]$Type,
        [string]$Status,
        [string]$Details
    )

    $Entry = [PSCustomObject]@{
        Time    = Get-Date
        Item    = $Item
        Type    = $Type
        Status  = $Status
        Details = $Details
    }

    $Log.Add($Entry)

    Write-Host "[$Status] $Type : $Item" -ForegroundColor $(
        if ($Status -eq "Success") { "Green" }
        elseif ($Status -eq "Failed") { "Red" }
        else { "Yellow" }
    )

    $Log | Export-Csv -Path $LogFile -NoTypeInformation
}

# ---------------- CONNECT ----------------

try {
    Write-Host "Connecting to source site..." -ForegroundColor Cyan

    $SourceConnection = Connect-PnPOnline `
        -Url $SourceSite `
        -ClientId $ClientId `
        -Tenant $Tenant `
        -CertificatePath $CertificatePath `
        -CertificatePassword $CertificatePassword `
        -ReturnConnection `
        -ErrorAction Stop

    Write-Host "Connecting to destination site..." -ForegroundColor Cyan

    $DestinationConnection = Connect-PnPOnline `
        -Url $DestinationSite `
        -ClientId $ClientId `
        -Tenant $Tenant `
        -CertificatePath $CertificatePath `
        -CertificatePassword $CertificatePassword `
        -ReturnConnection `
        -ErrorAction Stop

    Write-Host "Both connections established." -ForegroundColor Green
}
catch {
    Write-Host "Connection failed: $($_.Exception.Message)" -ForegroundColor Red
    throw
}

# ---------------- GET ROOT CONTENTS ----------------

try {
    Write-Host "Reading source library contents..." -ForegroundColor Cyan

    $Folders = @(
        Get-PnPFolderItem `
            -FolderSiteRelativeUrl $SourceLibrary `
            -ItemType Folder `
            -Connection $SourceConnection `
            -ErrorAction Stop
    )

    $Files = @(
        Get-PnPFolderItem `
            -FolderSiteRelativeUrl $SourceLibrary `
            -ItemType File `
            -Connection $SourceConnection `
            -ErrorAction Stop
    )

    # Exclude SharePoint system folder
    $Folders = @($Folders | Where-Object { $_.Name -ne "Forms" })

    Write-Host "Folders found: $($Folders.Count)"
    Write-Host "Root files found: $($Files.Count)"
}
catch {
    Write-Host "Unable to enumerate source library: $($_.Exception.Message)" -ForegroundColor Red
    throw
}

# ---------------- COPY FOLDERS ----------------

foreach ($Folder in $Folders) {

    $Name = $Folder.Name
    $SourceUrl = $Folder.ServerRelativeUrl
    $TargetUrl = "$DestinationRoot/$Name"

    Write-Host "`nCopying folder: $Name" -ForegroundColor Cyan

    try {
        # Copy complete folder, including nested folders and files.
        # Version history is included by default.

        Copy-PnPFile `
            -SourceUrl $SourceUrl `
            -TargetUrl $DestinationRoot `
            -Overwrite `
            -Force `
            -Connection $SourceConnection `
            -ErrorAction Stop

        Write-MigrationLog `
            -Item $Name `
            -Type "Folder Copy" `
            -Status "Success" `
            -Details "Folder copy operation completed."

    }
    catch {
        Write-MigrationLog `
            -Item $Name `
            -Type "Folder Copy" `
            -Status "Failed" `
            -Details $_.Exception.Message

        # Continue with remaining folders
        continue
    }

    # Restore original system metadata recursively
    try {
        Copy-PnPFileMetadata `
            -SourceUrl $SourceUrl `
            -TargetUrl $TargetUrl `
            -SourceConnection $SourceConnection `
            -TargetConnection $DestinationConnection `
            -Recursive `
            -Force `
            -ErrorAction Stop

        Write-MigrationLog `
            -Item $Name `
            -Type "Folder Metadata" `
            -Status "Success" `
            -Details "Created, Modified, Author and Editor processed recursively."
    }
    catch {
        Write-MigrationLog `
            -Item $Name `
            -Type "Folder Metadata" `
            -Status "Failed" `
            -Details $_.Exception.Message
    }
}

# ---------------- COPY ROOT FILES ----------------

foreach ($File in $Files) {

    $Name = $File.Name
    $SourceUrl = $File.ServerRelativeUrl
    $TargetUrl = "$DestinationRoot/$Name"

    Write-Host "`nCopying root file: $Name" -ForegroundColor Cyan

    try {
        Copy-PnPFile `
            -SourceUrl $SourceUrl `
            -TargetUrl $DestinationRoot `
            -Overwrite `
            -Force `
            -Connection $SourceConnection `
            -ErrorAction Stop

        Write-MigrationLog `
            -Item $Name `
            -Type "File Copy" `
            -Status "Success" `
            -Details "File copy operation completed."

    }
    catch {
        Write-MigrationLog `
            -Item $Name `
            -Type "File Copy" `
            -Status "Failed" `
            -Details $_.Exception.Message

        continue
    }

    # Restore original system metadata
    try {
        Copy-PnPFileMetadata `
            -SourceUrl $SourceUrl `
            -TargetUrl $TargetUrl `
            -SourceConnection $SourceConnection `
            -TargetConnection $DestinationConnection `
            -Force `
            -ErrorAction Stop

        Write-MigrationLog `
            -Item $Name `
            -Type "File Metadata" `
            -Status "Success" `
            -Details "Original system metadata processed."
    }
    catch {
        Write-MigrationLog `
            -Item $Name `
            -Type "File Metadata" `
            -Status "Failed" `
            -Details $_.Exception.Message
    }
}

# ---------------- SUMMARY ----------------

$EndTime = Get-Date
$Duration = $EndTime - $StartTime

$SuccessCount = @($Log | Where-Object { $_.Status -eq "Success" }).Count
$FailedCount = @($Log | Where-Object { $_.Status -eq "Failed" }).Count

Write-Host "`n============================================" -ForegroundColor Cyan
Write-Host "MIGRATION FINISHED" -ForegroundColor Cyan
Write-Host "============================================"
Write-Host "Folders processed: $($Folders.Count)"
Write-Host "Root files processed: $($Files.Count)"
Write-Host "Successful operations: $SuccessCount" -ForegroundColor Green
Write-Host "Failed operations: $FailedCount" -ForegroundColor Red
Write-Host "Duration: $($Duration.ToString())"
Write-Host "Log: $LogFile"
Write-Host "============================================"

