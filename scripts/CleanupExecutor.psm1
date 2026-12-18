Set-StrictMode -Version 1.0

function Remove-CleanupTreeBestEffort {
    param([Parameter(Mandatory = $true)][string]$Path)
    try {
        Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop
        return
    } catch {
        $firstError = $_.Exception.Message
    }
    if (Test-Path -LiteralPath $Path -PathType Container) {
        try { $children = [IO.Directory]::GetFileSystemEntries($Path) } catch { $children = @() }
        foreach ($child in @($children)) {
            try { Remove-Item -LiteralPath $child -Recurse -Force -ErrorAction Stop }
            catch {
                try {
                    if ([IO.File]::Exists($child)) { [IO.File]::Delete($child) }
                } catch { }
            }
        }
        try { Remove-Item -LiteralPath $Path -Force -ErrorAction Stop } catch { }
    } elseif ([IO.File]::Exists($Path)) {
        try { [IO.File]::Delete($Path) } catch { }
    }
}

function Get-CleanupQuarantineDestination {
    param(
        [Parameter(Mandatory = $true)][string]$Source,
        [Parameter(Mandatory = $true)][string]$QuarantineRoot,
        [Parameter(Mandatory = $true)][string]$TargetRoot
    )
    $root = ConvertTo-CleanupPath $TargetRoot
    $src = ConvertTo-CleanupPath $Source
    if (-not $src.StartsWith($root.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) {
        throw "Source is outside target root: $src"
    }
    $drive = $root.Substring(0, 1).ToUpperInvariant()
    $relative = $src.Substring($root.TrimEnd('\').Length).TrimStart('\')
    $dest = Join-Path (ConvertTo-CleanupPath $QuarantineRoot) (Join-Path $drive $relative)
    if (Test-Path -LiteralPath $dest) { $dest = $dest + '__dup_' + (Get-Date -Format 'yyyyMMdd_HHmmss') }
    return $dest
}

function Move-CleanupTreeToQuarantine {
    param(
        [Parameter(Mandatory = $true)][string]$Source,
        [Parameter(Mandatory = $true)][string]$QuarantineRoot,
        [Parameter(Mandatory = $true)][string]$TargetRoot
    )
    $before = Get-CleanupTreeStats -Path $Source
    $dest = Get-CleanupQuarantineDestination -Source $Source -QuarantineRoot $QuarantineRoot -TargetRoot $TargetRoot
    $parent = Split-Path -Path $dest -Parent
    if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
    & robocopy.exe $Source $dest /MOVE /E /COPY:DAT /DCOPY:DAT /R:0 /W:0 /NFL /NDL /NP /NJH /NJS /XJ | Out-Null
    $code = $LASTEXITCODE
    $after = Get-CleanupTreeStats -Path $Source
    $destStats = Get-CleanupTreeStats -Path $dest
    $note = "robocopy exit code $code"
    if (-not $destStats.Exists) {
        return [pscustomobject]@{
            Status = 'Failed'; QuarantinePath = ''; BeforeBytes = $before.Bytes; FreedBytes = [int64]0;
            RemainingBytes = $after.Bytes; Files = $before.Files; Note = $note + '; destination missing'
        }
    }
    if (-not $after.Exists) {
        return [pscustomobject]@{
            Status = 'Moved'; QuarantinePath = $dest; BeforeBytes = $before.Bytes; FreedBytes = $before.Bytes;
            RemainingBytes = [int64]0; Files = $before.Files; Note = $note
        }
    }
    if ($after.Bytes -eq 0 -and $after.Files -eq 0) {
        Remove-Item -LiteralPath $Source -Recurse -Force -ErrorAction SilentlyContinue
        if (-not (Test-Path -LiteralPath $Source)) {
            return [pscustomobject]@{
                Status = 'Moved'; QuarantinePath = $dest; BeforeBytes = $before.Bytes; FreedBytes = $before.Bytes;
                RemainingBytes = [int64]0; Files = $before.Files; Note = $note
            }
        }
    }
    if ($after.Files -eq $before.Files -and $after.Bytes -eq $before.Bytes) {
        # Nothing left the source: the destination is only a duplicate. Remove it.
        Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue
        $dupStillThere = Test-Path -LiteralPath $dest
        return [pscustomobject]@{
            Status = 'Blocked-Admin'; QuarantinePath = ''; BeforeBytes = $before.Bytes; FreedBytes = [int64]0;
            RemainingBytes = $after.Bytes; Files = $before.Files;
            Note = $note + '; source was not deleted (ACL/elevation); duplicate quarantine copy removed=' + (-not $dupStillThere)
        }
    }
    return [pscustomobject]@{
        Status = 'Partial'; QuarantinePath = $dest; BeforeBytes = $before.Bytes;
        FreedBytes = [int64]($before.Bytes - $after.Bytes); RemainingBytes = $after.Bytes;
        Files = $before.Files; Note = $note + '; source partially remained; quarantine copy kept'
    }
}

function Get-CleanupExecutionLog {
    param([Parameter(Mandatory = $true)][string]$RunDir)
    $path = Join-Path $RunDir 'execution-log.csv'
    if (-not (Test-Path -LiteralPath $path)) { return @() }
    return @(Import-Csv -LiteralPath $path -Encoding UTF8)
}

function Invoke-CleanupExecution {
    param(
        [Parameter(Mandatory = $true)][string]$RunDir,
        [string]$QuarantineRoot,
        [switch]$AllowSameVolumeQuarantine,
        [Nullable[bool]]$IsAdministrator
    )
    $plan = Read-CleanupPlan -RunDir $RunDir
    $targetRoot = ConvertTo-CleanupPath $plan.TargetRoot
    $isAdmin = if ($null -ne $IsAdministrator) { [bool]$IsAdministrator } else { Test-CleanupAdministrator }
    $entries = @($plan.entries | Where-Object { $_.Decision -in @('delete', 'quarantine') })
    $quarantineEntries = @($entries | Where-Object Decision -eq 'quarantine')
    if ($quarantineEntries.Count -gt 0) {
        if (-not $QuarantineRoot) { throw 'QuarantineRoot is required when the plan contains quarantine decisions.' }
        $qRoot = ConvertTo-CleanupPath $QuarantineRoot
        if ($qRoot.Equals($targetRoot, [StringComparison]::OrdinalIgnoreCase) -or
            $qRoot.StartsWith($targetRoot.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) {
            throw 'QuarantineRoot must be outside the target root.'
        }
        if (-not $AllowSameVolumeQuarantine -and $qRoot.Substring(0, 1).ToUpperInvariant() -eq $targetRoot.Substring(0, 1).ToUpperInvariant()) {
            throw 'QuarantineRoot must be on another volume so moving files actually frees target-drive space.'
        }
        $qSpace = Get-CleanupDriveSpace -Root $qRoot
        $needed = [int64](($quarantineEntries | Measure-Object SizeBytes -Sum).Sum)
        if ($qSpace.FreeBytes -lt ($needed + 256MB)) {
            throw ("Quarantine volume has insufficient free space. Need about {0}, free {1}." -f (Get-CleanupFormatBytes ($needed + 256MB)), (Get-CleanupFormatBytes $qSpace.FreeBytes))
        }
        if (-not (Test-Path -LiteralPath $qRoot)) { New-Item -ItemType Directory -Path $qRoot -Force | Out-Null }
    }

    $existing = @(Get-CleanupExecutionLog -RunDir $RunDir)
    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($old in $existing) { $rows.Add($old) }
    $startTime = (Get-Date).ToString('o')

    foreach ($entry in $entries) {
        $path = ConvertTo-CleanupPath ([string]$entry.Path)
        $row = [pscustomobject]@{
            Time = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
            Id = $entry.Id
            Action = $entry.Decision
            Source = $entry.Source
            Path = $path
            QuarantinePath = ''
            Category = $entry.Category
            Reason = $entry.Reason
            BeforeBytes = [int64]$entry.SizeBytes
            FreedBytes = [int64]0
            RemainingBytes = [int64]0
            Files = [int64]$entry.FileCount
            Status = ''
            Note = ''
        }
        try {
            if (Test-CleanupProtectedPath -Path $path -Policy $plan.Policy -ExtraPreserveNames @($plan.ExtraPreserveNames)) {
                $row.Status = 'Skipped-Protected'
                $row.Note = 'Protected path guard'
                $rows.Add($row)
                continue
            }
            if (-not $path.StartsWith($targetRoot.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) {
                $row.Status = 'Refused'
                $row.Note = 'Path is outside plan target root'
                $rows.Add($row)
                continue
            }
            if (-not (Test-Path -LiteralPath $path)) {
                $row.Status = 'Missing'
                $row.Note = 'Path no longer exists'
                $rows.Add($row)
                continue
            }
            if ($entry.Decision -eq 'delete') {
                if ($entry.Source -ne 'cache-rule' -or -not $entry.CanDelete) {
                    $row.Status = 'Refused'
                    $row.Note = 'Only allowlisted cache-rule entries may be permanently deleted'
                    $rows.Add($row)
                    continue
                }
                if ($entry.RequiresAdmin -and -not $isAdmin) {
                    $row.Status = 'Skipped-NeedsAdmin'
                    $row.Note = 'Requires an elevated PowerShell'
                    $rows.Add($row)
                    continue
                }
                $before = Get-CleanupTreeStats -Path $path
                $row.BeforeBytes = $before.Bytes
                $row.Files = $before.Files
                Remove-CleanupTreeBestEffort -Path $path
                $after = Get-CleanupTreeStats -Path $path
                $row.RemainingBytes = $after.Bytes
                $row.FreedBytes = [int64]($before.Bytes - $after.Bytes)
                if (-not $after.Exists) {
                    $row.Status = 'Removed'
                } elseif ($row.FreedBytes -gt 0) {
                    $row.Status = 'Partial'
                    $row.Note = 'Some files were locked or access was denied'
                } else {
                    $row.Status = 'Blocked'
                    $row.Note = 'No files could be removed (locked or access denied)'
                }
            } elseif ($entry.Decision -eq 'quarantine') {
                $move = Move-CleanupTreeToQuarantine -Source $path -QuarantineRoot $QuarantineRoot -TargetRoot $targetRoot
                $row.Status = $move.Status
                $row.QuarantinePath = $move.QuarantinePath
                $row.BeforeBytes = $move.BeforeBytes
                $row.FreedBytes = $move.FreedBytes
                $row.RemainingBytes = $move.RemainingBytes
                $row.Files = $move.Files
                $row.Note = $move.Note
            } else {
                $row.Status = 'Skipped'
            }
        } catch {
            $row.Status = 'Error'
            $row.Note = $_.Exception.Message
        }
        $rows.Add($row)
        Write-Host ("{0}: {1} ({2} freed)" -f $row.Status, $row.Path, (Get-CleanupFormatBytes $row.FreedBytes))
    }

    $rows | Export-Csv -LiteralPath (Join-Path $RunDir 'execution-log.csv') -NoTypeInformation -Encoding UTF8
    $summary = [pscustomobject]@{
        SchemaVersion = 1
        StartedAt = $startTime
        FinishedAt = (Get-Date).ToString('o')
        IsAdministrator = $isAdmin
        QuarantineRoot = if ($QuarantineRoot) { ConvertTo-CleanupPath $QuarantineRoot } else { $null }
        Actions = $rows.Count
        Moved = @($rows | Where-Object Status -eq 'Moved').Count
        Removed = @($rows | Where-Object Status -eq 'Removed').Count
        Partial = @($rows | Where-Object Status -eq 'Partial').Count
        NeedsAdmin = @($rows | Where-Object Status -in @('Skipped-NeedsAdmin', 'Blocked-Admin')).Count
        Errors = @($rows | Where-Object Status -in @('Error', 'Refused', 'Failed')).Count
        FreedBytes = [int64](($rows | Measure-Object FreedBytes -Sum).Sum)
        Files = [int64](($rows | Measure-Object Files -Sum).Sum)
    }
    $summary | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $RunDir 'execution-summary.json') -Encoding UTF8
    $summary | Format-List
    return $summary
}

function Invoke-CleanupVerification {
    param(
        [Parameter(Mandatory = $true)][string]$RunDir,
        [switch]$Rescan
    )
    $plan = Read-CleanupPlan -RunDir $RunDir
    $targetRoot = ConvertTo-CleanupPath $plan.TargetRoot
    $before = $plan.BeforeSpace
    $after = Get-CleanupDriveSpace -Root $targetRoot
    $execLog = @(Get-CleanupExecutionLog -RunDir $RunDir)
    $execSummaryPath = Join-Path $RunDir 'execution-summary.json'
    $execSummary = $null
    if (Test-Path -LiteralPath $execSummaryPath) { $execSummary = Get-Content -LiteralPath $execSummaryPath -Raw -Encoding UTF8 | ConvertFrom-Json }

    $protectedChecks = New-Object System.Collections.Generic.List[object]
    foreach ($p in @($plan.ProtectedState)) {
        $exists = Test-Path -LiteralPath $p.Path
        $isReparse = [bool]$p.IsReparsePoint
        $afterBytes = [int64]0
        $afterFiles = [int64]0
        $targetExists = $null
        if ($exists -and $isReparse) {
            $item = Get-Item -LiteralPath $p.Path -Force -ErrorAction SilentlyContinue
            $target = if ($item -and $item.PSObject.Properties['Target']) { @($item.Target) -join '; ' } else { $p.LinkTarget }
            if ($target) { $targetExists = Test-Path -LiteralPath $target }
        } elseif ($exists) {
            $st = Get-CleanupTreeStats -Path $p.Path
            $afterBytes = $st.Bytes
            $afterFiles = $st.Files
        }
        $protectedChecks.Add([pscustomobject]@{
            Path = $p.Path
            Exists = $exists
            IsReparsePoint = $isReparse
            LinkTarget = $p.LinkTarget
            TargetExists = $targetExists
            BeforeBytes = [int64]$p.Bytes
            AfterBytes = $afterBytes
            DeltaBytes = [int64]($afterBytes - [int64]$p.Bytes)
            BeforeFiles = [int64]$p.Files
            AfterFiles = $afterFiles
        })
    }

    $afterRows = $null
    if ($Rescan) {
        $afterCsv = Join-Path $RunDir 'c-tree-after.csv'
        $afterRows = Invoke-CleanupDirectoryScan -Root $targetRoot -OutCsv $afterCsv -MinBytes 0
    }
    $verification = [pscustomobject]@{
        SchemaVersion = 1
        Time = (Get-Date).ToString('o')
        RunId = $plan.RunId
        TargetRoot = $targetRoot
        BeforeFreeBytes = [int64]$before.FreeBytes
        AfterFreeBytes = [int64]$after.FreeBytes
        FreeIncreaseBytes = [int64]($after.FreeBytes - [int64]$before.FreeBytes)
        BeforeUsedBytes = [int64]$before.UsedBytes
        AfterUsedBytes = [int64]$after.UsedBytes
        ExecutionFreedBytes = if ($execSummary) { [int64]$execSummary.FreedBytes } else { [int64](($execLog | Measure-Object FreedBytes -Sum).Sum) }
        Actions = @($execLog).Count
        Moved = @($execLog | Where-Object Status -eq 'Moved').Count
        Removed = @($execLog | Where-Object Status -eq 'Removed').Count
        Partial = @($execLog | Where-Object Status -eq 'Partial').Count
        NeedsAdmin = @($execLog | Where-Object Status -in @('Skipped-NeedsAdmin', 'Blocked-Admin')).Count
        Protected = $protectedChecks.ToArray()
        Rescanned = [bool]$Rescan
    }
    $verification | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $RunDir 'verification.json') -Encoding UTF8
    Write-CleanupReport -RunDir $RunDir -Verification $verification
    return $verification
}

function Write-CleanupReport {
    param(
        [Parameter(Mandatory = $true)][string]$RunDir,
        [Parameter(Mandatory = $true)]$Verification
    )
    $plan = Read-CleanupPlan -RunDir $RunDir
    $execLog = @(Get-CleanupExecutionLog -RunDir $RunDir)
    $beforeRows = @()
    $beforeCsv = Join-Path $RunDir 'c-tree-before.csv'
    if (Test-Path -LiteralPath $beforeCsv) { $beforeRows = @(Import-Csv -LiteralPath $beforeCsv -Encoding UTF8) }
    $afterRows = @()
    $afterCsv = Join-Path $RunDir 'c-tree-after.csv'
    if (Test-Path -LiteralPath $afterCsv) { $afterRows = @(Import-Csv -LiteralPath $afterCsv -Encoding UTF8) }

    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('# C drive safe cleanup report')
    $lines.Add('')
    $lines.Add("- Run: ``$($plan.RunId)``")
    $lines.Add("- Target: ``$($plan.TargetRoot)``")
    $lines.Add("- Verified: $($Verification.Time)")
    $lines.Add('')
    $lines.Add('## Summary')
    $lines.Add('')
    $lines.Add('| Metric | Before | After | Change |')
    $lines.Add('|---|---:|---:|---:|')
    $lines.Add(('| Free space | {0} | {1} | +{2} |' -f (Get-CleanupFormatBytes $Verification.BeforeFreeBytes), (Get-CleanupFormatBytes $Verification.AfterFreeBytes), (Get-CleanupFormatBytes $Verification.FreeIncreaseBytes)))
    $lines.Add(('| Used space | {0} | {1} | -{2} |' -f (Get-CleanupFormatBytes $Verification.BeforeUsedBytes), (Get-CleanupFormatBytes $Verification.AfterUsedBytes), (Get-CleanupFormatBytes ($Verification.BeforeUsedBytes - $Verification.AfterUsedBytes))))
    $lines.Add('')
    $lines.Add(('- Logged execution freed: **{0}** across {1} actions. Moved: {2}; removed: {3}; partial: {4}; needs admin: {5}.' -f (Get-CleanupFormatBytes $Verification.ExecutionFreedBytes), $Verification.Actions, $Verification.Moved, $Verification.Removed, $Verification.Partial, $Verification.NeedsAdmin))
    $lines.Add('')
    $lines.Add('## Execution actions')
    $lines.Add('')
    $lines.Add('| Status | Action | Freed | Path | Quarantine path / note |')
    $lines.Add('|---|---|---:|---|---|')
    foreach ($r in @($execLog | Sort-Object @{ Expression = { [int64]$_.FreedBytes }; Descending = $true })) {
        $extra = if ($r.QuarantinePath) { $r.QuarantinePath } else { $r.Note }
        $lines.Add(('| {0} | {1} | {2} | {3} | {4} |' -f $r.Status, $r.Action, (Get-CleanupFormatBytes ([int64]$r.FreedBytes)), $r.Path, $extra))
    }
    $lines.Add('')
    $lines.Add('## Protected paths')
    $lines.Add('')
    $lines.Add('| Path | Exists | Before | After | Delta | Notes |')
    $lines.Add('|---|---|---:|---:|---:|---|')
    foreach ($p in @($Verification.Protected)) {
        $notes = if ($p.IsReparsePoint) { 'junction/reparse; target exists=' + $p.TargetExists + '; ' + $p.LinkTarget } else { '' }
        $lines.Add(('| {0} | {1} | {2} | {3} | {4} | {5} |' -f $p.Path, $p.Exists, (Get-CleanupFormatBytes ([int64]$p.BeforeBytes)), (Get-CleanupFormatBytes ([int64]$p.AfterBytes)), (Get-CleanupFormatBytes ([int64]$p.DeltaBytes)), $notes))
    }
    $lines.Add('')
    if ($beforeRows.Count -gt 0) {
        $lines.Add('## Top-level directory sizes')
        $lines.Add('')
        $lines.Add('| Path | Before | After |')
        $lines.Add('|---|---:|---:|')
        $afterMap = @{}
        foreach ($r in $afterRows) { $afterMap[$r.Path] = [int64]$r.Bytes }
        $topBefore = @($beforeRows | Where-Object Depth -eq 1 | Sort-Object @{ Expression = { [int64]$_.Bytes }; Descending = $true })
        foreach ($r in $topBefore) {
            $afterText = if ($afterMap.ContainsKey($r.Path)) { Get-CleanupFormatBytes ([int64]$afterMap[$r.Path]) } else { 'n/a' }
            $lines.Add(('| {0} | {1} | {2} |' -f $r.Path, (Get-CleanupFormatBytes ([int64]$r.Bytes)), $afterText))
        }
        $lines.Add('')
    }
    $lines.Add('## Next steps')
    $lines.Add('')
    $lines.Add('- Review `plan.csv`, `execution-log.csv`, and `verification.json`.')
    $lines.Add('- Keep the quarantine folder until the user confirms that no old application or setting is still needed.')
    $lines.Add('- If actions report `Skipped-NeedsAdmin`, rerun only those allowlisted cache rules from an elevated PowerShell; do not elevate without the user''s approval policy allowing it.')
    $lines.Add('')
    $lines.Add('## Artifacts')
    $lines.Add('')
    $lines.Add('- `c-tree-before.csv` (when present) and `c-tree-after.csv` (when rescan was requested)')
    $lines.Add('- `plan.json`, `plan.csv`, `execution-log.csv`, `execution-summary.json`, `verification.json`')
    $lines.Add('')
    $reportPath = Join-Path $RunDir 'cleanup-report.md'
    $lines | Set-Content -LiteralPath $reportPath -Encoding UTF8
    return $reportPath
}

Export-ModuleMember -Function *
