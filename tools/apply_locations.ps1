param(
    [Parameter(Mandatory = $true)]
    [string]$Map,
    [Parameter(Mandatory = $true)]
    [string]$LogPath,
    [string]$MapdescPath = "c:\Users\BlueCity\location\Location_Creator\global\libmef\mapdesc.scr",
    [string]$BspsrcPath = "c:\Users\BlueCity\location\Location_Creator\global\libmef\bspsrc.scr"
)

function Get-BlockIndices {
    param(
        [string[]]$Lines,
        [string]$StartPattern
    )

    $startIndex = -1
    for ($i = 0; $i -lt $Lines.Count; $i++) {
        if ($Lines[$i] -match $StartPattern) {
            $startIndex = $i
            break
        }
    }

    if ($startIndex -eq -1) {
        return @(-1, -1)
    }

    $endIndex = -1
    for ($i = $startIndex + 1; $i -lt $Lines.Count; $i++) {
        if ($Lines[$i] -match '^\s*end\s*$') {
            $endIndex = $i
            break
        }
    }

    return @($startIndex, $endIndex)
}

if (!(Test-Path $LogPath)) {
    Write-Error "Log file not found: $LogPath"
    exit 1
}

if (!(Test-Path $MapdescPath)) {
    Write-Error "mapdesc.scr not found: $MapdescPath"
    exit 1
}

if (!(Test-Path $BspsrcPath)) {
    Write-Error "bspsrc.scr not found: $BspsrcPath"
    exit 1
}

$mapEsc = [regex]::Escape($Map)
$prefix = "^MEFLOC\s+$mapEsc\s+"

$lines = Get-Content -Path $LogPath

$sectorLines = $lines | Where-Object { $_ -match ($prefix + "level\.map_sectors\[\d+\]") } | ForEach-Object { $_ -replace $prefix, "" }
$appendLines = $lines | Where-Object { $_ -match ($prefix + "waitthread append_(tri|quad)prism") } | ForEach-Object { $_ -replace $prefix, "" }
$mapBspLines = $lines | Where-Object { $_ -match ($prefix + "level\.map_bsp") } | ForEach-Object { $_ -replace $prefix, "" }

if (!$sectorLines -or $sectorLines.Count -eq 0) {
    Write-Error "No sector lines found for map '$Map'. Make sure mef_loc_export is 1 and you finalized sectors."
    exit 1
}

if (!$appendLines -or $appendLines.Count -eq 0) {
    Write-Error "No append_* lines found for map '$Map'. Make sure you finalized sectors."
    exit 1
}

$updateMapdesc = $true
if (!$mapBspLines -or $mapBspLines.Count -eq 0) {
    Write-Warning "No level.map_bsp lines found for map '$Map'. Skipping mapdesc.scr update."
    $updateMapdesc = $false
}

# Update bspsrc.scr
$bspsrc = Get-Content -Path $BspsrcPath
$setupNewPattern = "^setup_new_bsp_$mapEsc`:\s*$"
$indices = Get-BlockIndices -Lines $bspsrc -StartPattern $setupNewPattern
$startIndex = $indices[0]
$endIndex = $indices[1]

$indent = "\t"

if ($startIndex -ge 0 -and $endIndex -gt $startIndex) {
    $blockLines = $bspsrc[($startIndex + 1)..($endIndex - 1)]
    $filtered = @()
    foreach ($line in $blockLines) {
        $trim = $line.Trim()
        if ($trim -match '^level\.map_sectors\[') { continue }
        if ($trim -match '^waitthread\s+append_(tri|quad)prism') { continue }
        $filtered += $line
    }

    $insertIndex = 0
    for ($i = 0; $i -lt $filtered.Count; $i++) {
        $t = $filtered[$i].Trim()
        if ($t -ne "" -and -not $t.StartsWith("//")) {
            $insertIndex = $i
            break
        }
        $insertIndex = $i + 1
    }

    $sectorBlock = $sectorLines | ForEach-Object { $indent + $_ }
    $appendBlock = $appendLines | ForEach-Object { $indent + $_ }

    $newBlock = @()
    $newBlock += $filtered[0..($insertIndex - 1)]
    if ($sectorBlock.Count -gt 0) {
        $newBlock += $sectorBlock
        $newBlock += ""
    }
    if ($insertIndex -lt $filtered.Count) {
        $newBlock += $filtered[$insertIndex..($filtered.Count - 1)]
    }
    if ($newBlock.Count -gt 0 -and $newBlock[-1].Trim() -ne "") {
        $newBlock += ""
    }
    $newBlock += $appendBlock

    $bspsrc = @(
        $bspsrc[0..$startIndex]
        $newBlock
        $bspsrc[$endIndex..($bspsrc.Count - 1)]
    ) | ForEach-Object { $_ }
} else {
    $sectorBlock = $sectorLines | ForEach-Object { $indent + $_ }
    $appendBlock = $appendLines | ForEach-Object { $indent + $_ }

    $newBlock = @()
    $newBlock += ""
    $newBlock += "setup_new_bsp_${Map}:"
    $newBlock += $sectorBlock
    $newBlock += ""
    $newBlock += ($indent + "level.map_baseid = 0 // outside")
    $newBlock += ""
    $newBlock += $appendBlock
    $newBlock += "end"

    $bspsrc += $newBlock
}

Set-Content -Path $BspsrcPath -Value ($bspsrc -join "`r`n") -Encoding ASCII

# Update mapdesc.scr
if ($updateMapdesc) {
    $mapdesc = Get-Content -Path $MapdescPath
    $setupBspPattern = "^setup_bsp_$mapEsc`:\s*$"
    $indices = Get-BlockIndices -Lines $mapdesc -StartPattern $setupBspPattern
    $startIndex = $indices[0]
    $endIndex = $indices[1]

    $sectorBlock = $sectorLines | ForEach-Object { $indent + $_ }
    $bspBlock = $mapBspLines | ForEach-Object { $indent + $_ }

    $newBlock = @()
    $newBlock += $sectorBlock
    $newBlock += ""
    $newBlock += $bspBlock

    if ($startIndex -ge 0 -and $endIndex -gt $startIndex) {
        $mapdesc = @(
            $mapdesc[0..$startIndex]
            $newBlock
            $mapdesc[$endIndex..($mapdesc.Count - 1)]
        ) | ForEach-Object { $_ }
    } else {
        $mapdesc += ""
        $mapdesc += "setup_bsp_${Map}:"
        $mapdesc += $newBlock
        $mapdesc += "end"
    }

    Set-Content -Path $MapdescPath -Value ($mapdesc -join "`r`n") -Encoding ASCII
}

Write-Host "Done. Updated bspsrc.scr and mapdesc.scr (mapdesc update: $updateMapdesc)."
