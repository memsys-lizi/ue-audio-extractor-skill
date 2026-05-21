param(
  [Parameter(Mandatory = $true)]
  [string]$InputPath,

  [string]$OutputDir = (Join-Path ([Environment]::GetFolderPath('Desktop')) 'Unreal_Extracted_Music'),

  [string[]]$Include = @(
    'Content/Audio/',
    'Content/Sounds/Music/',
    'Content/TheMusicBundle/'
  ),

  [string]$AudioNameRegex = '^(Chasing_The_Wind|DarkSuspensMusic|GameOverSound|HardRockMusic|HeavenMusic02|LobbyMusic|WarehouseMusic)$',

  [switch]$Flatten,
  [switch]$KeepBinka,
  [switch]$RemoveExtractedAssets,
  [switch]$Force
)

$ErrorActionPreference = 'Stop'

function Resolve-ToolPath {
  param([string]$RelativePath)
  $skillRoot = Split-Path -Parent $PSScriptRoot
  $path = Join-Path $skillRoot $RelativePath
  if (!(Test-Path -LiteralPath $path)) {
    throw "Required bundled tool not found: $path"
  }
  return (Resolve-Path -LiteralPath $path).Path
}

function Get-PakFiles {
  param([string]$Path)
  $item = Get-Item -LiteralPath $Path
  if (!$item.PSIsContainer) {
    if ($item.Extension -ne '.pak') {
      throw "Input file is not a .pak: $Path"
    }
    return @($item.FullName)
  }

  $contentPakDir = Join-Path $item.FullName 'Content\Paks'
  $pakRoot = if (Test-Path -LiteralPath $contentPakDir) { $contentPakDir } else { $item.FullName }
  $paks = Get-ChildItem -LiteralPath $pakRoot -Recurse -File -Filter '*.pak' | Sort-Object Length -Descending
  if (!$paks) {
    throw "No .pak files found under: $Path"
  }
  return @($paks.FullName)
}

function Find-Bytes {
  param(
    [byte[]]$Bytes,
    [byte[]]$Needle
  )
  for ($i = 0; $i -le $Bytes.Length - $Needle.Length; $i++) {
    $matched = $true
    for ($j = 0; $j -lt $Needle.Length; $j++) {
      if ($Bytes[$i + $j] -ne $Needle[$j]) {
        $matched = $false
        break
      }
    }
    if ($matched) { return $i }
  }
  return -1
}

function Get-RelativePath {
  param([string]$Root, [string]$Path)
  return $Path.Substring($Root.Length).TrimStart('\', '/')
}

function Get-EffectiveIncludes {
  param(
    [string]$PakPath,
    [string[]]$RequestedIncludes,
    [string]$RepakPath
  )

  $entries = & $RepakPath list $PakPath
  if ($LASTEXITCODE -ne 0) {
    throw "repak list failed for: $PakPath"
  }

  $prefixes = New-Object System.Collections.Generic.HashSet[string]
  foreach ($entry in $entries) {
    if ($entry -match '^([^/]+)/Content/') {
      [void]$prefixes.Add($Matches[1])
    }
  }

  $effective = New-Object System.Collections.Generic.List[string]
  foreach ($includePath in $RequestedIncludes) {
    $normalized = $includePath.Replace('\', '/').TrimStart('/')
    $effective.Add($normalized)
    foreach ($prefix in $prefixes) {
      $effective.Add("$prefix/$normalized")
    }
  }

  return @($effective | Select-Object -Unique)
}

$repak = Resolve-ToolPath 'assets\tools\repak\repak.exe'
$vgmstream = Resolve-ToolPath 'assets\tools\vgmstream\vgmstream-cli.exe'
$paks = Get-PakFiles $InputPath

if ((Test-Path -LiteralPath $OutputDir) -and $Force) {
  $resolved = (Resolve-Path -LiteralPath $OutputDir).Path
  if ($resolved.Length -lt 8) {
    throw "Refusing to remove suspiciously short output path: $resolved"
  }
  Remove-Item -LiteralPath $resolved -Recurse -Force
}

$assetDir = Join-Path $OutputDir '_assets'
$convertedDir = Join-Path $OutputDir 'converted-music'
$flatDir = Join-Path $OutputDir 'wav-flat'
New-Item -ItemType Directory -Force -Path $assetDir, $convertedDir | Out-Null
if ($Flatten) { New-Item -ItemType Directory -Force -Path $flatDir | Out-Null }

foreach ($pak in $paks) {
  $effectiveIncludes = Get-EffectiveIncludes -PakPath $pak -RequestedIncludes $Include -RepakPath $repak
  $args = @('unpack', '-o', $assetDir, '-f')
  foreach ($includePath in $effectiveIncludes) {
    $args += @('-i', $includePath)
  }
  $args += $pak
  & $repak @args
  if ($LASTEXITCODE -ne 0) {
    throw "repak failed for: $pak"
  }
}

$uexps = Get-ChildItem -LiteralPath $assetDir -Recurse -File -Filter '*.uexp' | Where-Object {
  $normalized = $_.FullName.Replace('\', '/')
  $base = $_.BaseName
  ($normalized -like '*/Content/Sounds/Music/*') -or
  ($normalized -like '*/Content/TheMusicBundle/*') -or
  (($normalized -like '*/Content/Audio/*') -and ($base -match $AudioNameRegex))
}

$converted = 0
$skipped = 0
$needle = [byte[]](0x41, 0x42, 0x45, 0x55)
$usedFlatNames = @{}

foreach ($uexpFile in $uexps) {
  $basePath = Join-Path $uexpFile.DirectoryName $uexpFile.BaseName
  $ubulkPath = "$basePath.ubulk"
  if (!(Test-Path -LiteralPath $ubulkPath)) {
    $skipped++
    continue
  }

  $uexp = [System.IO.File]::ReadAllBytes($uexpFile.FullName)
  $idx = Find-Bytes -Bytes $uexp -Needle $needle
  if ($idx -lt 0) {
    $skipped++
    continue
  }

  $seekEntries = [BitConverter]::ToUInt16($uexp, $idx + 0x18)
  $headerLen = 0x1c + ($seekEntries * 2)
  if ($idx + $headerLen -gt $uexp.Length) {
    $skipped++
    continue
  }

  $rel = Get-RelativePath -Root $assetDir -Path $uexpFile.FullName
  $parent = Split-Path $rel -Parent
  $stem = [System.IO.Path]::GetFileNameWithoutExtension($rel)
  $outFolder = Join-Path $convertedDir $parent
  $binkaOut = Join-Path $outFolder ($stem + '.binka')
  $wavOut = Join-Path $outFolder ($stem + '.wav')
  New-Item -ItemType Directory -Force -Path $outFolder | Out-Null

  $header = New-Object byte[] $headerLen
  [Array]::Copy($uexp, $idx, $header, 0, $headerLen)
  $ubulk = [System.IO.File]::ReadAllBytes($ubulkPath)
  $combined = New-Object byte[] ($header.Length + $ubulk.Length)
  [Array]::Copy($header, 0, $combined, 0, $header.Length)
  [Array]::Copy($ubulk, 0, $combined, $header.Length, $ubulk.Length)
  [System.IO.File]::WriteAllBytes($binkaOut, $combined)

  & $vgmstream -o $wavOut $binkaOut | Out-Null
  if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $wavOut)) {
    $skipped++
    continue
  }

  if (!$KeepBinka) {
    Remove-Item -LiteralPath $binkaOut -Force
  }

  if ($Flatten) {
    $parts = $rel -split '[\\/]'
    if ($rel -like '*\TheMusicBundle\*' -or $rel -like '*/TheMusicBundle/*') {
      $idxBundle = [Array]::IndexOf($parts, 'TheMusicBundle')
      $prefix = $parts[$idxBundle + 1]
      $flatName = "$prefix - $stem.wav"
    } elseif ($rel -like '*\Sounds\Music\*' -or $rel -like '*/Sounds/Music/*') {
      $flatName = "SoundsMusic - $stem.wav"
    } elseif ($rel -like '*\Content\Audio\*' -or $rel -like '*/Content/Audio/*') {
      $flatName = "Audio - $stem.wav"
    } else {
      $flatName = (($rel -replace '[\\/:*?"<>|]', ' - ') -replace '\.uexp$', '.wav')
    }

    if ($usedFlatNames.ContainsKey($flatName)) {
      $usedFlatNames[$flatName]++
      $flatName = [System.IO.Path]::GetFileNameWithoutExtension($flatName) + " ($($usedFlatNames[$flatName])).wav"
    } else {
      $usedFlatNames[$flatName] = 1
    }
    Copy-Item -LiteralPath $wavOut -Destination (Join-Path $flatDir $flatName) -Force
  }

  $converted++
}

if ($RemoveExtractedAssets) {
  Remove-Item -LiteralPath $assetDir -Recurse -Force
}

$wavFiles = Get-ChildItem -LiteralPath $convertedDir -Recurse -File -Filter '*.wav'
$flatCount = 0
if ($Flatten -and (Test-Path -LiteralPath $flatDir)) {
  $flatCount = @(Get-ChildItem -LiteralPath $flatDir -File -Filter '*.wav').Count
}

[pscustomobject]@{
  PakCount = $paks.Count
  Converted = $converted
  Skipped = $skipped
  WavCount = @($wavFiles).Count
  FlatWavCount = $flatCount
  TotalGB = [math]::Round((($wavFiles | Measure-Object Length -Sum).Sum / 1GB), 2)
  OutputDir = (Resolve-Path -LiteralPath $OutputDir).Path
}
