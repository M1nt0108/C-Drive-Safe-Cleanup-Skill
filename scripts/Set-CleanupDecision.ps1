[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$RunDir,
    [Parameter(Mandatory = $true)][string]$Path,
    [Parameter(Mandatory = $true)][ValidateSet('review', 'quarantine', 'delete', 'skip')][string]$Decision,
    [string]$Reason,
    [string]$Category = 'Manual quarantine'
)

Set-StrictMode -Version 1.0
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot 'CleanupCore.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'CleanupPlanner.psm1') -Force

$entry = Set-CleanupPlanDecision -RunDir $RunDir -Path $Path -Decision $Decision -Reason $Reason -Category $Category
$entry | Select-Object Id, Path, Source, Action, Decision, Category, SizeBytes, Reason, BlockedReason | Format-List
$plan = Read-CleanupPlan -RunDir $RunDir
$plan.Summary | Format-List
Write-Host 'Plan updated. Run Invoke-CDriveCleanup.ps1 -Stage Execute only after the user authorizes the reviewed plan.'
