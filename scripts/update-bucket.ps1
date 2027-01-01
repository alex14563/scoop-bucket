# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Copyright (c) 2026 alex14563
# Licensed under MITNC-1.0 (see LICENSE in the repository root).

<#
.SYNOPSIS
    Update this bucket safely: restore original GitHub URLs, run `scoop update`,
    then re-apply the fastest mirror if one had been selected.

.DESCRIPTION
    `scoop update` pulls new manifests into the local bucket. If the local
    manifests still contain mirror-rewritten URLs, the pull can conflict.
    This script restores the original URLs first, updates the bucket, and then
    runs select-mirror.ps1 again when a mirror was active before the update.

.PARAMETER BucketRoot
    Local bucket repository root. Defaults to the parent of this script folder.

.PARAMETER NoReapply
    Do not re-run mirror selection after `scoop update`.
#>
[CmdletBinding()]
param(
    [string]$BucketRoot = (Split-Path -Path $PSScriptRoot -Parent),
    [switch]$NoReapply
)

$ErrorActionPreference = 'Stop'

$mirrorScript = Join-Path -Path $PSScriptRoot -ChildPath 'select-mirror.ps1'
$stateFile = Join-Path -Path (Join-Path $env:LOCALAPPDATA 'scoop-bucket-mirror') -ChildPath 'state.json'

if (-not (Test-Path -LiteralPath $mirrorScript)) {
    throw "select-mirror.ps1 not found next to this script: $mirrorScript"
}

$scoop = Get-Command scoop -ErrorAction SilentlyContinue
if (-not $scoop) {
    throw 'scoop command not found. Run this script from a PowerShell session where scoop is available.'
}

$hadMirror = Test-Path -LiteralPath $stateFile
if ($hadMirror) {
    Write-Host 'Restoring original GitHub URLs before updating ...'
    & $mirrorScript -BucketRoot $BucketRoot -Restore
}

Write-Host 'Running scoop update ...'
$global:LASTEXITCODE = 0
& scoop update
if ($LASTEXITCODE) {
    throw "scoop update failed with exit code $LASTEXITCODE."
}

if ($hadMirror -and -not $NoReapply) {
    Write-Host 'Re-applying fastest mirror ...'
    & $mirrorScript -BucketRoot $BucketRoot
}
