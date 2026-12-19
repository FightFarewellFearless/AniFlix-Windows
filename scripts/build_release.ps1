param(
  [switch]$SkipBuild
)

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
Push-Location $repoRoot

try {
  $pubspecPath = Join-Path $repoRoot 'pubspec.yaml'
  $pubspecContent = Get-Content -Path $pubspecPath -Raw
  $versionMatch = [regex]::Match($pubspecContent, '(?m)^version:\s*([0-9]+\.[0-9]+\.[0-9]+)')
  if (-not $versionMatch.Success) {
    throw 'Could not parse version from pubspec.yaml'
  }
  $ver = $versionMatch.Groups[1].Value
  $tag = "v$ver"

  if (-not $SkipBuild) {
    Write-Host "Building Flutter Windows release for $tag..."
    flutter pub get
    if ($LASTEXITCODE -ne 0) { throw "flutter pub get failed" }
    $buildArgs = @('build', 'windows', '--release')
    $configPath = Join-Path $repoRoot 'config\aniflix_config.json'
    if (Test-Path $configPath) {
      Write-Host "Using config from config\aniflix_config.json"
      $buildArgs += "--dart-define-from-file=$configPath"
    } else {
      Write-Warning 'config\aniflix_config.json not found. Building without optional config defines.'
    }
    & flutter @buildArgs
    if ($LASTEXITCODE -ne 0) { throw "flutter build windows --release failed" }
  }

  $releaseDir = Join-Path $repoRoot 'build\windows\x64\runner\Release'
  if (-not (Test-Path (Join-Path $releaseDir 'aniflix.exe'))) {
    throw "Release executable not found at $releaseDir\aniflix.exe"
  }

  $distDir = Join-Path $repoRoot 'dist'
  New-Item -ItemType Directory -Force -Path $distDir | Out-Null

  $zipPath = Join-Path $distDir "AniFlix-Windows-$tag-portable.zip"
  if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
  Write-Host "Creating portable archive: $zipPath"
  Compress-Archive -Path (Join-Path $releaseDir '*') -DestinationPath $zipPath -CompressionLevel Optimal

  $iscc = Get-Command iscc -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source
  if (-not $iscc) {
    $candidates = @(
      'C:\Program Files (x86)\Inno Setup 6\iscc.exe',
      'C:\Program Files\Inno Setup 6\iscc.exe',
      (Join-Path $env:LOCALAPPDATA 'Programs\Inno Setup 6\iscc.exe')
    )
    foreach ($candidate in $candidates) {
      if (Test-Path $candidate) {
        $iscc = $candidate
        break
      }
    }
  }

  if ($iscc) {
    Write-Host "Compiling Inno Setup installer using $iscc..."
    $issPath = Join-Path $repoRoot 'installer\aniflix_setup.iss'
    & $iscc "/DAppVersion=$ver" "/DOutputFilename=AniFlix-Windows-$tag-setup" $issPath
    if ($LASTEXITCODE -ne 0) {
      throw "Inno Setup compiler exited with code $LASTEXITCODE"
    }
  } else {
    Write-Warning 'Inno Setup 6 (iscc.exe) not found. Skipping .exe installer build; portable .zip was still created.'
  }

  $sumFile = Join-Path $distDir 'SHA256SUMS.txt'
  if (Test-Path $sumFile) { Remove-Item $sumFile -Force }

  $lines = Get-ChildItem -Path $distDir -File | Sort-Object Name | ForEach-Object {
    $hash = (Get-FileHash -Path $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    "$hash  $($_.Name)"
  }
  $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
  [System.IO.File]::WriteAllLines($sumFile, $lines, $utf8NoBom)

  Write-Host "Release artifacts generated in $distDir"
  Get-ChildItem -Path $distDir | Select-Object Name, Length | Format-Table -AutoSize
} finally {
  Pop-Location
}
