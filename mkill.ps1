<#
.SYNOPSIS
mkill.ps1 - find processes whose name matches a regular expression, then terminate
them and their entire child process tree(s).

.DESCRIPTION
Usage:
  mkill.ps1 <Pattern> [-DryRun] [-Ascii]
  mkill.ps1 -h        prints this help (-? and --help do the same)
      (a switch has one dash: anything else that starts with two is an unknown argument,
       never a pattern)
      (without a pattern nothing is killed; a line or two say so and point here)

Examples:
  mkill.ps1 node
  mkill.ps1 'code|python'
      (several names in one go - quote it, | is a pipeline operator in pwsh)
  mkill.ps1 node -DryRun
      (preview: what would be killed, and what this shell may not kill)
  mkill.ps1 5624
      (a bare number is a pid: that process, its children, and everything below them)
  mkill.ps1 14052 -DryRun
      (a number that is not running is a parent that has exited, shown as '<exited 14052>'
       by mps: its children still carry the number, so what that launcher left behind
       is killed)

Arguments:
  <Pattern>   what to kill: a .NET regex matched against the process image name, or a bare
              number = a pid: that process, its children, and everything below them
  -DryRun     report what would be killed, kill nothing
  -Ascii      draw the tree with |, -, + instead of box-drawing characters
  -h               print this help (-? and --help do the same)

Usual flow: mps.ps1 <pattern> to look, then mkill.ps1 <pattern>. There is no
confirmation prompt - check the pattern with mps first. mkill is for trees; to
kill exactly one process, use Stop-Process.

Pattern is a .NET regex, matched case-insensitively against the process image
name including its extension (e.g. 'ZCode.exe', 'python.exe'), same as mpin.ps1.
A pattern that would match every process name (e.g. 'zcode|', '.', '\w') is
rejected: it points at everything, so at nothing. A pattern that merely matches
a lot ('exe' is every program on the machine) is taken as written - look with mps
first. A bare number is a pid instead of a regex, as in the examples above.

How Windows kills: there are no signals here, nothing like SIGTERM / SIGKILL /
STOP / CONT. There is exactly one operation, TerminateProcess: immediate and
unconditional. Stop-Process, taskkill /F and this script all end up there. An
application is never asked to save anything.

Parent and children: killing a parent does NOT kill its children on Windows. It
only looks that way for apps built on job objects (Chrome, Electron). So every
process of the tree is terminated explicitly, root first: a supervisor that dies
first cannot respawn its children.

The one process never killed is the one running this script (reported as
[skipped] this shell), for one reason: it has to stay alive to kill everything
else that was asked for. That is the only guard. Everything else in the
selection is killed, this shell's console and its parents included - whether
that is wanted is your call. Know the price: when the selection takes down the
console, the terminal or an app this shell runs under, there may be nowhere
left to print the report. The kills still happen: they come first, the report
is printed last. And 'mkill explorer' - or the desktop's pid - means every
process on the desktop, not explorer.exe alone.

Statuses are verified, not assumed. Windows reports success for a kill it
refused: Stop-Process and .Kill() both return normally for a process this shell
cannot open. So nothing is called [killed] before it is actually gone.

  [killed]         terminated and gone
  [gone]           already gone when its turn came (typically: died with its parent)
  [denied]         still alive after the attempt: this shell may not terminate it.
                   Run from an elevated terminal for those.
  [still running]  terminate was accepted, but the process has not disappeared yet
  [skipped]        the process running this script: the only one that is never killed
  [would kill], [would be denied]    with -DryRun

Exit code 1 when something could not be killed ([denied] or [still running]).

Sibling tools with the same selection and tree: mpin.ps1 (set priority + CPU
affinity) and mps.ps1 (list). Shared code lives in _proctree.ps1.

Version 0.3.0 - home and releases: https://github.com/CHerSun/mass-process-management
#>
[CmdletBinding()]
param(
    # Optional only so that "mkill" with nothing at all can answer in a line instead
    # of a prompt; it never runs without a pattern (see below).
    [Parameter(Position = 0)]
    [Alias('Name')]
    [string]$Pattern,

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
    Write-Output "Unknown argument ${Pattern}: a switch has one dash. mkill.ps1 -h prints the help."
    exit 1
}

# No pattern, nothing to do. mkill never guesses a target and never prompts for one:
# without a pattern it says so in a line or two and leaves every process alone.
if ([string]::IsNullOrWhiteSpace($Pattern)) {
    Write-Output 'Nothing was killed: no pattern was given.'
    Write-Output 'Look first with mps.ps1 <pattern>, it lists exactly what mkill.ps1 <pattern> would act on; mkill.ps1 -h prints the help.'
    exit 1
}

# A bare number selects by pid (see Find-ProcMatches); anything else is a name regex.
$isPidPattern = ($Pattern -match '^\d+$')
$nameRegex = $null
if (-not $isPidPattern) {
    try {
        $nameRegex = New-ProcRegex -Pattern $Pattern -Verb 'kill'
    } catch {
        Write-Error $_.Exception.Message
        exit 1
    }
}

$theme = New-ProcTheme -Ascii:$Ascii
$cReset  = $theme.Reset
$cBold   = $theme.Bold
$cDim    = $theme.Dim
$cGreen  = $theme.Green
$cYellow = $theme.Yellow
$cRed    = $theme.Red
$cCyan   = $theme.Cyan

# TerminateProcess returns before the process is gone. Most are gone within
# milliseconds; anything still there afterwards gets [still running].
$waitMs = 2000

function Invoke-Kill {
    $all = @(Get-ProcSnapshot)

    $matchIds = Find-ProcMatches -Snapshot $all -Pattern $Pattern -NameRegex $nameRegex
    $matched = @($all | Where-Object { $matchIds.Contains([uint32]$_.ProcessId) })

    $dryTag = if ($DryRun) { " ${cYellow}[DRY RUN]${cReset}" } else { '' }

    if ($matched.Count -eq $all.Count -and $all.Count -gt 0) {
        # The pattern check up front only knows about patterns that match the empty string; one
        # like '.' or '\w' gets past it and still hits every real process. Pointing at everything
        # is pointing at nothing: refuse, and say so.
        Write-Output "Pattern ${cCyan}/${Pattern}/${cReset} matches every one of the $($all.Count) processes - refusing to kill everything. Nothing was killed."
        Write-Output "Look first with ${cCyan}mps.ps1 ${Pattern}${cReset}."
        $script:exitCode = 1
        return
    }

    if ($matched.Count -eq 0) {
        Write-Output "No processes matching ${cCyan}/${Pattern}/${cReset} found."
        return
    }

    $matchedIds = [System.Collections.Generic.HashSet[uint32]]::new()
    foreach ($m in $matched) {
        [void]$matchedIds.Add([uint32]$m.ProcessId)
    }
    $tree = Get-ProcTree -Snapshot $all -SeedIds @($matched | ForEach-Object { [uint32]$_.ProcessId })
    $rows = @(Get-ProcTreeRows -Tree $tree -Theme $theme -MatchedIds $matchedIds)

    # The one process never killed is the one running this script ($PID): it has to stay alive to
    # finish killing everything else that was asked for. That is the only guard, and its only
    # reason (user, 2026-12-26). Everything else in the selection goes, this shell's console and
    # its parents included. If that leaves nowhere to print the report, so be it: the kills come
    # first, the report is printed last.
    $protected = @{}
    $protected[[uint32]$PID] = 'this shell'

    $stats = @{
        Found       = 0
        Killed      = 0
        Gone        = 0
        Denied      = 0
        Running     = 0
        Skipped     = 0
        WouldKill   = 0
        WouldDeny   = 0
    }

    $lines = [System.Collections.Generic.List[string]]::new()

    foreach ($row in $rows) {
        if ($row.GapBefore) { $lines.Add('') }
        $stats.Found++

        $procId = $row.ProcId
        $procName = $row.Proc.Name
        $displayName = if ($row.IsMatch) { "${cBold}${procName}${cReset}" } else { $procName }
        $pidLabel = "${cDim}[${procId}]${cReset}"
        $statusText = ''

        if ($protected.ContainsKey($procId)) {
            $stats.Skipped++
            $statusText = "${cYellow}[skipped]${cReset} ${cDim}$($protected[$procId])${cReset}"
            $lines.Add("$($row.Connector)$displayName $pidLabel  $statusText")
            continue
        }

        $procObj = $null
        $gone = $false
        try {
            $procObj = Get-Process -Id $procId -ErrorAction Stop
        } catch {
            $gone = $true
        }

        if ($gone) {
            $stats.Gone++
            $statusText = "${cDim}[gone]${cReset}"
        } else {
            try {
                # PowerShell returns an object even for a process it cannot open. For those
                # the priority class reads $null, .HasExited lies ("true") and .Kill()
                # silently does nothing - so the outcome is checked, never assumed.
                $canOpen = $null -ne $procObj.PriorityClass
                if ($canOpen) {
                    # PID reuse: whatever holds this id now may not be the process in the tree
                    if ($row.Proc.CreationDate -and [Math]::Abs(($procObj.StartTime - $row.Proc.CreationDate).TotalSeconds) -gt 2) {
                        $gone = $true
                    } elseif ($procObj.HasExited) {
                        $gone = $true
                    }
                }

                if ($gone) {
                    $stats.Gone++
                    $statusText = "${cDim}[gone]${cReset}"
                } elseif ($DryRun) {
                    if ($canOpen) {
                        $stats.WouldKill++
                        $statusText = "${cYellow}[would kill]${cReset}"
                    } else {
                        $stats.WouldDeny++
                        $statusText = "${cRed}[would be denied]${cReset} ${cDim}needs an elevated terminal${cReset}"
                    }
                } else {
                    $procObj.Kill()
                    if ($canOpen) {
                        $exited = $procObj.WaitForExit($waitMs)
                    } else {
                        # WaitForExit would claim "exited" for a process this shell cannot open
                        $exited = $null -eq (Get-Process -Id $procId -ErrorAction SilentlyContinue)
                    }
                    if ($exited) {
                        $stats.Killed++
                        $statusText = "${cGreen}[killed]${cReset}"
                    } elseif ($canOpen) {
                        $stats.Running++
                        $statusText = "${cYellow}[still running]${cReset} ${cDim}terminate was accepted, process has not exited yet${cReset}"
                    } else {
                        $stats.Denied++
                        $statusText = "${cRed}[denied]${cReset} ${cDim}access denied - needs an elevated terminal${cReset}"
                    }
                }
            } catch {
                $msg = $_.Exception.Message
                if ($_.Exception.InnerException) {
                    $msg = $_.Exception.InnerException.Message
                }
                if ($msg -match 'has exited|Cannot process request because the process') {
                    $stats.Gone++
                    $statusText = "${cDim}[gone]${cReset}"
                } else {
                    $stats.Denied++
                    $statusText = "${cRed}[denied]${cReset} ${cDim}${msg}${cReset}"
                }
            } finally {
                $procObj.Dispose()
            }
        }

        $lines.Add("$($row.Connector)$displayName $pidLabel  $statusText")
    }

    $noun = if ($rows.Count -eq 1) { 'process' } else { 'processes' }
    $summaryParts = [System.Collections.Generic.List[string]]::new()
    $summaryParts.Add("${cBold}$($stats.Found)$cReset found")
    if ($DryRun) {
        $summaryParts.Add("${cYellow}$($stats.WouldKill) would kill$cReset")
        if ($stats.WouldDeny -gt 0) { $summaryParts.Add("${cRed}$($stats.WouldDeny) would be denied$cReset") }
    } else {
        if ($stats.Killed -gt 0) {
            $summaryParts.Add("${cGreen}$($stats.Killed) killed$cReset")
        } else {
            $summaryParts.Add('0 killed')
        }
        if ($stats.Running -gt 0) { $summaryParts.Add("${cYellow}$($stats.Running) still running$cReset") }
        if ($stats.Denied -gt 0) { $summaryParts.Add("${cRed}$($stats.Denied) denied$cReset") }
    }
    if ($stats.Gone -gt 0) { $summaryParts.Add("$($stats.Gone) gone") }
    if ($stats.Skipped -gt 0) { $summaryParts.Add("${cYellow}$($stats.Skipped) skipped$cReset") }

    Write-Output "Killing ${cCyan}/${Pattern}/${cReset} -> ${cBold}$($rows.Count)$cReset $noun$dryTag"
    Write-Output ''
    foreach ($line in $lines) {
        Write-Output $line
    }
    Write-Output ''
    Write-Output "Summary: $($summaryParts -join ', ')"

    if (($stats.Denied + $stats.Running) -gt 0) { $script:exitCode = 1 }
}

$script:exitCode = 0
Invoke-Kill
if ($script:exitCode -gt 0) { exit 1 }
