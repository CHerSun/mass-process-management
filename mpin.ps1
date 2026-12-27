<#
.SYNOPSIS
mpin.ps1 - find processes whose name matches a regular expression, then pin them
and their entire child process tree(s) to a given priority and CPU affinity set.

.DESCRIPTION
Usage:
  mpin.ps1 <Pattern> [<Priority>] [-Cpus <list>] [-RepeatSeconds <n>] [-DryRun] [-Ascii]
  mpin.ps1 -h        prints this help (-? and --help do the same)
      (a switch has one dash: anything else that starts with two is an unknown argument,
       never a pattern)
      (without a pattern nothing is pinned; a line says so and points here)

Examples:
  mpin.ps1 zcode
      (defaults: BelowNormal, CPUs 2,3)

  mpin.ps1 zcode BelowNormal -Cpus 2,3
  mpin.ps1 zcode 1 -Cpus 2,3
      (same thing: 1 is the number for BelowNormal)
  mpin.ps1 'code|python' BelowNormal -Cpus 2,3
      (several names in one go - quote it, | is a pipeline operator in pwsh)
  mpin.ps1 '^code\.exe$' BelowNormal -Cpus 2,3
      (anchored: VS Code's Code.exe only, not ZCode.exe)
  mpin.ps1 chrome Idle -Cpus 0-1
  mpin.ps1 node BelowNormal -Cpus 2,3 -DryRun
  mpin.ps1 zcode BelowNormal -Cpus 2,3 -RepeatSeconds 30

Arguments:
  <Pattern>        what to pin: a .NET regex matched against the process image name, or a bare
                   number = a pid: that process, its children, and everything below them
  <Priority>       Idle, BelowNormal, Normal, AboveNormal, High or RealTime, or its number 0-5;
                   default BelowNormal
  <Cpus>           the logical processors to pin to, 0-based: 2,3 or 0-3 or 0,2-3; default 2,3
  -RepeatSeconds    apply again every n seconds, so processes that start later are pinned too;
                   Ctrl+C stops it
  -DryRun          report what would be adjusted, change nothing
  -Ascii           draw the tree with |, -, + instead of box-drawing characters
  -h               print this help (-? and --help do the same)

Pattern is a .NET regex, matched case-insensitively against the process image
name including its extension (e.g. 'ZCode.exe', 'python.exe'). A plain substring
such as 'zcode' is a valid regex and behaves as before; escape metacharacters
to match them literally ('c\+\+'). A pattern that would match every process name
(e.g. 'zcode|') is rejected.

A bare number is not a regex but a pid: it selects every process whose pid or
parent pid is that number, and the whole tree below the selection is pinned. So
'mpin 5624' pins explorer.exe and everything under it. A number that is not
running is a parent that has exited (mps shows those as '<exited N>'): its
children still carry the number, so 'mpin 14052' pins what that launcher left
behind. To pin exactly one process, name it.

Priority is a class name (Idle, BelowNormal, Normal, AboveNormal, High, RealTime)
or its number, counting from 0: 0 = Idle, 1 = BelowNormal, 2 = Normal, 3 = AboveNormal,
4 = High, 5 = RealTime. Tab completes both.

Cpus are 0-based logical processor numbers (Task Manager numbering: CPU 0..N-1).
Accepts comma-separated indices and ranges (e.g. 2,3 or 0-3 or 0,2-3).
Idempotent: re-running reports which processes were already set vs adjusted.

Sibling tools with the same selection and tree: mps.ps1 (list only) and
mkill.ps1 (terminate). The shared code lives in _proctree.ps1, dot-sourced from here.

Version 0.3.0 - home and releases: https://github.com/CHerSun/mass-process-management
#>
[CmdletBinding()]
param(
    # Optional only so that "mpin" with nothing at all can answer in a sentence instead
    # of a prompt; it never runs without a pattern (see below).
    [Parameter(Position = 0)]
    [Alias('Name')]
    [string]$Pattern,

    [Parameter(Position = 1)]
    [ValidateSet('Idle', 'BelowNormal', 'Normal', 'AboveNormal', 'High', 'RealTime', '0', '1', '2', '3', '4', '5')]
    [string]$Priority = 'BelowNormal',

    [Parameter(Position = 2)]
    [string[]]$Cpus = @('2', '3'),

    [ValidateRange(0, [int]::MaxValue)]
    [int]$RepeatSeconds = 0,

    [switch]$DryRun,

    [switch]$Ascii,

    [Alias('?', 'h')]
    [switch]$Help
)

Set-StrictMode -Version Latest

. (Join-Path $PSScriptRoot '_proctree.ps1')

# PowerShell has no '--help': typed as a command it is just a value and lands on -Pattern.
# It is answered like -h. Anything else with two dashes is a mistyped switch, never a pattern.
if ($Help -or $Pattern -eq '--help') { Show-ToolHelp -Path $PSCommandPath; exit 0 }
if ($Pattern -and $Pattern.StartsWith('--')) {
    Write-Output "Unknown argument ${Pattern}: a switch has one dash. mpin.ps1 -h prints the help."
    exit 1
}

# No pattern, nothing to do: mpin never guesses a target and never prompts for one.
if ([string]::IsNullOrWhiteSpace($Pattern)) {
    Write-Output 'Nothing was pinned: no pattern was given.'
    Write-Output 'mpin.ps1 -h prints the help; mps.ps1 <pattern> shows what a pattern selects.'
    exit 1
}

function Resolve-CpuList {
    param([string[]]$Spec)

    $list = [System.Collections.Generic.List[int]]::new()
    foreach ($item in $Spec) {
        foreach ($token in ($item -split ',')) {
            $t = $token.Trim()
            if (-not $t) { continue }
            if ($t -match '^(\d+)-(\d+)$') {
                $start = [int]$Matches[1]
                $end = [int]$Matches[2]
                if ($start -gt $end) {
                    throw "Invalid CPU range '$t': start ($start) is greater than end ($end)."
                }
                for ($i = $start; $i -le $end; $i++) { $list.Add($i) }
            } elseif ($t -match '^\d+$') {
                $list.Add([int]$t)
            } else {
                throw "Invalid CPU specification '$t'. Use 0-based integers or ranges (e.g. 2,3 or 0-3)."
            }
        }
    }
    if ($list.Count -eq 0) {
        throw 'At least one CPU index must be specified.'
    }
    return @($list | Sort-Object -Unique)
}

function Format-CpuMask {
    param([int64]$AffinityMask)

    $indices = [System.Collections.Generic.List[int]]::new()
    for ($i = 0; $i -lt 64; $i++) {
        if (($AffinityMask -band (1L -shl $i)) -ne 0) {
            $indices.Add($i)
        }
    }
    if ($indices.Count -eq 0) { return 'none' }

    $parts = [System.Collections.Generic.List[string]]::new()
    $runStart = $indices[0]
    $runEnd = $indices[0]

    for ($i = 1; $i -lt $indices.Count; $i++) {
        if ($indices[$i] -eq ($runEnd + 1)) {
            $runEnd = $indices[$i]
        } else {
            if (($runEnd - $runStart) -ge 2) {
                $parts.Add("$runStart-$runEnd")
            } elseif ($runEnd -gt $runStart) {
                $parts.Add("$runStart,$runEnd")
            } else {
                $parts.Add("$runStart")
            }
            $runStart = $indices[$i]
            $runEnd = $indices[$i]
        }
    }

    if (($runEnd - $runStart) -ge 2) {
        $parts.Add("$runStart-$runEnd")
    } elseif ($runEnd -gt $runStart) {
        $parts.Add("$runStart,$runEnd")
    } else {
        $parts.Add("$runStart")
    }

    return ($parts -join ',')
}

# A bare number selects a process by pid (see Find-ProcMatches); anything else is a name regex.
$isPidPattern = ($Pattern -match '^\d+$')
$nameRegex = $null
if (-not $isPidPattern) {
    try {
        $nameRegex = New-ProcRegex -Pattern $Pattern -Verb 'pin'
    } catch {
        Write-Error $_.Exception.Message
        exit 1
    }
}

# A number is the shorthand for its class, counting from 0: 0 = Idle ... 5 = RealTime
if ($Priority -match '^\d$') {
    $Priority = @('Idle', 'BelowNormal', 'Normal', 'AboveNormal', 'High', 'RealTime')[[int]$Priority]
}

try {
    $cpuList = Resolve-CpuList -Spec $Cpus
} catch {
    Write-Error $_.Exception.Message
    exit 1
}

$totalCpus = Get-LogicalCpuCount
$maxCpu = [Math]::Min([int]$totalCpus, 64) - 1

$bad = @($cpuList | Where-Object { $_ -lt 0 -or $_ -gt $maxCpu })
if ($bad.Count -gt 0) {
    Write-Error "CPU index(es) $($bad -join ',') out of range 0..$maxCpu"
    exit 1
}

$maskLong = 0L
foreach ($c in $cpuList) { $maskLong = $maskLong -bor (1L -shl $c) }
$mask = [IntPtr]$maskLong
$targetCpuText = Format-CpuMask -AffinityMask $maskLong

$theme = New-ProcTheme -Ascii:$Ascii
$cReset  = $theme.Reset
$cBold   = $theme.Bold
$cDim    = $theme.Dim
$cGreen  = $theme.Green
$cYellow = $theme.Yellow
$cRed    = $theme.Red
$cCyan   = $theme.Cyan

function Invoke-Pin {
    param([switch]$QuietIfUnchanged)

    $all = @(Get-ProcSnapshot)

    $matchIds = Find-ProcMatches -Snapshot $all -Pattern $Pattern -NameRegex $nameRegex
    $matched = @($all | Where-Object { $matchIds.Contains([uint32]$_.ProcessId) })

    $timestamp = if ($RepeatSeconds -gt 0) { "${cDim}[$(Get-Date -Format 'HH:mm:ss')]${cReset} " } else { '' }
    $dryTag = if ($DryRun) { " ${cYellow}[DRY RUN]${cReset}" } else { '' }

    if ($matched.Count -eq 0) {
        Write-Output "${timestamp}No processes matching ${cCyan}/${Pattern}/${cReset} found."
        return
    }

    $matchedIds = [System.Collections.Generic.HashSet[uint32]]::new()
    foreach ($m in $matched) {
        [void]$matchedIds.Add([uint32]$m.ProcessId)
    }
    $tree = Get-ProcTree -Snapshot $all -SeedIds @($matched | ForEach-Object { [uint32]$_.ProcessId })

    $stats = @{
        Found     = 0
        Adjusted  = 0
        Unchanged = 0
        Failed    = 0
        Exited    = 0
    }

    $lines = [System.Collections.Generic.List[string]]::new()

    foreach ($row in @(Get-ProcTreeRows -Tree $tree -Theme $theme -MatchedIds $matchedIds)) {
        if ($row.GapBefore) { $lines.Add('') }
        $stats.Found++

        $procId = $row.ProcId
        $procName = $row.Proc.Name
        $isMatch = $row.IsMatch

        $displayName = if ($isMatch) { "${cBold}${procName}${cReset}" } else { $procName }
        $pidLabel = "${cDim}[${procId}]${cReset}"

        $statusText = ''
        $procObj = $null
        try {
            $procObj = Get-Process -Id $procId -ErrorAction Stop
        } catch {
            $stats.Exited++
            $statusText = "${cYellow}[exited]${cReset}"
        }

        if ($procObj) {
            try {
                $rawPrio = $procObj.PriorityClass
                $rawAffinity = $procObj.ProcessorAffinity
                if ($null -eq $rawPrio -or $null -eq $rawAffinity) {
                    # PowerShell's property adapter swallows Win32Exception and returns $null
                    # for inaccessible processes (and .HasExited falsely returns $true for them).
                    if (-not (Get-Process -Id $procId -ErrorAction SilentlyContinue)) {
                        $stats.Exited++
                        $statusText = "${cYellow}[exited]${cReset}"
                    } else {
                        throw 'Access is denied'
                    }
                } else {
                    $curPrio = [string]$rawPrio
                    $curMask = $rawAffinity.ToInt64()
                    $prioDiff = ($curPrio -ne $Priority)
                    $maskDiff = ($curMask -ne $maskLong)

                    if (-not $prioDiff -and -not $maskDiff) {
                        $stats.Unchanged++
                        $statusText = "${cDim}[ok]${cReset}"
                    } else {
                        $changes = [System.Collections.Generic.List[string]]::new()
                        if ($prioDiff) {
                            $changes.Add("prio: $curPrio -> $Priority")
                        }
                        if ($maskDiff) {
                            $curCpuText = Format-CpuMask -AffinityMask $curMask
                            $changes.Add("cpus: $curCpuText -> $targetCpuText")
                        }
                        $detail = $changes -join ', '

                        if ($DryRun) {
                            $stats.Adjusted++
                            $statusText = "${cYellow}[would adjust]${cReset} $detail"
                        } else {
                            if ($prioDiff) { $procObj.PriorityClass = $Priority }
                            if ($maskDiff) { $procObj.ProcessorAffinity = $mask }
                            $stats.Adjusted++
                            $statusText = "${cGreen}[adjusted]${cReset} $detail"
                        }
                    }
                }
            } catch {
                $msg = $_.Exception.Message
                if ($_.Exception.InnerException) {
                    $msg = $_.Exception.InnerException.Message
                }
                if ($msg -match 'has exited|Cannot process request because the process') {
                    $stats.Exited++
                    $statusText = "${cYellow}[exited]${cReset}"
                } else {
                    $stats.Failed++
                    $statusText = "${cRed}[failed]${cReset} ${cDim}${msg}${cReset}"
                }
            } finally {
                $procObj.Dispose()
            }
        }

        $lines.Add("$($row.Connector)$displayName $pidLabel  $statusText")
    }

    $adjLabel = if ($DryRun) { 'would adjust' } else { 'adjusted' }
    $summaryParts = [System.Collections.Generic.List[string]]::new()
    $summaryParts.Add("${cBold}$($stats.Found)${cReset} found")
    if ($stats.Adjusted -gt 0) {
        $adjColor = if ($DryRun) { $cYellow } else { $cGreen }
        $summaryParts.Add("${adjColor}$($stats.Adjusted) ${adjLabel}${cReset}")
    } else {
        $summaryParts.Add("0 ${adjLabel}")
    }
    $summaryParts.Add("$($stats.Unchanged) already set")
    if ($stats.Failed -gt 0) {
        $summaryParts.Add("${cRed}$($stats.Failed) failed${cReset}")
    }
    if ($stats.Exited -gt 0) {
        $summaryParts.Add("${cYellow}$($stats.Exited) exited${cReset}")
    }

    $summaryLine = "${timestamp}Summary: $($summaryParts -join ', ') ${cDim}(prio=${Priority}, cpus=${targetCpuText})${cReset}"

    if ($QuietIfUnchanged -and $stats.Adjusted -eq 0 -and $stats.Failed -eq 0) {
        Write-Output $summaryLine
        return
    }

    Write-Output "${timestamp}Pinning ${cCyan}/${Pattern}/${cReset} -> prio=${cCyan}${Priority}${cReset}, cpus=${cCyan}${targetCpuText}${cReset}${dryTag}"
    Write-Output ''
    foreach ($line in $lines) {
        Write-Output $line
    }
    Write-Output ''
    Write-Output $summaryLine
}

if ($RepeatSeconds -gt 0) {
    $first = $true
    while ($true) {
        Invoke-Pin -QuietIfUnchanged:(-not $first)
        $first = $false
        Start-Sleep -Seconds $RepeatSeconds
    }
} else {
    Invoke-Pin
}
