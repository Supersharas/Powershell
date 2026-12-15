
# ============================================================
# SharePoint Online - Site to Site File Copy
# PnP.PowerShell
# ============================================================

# ---------------- CONFIGURATION -----------------------------

$SourceSite = "https://commlinksnorthern.sharepoint.com/sites/Beacon"
$DestinationSite = "https://commlinksnorthern.sharepoint.com/sites/BeaconNew"

# Document library names
$SourceLibrary = "Shared Documents"
$DestinationLibrary = "Test"

# Server-relative library root paths
$SourceLibraryRoot = "/sites/Beacon/Shared Documents"
$DestinationLibraryRoot = "/sites/BeaconNew/Test"

# Logging
$LogFolder = "C:\Temp\SPMigration"
$LogFile = Join-Path $LogFolder "CopyLog.csv"

# Retry configuration
$MaxRetries = 3
$RetryDelay = 5

# ------------------------------------------------------------

$StartTime = Get-Date

# Create log directory
if (!(Test-Path $LogFolder)) {
    New-Item -ItemType Directory -Path $LogFolder -Force |
        Out-Null
}

# Results collection
$Results = [System.Collections.Generic.List[object]]::new()

# Counters
$SuccessCount = 0
$FailedCount = 0
$SkippedCount = 0

# Logging function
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

# Function to export logs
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

# ---------------- CONNECT TO SHAREPOINT ---------------------

try {
    Write-Host "`nConnecting to source site..." -ForegroundColor Cyan

    $SourceConnection = Connect-PnPOnline `
        -Url $SourceSite `
        -Interactive `
        -ReturnConnection `
        -ErrorAction Stop

    Write-Host "Connecting to destination site..." -ForegroundColor Cyan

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
    Write-Host "`nChecking document libraries..." -ForegroundColor Cyan

    Get-PnPList -Identity $SourceLibrary `
        -Connection $SourceConnection `
        -ErrorAction Stop | Out-Null

    Get-PnPList -Identity $DestinationLibrary `
        -Connection $DestinationConnection `
        -ErrorAction Stop | Out-Null

    Write-Host "Both libraries found." -ForegroundColor Green
}
catch {
    Write-Host "Library validation failed: $($_.Exception.Message)" -ForegroundColor Red
    return
}

# ---------------- RETRIEVE SOURCE FILES ---------------------

try {
    Write-Host "`nRetrieving source files..." -ForegroundColor Cyan

    $Files = @(
        Get-PnPListItem `
            -List $SourceLibrary `
            -PageSize 1000 `
            -Fields "FileRef", "FileLeafRef", "FSObjType" `
            -Connection $SourceConnection `
            -ErrorAction Stop |
        Where-Object { $_["FSObjType"] -eq 0 }
    )

    Write-Host "Found $($Files.Count) files." -ForegroundColor Green
}
catch {
    Write-Host "Unable to retrieve source files: $($_.Exception.Message)" -ForegroundColor Red
    return
}

# ---------------- PROCESS FILES -----------------------------

$TotalFiles = $Files.Count
$CurrentFile = 0

foreach ($File in $Files) {

    $CurrentFile++

    $SourceFile = $File["FileRef"]

    Write-Host "`n--------------------------------------------------" -ForegroundColor DarkGray
    Write-Host "Processing: $($File["FileLeafRef"]) ($CurrentFile/$TotalFiles)" -ForegroundColor Cyan

    # Validate source path
    if (!$SourceFile.StartsWith(
        $SourceLibraryRoot,
        [System.StringComparison]::OrdinalIgnoreCase
    )) {
        Write-Log $SourceFile "Skipped" "File is outside source library root"
        $SkippedCount++
        continue
    }

    # Calculate relative path
    $RelativePath = $SourceFile.Substring(
        $SourceLibraryRoot.Length
    ).TrimStart("/")

    # Extract destination folder
    $PathParts = $RelativePath -split "/"

    if ($PathParts.Count -gt 1) {

        $RelativeFolder = $PathParts[0..($PathParts.Count - 2)] -join "/"

        $DestinationFolder = "$DestinationLibraryRoot/$RelativeFolder"
    }
    else {
        $DestinationFolder = $DestinationLibraryRoot
    }

    $Success = $false

    # Retry loop
    for ($Attempt = 1; $Attempt -le $MaxRetries; $Attempt++) {

        try {

            # Create destination folder hierarchy
            Resolve-PnPFolder `
                -SiteRelativePath $DestinationFolder `
                -Connection $DestinationConnection `
                -ErrorAction Stop |
                Out-Null

            # Copy file to destination folder
            Copy-PnPFile `
                -SourceUrl $SourceFile `
                -TargetUrl $DestinationFolder `
                -Overwrite `
                -Force `
                -Connection $SourceConnection `
                -ErrorAction Stop

            Write-Log $SourceFile "Success" `
                "Copied to $DestinationFolder"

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

        Write-Log $SourceFile "Error" `
            "Failed after $MaxRetries attempts"

        $FailedCount++
    }

    # Export logs periodically
    if ($CurrentFile % 25 -eq 0) {
        Export-Logs
    }
}

# ---------------- FINAL SUMMARY -----------------------------

Export-Logs

$EndTime = Get-Date
$Duration = $EndTime - $StartTime

Write-Host "`n==================================================" -ForegroundColor Cyan
Write-Host "              COPY SUMMARY"
Write-Host "==================================================" -ForegroundColor Cyan

Write-Host "Source:       $SourceSite"
Write-Host "Destination:  $DestinationSite"
Write-Host "Source files: $TotalFiles"
Write-Host "Successful:   $SuccessCount" -ForegroundColor Green
Write-Host "Failed:       $FailedCount" -ForegroundColor Red
Write-Host "Skipped:      $SkippedCount"
Write-Host "Duration:     $($Duration.ToString('hh\:mm\:ss'))"
Write-Host "Log file:     $LogFile"

Write-Host "==================================================" -ForegroundColor Cyan

# Disconnect sessions
Disconnect-PnPOnline -Connection $SourceConnection
Disconnect-PnPOnline -Connection $DestinationConnection

Write-Host "`nMigration processing completed." -ForegroundColor Green
