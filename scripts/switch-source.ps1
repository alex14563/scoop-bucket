<#
.SYNOPSIS
    把已安装但来自其他 bucket 的应用批量切换为本 bucket 来源。
    Switch installed apps that came from other buckets to this bucket.

.DESCRIPTION
    扫描 Scoop 已安装应用目录；对于本 bucket 的 manifest 目录里存在同名
    manifest 的应用，改写其安装元数据（scoop-install.json 或 install.json），
    把来源 bucket 改为本 bucket。之后执行 `scoop update <app>` 时会使用本
    bucket 的 manifest。

    通过 URL/本地 manifest 安装、或没有记录 bucket 的应用会被跳过。

    Scans installed apps under the Scoop apps directory and, for every app that
    exists in this bucket's manifest directory, updates its install metadata
    (scoop-install.json or install.json) so that its source bucket becomes this
    bucket. Future `scoop update <app>` runs will then use this bucket's
    manifest.

    Apps installed from a URL/manifest or with no recorded bucket are skipped.

.PARAMETER BucketName
    本 bucket 在 Scoop 中注册的名称，默认为 alex14563。
    Name of this bucket as registered in Scoop. Defaults to alex14563.

.PARAMETER BucketRoot
    本地 bucket 仓库根目录，默认为脚本所在目录的上一级。
    Local bucket repository root. Defaults to the parent of this script folder.

.PARAMETER ScoopRoot
    Scoop 根目录，默认为 $env:SCOOP 或 %USERPROFILE%\scoop。
    Scoop root directory. Defaults to $env:SCOOP or %USERPROFILE%\scoop.

.PARAMETER WhatIf
    只显示将要执行的操作，不写入任何文件。
    Show what would be changed without writing any files.
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string]$BucketName = 'alex14563',
    [string]$BucketRoot = (Split-Path -Path $PSScriptRoot -Parent),
    [string]$ScoopRoot = $(if ($env:SCOOP) { $env:SCOOP } else { Join-Path -Path $env:USERPROFILE -ChildPath 'scoop' })
)

# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Copyright (c) 2026 alex14563
# 依据 MITNC-1.0 授权（见仓库根目录 LICENSE）。
# Licensed under MITNC-1.0 (see LICENSE in the repository root).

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
