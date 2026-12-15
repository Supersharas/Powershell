
# ============================================================
# SharePoint Online - Site to Site Migration
# Beacon -> BeaconNew
# Authentication: Entra ID App + Certificate
# ============================================================

# ---------------- CONFIGURATION -----------------------------

# SharePoint sites
$SourceSite = "https://commlinksnorthern.sharepoint.com/sites/Beacon"
$DestinationSite = "https://commlinksnorthern.sharepoint.com/sites/BeaconNew"

# Libraries
$SourceLibrary = "Shared Documents"
$DestinationLibrary = "Test"

# Server-relative library paths
$SourceLibraryRoot = "/sites/Beacon/Shared Documents"
$DestinationLibraryRoot = "/sites/BeaconNew/Test"

# Destination site-relative path for Resolve-PnPFolder
$DestinationLibrarySiteRelative = "Test"

# Entra ID application
$ClientId = "YOUR-APPLICATION-CLIENT-ID"
$Tenant = "commlinksnorthern.onmicrosoft.com"

# Certificate
$CertificatePath = "C:\Certificates\SharePointMigration.pfx"
$CertificatePassword = Read-Host "Enter certificate password" -AsSecureString

# Logging
$LogFolder = "C:\Temp\SPMigration"
$LogFile = Join-Path $LogFolder "CopyLog.csv"

# Retry settings
$MaxRetries = 3
$RetryDelay = 5

# ------------------------------------------------------------

$StartTime = Get-Date

# Counters
$SuccessCount = 0
$FailedCount = 0
$SkippedCount = 0

# Results
$Results = [System.Collections.Generic.List[object]]::new()

# ---------------- INITIALISE --------------------------------

if (!(Test-Path $LogFolder)) {
    New-Item -ItemType Directory -Path $LogFolder -Force |
        Out-Null
}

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
        Write-Warning "Log export failed: $($_.Exception.Message)"
    }
}

# ---------------- CONNECT -----------------------------------

try {

    Write-Host "`nConnecting to source site..." -ForegroundColor Cyan

    $SourceConnection = Connect-PnPOnline `
        -Url $SourceSite `
        -ClientId $ClientId `
        -Tenant $Tenant `
        -CertificatePath $CertificatePath `
        -CertificatePassword $CertificatePassword `
        -ReturnConnection `
        -ErrorAction Stop

    Write-Host "Source connected." -ForegroundColor Green

    Write-Host "`nConnecting to destination site..." -ForegroundColor Cyan

    $DestinationConnection = Connect-PnPOnline `
        -Url $DestinationSite `
        -ClientId $ClientId `
        -Tenant $Tenant `
        -CertificatePath $CertificatePath `
        -CertificatePassword $CertificatePassword `
        -ReturnConnection `
        -ErrorAction Stop

    Write-Host "Destination connected." -ForegroundColor Green

}
catch {

    Write-Host "Connection failed: $($_.Exception.Message)" -ForegroundColor Red
    return
}

# ---------------- VALIDATE LIBRARIES ------------------------

try {

    Write-Host "`nValidating libraries..." -ForegroundColor Cyan

    Get-PnPList -Identity $SourceLibrary `
        -Connection $SourceConnection `
        -ErrorAction Stop | Out-Null

    Get-PnPList -Identity $DestinationLibrary `
        -Connection $DestinationConnection `
        -ErrorAction Stop | Out-Null

    # Verify destination root folder
    Get-PnPFolder `
        -Url $DestinationLibraryRoot `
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
        $Items | Where-Object {
            $_["FSObjType"] -eq 0
        }
    )

    Write-Host "Total list items: $($Items.Count)"
    Write-Host "Files found: $($Files.Count)" -ForegroundColor Green

    if ($Files.Count -eq 0) {
        throw "No source files found. Migration stopped."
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
    $FileName = $File["FileLeafRef"]

    Write-Host "`n[$CurrentFile/$TotalFiles] $FileName" -ForegroundColor Cyan

    # Validate source path
    if (!$SourceFile.StartsWith(
        "$SourceLibraryRoot/",
        [System.StringComparison]::OrdinalIgnoreCase
    )) {

        Write-Log $SourceFile "Skipped" "Outside source library root"
        $SkippedCount++
        continue
    }

    # Calculate relative path
    $RelativePath = $SourceFile.Substring(
        $SourceLibraryRoot.Length
    ).TrimStart("/")

    # Extract relative folder
    $LastSlash = $RelativePath.LastIndexOf("/")

    if ($LastSlash -ge 0) {
        $RelativeFolder = $RelativePath.Substring(0, $LastSlash)
    }
    else {
        $RelativeFolder = ""
    }

    # Destination folder
    if ($RelativeFolder) {

        $DestinationFolder = "$DestinationLibraryRoot/$RelativeFolder"

        $FolderToCreate = "$DestinationLibrarySiteRelative/$RelativeFolder"
    }
    else {

        $DestinationFolder = $DestinationLibraryRoot

        $FolderToCreate = $DestinationLibrarySiteRelative
    }

    # Destination file path
    $DestinationFile = "$DestinationFolder/$FileName"

    $Success = $false

    # ---------------- RETRY LOOP ----------------------------

    for ($Attempt = 1; $Attempt -le $MaxRetries; $Attempt++) {

        try {

            # Create destination folder hierarchy
            Resolve-PnPFolder `
                -SiteRelativePath $FolderToCreate `
                -Connection $DestinationConnection `
                -ErrorAction Stop | Out-Null

            # Server-side copy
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
                throw "Destination file verification failed."
            }

            Write-Log $SourceFile "Success" `
                "Copied and verified: $DestinationFile"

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

                Write-Host "Retrying in $WaitTime seconds..." -ForegroundColor Yellow

                Start-Sleep -Seconds $WaitTime
            }
        }
    }

    if (!$Success) {

        Write-Log $SourceFile "Error" `
            "Failed after $MaxRetries attempts"

        $FailedCount++
    }

    # Periodic logging
    if ($CurrentFile % 25 -eq 0) {
        Export-Logs
    }
}

# ---------------- FINAL SUMMARY -----------------------------

Export-Logs

$EndTime = Get-Date
$Duration = $EndTime - $StartTime

Write-Host "`n==================================================" -ForegroundColor Cyan
Write-Host "             MIGRATION SUMMARY"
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
if ($SourceConnection) {
    Disconnect-PnPOnline -Connection $SourceConnection
}

if ($DestinationConnection) {
    Disconnect-PnPOnline -Connection $DestinationConnection
}

Write-Host "`nMigration completed." -ForegroundColor Green
