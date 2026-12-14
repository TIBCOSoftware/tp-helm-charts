#!/usr/bin/env pwsh
# Wrapper to ensure the script runs in PowerShell 7+ (pwsh)
# This avoids caching issues with Windows PowerShell 5.1

param(
    [string]$Registry = "",
    [string]$Tag = "",
    [ValidateSet("docker", "local")]
    [string]$BuildMethod = "docker",
    [switch]$Push = $false
)

# This wrapper relays; it deliberately does NOT re-implement the JDBC driver contract.
#
# The helper image no longer bundles a driver, so the build has to read `download_dir` and the four
# *_jar keys out of configuration.properties and stage the operator's jars into the build context.
# That contract lives in build-push-helper.ps1 and nowhere else on this path -- duplicating it here
# would be a second copy free to drift from the first, which is the whole failure mode the single
# source of truth exists to avoid. Relay, and let that script own it.

# Get the directory where this script is located
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ActualScript = Join-Path $ScriptDir "build-push-helper.ps1"

# If we're in Windows PowerShell, re-launch in pwsh
if ($PSVersionTable.PSVersion.Major -lt 7) {
    Write-Host "Windows PowerShell 5.1 detected. Re-launching in PowerShell 7..." -ForegroundColor Yellow
    Write-Host ""

    # NOT $args: that is an automatic variable, and assigning to it shadows the one PowerShell
    # maintains for this scope. Splat an explicitly named array instead.
    $ScriptArgs = @()
    if ($Registry) { $ScriptArgs += "-Registry", $Registry }
    if ($Tag) { $ScriptArgs += "-Tag", $Tag }
    if ($BuildMethod -ne "docker") { $ScriptArgs += "-BuildMethod", $BuildMethod }
    if ($Push) { $ScriptArgs += "-Push" }

    & pwsh -NoProfile -File $ActualScript @ScriptArgs
    exit $LASTEXITCODE
}

# If already in pwsh, call it in-process
& $ActualScript -Registry $Registry -Tag $Tag -BuildMethod $BuildMethod -Push:$Push

# MEASURED: `exit N` inside an &-called .ps1 sets $LASTEXITCODE but does NOT set this
# process's exit code -- without the line below, a build that failed the JDBC-driver guard (or any
# other failure) is reported to the caller as SUCCESS. The PS5.1 branch above already propagates;
# this branch did not, which only became visible once the wrapper started relaying again.
# $LASTEXITCODE is $null if the child never ran a native command or exited explicitly.
if ($null -eq $LASTEXITCODE) { exit 0 }
exit $LASTEXITCODE
