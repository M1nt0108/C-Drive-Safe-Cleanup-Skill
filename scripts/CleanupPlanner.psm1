Set-StrictMode -Version 1.0

function Get-CleanupCacheRules {
    param([string]$RulesPath)
    if (-not $RulesPath) { $RulesPath = Join-Path (Get-CleanupModuleRoot) 'config\cache-rules.json' }
    $data = Get-Content -LiteralPath $RulesPath -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
    return @($data.rules)
}

function Resolve-CleanupRulePaths {
    param([Parameter(Mandatory = $true)][string]$Template)
    $expanded = Expand-CleanupEnvironmentPath $Template
    if ($expanded -match '[\*\?]') {
        return @(Get-ChildItem -Path $expanded -Directory -Force -ErrorAction SilentlyContinue |
            ForEach-Object { ConvertTo-CleanupPath $_.FullName })
    }
    if (Test-Path -LiteralPath $expanded -PathType Container) {
        return @(ConvertTo-CleanupPath $expanded)
    }
    return @()
}

function Get-CleanupNameKey {
    param([string]$Text)
    if (-not $Text) { return '' }
    return ([regex]::Replace($Text.ToLowerInvariant(), '[^a-z0-9]', ''))
}

function Get-CleanupRunningProcessNames {
    param([object[]]$Processes)
    $names = @()
    foreach ($p in @($Processes)) {
        if ($p -and $p.Name) { $names += (($p.Name -replace '\.exe$', '').ToLowerInvariant()) }
    }
    return @($names | Select-Object -Unique)
}

function Get-CleanupCachePlanEntries {
    param(
        [Parameter(Mandatory = $true)][object[]]$Rules,
        [Parameter(Mandatory = $true)]$Policy,
        [string[]]$ExtraPreserveNames,
        [string[]]$RunningProcessNames,
        [hashtable]$ScanIndex,
        [bool]$IsAdministrator = $false
    )
    $entries = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    $running = @{}
    foreach ($n in @($RunningProcessNames)) { if ($n) { $running[$n.ToLowerInvariant()] = $true } }

    foreach ($rule in @($Rules)) {
        foreach ($path in @(Resolve-CleanupRulePaths -Template ([string]$rule.path))) {
            if (-not $path) { continue }
            $norm = ConvertTo-CleanupPath $path
            if ($seen.ContainsKey($norm)) { continue }
            $seen[$norm] = $true

            $stats = $null
            if ($ScanIndex -and $ScanIndex.ContainsKey($norm)) { $stats = $ScanIndex[$norm] }
            if (-not $stats) { $stats = Get-CleanupTreeStats -Path $norm }
            $item = Get-Item -LiteralPath $norm -Force -ErrorAction SilentlyContinue
            $lastWrite = if ($item) { $item.LastWriteTimeUtc } elseif ($stats.PSObject.Properties['LastWriteUtc']) { [datetime]$stats.LastWriteUtc } else { [datetime]::MinValue }

            $decision = 'delete'
            $blockedReason = ''
            if (Test-CleanupProtectedPath -Path $norm -Policy $Policy -ExtraPreserveNames $ExtraPreserveNames) {
                $decision = 'skip'
                $blockedReason = 'protected-path'
            }
            $guards = @()
            if ($rule.PSObject.Properties['guardProcesses']) { $guards = @($rule.guardProcesses) }
            $activeGuard = @($guards | Where-Object { $running.ContainsKey(([string]$_).ToLowerInvariant()) })
            if (-not $blockedReason -and $activeGuard.Count -gt 0) {
                $decision = 'skip'
                $blockedReason = 'process-running: ' + ($activeGuard -join ', ')
            }
            $minAge = 0
            if ($rule.PSObject.Properties['minAgeDays']) { $minAge = [int]$rule.minAgeDays }
            if (-not $blockedReason -and $minAge -gt 0 -and $lastWrite -gt (Get-Date).ToUniversalTime().AddDays(-$minAge)) {
                $decision = 'skip'
                $blockedReason = "younger-than-min-age: $minAge days"
            }
            $requiresAdmin = $false
            if ($rule.PSObject.Properties['requiresAdmin']) { $requiresAdmin = [bool]$rule.requiresAdmin }
            if (-not $blockedReason -and $requiresAdmin -and -not $IsAdministrator) {
                $blockedReason = 'requires-elevation'
            }
            $entries.Add([pscustomobject]@{
                Id = ''
                Source = 'cache-rule'
                RuleId = [string]$rule.id
                Path = $norm
                Action = 'delete'
                Decision = $decision
                Category = [string]$rule.category
                Reason = [string]$rule.reason
                SizeBytes = [int64]$stats.Bytes
                FileCount = [int64]$stats.Files
                LastWriteUtc = if ($lastWrite -ne [datetime]::MinValue) { $lastWrite.ToString('o') } else { $null }
                RequiresAdmin = $requiresAdmin
                GuardProcesses = @($guards)
                BlockedReason = $blockedReason
                Evidence = @()
                CanDelete = $true
            })
        }
    }
    return $entries.ToArray()
}

function Get-CleanupOrphanCandidates {
    param(
        [Parameter(Mandatory = $true)][object[]]$ScanRows,
        [Parameter(Mandatory = $true)]$Policy,
        [string[]]$ExtraPreserveNames,
        [object[]]$InstalledApps,
        [object[]]$Processes,
        [object[]]$Services,
        [object[]]$StartupEntries,
        [object[]]$Shortcuts,
        [object[]]$CachePlanEntries,
        [string[]]$CandidateRoots
    )
    $userProfile = [Environment]::GetFolderPath('UserProfile')
    $localAppData = [Environment]::GetFolderPath('LocalApplicationData')
    $appData = [Environment]::GetFolderPath('ApplicationData')
    $programData = [Environment]::GetFolderPath('CommonApplicationData')
    $programFiles = [Environment]::GetFolderPath('ProgramFiles')
    $programFilesX86 = [Environment]::GetFolderPath('ProgramFilesX86')
    if ($CandidateRoots) {
        $roots = @($CandidateRoots | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | ForEach-Object { ConvertTo-CleanupPath $_ })
    } else {
        $roots = @(
            $programFiles, $programFilesX86, $programData,
            (Join-Path $localAppData 'Programs'), $localAppData, $appData
        ) | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | ForEach-Object { ConvertTo-CleanupPath $_ }
    }
    $rootSet = @{}
    foreach ($r in $roots) { $rootSet[$r] = $true }

    $neverAuto = @{}
    foreach ($n in @($Policy.neverAutoCandidateNames)) { $neverAuto[([string]$n).ToLowerInvariant()] = $true }

    $installedRefs = @()
    $installedKeys = @()
    $installedTokens = @{}
    foreach ($app in @($InstalledApps)) {
        foreach ($s in @($app.DisplayName, $app.Publisher, $app.InstallLocation, $app.UninstallString, $app.DisplayIcon)) {
            if ($s) { $installedRefs += [string]$s }
        }
        if ($app.InstallLocation) {
            $il = $null
            try { $il = ConvertTo-CleanupPath ([string]$app.InstallLocation).Trim('"') } catch { }
            if ($il) { $installedRefs += $il }
        }
        foreach ($s in @($app.DisplayName, $app.Publisher, $app.InstallLocation, $app.RegistryKey)) {
            $k = Get-CleanupNameKey ([string]$s)
            if ($k.Length -ge 4) { $installedKeys += $k }
            if ($s) {
                foreach ($m in [regex]::Matches(([string]$s).ToLowerInvariant(), '[a-z]{4,}')) {
                    $installedTokens[$m.Value] = $true
                }
            }
        }
    }
    $installedKeys = @($installedKeys | Select-Object -Unique)
    $installedPaths = @()
    foreach ($app in @($InstalledApps)) {
        if ($app.InstallLocation) {
            try { $installedPaths += ConvertTo-CleanupPath ([string]$app.InstallLocation).Trim('"') } catch { }
        }
    }
    $referencePaths = New-Object System.Collections.Generic.List[string]
    foreach ($p in @($Processes)) {
        if ($p.ExecutablePath) { $referencePaths.Add([string]$p.ExecutablePath) }
        if ($p.CommandLine) { $referencePaths.Add([string]$p.CommandLine) }
    }
    foreach ($s in @($Services)) { if ($s.PathName) { $referencePaths.Add([string]$s.PathName) } }
    foreach ($s in @($StartupEntries)) { if ($s.Value) { $referencePaths.Add([string]$s.Value) } }
    foreach ($s in @($Shortcuts)) {
        if ($s.TargetPath) { $referencePaths.Add([string]$s.TargetPath) }
        if ($s.Arguments) { $referencePaths.Add([string]$s.Arguments) }
    }
    if ($env:Path) { $referencePaths.Add([string]$env:Path) }

    $cachePaths = @($CachePlanEntries | ForEach-Object { ConvertTo-CleanupPath $_.Path })
    $minBytes = [int64]([double]$Policy.orphanMinSizeMB * 1MB)
    $minAgeDays = [int]$Policy.orphanMinAgeDays
    $cutoff = (Get-Date).ToUniversalTime().AddDays(-$minAgeDays)
    $candidates = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    foreach ($row in @($ScanRows)) {
        if ($row.Depth -lt 2 -or $row.ReparseSkipped) { continue }
        $parent = Split-Path -Path $row.Path -Parent
        if (-not $rootSet.ContainsKey($parent)) { continue }
        if ($rootSet.ContainsKey($row.Path)) { continue }
        if ($row.Bytes -lt $minBytes) { continue }
        if ($seen.ContainsKey($row.Path)) { continue }
        $seen[$row.Path] = $true
        $leaf = Split-Path -Path $row.Path -Leaf
        if ($leaf.StartsWith('.')) { continue }
        if ($neverAuto.ContainsKey($leaf.ToLowerInvariant())) { continue }
        if (Test-CleanupProtectedPath -Path $row.Path -Policy $Policy -ExtraPreserveNames $ExtraPreserveNames) { continue }
        $cacheRelated = $false
        foreach ($cp in $cachePaths) {
            if ($cp.Equals($row.Path, [StringComparison]::OrdinalIgnoreCase) -or $cp.StartsWith($row.Path + '\', [StringComparison]::OrdinalIgnoreCase)) { $cacheRelated = $true; break }
        }
        if ($cacheRelated) { continue }
        $last = [datetime]$row.LastWriteUtc
        if ($last -gt $cutoff) { continue }
        $key = Get-CleanupNameKey $leaf
        $installed = $false
        foreach ($ik in $installedKeys) {
            if ($key.Length -ge 4 -and ($key.Contains($ik) -or $ik.Contains($key))) { $installed = $true; break }
        }
        if (-not $installed) {
            foreach ($m in [regex]::Matches($leaf.ToLowerInvariant(), '[a-z]{4,}')) {
                if ($installedTokens.ContainsKey($m.Value)) { $installed = $true; break }
            }
        }
        if (-not $installed) {
            foreach ($ip in $installedPaths) {
                if ($row.Path.Equals($ip, [StringComparison]::OrdinalIgnoreCase) -or
                    $row.Path.StartsWith($ip + '\', [StringComparison]::OrdinalIgnoreCase) -or
                    $ip.StartsWith($row.Path + '\', [StringComparison]::OrdinalIgnoreCase)) { $installed = $true; break }
            }
        }
        if ($installed) { continue }
        $referenced = $false
        foreach ($ref in $referencePaths) {
            if ($ref.IndexOf($row.Path, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $referenced = $true; break }
        }
        if ($referenced) { continue }
        $age = [math]::Round(((Get-Date).ToUniversalTime() - $last).TotalDays, 1)
        $confidence = if ($age -ge 180) { 'high' } else { 'medium' }
        $candidates.Add([pscustomobject]@{
            Id = ''
            Source = 'orphan-candidate'
            RuleId = ''
            Path = $row.Path
            Action = 'quarantine'
            Decision = 'review'
            Category = 'Orphan candidate'
            Reason = "No installed-app, process, service, startup, shortcut, or PATH reference; last changed $age days ago"
            SizeBytes = [int64]$row.Bytes
            FileCount = [int64]$row.Files
            LastWriteUtc = $last.ToString('o')
            RequiresAdmin = $false
            GuardProcesses = @()
            BlockedReason = 'needs-review'
            Evidence = @("ageDays=$age", "confidence=$confidence", "parent=$parent")
            CanDelete = $false
        })
    }
    return $candidates.ToArray()
}

function Get-CleanupPlanSummary {
    param([Parameter(Mandatory = $true)]$Plan)
    $entries = @($Plan.entries)
    $cache = @($entries | Where-Object Source -eq 'cache-rule')
    $orphans = @($entries | Where-Object Source -eq 'orphan-candidate')
    $deleteEntries = @($entries | Where-Object Decision -eq 'delete')
    $quarantineEntries = @($entries | Where-Object Decision -eq 'quarantine')
    $reviewEntries = @($entries | Where-Object Decision -eq 'review')
    $skipEntries = @($entries | Where-Object Decision -eq 'skip')
    $pendingAdmin = @($deleteEntries | Where-Object { $_.RequiresAdmin -and $_.BlockedReason -eq 'requires-elevation' })
    return [pscustomobject]@{
        Entries = $entries.Count
        CacheEntries = $cache.Count
        OrphanCandidates = $orphans.Count
        DeleteEntries = $deleteEntries.Count
        DeleteBytes = [int64](($deleteEntries | Measure-Object SizeBytes -Sum).Sum)
        QuarantineEntries = $quarantineEntries.Count
        QuarantineBytes = [int64](($quarantineEntries | Measure-Object SizeBytes -Sum).Sum)
        ReviewEntries = $reviewEntries.Count
        ReviewBytes = [int64](($reviewEntries | Measure-Object SizeBytes -Sum).Sum)
        SkipEntries = $skipEntries.Count
        PendingAdminEntries = $pendingAdmin.Count
        PendingAdminBytes = [int64](($pendingAdmin | Measure-Object SizeBytes -Sum).Sum)
    }
}

function New-CleanupPlan {
    param(
        [Parameter(Mandatory = $true)][string]$RunId,
        [Parameter(Mandatory = $true)][string]$TargetRoot,
        [Parameter(Mandatory = $true)]$Policy,
        [string[]]$ExtraPreserveNames,
        [object[]]$CacheRules,
        [object[]]$ScanRows,
        [object[]]$InstalledApps,
        [object[]]$Processes,
        [object[]]$Services,
        [object[]]$StartupEntries,
        [object[]]$Shortcuts,
        [bool]$IsAdministrator = $false,
        $BeforeSpace,
        [object[]]$ProtectedState,
        [string[]]$CandidateRoots
    )
    $index = Get-CleanupScanIndex -Rows $ScanRows
    $running = Get-CleanupRunningProcessNames -Processes $Processes
    $cacheEntries = Get-CleanupCachePlanEntries -Rules $CacheRules -Policy $Policy -ExtraPreserveNames $ExtraPreserveNames -RunningProcessNames $running -ScanIndex $index -IsAdministrator $IsAdministrator
    $orphans = Get-CleanupOrphanCandidates -ScanRows $ScanRows -Policy $Policy -ExtraPreserveNames $ExtraPreserveNames -InstalledApps $InstalledApps -Processes $Processes -Services $Services -StartupEntries $StartupEntries -Shortcuts $Shortcuts -CachePlanEntries $cacheEntries -CandidateRoots $CandidateRoots

    $all = New-Object System.Collections.Generic.List[object]
    $n = 0
    foreach ($e in @($cacheEntries)) { $n++; $e.Id = ('cache-{0:d4}' -f $n); $all.Add($e) }
    $n = 0
    foreach ($e in @($orphans)) { $n++; $e.Id = ('orphan-{0:d4}' -f $n); $all.Add($e) }

    $plan = [pscustomobject]@{
        SchemaVersion = 1
        RunId = $RunId
        CreatedAt = (Get-Date).ToString('o')
        UpdatedAt = (Get-Date).ToString('o')
        TargetRoot = (ConvertTo-CleanupPath $TargetRoot)
        Policy = $Policy
        ExtraPreserveNames = @($ExtraPreserveNames)
        IsAdministratorAtPlan = $IsAdministrator
        BeforeSpace = $BeforeSpace
        ProtectedState = @($ProtectedState)
        Entries = $all.ToArray()
    }
    $plan | Add-Member -NotePropertyName Summary -NotePropertyValue (Get-CleanupPlanSummary -Plan $plan)
    return $plan
}

function Export-CleanupPlanCsv {
    param([Parameter(Mandatory = $true)]$Plan, [Parameter(Mandatory = $true)][string]$OutCsv)
    $rows = foreach ($e in @($Plan.entries)) {
        [pscustomobject]@{
            Id = $e.Id
            Source = $e.Source
            Path = $e.Path
            Action = $e.Action
            Decision = $e.Decision
            Category = $e.Category
            SizeBytes = $e.SizeBytes
            SizeGiB = [math]::Round(([int64]$e.SizeBytes / 1GB), 3)
            FileCount = $e.FileCount
            RequiresAdmin = $e.RequiresAdmin
            BlockedReason = $e.BlockedReason
            RuleId = $e.RuleId
            Reason = $e.Reason
            Evidence = (@($e.Evidence) -join '; ')
        }
    }
    $rows | Export-Csv -LiteralPath $OutCsv -NoTypeInformation -Encoding UTF8
}

function Save-CleanupPlan {
    param([Parameter(Mandatory = $true)]$Plan, [Parameter(Mandatory = $true)][string]$RunDir)
    $Plan.UpdatedAt = (Get-Date).ToString('o')
    $Plan.Summary = Get-CleanupPlanSummary -Plan $Plan
    $Plan | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath (Join-Path $RunDir 'plan.json') -Encoding UTF8
    Export-CleanupPlanCsv -Plan $Plan -OutCsv (Join-Path $RunDir 'plan.csv')
}

function Read-CleanupPlan {
    param([Parameter(Mandatory = $true)][string]$RunDir)
    $path = Join-Path $RunDir 'plan.json'
    if (-not (Test-Path -LiteralPath $path)) { throw "plan.json not found in $RunDir" }
    return (Get-Content -LiteralPath $path -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json)
}

function Set-CleanupPlanDecision {
    param(
        [Parameter(Mandatory = $true)][string]$RunDir,
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][ValidateSet('review','quarantine','delete','skip')][string]$Decision,
        [string]$Reason,
        [string]$Category = 'Manual quarantine'
    )
    $plan = Read-CleanupPlan -RunDir $RunDir
    $norm = ConvertTo-CleanupPath $Path
    if (Test-CleanupProtectedPath -Path $norm -Policy $plan.Policy -ExtraPreserveNames @($plan.ExtraPreserveNames)) {
        throw "Refusing protected path: $norm"
    }
    $entry = @($plan.entries | Where-Object { $_.Path.Equals($norm, [StringComparison]::OrdinalIgnoreCase) }) | Select-Object -First 1
    if ($entry) {
        if ($Decision -eq 'delete' -and $entry.Source -ne 'cache-rule') {
            throw 'Only cache-rule entries may be permanently deleted. Use quarantine for reviewed leftovers.'
        }
        $entry.Decision = $Decision
        if ($Reason) { $entry.Reason = $Reason }
        if ($Decision -eq 'skip') { $entry.BlockedReason = 'skipped-by-review' }
        elseif ($Decision -eq 'quarantine') { $entry.Action = 'quarantine'; $entry.BlockedReason = '' }
        elseif ($Decision -eq 'delete') { $entry.Action = 'delete'; $entry.BlockedReason = if ($entry.RequiresAdmin -and -not (Test-CleanupAdministrator)) { 'requires-elevation' } else { '' } }
        Save-CleanupPlan -Plan $plan -RunDir $RunDir
        return $entry
    }
    if ($Decision -eq 'delete') { throw 'New manual paths cannot use delete. Add them as quarantine and review them first.' }
    if ($Decision -eq 'review') { throw 'New manual paths must be explicitly quarantined or skipped.' }
    if (-not (Test-Path -LiteralPath $norm)) { throw "Path does not exist: $norm" }
    if (Test-CleanupNeverTouchPath -Path $norm -Policy $plan.Policy) { throw "Refusing system/never-touch path: $norm" }
    if (Test-CleanupPersonalPath -Path $norm -Policy $plan.Policy) { throw "Refusing personal-data path: $norm" }
    $root = ConvertTo-CleanupPath $plan.TargetRoot
    if (-not $norm.StartsWith($root.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) { throw "Path is outside target root $root" }
    $item = Get-Item -LiteralPath $norm -Force -ErrorAction Stop
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Refusing a reparse point for manual quarantine.' }
    $stats = Get-CleanupTreeStats -Path $norm
    $newEntry = [pscustomobject]@{
        Id = ('manual-{0:d4}' -f ((@($plan.entries | Where-Object Source -eq 'manual-review').Count) + 1))
        Source = 'manual-review'
        RuleId = ''
        Path = $norm
        Action = 'quarantine'
        Decision = $Decision
        Category = $Category
        Reason = if ($Reason) { $Reason } else { 'Reviewed manually' }
        SizeBytes = [int64]$stats.Bytes
        FileCount = [int64]$stats.Files
        LastWriteUtc = $item.LastWriteTimeUtc.ToString('o')
        RequiresAdmin = $false
        GuardProcesses = @()
        BlockedReason = if ($Decision -eq 'skip') { 'skipped-by-review' } else { '' }
        Evidence = @('manual-review')
        CanDelete = $false
    }
    $plan.entries = @($plan.entries) + $newEntry
    Save-CleanupPlan -Plan $plan -RunDir $RunDir
    return $newEntry
}

Export-ModuleMember -Function *
