param(
  [Parameter(Mandatory = $true)][string]$Tag,
  [string]$ChangelogPath = 'assets/CHANGELOG.md',
  [Parameter(Mandatory = $true)][string]$OutputPath
)

# Extracts the section of assets/CHANGELOG.md that belongs to a single version.
# Format: each version starts with a level-1 heading, e.g. "# v0.1.2 - (19-Desember-2026)",
# and runs until the next level-1 heading. "##" sub-headings stay inside the section.

$ErrorActionPreference = 'Stop'

if (-not (Test-Path $ChangelogPath)) {
  throw "Changelog not found: $ChangelogPath"
}

$tagNoPrefix = $Tag.Trim().TrimStart('v', 'V')
$cleanVersion = $tagNoPrefix -replace '[-+].*$', ''
$candidates = @($tagNoPrefix, $cleanVersion) | Select-Object -Unique

$lines = Get-Content -Path $ChangelogPath -Encoding UTF8
$headingRegex = '^#\s+[vV]?\d'

$startIndex = -1
foreach ($candidate in $candidates) {
  $pattern = '^#\s+[vV]?' + [regex]::Escape($candidate) + '(?![\w.])'
  for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -match $pattern) { $startIndex = $i; break }
  }
  if ($startIndex -ge 0) { break }
}

$body = ''
if ($startIndex -ge 0) {
  $section = New-Object System.Collections.Generic.List[string]
  for ($i = $startIndex + 1; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -match $headingRegex) { break }
    $section.Add($lines[$i])
  }
  $body = ($section -join "`n").Trim()
}

if ([string]::IsNullOrWhiteSpace($body)) {
  Write-Host "::warning::No changelog entry found for $Tag in $ChangelogPath, using fallback release notes."
  $body = "Rilis AniFlix Windows $Tag."
}

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($OutputPath, $body + "`n", $utf8NoBom)
Write-Host "Release notes for $Tag written to $OutputPath ($($body.Length) chars)."
