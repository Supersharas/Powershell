
# Find all document libraries and their actual URLs

Write-Host "`nSharePoint document libraries:" -ForegroundColor Cyan

$Libraries = Get-PnPList -Connection $SourceConnection -Includes RootFolder |
    Where-Object { $_.BaseType -eq "DocumentLibrary" }

$Libraries | Select-Object `
    Title,
    Id,
    @{Name="RootFolder";Expression={$_.RootFolder.ServerRelativeUrl}} |
    Format-Table -AutoSize

# Find the library by its actual URL
$SourceRoot = "/sites/Beacon/Shared Documents"

$SourceList = $Libraries | Where-Object {
    $_.RootFolder.ServerRelativeUrl.TrimEnd("/") -eq $SourceRoot
}

if (!$SourceList) {
    Write-Host "`nCould not find library matching $SourceRoot" -ForegroundColor Red
    return
}

Write-Host "`nFound library: $($SourceList.Title)" -ForegroundColor Green
Write-Host "Library ID: $($SourceList.Id)"

# Retrieve all list items, including nested folders
$Items = Get-PnPListItem `
    -List $SourceList.Id `
    -PageSize 1000 `
    -Fields "FileRef","FileLeafRef","FSObjType" `
    -Connection $SourceConnection `
    -ErrorAction Stop

$Files = @($Items | Where-Object { $_["FSObjType"] -eq 0 })
$Folders = @($Items | Where-Object { $_["FSObjType"] -eq 1 })

Write-Host "`n========== RESULTS ==========" -ForegroundColor Cyan
Write-Host "Library: $($SourceList.Title)"
Write-Host "Total items: $($Items.Count)"
Write-Host "Files: $($Files.Count)"
Write-Host "Folders: $($Folders.Count)"
Write-Host "============================="

$Files | Select-Object -First 20 |
    ForEach-Object { Write-Host $_["FileRef"] }
