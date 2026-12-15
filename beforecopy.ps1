
# Check source library contents
$SourceItems = Get-PnPListItem `
    -List "Shared Documents" `
    -PageSize 1000 `
    -Fields "FileRef","FileLeafRef","FSObjType" `
    -Connection $SourceConnection

# Count files and folders
$SourceFiles = @($SourceItems | Where-Object { $_["FSObjType"] -eq 0 })
$SourceFolders = @($SourceItems | Where-Object { $_["FSObjType"] -eq 1 })

Write-Host "Total list items: $($SourceItems.Count)"
Write-Host "Files: $($SourceFiles.Count)"
Write-Host "Folders: $($SourceFolders.Count)"

# Display some files and their paths
$SourceFiles | Select-Object -First 20 | ForEach-Object {
    Write-Host $_["FileRef"]
}

# Check destination library
Get-PnPList -Identity "Test" -Connection $DestinationConnection |
    Select-Object Title, RootFolder
