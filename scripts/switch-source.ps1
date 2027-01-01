# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Copyright (c) 2026 alex14563
# Licensed under MITNC-1.0 (see LICENSE in the repository root).

<#
.SYNOPSIS
    Switch installed apps that came from other buckets to this bucket.

.DESCRIPTION
    Scans installed apps under the Scoop apps directory and, for every app that
    exists in this bucket's manifest directory, updates its install metadata
    (scoop-install.json or install.json) so that its source bucket becomes this
    bucket. Future `scoop update <app>` runs will then use this bucket's
    manifest.

    Apps installed from a URL/manifest or with no recorded bucket are skipped.

.PARAMETER BucketName
    Name of this bucket as registered in Scoop. Defaults to alex14563.

.PARAMETER BucketRoot
    Local bucket repository root. Defaults to the parent of this script folder.

.PARAMETER ScoopRoot
    Scoop root directory. Defaults to $env:SCOOP or %USERPROFILE%\scoop.

.PARAMETER WhatIf
    Show what would be changed without writing any files.
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string]$BucketName = 'alex14563',
    [string]$BucketRoot = (Split-Path -Path $PSScriptRoot -Parent),
    [string]$ScoopRoot = $(if ($env:SCOOP) { $env:SCOOP } else { Join-Path -Path $env:USERPROFILE -ChildPath 'scoop' })
)

$ErrorActionPreference = 'Stop'

$manifestDir = Join-Path -Path $BucketRoot -ChildPath 'bucket'
$appsDir = Join-Path -Path $ScoopRoot -ChildPath 'apps'

if (-not (Test-Path -LiteralPath $manifestDir)) {
    throw "Manifest directory not found: $manifestDir"
}
if (-not (Test-Path -LiteralPath $appsDir)) {
    throw "Installed apps directory not found: $appsDir"
}

$bucketApps = @{}
foreach ($file in Get-ChildItem -LiteralPath $manifestDir -Filter '*.json' -File) {
    $bucketApps[$file.BaseName.ToLowerInvariant()] = $file.BaseName
}

$switched = 0
$skipped = 0
$already = 0
$missingMeta = 0

foreach ($appDir in Get-ChildItem -LiteralPath $appsDir -Directory | Sort-Object -Property Name) {
    $app = $appDir.Name
    if (-not $bucketApps.ContainsKey($app.ToLowerInvariant())) {
        continue
    }

    $currentDir = Join-Path -Path $appDir.FullName -ChildPath 'current'
    $infoPath = $null
    foreach ($candidate in @('scoop-install.json', 'install.json')) {
        $path = Join-Path -Path $currentDir -ChildPath $candidate
        if (Test-Path -LiteralPath $path) {
            $infoPath = $path
            break
        }
    }

    if (-not $infoPath) {
        Write-Warning "${app}: install metadata not found, skipped."
        $missingMeta++
        continue
    }

    try {
        $info = Get-Content -LiteralPath $infoPath -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch {
        Write-Warning "${app}: failed to parse $infoPath, skipped. $($_.Exception.Message)"
        $missingMeta++
        continue
    }

    $oldBucket = $info.bucket
    if (-not $oldBucket) {
        Write-Host "[skip] $app : not installed from a bucket (url/manual install)"
        $skipped++
        continue
    }
    if ($oldBucket -eq $BucketName) {
        $already++
        continue
    }

    if ($PSCmdlet.ShouldProcess("$app ($infoPath)", "Switch source bucket '$oldBucket' -> '$BucketName'")) {
        $info.bucket = $BucketName
        $json = $info | ConvertTo-Json -Depth 5
        [IO.File]::WriteAllText($infoPath, $json, (New-Object Text.UTF8Encoding($false)))
        Write-Host "[switched] $app : $oldBucket -> $BucketName"
        $switched++
    }
}

Write-Host ''
Write-Host ("Done. switched={0}, already={1}, skipped={2}, metadata missing/invalid={3}" -f $switched, $already, $skipped, $missingMeta)
