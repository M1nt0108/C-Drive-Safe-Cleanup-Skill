Set-StrictMode -Version 1.0

$script:CleanupModuleRoot = Split-Path -Parent $PSScriptRoot

if (-not ('CDriveCleanup.TreeScanner' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.IO;

namespace CDriveCleanup {
    public sealed class TreeRow {
        public string Path;
        public long Bytes;
        public long Files;
        public int Errors;
        public int Depth;
        public bool ReparseSkipped;
        public DateTime LastWriteUtc;
    }

    public sealed class PathStat {
        public string Path;
        public long Bytes;
        public long Files;
        public int Errors;
        public bool Exists;
    }

    public static class TreeScanner {
        private sealed class Frame {
            public DirectoryInfo Dir;
            public string[] Entries;
            public int Index;
            public long Bytes;
            public long Files;
            public int Errors;
            public int Depth;
            public DateTime LastWriteUtc;
        }

        public static List<TreeRow> Scan(string root, long minBytes, int maxDepth) {
            var output = new List<TreeRow>();
            var rootDir = new DirectoryInfo(root);
            if (!rootDir.Exists) { return output; }
            var stack = new Stack<Frame>();
            stack.Push(MakeFrame(rootDir, 0));
            while (stack.Count > 0) {
                var frame = stack.Peek();
                if (frame.Index < frame.Entries.Length) {
                    var entry = frame.Entries[frame.Index++];
                    FileAttributes attrs;
                    try { attrs = File.GetAttributes(entry); }
                    catch { frame.Errors++; continue; }
                    if ((attrs & FileAttributes.Directory) != 0) {
                        if ((attrs & FileAttributes.ReparsePoint) != 0) {
                            if (frame.Depth + 1 <= maxDepth) {
                                output.Add(new TreeRow {
                                    Path = entry, Bytes = 0, Files = 0, Errors = 0,
                                    Depth = frame.Depth + 1, ReparseSkipped = true,
                                    LastWriteUtc = SafeLastWrite(entry)
                                });
                            }
                            continue;
                        }
                        if (frame.Depth + 1 <= maxDepth) {
                            stack.Push(MakeFrame(new DirectoryInfo(entry), frame.Depth + 1));
                        }
                        continue;
                    }
                    try {
                        frame.Bytes += new FileInfo(entry).Length;
                        frame.Files++;
                    } catch { frame.Errors++; }
                } else {
                    stack.Pop();
                    if (frame.Bytes >= minBytes || frame.Errors > 0) {
                        output.Add(new TreeRow {
                            Path = frame.Dir.FullName, Bytes = frame.Bytes, Files = frame.Files,
                            Errors = frame.Errors, Depth = frame.Depth, ReparseSkipped = false,
                            LastWriteUtc = frame.LastWriteUtc
                        });
                    }
                    if (stack.Count > 0) {
                        var parent = stack.Peek();
                        parent.Bytes += frame.Bytes;
                        parent.Files += frame.Files;
                        parent.Errors += frame.Errors;
                    }
                }
            }
            return output;
        }

        public static PathStat Measure(string path) {
            var result = new PathStat { Path = path, Exists = false, Bytes = 0, Files = 0, Errors = 0 };
            if (File.Exists(path)) {
                try {
                    result.Exists = true;
                    result.Bytes = new FileInfo(path).Length;
                    result.Files = 1;
                } catch { result.Errors++; }
                return result;
            }
            if (!Directory.Exists(path)) { return result; }
            result.Exists = true;
            var stack = new Stack<Frame>();
            stack.Push(MakeFrame(new DirectoryInfo(path), 0));
            while (stack.Count > 0) {
                var frame = stack.Peek();
                if (frame.Index < frame.Entries.Length) {
                    var entry = frame.Entries[frame.Index++];
                    FileAttributes attrs;
                    try { attrs = File.GetAttributes(entry); }
                    catch { frame.Errors++; continue; }
                    if ((attrs & FileAttributes.Directory) != 0) {
                        if ((attrs & FileAttributes.ReparsePoint) != 0) { continue; }
                        stack.Push(MakeFrame(new DirectoryInfo(entry), frame.Depth + 1));
                        continue;
                    }
                    try {
                        frame.Bytes += new FileInfo(entry).Length;
                        frame.Files++;
                    } catch { frame.Errors++; }
                } else {
                    stack.Pop();
                    if (stack.Count > 0) {
                        var parent = stack.Peek();
                        parent.Bytes += frame.Bytes;
                        parent.Files += frame.Files;
                        parent.Errors += frame.Errors;
                    } else {
                        result.Bytes = frame.Bytes;
                        result.Files = frame.Files;
                        result.Errors = frame.Errors;
                    }
                }
            }
            return result;
        }

        private static Frame MakeFrame(DirectoryInfo dir, int depth) {
            var f = new Frame { Dir = dir, Depth = depth, LastWriteUtc = SafeLastWrite(dir.FullName) };
            try { f.Entries = Directory.GetFileSystemEntries(dir.FullName); }
            catch { f.Entries = new string[0]; f.Errors++; }
            return f;
        }

        private static DateTime SafeLastWrite(string path) {
            try { return Directory.GetLastWriteTimeUtc(path); }
            catch { return DateTime.MinValue; }
        }
    }
}
'@
}

function Get-CleanupModuleRoot {
    return $script:CleanupModuleRoot
}

function ConvertTo-CleanupPath {
    param([Parameter(Mandatory = $true)][string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { throw 'Path must not be empty.' }
    $full = [IO.Path]::GetFullPath($Path)
    if ($full.Length -gt 3) { $full = $full.TrimEnd('\') }
    return $full
}

function Get-CleanupDriveSpace {
    param([string]$Root = 'C:\')
    $full = ConvertTo-CleanupPath $Root
    $letter = $full.Substring(0, 1)
    $di = New-Object System.IO.DriveInfo($letter)
    return [pscustomobject]@{
        Drive = $letter + ':'
        TotalBytes = [int64]$di.TotalSize
        FreeBytes = [int64]$di.AvailableFreeSpace
        UsedBytes = [int64]($di.TotalSize - $di.AvailableFreeSpace)
        Time = (Get-Date).ToString('o')
    }
}

function Test-CleanupAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-CleanupPolicy {
    param([string]$PolicyPath)
    if (-not $PolicyPath) { $PolicyPath = Join-Path $script:CleanupModuleRoot 'config\default-policy.json' }
    $policy = Get-Content -LiteralPath $PolicyPath -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
    return $policy
}

function Expand-CleanupEnvironmentPath {
    param([Parameter(Mandatory = $true)][string]$Template)
    return [Environment]::ExpandEnvironmentVariables($Template)
}

function Get-CleanupNameRegex {
    param(
        [string[]]$Names,
        [string[]]$ExtraNames
    )
    $all = @()
    if ($Names) { $all += $Names }
    if ($ExtraNames) { $all += $ExtraNames }
    $all = @($all | Where-Object { $_ } | Select-Object -Unique)
    if ($all.Count -eq 0) { return $null }
    $escaped = $all | ForEach-Object { [regex]::Escape($_) }
    return '(?i)(^|\\)(' + ($escaped -join '|') + ')(\\|$)'
}

function Test-CleanupProtectedPath {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)]$Policy,
        [string[]]$ExtraPreserveNames
    )
    $norm = ConvertTo-CleanupPath $Path
    $regex = Get-CleanupNameRegex -Names $Policy.protectedNames -ExtraNames $ExtraPreserveNames
    if ($regex -and ($norm -match $regex)) { return $true }
    foreach ($template in @($Policy.protectedPathTemplates)) {
        $protected = ConvertTo-CleanupPath (Expand-CleanupEnvironmentPath $template)
        if ($norm.Equals($protected, [StringComparison]::OrdinalIgnoreCase)) { return $true }
        if ($norm.StartsWith($protected + '\', [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

function Test-CleanupPersonalPath {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)]$Policy
    )
    $norm = ConvertTo-CleanupPath $Path
    foreach ($template in @($Policy.personalRootTemplates)) {
        $personal = ConvertTo-CleanupPath (Expand-CleanupEnvironmentPath $template)
        if ($norm.Equals($personal, [StringComparison]::OrdinalIgnoreCase)) { return $true }
        if ($norm.StartsWith($personal + '\', [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

function Test-CleanupNeverTouchPath {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)]$Policy
    )
    $norm = ConvertTo-CleanupPath $Path
    foreach ($template in @($Policy.neverTouchPaths)) {
        $blocked = ConvertTo-CleanupPath (Expand-CleanupEnvironmentPath $template)
        if ($blocked.Length -eq 3) {
            if ($norm.Equals($blocked, [StringComparison]::OrdinalIgnoreCase)) { return $true }
        } elseif ($norm.Equals($blocked, [StringComparison]::OrdinalIgnoreCase) -or
                  $norm.StartsWith($blocked + '\', [StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }
    if ($norm.Length -gt 3) {
        foreach ($component in $norm.Substring(3).Split('\')) {
            foreach ($name in @($Policy.neverTouchNames)) {
                if ($component.Equals($name, [StringComparison]::OrdinalIgnoreCase)) { return $true }
            }
        }
    }
    return $false
}

function Get-CleanupInstalledApps {
    $paths = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    $apps = foreach ($p in $paths) {
        Get-ItemProperty -Path $p -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -or $_.Publisher -or $_.UninstallString } |
            ForEach-Object {
                [pscustomobject]@{
                    DisplayName = $_.DisplayName
                    DisplayVersion = $_.DisplayVersion
                    Publisher = $_.Publisher
                    InstallDate = $_.InstallDate
                    EstimatedSizeKB = $_.EstimatedSize
                    InstallLocation = $_.InstallLocation
                    UninstallString = $_.UninstallString
                    QuietUninstallString = $_.QuietUninstallString
                    DisplayIcon = $_.DisplayIcon
                    RegistryKey = $_.PSPath -replace '^Microsoft\.PowerShell\.Core\\Registry::', ''
                }
            }
    }
    return @($apps | Sort-Object DisplayName, RegistryKey)
}

function Get-CleanupProcesses {
    return @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
        Select-Object ProcessId, ParentProcessId, Name, ExecutablePath, CommandLine)
}

function Get-CleanupServices {
    return @(Get-CimInstance Win32_Service -ErrorAction SilentlyContinue |
        Select-Object Name, DisplayName, State, StartMode, PathName, ProcessId)
}

function Get-CleanupStartupEntries {
    $result = New-Object System.Collections.Generic.List[object]
    $runKeys = @(
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run',
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'
    )
    foreach ($key in $runKeys) {
        try {
            $props = Get-ItemProperty -Path $key -ErrorAction Stop
            foreach ($p in $props.PSObject.Properties) {
                if ($p.Name -notlike 'PS*') {
                    $result.Add([pscustomobject]@{ Source = $key; Name = $p.Name; Value = [string]$p.Value })
                }
            }
        } catch { }
    }
    return $result.ToArray()
}

function Get-CleanupShortcutTargets {
    $result = New-Object System.Collections.Generic.List[object]
    $dirs = @(
        [Environment]::GetFolderPath('Desktop'),
        [Environment]::GetFolderPath('CommonDesktopDirectory'),
        [Environment]::GetFolderPath('StartMenu'),
        [Environment]::GetFolderPath('CommonStartMenu')
    )
    try { $shell = New-Object -ComObject WScript.Shell } catch { return @() }
    foreach ($dir in $dirs) {
        if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { continue }
        try {
            foreach ($file in Get-ChildItem -LiteralPath $dir -Recurse -Filter '*.lnk' -Force -ErrorAction SilentlyContinue) {
                try {
                    $lnk = $shell.CreateShortcut($file.FullName)
                    if ($lnk.TargetPath) {
                        $result.Add([pscustomobject]@{
                            ShortcutPath = $file.FullName
                            TargetPath = $lnk.TargetPath
                            Arguments = $lnk.Arguments
                        })
                    }
                } catch { }
            }
        } catch { }
    }
    return $result.ToArray()
}

function Invoke-CleanupDirectoryScan {
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)][string]$OutCsv,
        [long]$MinBytes = 0
    )
    $rootPath = ConvertTo-CleanupPath $Root
    $rows = [CDriveCleanup.TreeScanner]::Scan($rootPath, $MinBytes, 2147483647)
    $result = foreach ($r in $rows) {
        [pscustomobject]@{
            Path = $r.Path
            Bytes = [int64]$r.Bytes
            Files = [int64]$r.Files
            Errors = [int]$r.Errors
            Depth = [int]$r.Depth
            ReparseSkipped = [bool]$r.ReparseSkipped
            LastWriteUtc = $r.LastWriteUtc
        }
    }
    $result | Export-Csv -LiteralPath $OutCsv -NoTypeInformation -Encoding UTF8
    return @($result)
}

function Get-CleanupTreeStats {
    param([Parameter(Mandatory = $true)][string]$Path)
    $full = ConvertTo-CleanupPath $Path
    $stat = [CDriveCleanup.TreeScanner]::Measure($full)
    return [pscustomobject]@{
        Path = $full
        Exists = [bool]$stat.Exists
        Bytes = [int64]$stat.Bytes
        Files = [int64]$stat.Files
        Errors = [int]$stat.Errors
    }
}

function Get-CleanupScanIndex {
    param([object[]]$Rows)
    $index = @{}
    foreach ($row in $Rows) {
        if ($row -and $row.Path) { $index[[string]$row.Path] = $row }
    }
    return $index
}

function Get-CleanupProtectedState {
    param(
        [Parameter(Mandatory = $true)]$Policy,
        [hashtable]$ScanIndex
    )
    $result = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    foreach ($template in @($Policy.protectedPathTemplates)) {
        $path = ConvertTo-CleanupPath (Expand-CleanupEnvironmentPath $template)
        if ($seen.ContainsKey($path)) { continue }
        $seen[$path] = $true
        if (-not (Test-Path -LiteralPath $path)) { continue }
        $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
        $isReparse = $false
        $linkTarget = $null
        if ($item) {
            $isReparse = [bool]($item.Attributes -band [IO.FileAttributes]::ReparsePoint)
            if ($isReparse -and $item.PSObject.Properties['Target']) { $linkTarget = @($item.Target) -join '; ' }
        }
        $bytes = [int64]0
        $files = [int64]0
        if (-not $isReparse) {
            if ($ScanIndex -and $ScanIndex.ContainsKey($path)) {
                $bytes = [int64]$ScanIndex[$path].Bytes
                $files = [int64]$ScanIndex[$path].Files
            } else {
                $s = Get-CleanupTreeStats -Path $path
                $bytes = $s.Bytes
                $files = $s.Files
            }
        }
        $targetExists = $null
        if ($isReparse -and $linkTarget) {
            $targetExists = Test-Path -LiteralPath $linkTarget
        }
        $result.Add([pscustomobject]@{
            Path = $path
            Exists = $true
            IsReparsePoint = $isReparse
            LinkTarget = $linkTarget
            TargetExists = $targetExists
            Bytes = $bytes
            Files = $files
            LastWriteUtc = if ($item) { $item.LastWriteTimeUtc.ToString('o') } else { $null }
        })
    }
    return $result.ToArray()
}

function Get-CleanupTopLevelRows {
    param([object[]]$Rows, [string]$Root = 'C:\')
    $rootPath = ConvertTo-CleanupPath $Root
    return @($Rows | Where-Object { $_.Depth -eq 1 } | Sort-Object Bytes -Descending)
}

function Get-CleanupFormatBytes {
    param([int64]$Bytes)
    if ($Bytes -ge 1GB) { return ('{0:N2} GiB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N1} MiB' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:N1} KiB' -f ($Bytes / 1KB)) }
    return ('{0} B' -f $Bytes)
}

Export-ModuleMember -Function *
