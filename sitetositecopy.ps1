
# ==========================================
# SharePoint Online - Site to Site Copy
# ==========================================

# Configuration
$SourceSite      = "https://tenant.sharepoint.com/sites/SourceSite"
$DestinationSite = "https://tenant.sharepoint.com/sites/DestinationSite"

# Source folder (server-relative URL)
$SourceFolder = "/sites/SourceSite/Shared Documents/ProjectData"

# Destination library (server-relative URL)
$DestinationFolder = "/sites/DestinationSite/Shared Documents"

# Authentication - Entra ID application Client ID
$ClientId = "YOUR-ENTRA-APP-CLIENT-ID"

# Settings
$Overwrite = $false
$IgnoreVersionHistory = $false

# Logging
$LogFolder = "C:\Temp\SPMigration"
$LogFile = Join-Path $LogFolder "CopyLog.csv"

New-Item -Path $LogFolder -ItemType Directory -Force |
    Out-Null

$Results = [System.Collections.Generic.List[object]]::new()

$StartTime = Get-Date

try {
    Write-Host "Connecting to source site..." -ForegroundColor Cyan

    $SourceConnection = Connect-PnPOnline `
        -Url $SourceSite `
        -Interactive `
        -ClientId $ClientId `
        -ReturnConnection `
        -ErrorAction Stop

    Write-Host "Connecting to destination site..." -ForegroundColor Cyan

    Connect-PnPOnline `
        -Url $DestinationSite `
        -Interactive `
        -ClientId $ClientId `
        -ErrorAction Stop

    Write-Host "Starting copy operation..." -ForegroundColor Green

    $CopyParams = @{
        SourceUrl = $SourceFolder
        TargetUrl = $DestinationFolder
        Connection = $SourceConnection
        Force = $true
        ErrorAction = "Stop"
    }

    if ($Overwrite) {
        $CopyParams.Overwrite = $true
    }

    if ($IgnoreVersionHistory) {
        $CopyParams.IgnoreVersionHistory = $true
    }

    try {
        Copy-PnPFile @CopyParams

        $Results.Add([PSCustomObject]@{
            Date   = Get-Date
            Source = $SourceFolder
            Target = $DestinationFolder
            Status = "Success"
            Error  = ""
        })

        Write-Host "Copy completed successfully." -ForegroundColor Green
    }
    catch {
        $ErrorMessage = $_.Exception.Message

        $Results.Add([PSCustomObject]@{
            Date   = Get-Date
            Source = $SourceFolder
            Target = $DestinationFolder
            Status = "Failed"
            Error  = $ErrorMessage
        })

        Write-Host "Copy failed: $ErrorMessage" -ForegroundColor Red
    }
}
catch {
    Write-Host "Connection or initialisation error: $($_.Exception.Message)" `
        -ForegroundColor Red
}
finally {
    $Results | Export-Csv -Path $LogFile -NoTypeInformation -Encoding UTF8

    $Duration = (Get-Date) - $StartTime

    Write-Host "`n========== COPY SUMMARY ==========" -ForegroundColor Cyan

    $Results | Format-Table -AutoSize

    Write-Host "Log: $LogFile"
    Write-Host "Duration: $($Duration.ToString())"
}
