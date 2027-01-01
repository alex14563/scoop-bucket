# scoop-bucket

Personal Scoop bucket by Jackie.

## Add

```powershell
scoop bucket add alex14563 https://github.com/alex14563/scoop-bucket
```

## Apps

| App | Version | Notes |
| --- | --- | --- |
| `explorertabutility` | 2.5.0 | Win11 File Explorer tabs; uses NetFW4.8.1 build, no .NET 9 runtime needed |

```powershell
scoop install alex14563/explorertabutility
```

## Mirror selection (optional)

Manifests in this bucket keep their original GitHub URLs. To download through the fastest mirror from your own network, run the local mirror script after `scoop update`:

```powershell
& "$env:SCOOP\buckets\alex14563\scripts\select-mirror.ps1"
```

It fetches mirror candidates from [git.hiwiki.org](https://git.hiwiki.org/zh-CN/mirrors), benchmarks them locally with a ranged request, rewrites GitHub release/archive URLs in your local bucket manifests to the fastest reachable mirror, and saves the choice in `%LOCALAPPDATA%\scoop-bucket-mirror\state.json`. If `$env:SCOOP` is not set, use `$env:USERPROFILE\scoop\...` instead.

Restore the original URLs before `scoop update` (or re-run the script afterwards):

```powershell
& "$env:SCOOP\buckets\alex14563\scripts\select-mirror.ps1" -Restore
```

Settings: `%APPDATA%\ExplorerTabUtility\settings.json`.
