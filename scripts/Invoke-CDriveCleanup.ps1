[CmdletBinding()]
param(
    [ValidateSet('Analyze', 'Execute', 'Verify')]
    [string]$Stage = 'Analyze',

    [string]$RunDir,
    [string]$Root = 'C:\',
    [string]$PolicyPath,
    [string[]]$PreserveName = @(),
    [string]$QuarantineRoot,
    [switch]$Rescan
)

Set-StrictMode -Version 1.0
$ErrorActionPreference = 'Stop'

$scriptDir = $PSScriptRoot
Import-Module (Join-Path $scriptDir 'CleanupCore.psm1') -Force
Import-Module (Join-Path $scriptDir 'CleanupPlanner.psm1') -Force
Import-Module (Join-Path $scriptDir 'CleanupExecutor.psm1') -Force

function Write-AnalysisMarkdown {
    param(
        [Parameter(Mandatory = $true)]$Plan,
        [Parameter(Mandatory = $true)][object[]]$ScanRows,
        [Parameter(Mandatory = $true)][string]$RunDir,
        [Parameter(Mandatory = $true)]$Policy,
        [string[]]$ExtraPreserveNames
    )
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('# C drive cleanup analysis')
    $lines.Add('')
    $lines.Add("- Run: ``$($Plan.RunId)``")
    $lines.Add("- Root: ``$($Plan.TargetRoot)``")
    $lines.Add("- Created: $($Plan.CreatedAt)")
    $lines.Add("- Administrator at analysis: $($Plan.IsAdministratorAtPlan)")
    $lines.Add('')
    $lines.Add('## Drive snapshot')
    $lines.Add('')
    $lines.Add('| Metric | Value |')
    $lines.Add('|---|---:|')
    $lines.Add(('| Total | {0} |' -f (Get-CleanupFormatBytes $Plan.BeforeSpace.TotalBytes)))
    $lines.Add(('| Free | {0} |' -f (Get-CleanupFormatBytes $Plan.BeforeSpace.FreeBytes)))
    $lines.Add(('| Used | {0} |' -f (Get-CleanupFormatBytes $Plan.BeforeSpace.UsedBytes)))
    $lines.Add('')
    $lines.Add('## Top-level directories')
    $lines.Add('')
    $lines.Add('| Path | Size | Files |')
    $lines.Add('|---|---:|---:|')
    foreach ($r in @(Get-CleanupTopLevelRows -Rows $ScanRows -Root $Plan.TargetRoot)) {
        $lines.Add(('| {0} | {1} | {2} |' -f $r.Path, (Get-CleanupFormatBytes ([int64]$r.Bytes)), $r.Files))
    }
    $lines.Add('')
    $lines.Add('## Largest directories (depth <= 7, >= 500 MiB)')
    $lines.Add('')
    $lines.Add('| Path | Size | Files |')
    $lines.Add('|---|---:|---:|')
    foreach ($r in @($ScanRows | Where-Object { $_.Depth -le 7 -and $_.Bytes -ge 500MB } | Sort-Object Bytes -Descending | Select-Object -First 60)) {
        $lines.Add(('| {0} | {1} | {2} |' -f $r.Path, (Get-CleanupFormatBytes ([int64]$r.Bytes)), $r.Files))
    }
    $lines.Add('')
    $lines.Add('## Plan summary')
    $lines.Add('')
    $lines.Add('| Item | Count | Bytes |')
    $lines.Add('|---|---:|---:|')
    $lines.Add(('| Allowlisted cache entries | {0} | - |' -f $Plan.Summary.CacheEntries))
    $lines.Add(('| Cache delete decisions | {0} | {1} |' -f $Plan.Summary.DeleteEntries, (Get-CleanupFormatBytes $Plan.Summary.DeleteBytes)))
    $lines.Add(('| Orphan candidates for review | {0} | {1} |' -f $Plan.Summary.OrphanCandidates, (Get-CleanupFormatBytes $Plan.Summary.ReviewBytes)))
    $lines.Add(('| Quarantine decisions already set | {0} | {1} |' -f $Plan.Summary.QuarantineEntries, (Get-CleanupFormatBytes $Plan.Summary.QuarantineBytes)))
    $lines.Add(('| Cache entries pending administrator | {0} | {1} |' -f $Plan.Summary.PendingAdminEntries, (Get-CleanupFormatBytes $Plan.Summary.PendingAdminBytes)))
    $lines.Add('')
    $lines.Add('## Review queue (top 20)')
    $lines.Add('')
    $lines.Add('| Path | Size | Age days | Reason |')
    $lines.Add('|---|---:|---:|---|')
    foreach ($e in @($Plan.entries | Where-Object Decision -eq 'review' | Sort-Object SizeBytes -Descending | Select-Object -First 20)) {
        $age = ''
        foreach ($ev in @($e.Evidence)) { if ($ev -like 'ageDays=*') { $age = $ev.Substring(8) } }
        $lines.Add(('| {0} | {1} | {2} | {3} |' -f $e.Path, (Get-CleanupFormatBytes ([int64]$e.SizeBytes)), $age, $e.Reason))
    }
    $lines.Add('')
    $lines.Add('Protected paths: **{0}** (see `plan.json` for full list).' -f @($Plan.ProtectedState).Count)
    if ($ExtraPreserveNames) { $lines.Add('Extra protected names: `' + ($ExtraPreserveNames -join '`, `') + '`') }
    $lines.Add('')
    $lines.Add('Review `plan.csv` before any Execute. Orphan candidates are not approved automatically.')
    $lines | Set-Content -LiteralPath (Join-Path $RunDir 'analysis.md') -Encoding UTF8
}

if ($Stage -eq 'Analyze') {
    if ($Root -notmatch '^[A-Za-z]:\\$') { throw 'Root must be a volume root such as C:\.' }
    $rootPath = ConvertTo-CleanupPath $Root
    if (-not $RunDir) {
        $runLetter = if (Test-Path -LiteralPath 'D:\') { 'D:\' } else { throw 'Specify -RunDir on a volume other than the cleanup target.' }
        $RunDir = Join-Path $runLetter ('C-Cleanup-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
    }
    $runPath = ConvertTo-CleanupPath $RunDir
    if ($runPath.StartsWith($rootPath.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) {
        throw 'RunDir must be outside the cleanup target volume so logs do not consume target space.'
    }
    if (Test-Path -LiteralPath $runPath) {
        if (@(Get-ChildItem -LiteralPath $runPath -Force -ErrorAction SilentlyContinue).Count -gt 0) {
            throw "RunDir already exists and is not empty: $runPath"
        }
    } else {
        New-Item -ItemType Directory -Path $runPath -Force | Out-Null
    }
    $policy = Get-CleanupPolicy -PolicyPath $PolicyPath
    $extra = @($PreserveName | Where-Object { $_ })
    $rules = Get-CleanupCacheRules
    $before = Get-CleanupDriveSpace -Root $rootPath
    Write-Host ("Analyzing {0}. Scanning may take several minutes..." -f $rootPath)
    $scanRows = @(Invoke-CleanupDirectoryScan -Root $rootPath -OutCsv (Join-Path $runPath 'c-tree-before.csv') -MinBytes 0)
    Write-Host ("Scan complete: {0} directories, {1} files, {2} errors." -f $scanRows.Count, (@($scanRows | Where-Object Depth -eq 0) | Select-Object -First 1).Files, (@($scanRows | Where-Object Depth -eq 0) | Select-Object -First 1).Errors)
    $apps = @(Get-CleanupInstalledApps)
    $processes = @(Get-CleanupProcesses)
    $services = @(Get-CleanupServices)
    $startup = @(Get-CleanupStartupEntries)
    $shortcuts = @(Get-CleanupShortcutTargets)
    $apps | Export-Csv -LiteralPath (Join-Path $runPath 'installed-apps.csv') -NoTypeInformation -Encoding UTF8
    $processes | Export-Csv -LiteralPath (Join-Path $runPath 'processes.csv') -NoTypeInformation -Encoding UTF8
    $services | Export-Csv -LiteralPath (Join-Path $runPath 'services.csv') -NoTypeInformation -Encoding UTF8
    $startup | Export-Csv -LiteralPath (Join-Path $runPath 'startup.csv') -NoTypeInformation -Encoding UTF8
    $shortcuts | Export-Csv -LiteralPath (Join-Path $runPath 'shortcuts.csv') -NoTypeInformation -Encoding UTF8
    $scanIndex = Get-CleanupScanIndex -Rows $scanRows
    $protected = @(Get-CleanupProtectedState -Policy $policy -ScanIndex $scanIndex)
    $runId = Split-Path -Path $runPath -Leaf
    $plan = New-CleanupPlan -RunId $runId -TargetRoot $rootPath -Policy $policy -ExtraPreserveNames $extra -CacheRules $rules -ScanRows $scanRows -InstalledApps $apps -Processes $processes -Services $services -StartupEntries $startup -Shortcuts $shortcuts -IsAdministrator (Test-CleanupAdministrator) -BeforeSpace $before -ProtectedState $protected
    Save-CleanupPlan -Plan $plan -RunDir $runPath
    Write-AnalysisMarkdown -Plan $plan -ScanRows $scanRows -RunDir $runPath -Policy $policy -ExtraPreserveNames $extra
    $plan.Summary | Format-List
    Write-Host ("Analysis written to {0}" -f $runPath)
    Write-Host ("Next: review plan.csv. Approve specific orphan candidates with Set-CleanupDecision.ps1 before Execute.")
    return
}

if (-not $RunDir) { throw 'RunDir is required for Execute and Verify.' }
$runPath = ConvertTo-CleanupPath $RunDir

if ($Stage -eq 'Execute') {
    Invoke-CleanupExecution -RunDir $runPath -QuarantineRoot $QuarantineRoot | Format-List
    Write-Host ("Next: run -Stage Verify -RunDir `"$runPath`" -Rescan")
    return
}

if ($Stage -eq 'Verify') {
    $verification = Invoke-CleanupVerification -RunDir $runPath -Rescan:$Rescan
    $verification | Select-Object BeforeFreeBytes,AfterFreeBytes,FreeIncreaseBytes,ExecutionFreedBytes,Actions,Moved,Removed,Partial,NeedsAdmin | Format-List
    Write-Host ("Report: " + (Join-Path $runPath 'cleanup-report.md'))
}
