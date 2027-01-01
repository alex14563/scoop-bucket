<#
.SYNOPSIS
    安全更新本 bucket，并管理 GitHub 镜像测速选择。
    Safely update this bucket and manage the fastest GitHub mirror selection.

.DESCRIPTION
    不带参数运行脚本时执行完整更新流程：
      1. 如果当前有已启用的镜像，先恢复原始 https://github.com 地址。
      2. 执行 scoop update。
      3. 如果更新前启用过镜像，则在本机重新测速，选择最快的可用镜像，
         并改写本地 bucket 副本中 release/archive 下载地址。

    使用 -Select 仅测速并改写 manifest，不执行 scoop update。
    使用 -Restore 还原为原始 GitHub 地址。

    Running the script with no switches performs the full update flow:
      1. Restore original https://github.com URLs if a mirror is active.
      2. Run `scoop update`.
      3. If a mirror was active before the update, re-benchmark mirrors on this
         machine, pick the fastest reachable one, and rewrite release/archive
         URLs in the local bucket copy.

    Use -Select to only benchmark and rewrite the manifests without running
    `scoop update`. Use -Restore to revert to the original GitHub URLs.

.PARAMETER BucketRoot
    本地 bucket 仓库根目录，默认为脚本所在目录的上一级。
    Local bucket repository root. Defaults to the parent of this script folder.

.PARAMETER Select
    只选择最快镜像并改写本地 manifest，不执行 scoop update。
    Only select the fastest mirror and rewrite local manifests; do not run `scoop update`.

.PARAMETER Restore
    将 manifest 从上次选择的镜像还原为原始 https://github.com 地址，并删除保存的状态文件。
    Revert the manifests from the previously selected mirror back to the original https://github.com URLs and remove the saved state.

.PARAMETER Update
    为向后兼容保留；现在更新是默认行为。
    Kept for backwards compatibility. Updating is now the default behavior.

.PARAMETER NoReapply
    执行 scoop update 后不重新选择镜像。
    Do not re-run mirror selection after `scoop update`.

.PARAMETER TopCandidates
    参与测速的候选镜像数量（按 hiwiki 列表预排序后取前 N 个）。
    Number of mirror candidates (pre-sorted by the hiwiki listing) to probe.

.PARAMETER TimeoutSec
    单个镜像的测速超时秒数。
    Per-mirror probe timeout in seconds.

.PARAMETER MaxProbeBytes
    每个镜像测速时下载的字节数。
    Bytes downloaded from each mirror while benchmarking.
#>
[CmdletBinding()]
param(
    [string]$BucketRoot = (Split-Path -Path $PSScriptRoot -Parent),
    [switch]$Select,
    [switch]$Restore,
    [switch]$Update,
    [switch]$NoReapply,
    [int]$TopCandidates = 8,
    [int]$TimeoutSec = 5,
    [int]$MaxProbeBytes = 262144
)

# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Copyright (c) 2026 alex14563
# 依据 MITNC-1.0 授权（见仓库根目录 LICENSE）。
# Licensed under MITNC-1.0 (see LICENSE in the repository root).

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$MirrorsUrl = 'https://git.hiwiki.org/data/mirror-speeds.json'
$ManifestDir = Join-Path $BucketRoot 'bucket'
$StateDir = Join-Path $env:LOCALAPPDATA 'scoop-bucket-mirror'
$StateFile = Join-Path $StateDir 'state.json'

if (-not (Test-Path -LiteralPath $ManifestDir)) {
    throw "Manifest directory not found: $ManifestDir"
}

function Get-ManifestFiles {
    Get-ChildItem -LiteralPath $ManifestDir -Filter '*.json' -File
}

function Read-TextFile([string]$Path) {
    [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8)
}

function Write-TextFile([string]$Path, [string]$Content) {
    [IO.File]::WriteAllText($Path, $Content, (New-Object Text.UTF8Encoding($false)))
}

function Normalize-Base([string]$Base) {
    if (-not $Base) { return '' }
    return $Base.TrimEnd('/') + '/'
}

function Get-ProxiedUrl([string]$OriginalUrl, $Mirror) {
    if ($OriginalUrl -notmatch '^https://github\.com/') { return $OriginalUrl }
    $base = Normalize-Base $Mirror.base
    if (-not $base) { return $OriginalUrl }
    $rest = $OriginalUrl.Substring('https://'.Length) # 去掉 https://，得到 github.com/... / strip https:// to get github.com/...
    switch ($Mirror.pathPrefix) {
        'https://github.com' { return "$base$OriginalUrl" }
        'github.com' { return "$base$rest" }
        default { return $OriginalUrl }
    }
}

function Restore-ManifestUrls([string]$Content, $Mirror) {
    $base = [regex]::Escape((Normalize-Base $Mirror.base))
    if (-not $base -or $base -eq '/') { return $Content }
    if ($Mirror.pathPrefix -eq 'https://github.com') {
        return ($Content -replace ($base + 'https://github\.com/'), 'https://github.com/')
    }
    if ($Mirror.pathPrefix -eq 'github.com') {
        return ($Content -replace ($base + 'github\.com/'), 'https://github.com/')
    }
    return $Content
}

function Rewrite-ManifestUrls([string]$Content, $Mirror) {
    $pattern = 'https://github\.com/[^"\s]+'
    $matches = [regex]::Matches($Content, $pattern)
    if ($matches.Count -eq 0) { return $Content }
    $builder = New-Object System.Text.StringBuilder
    $last = 0
    foreach ($match in $matches) {
        [void]$builder.Append($Content.Substring($last, $match.Index - $last))
        $url = $match.Value
        if ($url -match '^https://github\.com/[^/]+/[^/]+/(releases/download|archive)/') {
            $url = Get-ProxiedUrl -OriginalUrl $url -Mirror $Mirror
        }
        [void]$builder.Append($url)
        $last = $match.Index + $match.Length
    }
    [void]$builder.Append($Content.Substring($last))
    return $builder.ToString()
}

function Get-SampleUrl {
    foreach ($file in Get-ManifestFiles) {
        $content = Read-TextFile $file.FullName
        $match = [regex]::Match($content, 'https://github\.com/[^"\s]+/(releases/download|archive)/[^"\s]+')
        if ($match.Success) { return $match.Value }
    }
    return 'https://github.com/ScoopInstaller/Scoop/archive/refs/heads/master.zip'
}

function Test-WorkingMirror($Mirror, [string]$TestUrl) {
    $target = Get-ProxiedUrl -OriginalUrl $TestUrl -Mirror $Mirror
    if ($target -eq $TestUrl) { return $null }

    $request = [Net.HttpWebRequest]::Create($target)
    $request.Method = 'GET'
    $request.Timeout = $TimeoutSec * 1000
    $request.ReadWriteTimeout = $TimeoutSec * 1000
    $request.AllowAutoRedirect = $true
    $request.UserAgent = 'scoop-bucket-mirror-probe/1.0'
    $request.AddRange(0, $MaxProbeBytes - 1)

    $stopwatch = [Diagnostics.Stopwatch]::StartNew()
    $response = $null
    try {
        $response = $request.GetResponse()
        $latencyMs = $stopwatch.ElapsedMilliseconds
        $stream = $response.GetResponseStream()
        try {
            $buffer = New-Object byte[] 16384
            $total = 0
            while ($total -lt $MaxProbeBytes) {
                $read = $stream.Read($buffer, 0, [Math]::Min($buffer.Length, $MaxProbeBytes - $total))
                if ($read -le 0) { break }
                $total += $read
            }
        } finally {
            $stream.Dispose()
        }
        $seconds = [Math]::Max($stopwatch.Elapsed.TotalSeconds, 0.02)
        if ($total -le 0) { return $null }
        return [pscustomobject]@{
            Mirror    = $Mirror
            Url       = $target
            LatencyMs = $latencyMs
            Bytes     = $total
            Mbps      = [Math]::Round(($total * 8 / 1e6) / $seconds, 2)
        }
    } catch {
        return $null
    } finally {
        if ($response) { $response.Close() }
    }
}

function Restore-PreviousMirror {
    if (-not (Test-Path -LiteralPath $StateFile)) { return }
    $state = Get-Content -LiteralPath $StateFile -Raw -Encoding UTF8 | ConvertFrom-Json
    if (-not $state.mirror) { return }
    foreach ($file in Get-ManifestFiles) {
        $content = Read-TextFile $file.FullName
        $restored = Restore-ManifestUrls -Content $content -Mirror $state.mirror
        if ($restored -ne $content) {
            Write-TextFile -Path $file.FullName -Content $restored
        }
    }
}

if ($Restore -and ($Update -or $Select)) {
    throw 'Use -Restore alone; it cannot be combined with -Update or -Select.'
}
if ($Select -and $Update) {
    throw 'Use either -Select or -Update, not both.'
}

if ($Restore) {
    Restore-PreviousMirror
    if (Test-Path -LiteralPath $StateFile) {
        Remove-Item -LiteralPath $StateFile -Force
    }
    Write-Host 'Restored original GitHub URLs.'
    exit 0
}

if (-not $Select) {
    $scoop = Get-Command scoop -ErrorAction SilentlyContinue
    if (-not $scoop) {
        throw 'scoop command not found. Run this script from a PowerShell session where scoop is available.'
    }

    $hadMirror = Test-Path -LiteralPath $StateFile
    if ($hadMirror) {
        Write-Host 'Restoring original GitHub URLs before updating ...'
        Restore-PreviousMirror
        Remove-Item -LiteralPath $StateFile -Force
    }

    Write-Host 'Running scoop update ...'
    $global:LASTEXITCODE = 0
    & scoop update
    if ($LASTEXITCODE) {
        throw "scoop update failed with exit code $LASTEXITCODE."
    }

    if (-not $hadMirror -or $NoReapply) {
        Write-Host 'Done.'
        exit 0
    }
    Write-Host 'Re-applying fastest mirror ...'
} else {
    Write-Host 'Selecting fastest mirror ...'
}

function Test-CurlBrotli([string]$CurlPath) {
    $oldPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $versionLine = (& $CurlPath -V 2>$null | Select-Object -First 1)
    } catch {
        $versionLine = ''
    } finally {
        $ErrorActionPreference = $oldPref
    }
    return ($versionLine -match 'brotli')
}

function Get-CurlPath {
    $candidates = @()
    $git = Get-Command git -ErrorAction SilentlyContinue
    if ($git) {
        $oldPref = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $execPath = (& $git.Source --exec-path 2>$null | Select-Object -First 1)
        } catch {
            $execPath = $null
        } finally {
            $ErrorActionPreference = $oldPref
        }
        if ($execPath) {
            $prefix = Split-Path -Path (Split-Path -Path $execPath -Parent) -Parent
            $candidates += (Join-Path $prefix 'bin\curl.exe')
        }
        $gitRoot = Split-Path -Path (Split-Path -Path $git.Source -Parent) -Parent
        $candidates += (Join-Path $gitRoot 'ucrt64\bin\curl.exe')
        $candidates += (Join-Path $gitRoot 'mingw64\bin\curl.exe')
        $candidates += (Join-Path $gitRoot 'usr\bin\curl.exe')
    }
    $candidates += 'C:\Program Files\Git\ucrt64\bin\curl.exe'
    $candidates += 'C:\Program Files\Git\mingw64\bin\curl.exe'
    $sysCurl = Get-Command curl.exe -ErrorAction SilentlyContinue
    if ($sysCurl) { $candidates += $sysCurl.Source }

    foreach ($candidate in ($candidates | Where-Object { $_ } | Select-Object -Unique)) {
        if ((Test-Path -LiteralPath $candidate) -and (Test-CurlBrotli $candidate)) {
            return $candidate
        }
    }
    return $null
}

function Get-MirrorList {
    $curlPath = Get-CurlPath
    if (-not $curlPath) {
        throw 'No curl.exe with brotli support found. Git for Windows (which bundles a brotli-enabled curl.exe) is required to fetch the hiwiki mirror list.'
    }
    $tmp = [IO.Path]::GetTempFileName()
    $oldPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $curlPath -fsSL --compressed --max-time 20 -o $tmp $MirrorsUrl 2>$null
        $exitCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $oldPref
    }
    try {
        if ($exitCode -ne 0) {
            throw "Failed to download mirror list from $MirrorsUrl (curl exit code $exitCode). The hiwiki list is brotli-encoded; install Git for Windows so its curl.exe can decode it."
        }
        return ((Get-Content -LiteralPath $tmp -Raw -Encoding UTF8) | ConvertFrom-Json)
    } finally {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
}

Write-Host "Fetching mirror list from $MirrorsUrl ..."
$mirrorData = Get-MirrorList
$candidates = @(
    $mirrorData.mirrors |
        Where-Object {
            $_.status -eq 'ok' -and $_.base -and
            ($_.pathPrefix -eq 'https://github.com' -or $_.pathPrefix -eq 'github.com')
        } |
        Sort-Object -Property @{ Expression = { if ($null -ne $_.speed) { $_.speed } else { -1 } }; Descending = $true },
                              @{ Expression = { if ($null -ne $_.latency) { $_.latency } else { 999999 } }; Descending = $false } |
        Select-Object -First $TopCandidates
)
if ($candidates.Count -eq 0) {
    throw 'No usable mirror candidates returned by hiwiki.'
}

$sampleUrl = Get-SampleUrl
Write-Host "Testing $($candidates.Count) mirrors against $sampleUrl ..."

$results = @()
foreach ($mirror in $candidates) {
    $result = Test-WorkingMirror -Mirror $mirror -TestUrl $sampleUrl
    if ($result) {
        $results += $result
        Write-Host ("  {0,-32} {1,6} ms {2,8} Mbps" -f $mirror.key, $result.LatencyMs, $result.Mbps)
    } else {
        Write-Host ("  {0,-32} unreachable" -f $mirror.key)
    }
}
if ($results.Count -eq 0) {
    throw 'None of the mirror candidates could download the sample URL.'
}

$best = $results | Sort-Object -Property @{ Expression = 'Mbps'; Descending = $true },
                                        @{ Expression = 'LatencyMs'; Descending = $false } |
        Select-Object -First 1

Restore-PreviousMirror

$changed = 0
foreach ($file in Get-ManifestFiles) {
    $content = Read-TextFile $file.FullName
    $updated = Rewrite-ManifestUrls -Content $content -Mirror $best.Mirror
    if ($updated -ne $content) {
        Write-TextFile -Path $file.FullName -Content $updated
        $changed++
    }
}

New-Item -ItemType Directory -Path $StateDir -Force | Out-Null
[pscustomobject]@{
    mirror     = @{
        key        = $best.Mirror.key
        base       = Normalize-Base $best.Mirror.base
        pathPrefix = $best.Mirror.pathPrefix
    }
    selectedAt = (Get-Date).ToUniversalTime().ToString('o')
    probe      = @{
        url       = $sampleUrl
        latencyMs = $best.LatencyMs
        mbps      = $best.Mbps
    }
} | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $StateFile -Encoding UTF8

Write-Host ("Selected {0} ({1} ms, {2} Mbps), updated {3} manifest(s)." -f $best.Mirror.key, $best.LatencyMs, $best.Mbps, $changed)
Write-Host 'Run this script without switches to update the bucket (restore, scoop update, re-apply mirror).'
