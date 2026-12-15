
# ============================================================
# SharePoint Online - Site to Site Copy
# Beacon -> BeaconNew
# PnP.PowerShell
# ============================================================

# ---------------- CONFIGURATION -----------------------------

$SourceSite = "https://commlinksnorthern.sharepoint.com/sites/Beacon"
$DestinationSite = "https://commlinksnorthern.sharepoint.com/sites/BeaconNew"

$SourceLibrary = "Shared Documents"
$DestinationLibrary = "Test"

$SourceLibraryRoot = "/sites/Beacon/Shared Documents"
$DestinationLibraryRoot = "/sites/BeaconNew/Test"

$LogFolder = "C:\Temp\SPMigration"
$LogFile = Join-Path $LogFolder "CopyLog.csv"

$MaxRetries = 3
$RetryDelay = 5

# ------------------------------------------------------------

$StartTime = Get-Date

# Create log folder
if (!(Test-Path $LogFolder)) {
    New-Item -ItemType Directory -Path $LogFolder -Force |
        Out-Null
}

# Results collection
$Results = [System.Collections.Generic.List[object]]::new()

$SuccessCount = 0
$FailedCount = 0
$SkippedCount = 0

# ---------------- LOGGING -----------------------------------

function Write-Log {
    param(
        [string]$File,
        [string]$Status,
        [string]$Message
    )

    $Results.Add([PSCustomObject]@{
        Time    = Get-Date
        File    = $File
        Status  = $Status
        Message = $Message
    })

    $Colour = switch ($Status) {
        "Success" { "Green" }
        "Error"   { "Red" }
        "Skipped" { "DarkGray" }
        default   { "Yellow" }
    }

    Write-Host "[$Status] $File - $Message" -ForegroundColor $Colour
}

function Export-Logs {
    try {
        $Results | Export-Csv `
            -Path $LogFile `
            -NoTypeInformation `
            -Encoding UTF8 `
            -ErrorAction Stop
    }
    catch {
        Write-Warning "Unable to export log: $($_.Exception.Message)"
    }
}

# ---------------- CONNECT -----------------------------------

try {
    Write-Host "`nConnecting to source..." -ForegroundColor Cyan

    $SourceConnection = Connect-PnPOnline `
        -Url $SourceSite `
        -Interactive `
        -ReturnConnection `
        -ErrorAction Stop

    Write-Host "Connecting to destination..." -ForegroundColor Cyan

    $DestinationConnection = Connect-PnPOnline `
        -Url $DestinationSite `
        -Interactive `
        -ReturnConnection `
        -ErrorAction Stop

    Write-Host "Connected successfully." -ForegroundColor Green
}
catch {
    Write-Host "Connection failed: $($_.Exception.Message)" -ForegroundColor Red
    return
}

# ---------------- VALIDATE LIBRARIES ------------------------

try {
    Get-PnPList -Identity $SourceLibrary `
        -Connection $SourceConnection `
        -ErrorAction Stop | Out-Null

    Get-PnPList -Identity $DestinationLibrary `
        -Connection $DestinationConnection `
        -ErrorAction Stop | Out-Null

    Write-Host "Libraries validated." -ForegroundColor Green
}
catch {
    Write-Host "Library validation failed: $($_.Exception.Message)" -ForegroundColor Red
    return
}

# ---------------- RETRIEVE SOURCE FILES ---------------------

try {
    Write-Host "`nRetrieving source files..." -ForegroundColor Cyan

    $Items = @(
        Get-PnPListItem `
            -List $SourceLibrary `
            -PageSize 1000 `
            -Fields "FileRef","FileLeafRef","FSObjType" `
            -Connection $SourceConnection `
            -ErrorAction Stop
    )

    $Files = @(
        $Items | Where-Object { $_["FSObjType"] -eq 0 }
    )

    Write-Host "Total items: $($Items.Count)"
    Write-Host "Files found: $($Files.Count)" -ForegroundColor Green

    if ($Files.Count -eq 0) {
        throw "No files found in source library. Stopping migration."
    }
}
catch {
    Write-Host "Source retrieval failed: $($_.Exception.Message)" -ForegroundColor Red
    return
}

# ---------------- COPY FILES -------------------------------

$TotalFiles = $Files.Count
$CurrentFile = 0

foreach ($File in $Files) {

    $CurrentFile++

    $SourceFile = $File["FileRef"]

    Write-Host "`n[$CurrentFile/$TotalFiles] Processing: $SourceFile" -ForegroundColor Cyan

    # Calculate relative path
    if (!$SourceFile.StartsWith(
        $SourceLibraryRoot,
        [System.StringComparison]::OrdinalIgnoreCase
    )) {
        Write-Log $SourceFile "Skipped" "File outside source library root"
        $SkippedCount++
        continue
    }

    $RelativePath = $SourceFile.Substring(
        $SourceLibraryRoot.Length
    ).TrimStart("/")

    # Destination file and folder
    $RelativeFolder = Split-Path $RelativePath -Parent

    if ($RelativeFolder -and $RelativeFolder -ne ".") {
        $DestinationFolder = "$DestinationLibraryRoot/$($RelativeFolder -replace '\\','/')"
    }
    else {
        $DestinationFolder = $DestinationLibraryRoot
    }

    $DestinationFile = "$DestinationFolder/$($File["FileLeafRef"])"

    $Success = $false

    for ($Attempt = 1; $Attempt -le $MaxRetries; $Attempt++) {

        try {

            # Create destination folders
            Resolve-PnPFolder `
                -SiteRelativePath $DestinationFolder `
                -Connection $DestinationConnection `
                -ErrorAction Stop |
                Out-Null

            # Copy file
            Copy-PnPFile `
                -SourceUrl $SourceFile `
                -TargetUrl $DestinationFolder `
                -Overwrite `
                -Force `
                -Connection $SourceConnection `
                -ErrorAction Stop

            # Verify destination file exists
            $VerifiedFile = Get-PnPFile `
                -Url $DestinationFile `
                -Connection $DestinationConnection `
                -ErrorAction Stop

            if (!$VerifiedFile) {
                throw "Destination verification failed."
            }

            Write-Log $SourceFile "Success" "Copied and verified: $DestinationFile"

            $Success = $true
            $SuccessCount++
            break

        }
        catch {

            $ErrorMessage = $_.Exception.Message

            Write-Log $SourceFile "Retry" `
                "Attempt $Attempt/$MaxRetries - $ErrorMessage"

            if ($Attempt -lt $MaxRetries) {

                $WaitTime = $RetryDelay * $Attempt

                Write-Host "Waiting $WaitTime seconds before retry..." -ForegroundColor Yellow

                Start-Sleep -Seconds $WaitTime
            }
        }
    }

    if (!$Success) {

        Write-Log $SourceFile "Error" "Failed after $MaxRetries attempts"

        $FailedCount++
    }

    # Save logs every 25 files
    if ($CurrentFile % 25 -eq 0) {
        Export-Logs
    }
}

# ---------------- FINAL SUMMARY -----------------------------

Export-Logs

$EndTime = Get-Date
$Duration = $EndTime - $StartTime

Write-Host "`n==================================================" -ForegroundColor Cyan
Write-Host "                COPY SUMMARY"
Write-Host "==================================================" -ForegroundColor Cyan

Write-Host "Source:       $SourceSite"
Write-Host "Destination:  $DestinationSite"
Write-Host "Files found:  $TotalFiles"
Write-Host "Successful:   $SuccessCount" -ForegroundColor Green
Write-Host "Failed:       $FailedCount" -ForegroundColor Red
Write-Host "Skipped:      $SkippedCount"
Write-Host "Duration:     $($Duration.ToString('hh\:mm\:ss'))"
Write-Host "Log file:     $LogFile"

Write-Host "==================================================" -ForegroundColor Cyan

# Disconnect
Disconnect-PnPOnline -Connection $SourceConnection
Disconnect-PnPOnline -Connection $DestinationConnection

Write-Host "`nMigration completed." -ForegroundColor Green
