<#
.SYNOPSIS
  Set the ForeverTimers version everywhere, or build a release zip from committed files.

.DESCRIPTION
  Two steps, with a commit in between:

    .\tools\release.ps1 -SetVersion 0.1.1-alpha
      Writes the version into the .toc, ForeverTimers.lua and README.md. Commits nothing.

    .\tools\release.ps1
      Refuses to run with uncommitted changes, checks every version string agrees, runs the
      syntax check and regression suites, builds ForeverTimers-<version>.zip from HEAD with
      git archive, and tags the commit v<version>. Pushes nothing.

  The zip only ever contains committed files, so what players get is what is in the repo.
  Release notes live in releases/<version>.md.

.PARAMETER SetVersion
  The new version, for example 0.1.1-alpha.

.PARAMETER NoTag
  Build the zip without creating the git tag.

.PARAMETER SkipTests
  Build without running Lua (for a machine without lua5.1).
#>
[CmdletBinding()]
param(
  [string]$SetVersion,
  [switch]$NoTag,
  [switch]$SkipTests
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot

# Each place the version is written. Group 1 is the text before the version, group 2 the version.
$versionSpots = @(
  @{ File = 'ForeverTimers.toc';  Pattern = '(?m)^(## Version:[ \t]*)(\S+)' },
  @{ File = 'ForeverTimers.lua';  Pattern = '(?m)^(-- ForeverTimers v)(\S+)' },
  @{ File = 'ForeverTimers.lua';  Pattern = '(?m)^(local VERSION = ")([^"]+)' },
  @{ File = 'README.md';          Pattern = '(?m)^(# ForeverTimers\b[^\r\n]*? v)(\S+)' }
)

function Fail([string]$message) {
  Write-Host "ERROR: $message" -ForegroundColor Red
  exit 1
}

function Read-Text([string]$path) {
  $bytes = [IO.File]::ReadAllBytes($path)
  $bom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
  $text = [Text.Encoding]::UTF8.GetString($bytes)
  if ($bom) { $text = $text.Substring(1) }
  return @{ Text = $text; Bom = $bom }
}

function Write-Text([string]$path, [string]$text, [bool]$bom) {
  [IO.File]::WriteAllText($path, $text, (New-Object Text.UTF8Encoding($bom)))
}

function Get-Versions {
  foreach ($spot in $versionSpots) {
    $text = (Read-Text (Join-Path $root $spot.File)).Text
    $found = [regex]::Matches($text, $spot.Pattern)
    if ($found.Count -ne 1) { Fail "Expected one version line in $($spot.File) matching $($spot.Pattern), found $($found.Count)." }
    [pscustomobject]@{ File = $spot.File; Version = $found[0].Groups[2].Value }
  }
}

function Find-Lua([string]$name) {
  $cmd = Get-Command $name -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }
  $fallback = "C:\Lua51\$name.exe"
  if (Test-Path $fallback) { return $fallback }
  return $null
}

function Invoke-Git {
  & git @args
  if ($LASTEXITCODE -ne 0) { Fail "git $($args -join ' ') failed." }
}

Push-Location $root
try {
  # --- Set the version ------------------------------------------------------------------
  if ($SetVersion) {
    if ($SetVersion -notmatch '^\d+\.\d+\.\d+(-[0-9A-Za-z.]+)?$') { Fail "'$SetVersion' is not a version like 0.1.1-alpha." }
    foreach ($file in ($versionSpots | ForEach-Object { $_.File } | Select-Object -Unique)) {
      $path = Join-Path $root $file
      $content = Read-Text $path
      $text = $content.Text
      foreach ($spot in ($versionSpots | Where-Object { $_.File -eq $file })) {
        $text = ([regex]$spot.Pattern).Replace($text, '${1}' + $SetVersion, 1)
      }
      if ($text -ne $content.Text) { Write-Text $path $text $content.Bom; Write-Host "  $file" }
    }
    Write-Host ""
    Write-Host "Version set to $SetVersion. Review the changes, commit them, then run .\tools\release.ps1 to build." -ForegroundColor Green
    exit 0
  }

  # --- Build ----------------------------------------------------------------------------
  $dirty = & git status --porcelain --untracked-files=no
  if ($LASTEXITCODE -ne 0) { Fail "git status failed. Is this the ForeverTimers repository?" }
  if ($dirty) {
    $dirty | ForEach-Object { Write-Host "  $_" }
    Fail "Uncommitted changes. The zip is built from the last commit, so commit (or stash) them first."
  }

  $versions = @(Get-Versions)
  $version = $versions[0].Version
  $mismatch = @($versions | Where-Object { $_.Version -ne $version })
  if ($mismatch.Count -gt 0) {
    $versions | ForEach-Object { Write-Host ("  {0,-20} {1}" -f $_.File, $_.Version) }
    Fail "Version strings disagree. Run .\tools\release.ps1 -SetVersion <version> and commit."
  }
  $tag = "v$version"
  Write-Host "ForeverTimers $version (commit $((& git rev-parse --short HEAD)))"

  # Every Lua file committed at the repo root must be in the .toc, and vice versa.
  $tocFiles = New-Object System.Collections.Generic.List[string]
  foreach ($line in ((Read-Text (Join-Path $root 'ForeverTimers.toc')).Text -split "`r?`n")) {
    $entry = $line.Trim()
    if ($entry -and -not $entry.StartsWith('#') -and -not $tocFiles.Contains($entry)) { $tocFiles.Add($entry) }
  }
  $tracked = @(& git ls-files)
  foreach ($file in $tocFiles) {
    if ($tracked -notcontains $file) { Fail "$file is in the .toc but not committed." }
  }
  foreach ($lua in ($tracked | Where-Object { $_ -match '^[^/]+\.lua$' })) {
    if ($tocFiles -notcontains $lua) { Fail "$lua is committed but not loaded by the .toc." }
  }

  if (-not $NoTag) {
    $existing = & git rev-parse -q --verify "refs/tags/$tag"
    if ($existing) {
      $tagged = (& git rev-list -n 1 $tag)
      if ($tagged -ne (& git rev-parse HEAD)) { Fail "Tag $tag already exists on another commit. Set a new version first." }
    }
  }

  if ($SkipTests) {
    Write-Host "Skipping tests." -ForegroundColor Yellow
  } else {
    $lua = Find-Lua 'lua5.1'
    $luac = Find-Lua 'luac5.1'
    if (-not $lua -or -not $luac) { Fail "lua5.1 and luac5.1 not found. Install Lua 5.1 or pass -SkipTests." }
    foreach ($file in ($tracked | Where-Object { $_ -match '\.lua$' })) {
      & $luac -p $file
      if ($LASTEXITCODE -ne 0) { Fail "Syntax error in $file." }
    }
    foreach ($test in ($tracked | Where-Object { $_ -match '^tests/[^/]+\.lua$' })) {
      Write-Host "== $test"
      & $lua $test
      if ($LASTEXITCODE -ne 0) { Fail "$test failed." }
    }
  }

  # Everything a player needs, nothing else: no tests, release notes or tools.
  $ship = @($tocFiles) + @('ForeverTimers.toc', 'icon.tga', 'README.md', 'CHANGELOG.md')
  $ship = $ship | Select-Object -Unique
  $zip = Join-Path $root "ForeverTimers-$version.zip"
  if (Test-Path $zip) { Remove-Item $zip -Force -Confirm:$false }
  Invoke-Git archive --format=zip --prefix=ForeverTimers/ -o $zip HEAD -- @ship

  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $archive = [IO.Compression.ZipFile]::OpenRead($zip)
  try { $count = @($archive.Entries | Where-Object { $_.Name }).Count } finally { $archive.Dispose() }
  $size = [math]::Round((Get-Item $zip).Length / 1KB)
  Write-Host ""
  Write-Host "Built $zip ($count files, $size KB)" -ForegroundColor Green

  if (-not $NoTag) {
    if (-not $existing) {
      Invoke-Git tag -a $tag -m "ForeverTimers $version"
      Write-Host "Tagged $tag. Publish with: git push origin main $tag"
    } else {
      Write-Host "Tag $tag already on this commit."
    }
  }
  if (-not (Test-Path (Join-Path $root "releases/$version.md"))) {
    Write-Host "Reminder: releases/$version.md (release notes) does not exist." -ForegroundColor Yellow
  }
} finally {
  Pop-Location
}
