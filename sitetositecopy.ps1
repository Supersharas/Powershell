
# ============================================================
# SharePoint Online - Site to Site Copy
# PnP.PowerShell
# ============================================================

# Configuration
$SourceSite      = "https://tenant.sharepoint.com/sites/Source"
$DestinationSite = "https://tenant.sharepoint.com/sites/Destination"

$SourceLibrary      = "Documents"
$DestinationLibrary = "Documents"

$LogFolder = "C:\Temp\SPMigration"
$LogFile   = Join-Path $LogFolder "CopyLog.csv"

$MaxRetries = 3

# Create log folder
if (!(Test-Path $LogFolder)) {
    New-Item -ItemType Directory -Path $LogFolder -Force |
        Out-Null
}

# Logging
$Results = [System.Collections.Generic.List[object]]::new()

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

    Write-Host "[$Status] $File - $Message" -ForegroundColor $(
        if ($Status -eq "Success") { "Green" }
        elseif ($Status -eq "Error") { "Red" }
        else { "Yellow" }
    )
}

# Connect to SharePoint
try {
    Write-Host "Connecting to source site..."

    $SourceConnection = Connect-PnPOnline `
        -Url $SourceSite `
        -Interactive `
        -ReturnConnection `
        -ErrorAction Stop

    Write-Host "Connecting to destination site..."

    $DestinationConnection = Connect-PnPOnline `
        -Url $DestinationSite `
        -Interactive `
        -ReturnConnection `
        -ErrorAction Stop
}
catch {
    Write-Error "Connection failed: $($_.Exception.Message)"
    return
}

# Retrieve source files
try {
    Write-Host "Retrieving source files..."

    $Files = Get-PnPListItem `
        -List $SourceLibrary `
        -PageSize 1000 `
        -Fields "FileRef","FileLeafRef","FSObjType" `
        -Connection $SourceConnection `
        -ErrorAction Stop |
        Where-Object { $_["FSObjType"] -eq 0 }
}
catch {
    Write-Error "Unable to retrieve source files: $($_.Exception.Message)"
    return
}

Write-Host "Found $($Files.Count) files to copy."

# Copy files
foreach ($File in $Files) {

    $SourceFile = $File["FileRef"]

    # Calculate relative path within source library
    $LibraryRoot = "/sites/Source/$SourceLibrary"

    $RelativePath = $SourceFile.Substring(
        $LibraryRoot.Length
    ).TrimStart("/")

    $DestinationFile = "$DestinationLibrary/$RelativePath"

    $Success = $false

    for ($Attempt = 1; $Attempt -le $MaxRetries; $Attempt++) {

        try {
            Copy-PnPFile `
                -SourceUrl $SourceFile `
                -TargetUrl $DestinationFile `
                -Overwrite `
                -Force `
                -Connection $DestinationConnection `
                -ErrorAction Stop

            Write-Log $SourceFile "Success" "Copied successfully"
            $Success = $true
            break
        }
        catch {
            $ErrorMessage = $_.Exception.Message

            Write-Log $SourceFile "Retry" `
                "Attempt $Attempt/$MaxRetries - $ErrorMessage"

            if ($Attempt -lt $MaxRetries) {
                Start-Sleep -Seconds (5 * $Attempt)
            }
        }
    }

    if (!$Success) {
        Write-Log $SourceFile "Error" `
            "Failed after $MaxRetries attempts"
    }
}

# Export results
$Results | Export-Csv -Path $LogFile -NoTypeInformation

# Summary
$Successful = @($Results | Where-Object Status -eq "Success").Count
$Failed     = @($Results | Where-Object Status -eq "Error").Count

Write-Host "`n========== COPY SUMMARY ==========" -ForegroundColor Cyan
Write-Host "Files found:  $($Files.Count)"
Write-Host "Successful:   $Successful"
Write-Host "Failed:       $Failed"
Write-Host "Log file:     $LogFile"
Write-Host "==================================" -ForegroundColor Cyan
