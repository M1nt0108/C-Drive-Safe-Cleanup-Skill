$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 1.0

$repoRoot = Split-Path -Parent $PSScriptRoot
$scriptDir = Join-Path $repoRoot 'scripts'
Import-Module (Join-Path $scriptDir 'CleanupCore.psm1') -Force
Import-Module (Join-Path $scriptDir 'CleanupPlanner.psm1') -Force
Import-Module (Join-Path $scriptDir 'CleanupExecutor.psm1') -Force

$script:passed = 0
$script:failed = 0

function Assert-True {
    param([bool]$Condition, [string]$Name)
    if ($Condition) { $script:passed++; Write-Host ("PASS  {0}" -f $Name) }
    else { $script:failed++; Write-Host ("FAIL  {0}" -f $Name) -ForegroundColor Red }
}

function Assert-Equal {
    param($Actual, $Expected, [string]$Name)
    $ok = ($Actual -eq $Expected)
    if ($ok) { $script:passed++; Write-Host ("PASS  {0}" -f $Name) }
    else {
        $script:failed++
        Write-Host ("FAIL  {0} (expected '{1}', got '{2}')" -f $Name, $Expected, $Actual) -ForegroundColor Red
    }
}

function New-TestFile {
    param([string]$Path, [int]$Length = 4096, [int]$AgeDays = 0)
    $parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
    [IO.File]::WriteAllText($Path, ('x' * $Length))
    if ($AgeDays -gt 0) { (Get-Item -LiteralPath $Path).LastWriteTimeUtc = (Get-Date).ToUniversalTime().AddDays(-$AgeDays) }
}

function Set-TestAge {
    param([string]$Path, [int]$AgeDays)
    (Get-Item -LiteralPath $Path -Force).LastWriteTimeUtc = (Get-Date).ToUniversalTime().AddDays(-$AgeDays)
}

$sandbox = Join-Path $repoRoot ('.test-sandbox-' + [guid]::NewGuid().ToString('N'))
try {
    New-Item -ItemType Directory -Path $sandbox -Force | Out-Null
    $target = Join-Path $sandbox 'target'
    $quarantine = Join-Path $sandbox 'quarantine'
    $runDir = Join-Path $sandbox 'run'
    New-Item -ItemType Directory -Path $target, $runDir -Force | Out-Null

    $policy = Get-CleanupPolicy
    $policy.orphanMinSizeMB = 0

    # Policy and guard tests
    Assert-True (Test-CleanupProtectedPath -Path 'C:\Users\demo\AppData\Roaming\Tencent\files' -Policy $policy) 'protects Tencent paths'
    Assert-True (Test-CleanupProtectedPath -Path 'C:\Users\demo\Documents\WeChat Files\wxid' -Policy $policy) 'protects WeChat Files paths'
    Assert-True (Test-CleanupProtectedPath -Path 'C:\Users\demo\AppData\Roaming\QQ\x' -Policy $policy) 'protects QQ paths'
    Assert-True (Test-CleanupProtectedPath -Path 'C:\Users\demo\AppData\Local\Steam\data' -Policy $policy -ExtraPreserveNames @('Steam')) 'supports extra protected names'
    Assert-True (-not (Test-CleanupProtectedPath -Path 'C:\Users\demo\AppData\Local\uv\cache' -Policy $policy)) 'does not over-protect ordinary cache paths'
    Assert-True (Test-CleanupNeverTouchPath -Path 'C:\Windows\System32\drivers\file' -Policy $policy) 'refuses Windows system paths'
    Assert-True (Test-CleanupNeverTouchPath -Path 'C:\Program Files\Common Files\Vendor\file' -Policy $policy) 'refuses shared Common Files'
    Assert-True (Test-CleanupPersonalPath -Path (Join-Path $env:USERPROFILE 'Documents\private.txt') -Policy $policy) 'refuses personal document paths for manual quarantine'

    # Build a synthetic filesystem tree
    $uvCache = Join-Path $target 'AppData\Local\uv\cache'
    $guardCache = Join-Path $target 'AppData\Local\Guard\cache'
    $protectedCache = Join-Path $target 'AppData\Local\Tencent\cache'
    $adminCache = Join-Path $target 'AppData\Local\AdminOnly\cache'
    $keepMe = Join-Path $target 'AppData\Local\KeepMe'
    $oldApp = Join-Path $target 'Program Files\OldApp'
    $installedApp = Join-Path $target 'Program Files\InstalledApp'
    $runningApp = Join-Path $target 'Program Files\RunningApp'
    $razerData = Join-Path $target 'ProgramData\Razer'
    New-TestFile -Path (Join-Path $uvCache 'pkg.bin') -Length 4096
    New-TestFile -Path (Join-Path $guardCache 'pkg.bin') -Length 2048
    New-TestFile -Path (Join-Path $protectedCache 'pkg.bin') -Length 1024
    New-TestFile -Path (Join-Path $adminCache 'pkg.bin') -Length 1024
    New-TestFile -Path (Join-Path $keepMe 'data.bin') -Length 1024 -AgeDays 400
    New-TestFile -Path (Join-Path $oldApp 'old.exe') -Length 8192 -AgeDays 400
    New-TestFile -Path (Join-Path $installedApp 'app.exe') -Length 4096 -AgeDays 400
    New-TestFile -Path (Join-Path $runningApp 'app.exe') -Length 4096 -AgeDays 400
    New-TestFile -Path (Join-Path $razerData 'old.bin') -Length 2048 -AgeDays 400
    New-Item -ItemType Directory -Path (Join-Path $target 'AppData\Roaming') -Force | Out-Null
    foreach ($dir in @($uvCache, $guardCache, $protectedCache, $adminCache, $keepMe, $oldApp, $installedApp, $runningApp, $razerData)) {
        Set-TestAge -Path $dir -AgeDays 400
    }
    Set-TestAge -Path (Join-Path $target 'AppData\Local\uv') -AgeDays 400

    $scanCsv = Join-Path $runDir 'c-tree-before.csv'
    $rows = @(Invoke-CleanupDirectoryScan -Root $target -OutCsv $scanCsv -MinBytes 0)
    $index = Get-CleanupScanIndex -Rows $rows
    Assert-True ($rows.Count -gt 10) 'directory scanner returns rows'
    Assert-True ((Get-CleanupTreeStats -Path $uvCache).Files -eq 1) 'tree measurement finds files'
    Assert-True ((Get-CleanupTreeStats -Path $uvCache).Bytes -eq 4096) 'tree measurement sums bytes without double counting'

    $rules = @(
        [pscustomobject]@{ id = 'test-uv'; path = $uvCache; category = 'Package manager cache'; reason = 'test uv'; guardProcesses = @() },
        [pscustomobject]@{ id = 'test-guard'; path = $guardCache; category = 'Application cache'; reason = 'test guard'; guardProcesses = @('RunningApp') },
        [pscustomobject]@{ id = 'test-protected'; path = $protectedCache; category = 'Application cache'; reason = 'test protected'; guardProcesses = @() },
        [pscustomobject]@{ id = 'test-admin'; path = $adminCache; category = 'Application cache'; reason = 'test admin'; guardProcesses = @(); requiresAdmin = $true }
    )
    $cacheEntries = @(Get-CleanupCachePlanEntries -Rules $rules -Policy $policy -ExtraPreserveNames @('KeepMe') -RunningProcessNames @('runningapp') -ScanIndex $index -IsAdministrator $false)
    Assert-Equal @($cacheEntries | Where-Object RuleId -eq 'test-uv')[0].Decision 'delete' 'allowlisted cache is planned for deletion'
    Assert-Equal @($cacheEntries | Where-Object RuleId -eq 'test-guard')[0].Decision 'skip' 'running-process guard skips cache'
    Assert-True (@($cacheEntries | Where-Object RuleId -eq 'test-guard')[0].BlockedReason -like 'process-running:*') 'process guard records a reason'
    Assert-Equal @($cacheEntries | Where-Object RuleId -eq 'test-protected')[0].Decision 'skip' 'protected cache is skipped'
    Assert-Equal @($cacheEntries | Where-Object RuleId -eq 'test-admin')[0].BlockedReason 'requires-elevation' 'admin-only cache is marked pending elevation'

    $fakeApps = @([pscustomobject]@{ DisplayName = 'InstalledApp'; Publisher = 'Test Publisher'; InstallLocation = ''; UninstallString = ''; DisplayIcon = ''; RegistryKey = 'HKCU:\Test\InstalledApp' })
    $fakeProcesses = @([pscustomobject]@{ Name = 'RunningApp.exe'; ExecutablePath = (Join-Path $runningApp 'app.exe'); CommandLine = '' })
    $candidateRoots = @((Join-Path $target 'Program Files'), (Join-Path $target 'ProgramData'), (Join-Path $target 'AppData\Local'), (Join-Path $target 'AppData\Roaming'))
    $orphans = @(Get-CleanupOrphanCandidates -ScanRows $rows -Policy $policy -ExtraPreserveNames @('KeepMe') -InstalledApps $fakeApps -Processes $fakeProcesses -Services @() -StartupEntries @() -Shortcuts @() -CachePlanEntries $cacheEntries -CandidateRoots $candidateRoots)
    $orphanPaths = @($orphans | ForEach-Object { $_.Path })
    Assert-True ($orphanPaths -contains $oldApp) 'unmatched stale program directory becomes a review candidate'
    Assert-True ($orphanPaths -contains $razerData) 'unmatched stale data directory becomes a review candidate'
    Assert-True (-not ($orphanPaths -contains $installedApp)) 'installed app name is not flagged'
    Assert-True (-not ($orphanPaths -contains $runningApp)) 'process-referenced app is not flagged'
    Assert-True (-not ($orphanPaths -contains $keepMe)) 'extra protected name is not flagged'
    Assert-True (-not ($orphanPaths -contains (Join-Path $target 'AppData\Local\uv'))) 'ancestor of an allowlisted cache rule is not flagged'
    Assert-True (@($orphans | Where-Object { $_.Decision -ne 'review' }).Count -eq 0) 'all orphan candidates default to review, never auto-approved'

    $before = Get-CleanupDriveSpace -Root $target
    $protectedState = @([pscustomobject]@{
        Path = $keepMe; Exists = $true; IsReparsePoint = $false; LinkTarget = $null; TargetExists = $null;
        Bytes = [int64]1024; Files = [int64]1; LastWriteUtc = (Get-Item -LiteralPath $keepMe).LastWriteTimeUtc.ToString('o')
    })
    $plan = New-CleanupPlan -RunId 'test-run' -TargetRoot $target -Policy $policy -ExtraPreserveNames @('KeepMe') -CacheRules $rules -ScanRows $rows -InstalledApps $fakeApps -Processes $fakeProcesses -Services @() -StartupEntries @() -Shortcuts @() -IsAdministrator $false -BeforeSpace $before -ProtectedState $protectedState -CandidateRoots $candidateRoots
    Save-CleanupPlan -Plan $plan -RunDir $runDir
    Assert-True (Test-Path -LiteralPath (Join-Path $runDir 'plan.json')) 'plan.json is written'
    Assert-True (Test-Path -LiteralPath (Join-Path $runDir 'plan.csv')) 'plan.csv is written'
    Assert-True ($plan.Summary.OrphanCandidates -eq 2) 'plan contains two review-only orphan candidates'

    $entry = Set-CleanupPlanDecision -RunDir $runDir -Path $oldApp -Decision quarantine -Reason 'test verified old app'
    Assert-Equal $entry.Decision 'quarantine' 'reviewed orphan can be approved for quarantine'
    $refusedDelete = $false
    try { Set-CleanupPlanDecision -RunDir $runDir -Path $oldApp -Decision delete -Reason 'should fail' | Out-Null } catch { $refusedDelete = $true }
    Assert-True $refusedDelete 'non-cache-rule path cannot be permanently deleted'

    # Force the standard-user path even on CI runners, where the test process is elevated.
    $summary = Invoke-CleanupExecution -RunDir $runDir -QuarantineRoot $quarantine -AllowSameVolumeQuarantine -IsAdministrator $false
    $execRows = @(Get-CleanupExecutionLog -RunDir $runDir)
    Assert-True (-not (Test-Path -LiteralPath $uvCache)) 'allowlisted cache directory was removed'
    Assert-True (Test-Path -LiteralPath $guardCache) 'guarded cache directory was left in place'
    Assert-True (Test-Path -LiteralPath $protectedCache) 'protected cache directory was left in place'
    Assert-True (Test-Path -LiteralPath $adminCache) 'admin-only cache was not removed by a standard user'
    Assert-True (-not (Test-Path -LiteralPath $oldApp)) 'approved orphan was removed from its original location'
    $moved = @(Get-ChildItem -LiteralPath $quarantine -Recurse -Directory -Filter 'OldApp' -ErrorAction SilentlyContinue)
    Assert-True ($moved.Count -eq 1) 'approved orphan exists in quarantine'
    Assert-True (@($execRows | Where-Object { $_.Path -eq $uvCache -and $_.Status -eq 'Removed' }).Count -eq 1) 'execution log records cache removal'
    Assert-True (@($execRows | Where-Object { $_.Path -eq $oldApp -and $_.Status -eq 'Moved' }).Count -eq 1) 'execution log records quarantine move'
    Assert-True (@($execRows | Where-Object { $_.Path -eq $adminCache -and $_.Status -eq 'Skipped-NeedsAdmin' }).Count -eq 1) 'execution log records pending elevation'
    Assert-True ($summary.FreedBytes -gt 0) 'execution summary reports freed bytes'

    $verification = Invoke-CleanupVerification -RunDir $runDir -Rescan
    Assert-True (Test-Path -LiteralPath (Join-Path $runDir 'verification.json')) 'verification.json is written'
    Assert-True (Test-Path -LiteralPath (Join-Path $runDir 'cleanup-report.md')) 'cleanup-report.md is written'
    Assert-True (@($verification.Protected | Where-Object { -not $_.Exists }).Count -eq 0) 'protected paths still exist after execution'
    $report = Get-Content -LiteralPath (Join-Path $runDir 'cleanup-report.md') -Raw -Encoding UTF8
    Assert-True ($report -match 'Protected paths') 'report contains a protected paths section'
    Assert-True ($report -match 'OldApp') 'report lists quarantined actions'
}
finally {
    if (Test-Path -LiteralPath $sandbox) { Remove-Item -LiteralPath $sandbox -Recurse -Force -ErrorAction SilentlyContinue }
}

# Repository and documentation hygiene tests
$skillPath = Join-Path $repoRoot 'SKILL.md'
Assert-True (Test-Path -LiteralPath $skillPath) 'SKILL.md exists'
$skillText = Get-Content -LiteralPath $skillPath -Raw -Encoding UTF8
Assert-True ($skillText -match '(?m)^---\s*\r?\nname: c-drive-safe-cleanup\s*\r?\n') 'SKILL.md frontmatter has valid skill name'
Assert-True ($skillText -match '(?m)^description: .+$') 'SKILL.md frontmatter has a description'
Assert-True ($skillText -match '(?m)^license: MIT\s*$') 'SKILL.md frontmatter has a license'
Assert-True ($skillText -match '(?m)^compatibility: .+$') 'SKILL.md frontmatter has a compatibility note'
$versionText = (Get-Content -LiteralPath (Join-Path $repoRoot 'VERSION') -Raw -Encoding UTF8).Trim()
Assert-True ($skillText -match ('(?m)^\s+version: "' + [regex]::Escape($versionText) + '"\s*$')) 'SKILL.md metadata matches VERSION'
Assert-True ($versionText -match '^\d+\.\d+\.\d+$') 'VERSION uses semantic versioning'

$requiredFiles = @(
    'README.md', 'README.zh-CN.md', 'LICENSE', 'VERSION', 'CHANGELOG.md', 'SECURITY.md', 'CONTRIBUTING.md',
    'CODE_OF_CONDUCT.md', '.gitignore', '.gitattributes', '.editorconfig',
    '.github\workflows\ci.yml', '.github\PULL_REQUEST_TEMPLATE.md',
    '.github\ISSUE_TEMPLATE\bug_report.yml', '.github\ISSUE_TEMPLATE\feature_request.yml',
    'config\default-policy.json', 'config\cache-rules.json',
    'references\safety-model.md', 'references\cleanup-catalog.md', 'references\architecture.md',
    'references\output-schema.md', 'references\troubleshooting.md',
    'examples\plan-review-checklist.md', 'examples\sample-report.md', 'examples\sample-agent-prompt.md',
    'evals\trigger-cases.json'
)
$missing = @($requiredFiles | Where-Object { -not (Test-Path -LiteralPath (Join-Path $repoRoot $_)) })
Assert-True ($missing.Count -eq 0) ('required repository files exist' + $(if ($missing.Count -gt 0) { ': missing ' + ($missing -join ', ') } else { '' }))

foreach ($jsonFile in @('config\default-policy.json', 'config\cache-rules.json', 'evals\trigger-cases.json')) {
    $valid = $true
    try { Get-Content -LiteralPath (Join-Path $repoRoot $jsonFile) -Raw -Encoding UTF8 | ConvertFrom-Json | Out-Null } catch { $valid = $false }
    Assert-True $valid ("valid JSON: $jsonFile")
}

$rulesForTest = Get-CleanupCacheRules
Assert-Equal @($rulesForTest | Group-Object id | Where-Object Count -gt 1).Count 0 'cache rule ids are unique'
$ruleProtected = 0
foreach ($rule in $rulesForTest) {
    foreach ($rulePath in @(Resolve-CleanupRulePaths -Template ([string]$rule.path))) {
        if (Test-CleanupProtectedPath -Path $rulePath -Policy (Get-CleanupPolicy)) { $ruleProtected++ }
    }
}
Assert-Equal $ruleProtected 0 'no cache rule targets a protected QQ/WeChat/Tencent path'

$allRepoFiles = @(Get-ChildItem -LiteralPath $repoRoot -Recurse -File -Force -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -notmatch '\\\.git\\' -and $_.FullName -notmatch '\\\.test-sandbox-' -and $_.FullName -notmatch '\\\.test-debug-' })
$markerHits = @()
foreach ($f in $allRepoFiles) {
    if ($f.Length -gt 2MB) { continue }
    $text = Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
    $personalMarkers = @(('AL' + 'BEIT'), ('LAPTOP-' + '1FLE56O9'), ('liu147' + 'lol'), ('@' + 'gmail.com'))
    $tokenMarkers = @(('gh' + 'p_'), ('gh' + 'o_'), ('github_' + 'pat_'))
    $markerPattern = '(?i)' + ((@($personalMarkers) + @($tokenMarkers | ForEach-Object { [regex]::Escape($_) })) -join '|')
    if ($text -match $markerPattern) {
        $markerHits += $f.FullName
    }
}
Assert-True ($markerHits.Count -eq 0) ('repository contains no personal/local markers or tokens' + $(if ($markerHits.Count -gt 0) { ': ' + ($markerHits -join ', ') } else { '' }))

$badLinks = @()
foreach ($md in @($allRepoFiles | Where-Object Extension -eq '.md')) {
    $text = Get-Content -LiteralPath $md.FullName -Raw -Encoding UTF8
    foreach ($m in [regex]::Matches($text, '\]\(([^)\s]+)\)')) {
        $target = $m.Groups[1].Value
        if ($target -match '^(https?:|mailto:|#)') { continue }
        $target = ($target -replace '#.*$', '')
        if (-not $target) { continue }
        $resolved = [IO.Path]::GetFullPath((Join-Path $md.DirectoryName $target))
        if (-not (Test-Path -LiteralPath $resolved)) { $badLinks += ($md.Name + ' -> ' + $target) }
    }
}
Assert-True ($badLinks.Count -eq 0) ('relative Markdown links resolve' + $(if ($badLinks.Count -gt 0) { ': ' + ($badLinks -join '; ') } else { '' }))

foreach ($scriptFile in @(Get-ChildItem -LiteralPath (Join-Path $repoRoot 'scripts'), (Join-Path $repoRoot 'tests') -File | Where-Object { $_.Extension -in '.ps1', '.psm1' })) {
    $tokens = $null
    $errors = $null
    [System.Management.Automation.Language.Parser]::ParseFile($scriptFile.FullName, [ref]$tokens, [ref]$errors) | Out-Null
    Assert-Equal $errors.Count 0 ("PowerShell parses cleanly: " + $scriptFile.Name)
}

Write-Host ''
Write-Host ("Tests passed: {0}; failed: {1}" -f $script:passed, $script:failed)
if ($script:failed -gt 0) { exit 1 }
exit 0
