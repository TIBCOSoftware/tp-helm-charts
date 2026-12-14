# ============================================================================
# BCCE Umbrella Chart - lint and package (Windows)
#
# Usage:
#   ./build-chart.ps1 [output-dir] [-Values your-values.yaml]
#
#   output-dir  where the .tgz is written (default: this directory)
#   -Values     lint against your own values instead of the shipped
#               values-example.yaml. Recommended: it validates the
#               configuration you are actually going to install.
#
# You do NOT need to package this chart to install it. Helm installs straight
# from the directory:
#
#   helm install bcce . -n bcce --create-namespace -f your-values.yaml
#
# Package when you need a single versioned artifact - to upload to an internal
# chart repository (ChartMuseum, Harbor, Artifactory, Nexus, an OCI registry),
# to archive an auditable copy of exactly what was deployed, or to carry the
# chart into an air-gapped environment. `helm push` requires a packaged chart;
# it cannot push a directory.
#
# Functional twin of build-chart.sh.
# ============================================================================

param(
    [string]$OutputDir = ".",
    [string]$Values
)

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path

if (-not [System.IO.Path]::IsPathRooted($OutputDir)) {
    $OutputDir = Join-Path $ScriptDir $OutputDir
}

if ($Values) {
    $ValuesFile = $Values
    $ValuesSource = "your values"
}
else {
    $ValuesFile = Join-Path $ScriptDir "values-example.yaml"
    $ValuesSource = "shipped example"
}

Write-Host "========================================"
Write-Host "BCCE Umbrella Chart"
Write-Host "========================================"
Write-Host ""

# Step 1: Lint.
#
# A values file is required, not optional: this chart needs a database
# connection and an image tag it cannot invent, so linting with no values
# reports a failure on a perfectly good chart. Linting against
# values-example.yaml proves the chart itself is sound; linting against your
# own file (-Values) additionally proves your configuration is.
Write-Host "[1/3] Linting chart ($ValuesSource`: $(Split-Path -Leaf $ValuesFile))..."
if (-not (Test-Path $ValuesFile)) {
    Write-Host "[FAILED] values file not found: $ValuesFile"
    exit 1
}
helm lint $ScriptDir -f $ValuesFile
if ($LASTEXITCODE -ne 0) {
    Write-Host "[FAILED] helm lint exited $LASTEXITCODE - not packaging"
    exit 1
}
Write-Host "[OK] Lint passed"
Write-Host ""

# Step 2: Render (BCCE-6027).
#
# LINT ALONE IS NOT A GATE, AND THIS STEP IS WHY. `helm lint` reports a
# template `fail` as an [INFO] line and STILL EXITS 0. Measured: setting a
# retired key that bcceCommon.assertRemovedValues rejects by name gives
#   helm lint     -> rc=0, zero [ERROR] lines
#   helm template -> rc=1
# so every fail-based guard this chart owns -- the ~23 assertRemovedValues
# entries, bcceCommon.db.assertComplete, search.assertComplete, the cp ingress
# fail-fasts, bcceCommon.imageTag -- was invisible to the packaging gate. A
# chart whose own guards were all firing would lint clean and ship.
#
# `helm template` surfaces exactly those, so run it before packaging. Output is
# discarded: this is a gate, not a generator.
Write-Host "[2/3] Rendering chart (proves the chart's own guards pass)..."
helm template bcce-release $ScriptDir -f $ValuesFile | Out-Null
if ($LASTEXITCODE -ne 0) {
    Write-Host "[FAILED] helm template exited $LASTEXITCODE - not packaging"
    Write-Host "         Re-run without Out-Null to see the message:"
    Write-Host "         helm template bcce-release . -f $(Split-Path -Leaf $ValuesFile)"
    exit 1
}
Write-Host "[OK] Render passed"
Write-Host ""

# Step 3: Package.
Write-Host "[3/3] Packaging chart..."
Push-Location $ScriptDir
helm package . --destination $OutputDir
$HelmExit = $LASTEXITCODE
Pop-Location
if ($HelmExit -ne 0) {
    Write-Host "[FAILED] helm package exited $HelmExit"
    exit 1
}

$PackagedFile = Get-ChildItem -Path $OutputDir -Filter "bcce-*.tgz" -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (-not $PackagedFile) {
    Write-Host "[FAILED] Failed to package chart"
    exit 1
}

Write-Host ""
Write-Host "========================================"
Write-Host "Packaged: $($PackagedFile.Name)"
Write-Host "========================================"
Write-Host ""
Write-Host "Install it:"
Write-Host "  helm install bcce $($PackagedFile.FullName) -n bcce --create-namespace -f your-values.yaml"
Write-Host "Or upload it to your chart repository, e.g.:"
Write-Host "  helm push $($PackagedFile.Name) oci://<your-registry>/charts"
Write-Host ""
