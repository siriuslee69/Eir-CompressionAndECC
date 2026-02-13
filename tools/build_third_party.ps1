param(
  [switch]$Lz4,
  [switch]$Zstd,
  [switch]$Clean
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Invoke-Checked {
  param(
    [Parameter(Mandatory = $true)][string]$Exe,
    [Parameter(Mandatory = $true)][string[]]$Args
  )
  & $Exe @Args
  if ($LASTEXITCODE -ne 0) {
    throw "$Exe failed with exit code $LASTEXITCODE"
  }
}

function Require-Tool {
  param([Parameter(Mandatory = $true)][string]$Name)
  if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
    throw "Required tool '$Name' not found in PATH."
  }
}

if (-not $Lz4 -and -not $Zstd) {
  $Lz4 = $true
  $Zstd = $true
}

$ScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot = (Resolve-Path (Join-Path $ScriptRoot "..")).Path
$BuildRoot = Join-Path $RepoRoot "tools/build"
$ObjRoot = Join-Path $BuildRoot "obj"

if ($Clean -and (Test-Path $BuildRoot)) {
  Remove-Item -Recurse -Force $BuildRoot
}

New-Item -ItemType Directory -Force -Path $BuildRoot | Out-Null
New-Item -ItemType Directory -Force -Path $ObjRoot | Out-Null

Require-Tool git
Require-Tool gcc
Require-Tool ar

$submodulePaths = @()
if ($Lz4) { $submodulePaths += "submodules/lz4" }
if ($Zstd) { $submodulePaths += "submodules/zstd" }

if ($submodulePaths.Count -gt 0) {
  Push-Location $RepoRoot
  try {
    Invoke-Checked git (@("submodule", "update", "--init", "--recursive") + $submodulePaths)
  }
  finally {
    Pop-Location
  }
}

if ($Lz4) {
  $lz4Src = Join-Path $RepoRoot "submodules/lz4/lib"
  if (-not (Test-Path $lz4Src)) {
    throw "LZ4 source not found at $lz4Src"
  }

  $lz4Obj = Join-Path $ObjRoot "lz4"
  New-Item -ItemType Directory -Force -Path $lz4Obj | Out-Null

  $lz4Sources = @("lz4.c", "lz4frame.c", "lz4hc.c", "xxhash.c")
  $lz4Objs = @()
  foreach ($file in $lz4Sources) {
    $src = Join-Path $lz4Src $file
    $obj = Join-Path $lz4Obj ("$([System.IO.Path]::GetFileNameWithoutExtension($file)).o")
    Invoke-Checked gcc @("-O3", "-c", $src, "-I$lz4Src", "-o", $obj)
    $lz4Objs += $obj
  }

  $lz4Lib = Join-Path $BuildRoot "liblz4.a"
  if (Test-Path $lz4Lib) { Remove-Item -Force $lz4Lib }
  Invoke-Checked ar (@("rcs", $lz4Lib) + $lz4Objs)
  Write-Host "Built $lz4Lib"
}

if ($Zstd) {
  $zstdLibRoot = Join-Path $RepoRoot "submodules/zstd/lib"
  if (-not (Test-Path $zstdLibRoot)) {
    throw "Zstd source not found at $zstdLibRoot"
  }

  $zstdObj = Join-Path $ObjRoot "zstd"
  New-Item -ItemType Directory -Force -Path $zstdObj | Out-Null

  $zstdSourceFiles = @()
  $zstdSourceFiles += Get-ChildItem -Path (Join-Path $zstdLibRoot "common/*.c") -File
  $zstdSourceFiles += Get-ChildItem -Path (Join-Path $zstdLibRoot "compress/*.c") -File
  $zstdSourceFiles += Get-ChildItem -Path (Join-Path $zstdLibRoot "decompress/*.c") -File
  $zstdSourceFiles = $zstdSourceFiles | Sort-Object FullName

  if ($zstdSourceFiles.Count -eq 0) {
    throw "No Zstd source files found under $zstdLibRoot"
  }

  $zstdObjs = @()
  foreach ($src in $zstdSourceFiles) {
    $rel = $src.FullName.Substring($zstdLibRoot.Length + 1)
    $flat = $rel.Replace('\', '_').Replace('/', '_')
    $obj = Join-Path $zstdObj ($flat + ".o")
    Invoke-Checked gcc @(
      "-O2",
      "-DZSTD_MULTITHREAD=0",
      "-DZSTD_DISABLE_ASM=1",
      "-c",
      $src.FullName,
      "-I$zstdLibRoot",
      "-I$($zstdLibRoot)/common",
      "-I$($zstdLibRoot)/compress",
      "-I$($zstdLibRoot)/decompress",
      "-o",
      $obj
    )
    $zstdObjs += $obj
  }

  $zstdLib = Join-Path $BuildRoot "libzstd.a"
  if (Test-Path $zstdLib) { Remove-Item -Force $zstdLib }
  Invoke-Checked ar (@("rcs", $zstdLib) + $zstdObjs)
  Write-Host "Built $zstdLib"
}
