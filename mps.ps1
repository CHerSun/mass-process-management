<#
.SYNOPSIS
mps.ps1 - list processes as a tree. Read-only sibling of mpin.ps1: same selection,
same tree. It is about aggregates: for every process it shows the CPU and RAM of
its whole subtree, and next to each its own share of it.

.DESCRIPTION
Usage:
  mps.ps1 [<Pattern>] [-NoParents] [-SampleMs <n>] [-AutoUnits] [-Full] [-FoldAbove <n>] [-Ascii]
  mps.ps1 -h        prints this help (-? and --help do the same)
      (a switch has one dash: anything else that starts with two is an unknown argument,
       never a pattern)

Examples:
  mps.ps1
      (the whole process tree; bushy branches are folded, see below)

  mps.ps1 -Full
      (nothing folded, every process on its own line)

  mps.ps1 node
      (every node.exe in bold with its child tree - exactly what mpin/mkill would
       act on - and the chain of parents above it, dimmed, for context)

  mps.ps1 'code|python' -NoParents
      (selection only, no dimmed parents)
  mps.ps1 zcode
      (the pattern hits a folded branch, so that branch is shown in full)
  mps.ps1 5624
      (a bare number is a pid: that process and its tree)
  mps.ps1 14052
      (a pid that is not running is a parent that has exited: its placeholder row and
       everything that launcher left behind)
  mps.ps1 chrome -SampleMs 0
      (no CPU sampling: faster, both CPU columns show '-')
  mps.ps1 -AutoUnits
      (RAM in GB from 1 GB up, instead of always MB)
  mps.ps1 -FoldAbove 10
      (fold only branches with more than 10 descendants)

Arguments:
  [<Pattern>]     what to list: a .NET regex matched against the process image name, or a bare
                  number = a pid: that process, its children, and everything below them;
                  without a pattern every process is listed
  -NoParents      with a pattern: leave out the dimmed chain of parents above it
  -SampleMs <n>   length of the CPU sampling window in milliseconds (default 500); 0 = no
                  sampling, both CPU columns show '-'
  -AutoUnits      print RAM in GB from 1 GB up, instead of always MB
  -Full           list every process on its own line, fold nothing
  -FoldAbove <n>  fold a branch that has more than n descendants (default 2)
  -Ascii          draw the tree with |, -, + instead of box-drawing characters, and 'Tot'
                  instead of the sum sign
  -h               print this help (-? and --help do the same)

Pattern is a .NET regex, matched case-insensitively against the process image
name including its extension (e.g. 'ZCode.exe', 'python.exe'), same as mpin.ps1.
Without a pattern every process is listed. A pattern that would match every
process name (e.g. 'zcode|') is rejected. A bare number is a pid instead of a
regex: it selects every process whose pid or parent pid is that number (so a
number that is not running selects the children of that exited parent), and the
tree below is listed. The same number works for mpin and mkill.

Bushy branches are folded by default. A branch with more than 2 descendants (the
whole subtree counts, not just direct children) is shown as one row - itself, with
its real subtree totals - plus a dim line saying how many processes are hidden
under it and what they add up to. Only the outermost such branch of a nest folds.
One exception: explorer.exe itself is never folded, because it is the root of
everything on the desktop; its children fold like anyone else's.

A branch is also left open whenever the pattern matched it or anything below it,
so 'mps zcode' shows ZCode's whole tree. -Full turns folding off entirely, and
-FoldAbove moves the line (default 2). A dim line under the listing says so when
something is hidden.

Parents that have exited get a placeholder. Windows records only a parent's pid,
so when a launcher exits its children look unrelated: a console host and the
program it was started for print as two separate roots. When two or more
processes point at the same pid that is not running, mps prints "<exited N>"
above them. Nothing is known about such a parent beyond its pid, so the row has
no values of its own, only the totals of what it holds. In a full listing a lone
orphan gets none (an app whose launcher exited is normal); with a pattern it does,
because the parents of a selection are drawn either way unless -NoParents is given.
The parents that start the session at boot and exit by design get none at all.

Columns start at the same offset on every line, so they line up like a table
despite the varying tree depth. Aggregate first, own share second ("Sum" below
is the sum sign on screen, "Tot" with -Ascii):

  Sum CPU%  CPU of the whole subtree: the process plus all of its descendants
  CPU%    the process's own share, dimmed; '-' for a leaf, where the aggregate says it all
  Prio    priority class. Above normal is a warning and colored (Above yellow, High orange,
          RT red); Normal is plain; Below and Idle are dimmed - they stress the system less.
          Where the class is not readable the value is inferred from the base priority.
  Sum RAM   working set of the whole subtree
  RAM     the process's own working set, dimmed; '-' for a leaf
  Up      how long the process has been running, as hours:minutes ('05:30') with the number of
          days in front from one day up ('2d 05:30'), to spot what is long-lived or abandoned
  Access  blank when this shell can act on the process (mpin/mkill would work on it),
          otherwise why not: 'service' (a session-0 service, dimmed) or 'elevated' (running
          above this shell's rights: leave it alone, or use an elevated terminal) in yellow

CPU% is percent of the whole machine during the sampling window (Task Manager style).
RAM is the working set, the memory a process actively has in RAM. The subtree totals
cover the whole process tree, so a dimmed parent line shows its true total even where
only part of its subtree is listed. Pages shared by several processes are counted once
per process, so a tree may sum higher than its real footprint.

RAM is always printed in MB: one unit keeps values comparable at a glance, and a longer
number is a bigger number (-AutoUnits switches to GB from 1 GB up).

Only the aggregates are colored, so the eye reads one number per pair. The lines
are fixed, not relative to whatever happens to be biggest right now - the question
is "does this matter?", so an idle machine stays plain:

  Sum CPU%   25% and up red, 10% and up orange, under 1% dimmed (percent of the whole machine)
  Sum RAM    15% of physical RAM and up red, 5% and up orange, under 100 MB dimmed

The RAM lines scale with the machine: they are 15% and 5% of physical RAM (on 32 GB:
about 4.9 GB and 1.6 GB). A container such as explorer.exe or services.exe shows the
total of everything under it, so it takes the color of its largest branch.

CPU% comes from two process reads SampleMs apart (default 500 ms); shorter windows
lose resolution. The real user name of a process is not shown on purpose: reading it
costs several times the rest of the script and stays unknown for every process
marked in the Access column.

Sibling tools with the same selection and tree: mpin.ps1 (set priority + CPU
affinity) and mkill.ps1 (terminate). Shared code lives in _proctree.ps1.

Version 0.3.0 - home and releases: https://github.com/CHerSun/mass-process-management
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [string]$Pattern,

    [switch]$NoParents,

    [ValidateRange(0, 60000)]
    [int]$SampleMs = 500,

    [switch]$AutoUnits,

    [switch]$Full,

    # A branch with more than this many descendants is folded to one line (see the header)
    [ValidateRange(0, [int]::MaxValue)]
    [int]$FoldAbove = 2,

    [switch]$Ascii,

    [Alias('?', 'h')]
    [switch]$Help
)

Set-StrictMode -Version Latest

. (Join-Path $PSScriptRoot '_proctree.ps1')

if ($Help -or $Pattern -eq '--help') { Show-ToolHelp -Path $PSCommandPath; exit 0 }

# PowerShell has no '--help': typed as a command it is just a value and lands on -Pattern, so it
# is answered like -h. Anything else with two dashes is a mistyped switch, never a pattern.
if ($Pattern -and $Pattern.StartsWith('--')) {
    Write-Output "Unknown argument ${Pattern}: a switch has one dash. mps.ps1 -h prints the help."
    exit 1
}

# A bare number selects by pid (see Find-ProcMatches); anything else is a name regex.
$nameRegex = $null
if ($Pattern -and ($Pattern -notmatch '^\d+$')) {
    try {
        $nameRegex = New-ProcRegex -Pattern $Pattern -Verb 'list'
    } catch {
        Write-Error $_.Exception.Message
        exit 1
    }
}

$theme = New-ProcTheme -Ascii:$Ascii
$cReset  = $theme.Reset
$cBold   = $theme.Bold
$cDim    = $theme.Dim
$cRed    = $theme.Red
$cCyan   = $theme.Cyan
$cOrange = $theme.Orange
$cYellow = $theme.Yellow

# Numbers are always printed with a dot, whatever the locale
$inv = [Globalization.CultureInfo]::InvariantCulture

function Format-Ram {
    param([double]$Bytes)

    # Always MB: one unit keeps values comparable at a glance and a longer number is a
    # bigger number. -AutoUnits switches to GB from 1 GB up.
    if ($AutoUnits -and $Bytes -ge 1GB) { return ($Bytes / 1GB).ToString('F2', $inv) + ' GB' }
    return ($Bytes / 1MB).ToString('F1', $inv) + ' MB'
}

function Format-Up {
    param([datetime]$Started, [datetime]$At)

    # How long the process has been running, as hours:minutes ('05:30'), with the number of days in
    # front from one day up ('2d 05:30'). The time always sits in the same place, so the column lines
    # up. Read at a glance for what is long-lived or abandoned, where a start date would need
    # arithmetic against today.
    $age = $At - $Started
    $clock = '{0:00}:{1:00}' -f $age.Hours, $age.Minutes
    if ($age.TotalDays -ge 1) { return '{0}d {1}' -f [int][Math]::Floor($age.TotalDays), $clock }
    return $clock
}

function Get-OpenPriorityClass {
    param($Proc)

    # The priority class when this shell can open the process, else $null - which is also
    # the condition mpin reports as 'Access is denied'.
    #
    # Reading it on a protected process raises an exception that PowerShell swallows, ~5 ms
    # each - a second over a full listing. So only ask where the snapshot says the process
    # is openable (see Get-ProcSnapshot), with a grace window for newborn processes.
    if (-not $Proc.Openable) {
        if (-not $Proc.CreationDate -or ((Get-Date) - $Proc.CreationDate).TotalSeconds -gt 2) { return $null }
    }
    try {
        $p = [System.Diagnostics.Process]::GetProcessById([int]$Proc.ProcessId)
    } catch {
        return $null   # already gone
    }
    try {
        return $p.PriorityClass
    } finally {
        $p.Dispose()
    }
}

function Get-PriorityTag {
    param($Proc, $Class)

    # $Class is the readable priority class or $null. Without it the tag is inferred
    # from the raw base priority (class defaults: 4, 6, 8, 10, 13, 24).
    if ($null -ne $Class) {
        $name = [string]$Class
        if ($name -eq 'BelowNormal') { return 'Below' }
        if ($name -eq 'AboveNormal') { return 'Above' }
        if ($name -eq 'RealTime') { return 'RT' }
        return $name
    }
    $base = 0
    if ($null -ne $Proc.Priority) { $base = [int]$Proc.Priority }
    if ($base -ge 24) {
        return 'RT'
    } elseif ($base -ge 13) {
        return 'High'
    } elseif ($base -ge 10) {
        return 'Above'
    } elseif ($base -ge 8) {
        return 'Normal'
    } elseif ($base -ge 6) {
        return 'Below'
    }
    return 'Idle'
}

function Get-SubtreeTotals {
    param($Tree, [uint32[]]$Ids)

    # For every process: its own CPU% and working set plus those of all of its
    # descendants, over the whole snapshot tree - not only the lines mps shows, so a
    # dimmed parent line gets its true total. Memoised recursion with the same
    # parent-age guard as the tree build: a reused PID never links a stranger's subtree.
    $totals = @{}
    $active = [System.Collections.Generic.HashSet[uint32]]::new()

    function Get-Total([uint32]$Id) {
        if ($totals.ContainsKey($Id)) { return $totals[$Id] }
        if (-not $active.Add($Id)) { return $null }
        $me = $Tree.ByPid[$Id]
        $bytes = [double]$me.WorkingSetSize
        $cpu = 0.0
        if ($null -ne $me.CpuPct) { $cpu = [double]$me.CpuPct }
        if ($Tree.ChildrenByPid.ContainsKey($Id)) {
            foreach ($child in $Tree.ChildrenByPid[$Id]) {
                $childId = [uint32]$child.ProcessId
                if ($childId -eq $Id) { continue }
                if ($me.CreationDate -and $child.CreationDate -and ($child.CreationDate -lt $me.CreationDate)) { continue }
                $sub = Get-Total $childId
                if ($sub) {
                    $bytes += $sub.Bytes
                    $cpu += $sub.Cpu
                }
            }
        }
        [void]$active.Remove($Id)
        $totals[$Id] = [pscustomobject]@{ Bytes = $bytes; Cpu = $cpu }
        return $totals[$Id]
    }

    foreach ($id in $Ids) { $null = Get-Total $id }
    return $totals
}

function Set-AggregateShading {
    param([object[]]$Cells, [string]$ValueProperty, [string]$ColorProperty, [double]$Red, [double]$Orange, [double]$Negligible)

    # The aggregates carry the color, against fixed lines: the question is "does this
    # matter?", not "what is biggest right now" - a ranking would paint the least busy
    # process red on an idle machine. $Negligible is checked first: a value too small to
    # matter is dimmed whatever the lines would say.
    foreach ($c in $Cells) {
        $value = [double]$c.$ValueProperty
        if ($value -lt $Negligible) {
            $c.$ColorProperty = $cDim
        } elseif ($value -ge $Red) {
            $c.$ColorProperty = $cRed
        } elseif ($value -ge $Orange) {
            $c.$ColorProperty = $cOrange
        }
    }
}

function Invoke-List {
    # PID 0 is the idle process: parent of System and of itself, no information in it
    $all = @(Get-ProcSnapshot -SampleMs $SampleMs | Where-Object { $_.ProcessId -ne 0 })
    $hasSample = ($all.Count -gt 0) -and ($null -ne $all[0].CpuPct)
    # one clock reading for every "how long has it been running" value, so the column is consistent
    $now = Get-Date

    # The OS record is read once: the boot time for the stubs and for a pid pattern that names a
    # dead parent, the physical RAM for the colour lines, the free RAM for the summary.
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    $bootTime = [datetime]::MinValue
    $physicalBytes = 8GB
    if ($os) {
        if ($os.LastBootUpTime) { $bootTime = [datetime]$os.LastBootUpTime }
        if ($os.TotalVisibleMemorySize) { $physicalBytes = [double]$os.TotalVisibleMemorySize * 1KB }
    }

    $matchedIds = [System.Collections.Generic.HashSet[uint32]]::new()
    $matchedCount = 0   # processes only: the number of a dead parent is not a process
    if ($Pattern) {
        # one selection rule for all three tools: a name regex, or a bare number = every process
        # whose pid or parent pid is that number. For a parent that has exited, that is exactly
        # its children, and the stub row above them prints bold because its number is the pattern.
        $matchSet = Find-ProcMatches -Snapshot $all -Pattern $Pattern -NameRegex $nameRegex
        $matched = @($all | Where-Object { $matchSet.Contains([uint32]$_.ProcessId) })
        if ($matched.Count -eq 0) {
            Write-Output "No processes matching ${cCyan}/${Pattern}/${cReset} found."
            return
        }
        foreach ($m in $matched) { [void]$matchedIds.Add([uint32]$m.ProcessId) }
        $matchedCount = $matched.Count
        if ($Pattern -match '^\d+$') { [void]$matchedIds.Add([uint32]$Pattern) }   # the pid itself, so a stub row for it prints bold
        [uint32[]]$seeds = @($matched | ForEach-Object { [uint32]$_.ProcessId })
    } else {
        [uint32[]]$seeds = @($all | ForEach-Object { [uint32]$_.ProcessId })
    }

    # With a pattern the parents of the selection hang above it, dimmed context only.
    # -WithStubs: a parent that has exited gets a placeholder row, so its children are not
    # printed as unrelated roots (see Get-ProcTree).
    $tree = Get-ProcTree -Snapshot $all -SeedIds $seeds -WithAncestors:([bool]$Pattern -and -not $NoParents) -WithStubs -BootTime $bootTime
    $rows = @(Get-ProcTreeRows -Tree $tree -Theme $theme -MatchedIds $matchedIds)

    # Bushy branches are folded. A branch with more than $FoldAbove descendants (default 2) is one line: the
    # row itself with its real subtree totals, plus a note saying what is hidden. The exception is
    # explorer.exe: it is the root of everything on the desktop, and folding it would hide the
    # whole desktop. Only the outermost qualifying branch folds - a big one nested inside another
    # is already hidden - and a branch stays open when the pattern matched it or anything below it,
    # because that is what the user came for. Nothing folds with -Full.
    # Descendants are counted on the printed rows, so a dimmed context row (whose other children
    # are not listed) never qualifies.
    $collapsedIds = [System.Collections.Generic.HashSet[uint32]]::new()
    $hiddenIds = [System.Collections.Generic.HashSet[uint32]]::new()
    $hiddenByBranch = @{}   # branch pid -> list of the pids folded under it
    if (-not $Full -and $rows.Count -gt 0) {
        # Counted along the PRINTED tree (Row.ParentId), not the process table: a child whose
        # parent link was refused (reused pid) is printed as a root and must not count towards
        # the stranger that now holds that pid.
        $descendants = @{}
        foreach ($row in $rows) { $descendants[$row.ProcId] = 0 }
        for ($i = $rows.Count - 1; $i -ge 0; $i--) {
            $parentId = [uint32]$rows[$i].ParentId
            if ($parentId -ne 0 -and $descendants.ContainsKey($parentId)) { $descendants[$parentId] += 1 + $descendants[$rows[$i].ProcId] }
        }
        # matches at or below each row, accumulated bottom-up: a row counts itself if it is a
        # match, plus whatever its children carry
        $matchBelow = @{}
        foreach ($row in $rows) {
            if ($matchedIds.Contains($row.ProcId)) { $matchBelow[$row.ProcId] = 1 } else { $matchBelow[$row.ProcId] = 0 }
        }
        for ($i = $rows.Count - 1; $i -ge 0; $i--) {
            $parentId = [uint32]$rows[$i].ParentId
            if ($parentId -ne 0 -and $matchBelow.ContainsKey($parentId)) { $matchBelow[$parentId] += $matchBelow[$rows[$i].ProcId] }
        }
        # One top-down pass over the printed rows (parents come before children, and a child is
        # indented deeper than its parent). While a branch is folded, every row indented deeper
        # than it is hidden; the first row back at its level or shallower closes it.
        $currentBranch = $null
        $currentIndent = -1
        foreach ($row in $rows) {
            if ($null -ne $currentBranch) {
                if ($row.Indent -gt $currentIndent) {
                    [void]$hiddenIds.Add($row.ProcId)
                    $hiddenByBranch[$currentBranch].Add($row.ProcId)
                    continue
                }
                $currentBranch = $null
            }
            $isExplorer = ([string]$row.Proc.Name -ieq 'explorer.exe')
            $askedFor = ($matchBelow[$row.ProcId] -gt 0)
            # a stub is not a process but a grouping: its only job is to show what it holds
            $isStub = $tree.StubIds.Contains($row.ProcId)
            if ($descendants[$row.ProcId] -gt $FoldAbove -and -not $isExplorer -and -not $askedFor -and -not $isStub) {
                [void]$collapsedIds.Add($row.ProcId)
                $currentBranch = $row.ProcId
                $currentIndent = $row.Indent
                $hiddenByBranch[$row.ProcId] = [System.Collections.Generic.List[uint32]]::new()
            }
        }
    }

    $totals = Get-SubtreeTotals -Tree $tree -Ids @($rows | ForEach-Object { $_.ProcId })

    $cells = [System.Collections.Generic.List[object]]::new()
    $index = 0
    foreach ($row in $rows) {
        if ($hiddenIds.Contains($row.ProcId)) { continue }
        $proc = $row.Proc
        $isStub = $tree.StubIds.Contains($row.ProcId)
        if ($isStub) {
            # a placeholder for a parent that has exited: no numbers of its own, it only groups
            $cells.Add([pscustomobject]@{
                Row            = $row
                Index          = $index
                IsContext      = $true
                IsStub         = $true
                Leaf           = $false
                Folded         = $false
                Name           = [string]$proc.Name
                PidText        = ''
                Cpu            = $null
                WorkingSet     = 0.0
                TreeCpu        = if ($hasSample) { [double]$totals[$row.ProcId].Cpu } else { $null }
                TreeRam        = [double]$totals[$row.ProcId].Bytes
                PrioText       = ''
                Access         = ''
                TreeCpuColor   = ''
                TreeRamColor   = ''
            })
            $index++
            continue
        }
        $class = Get-OpenPriorityClass -Proc $proc
        $total = $totals[$row.ProcId]

        # what "cannot open" means for this shell, as far as WMI can tell
        $access = ''
        if ($null -eq $class) {
            if ([int]$proc.SessionId -eq 0) { $access = 'service' } else { $access = 'elevated' }
        }

        # a leaf shows no own share: its aggregate says it all
        $hasChildren = $tree.TreeChildren.ContainsKey($row.ProcId) -and ($tree.TreeChildren[$row.ProcId].Count -gt 0)

        $cells.Add([pscustomobject]@{
            Row            = $row
            Index          = $index
            IsContext      = $row.IsContext
            IsStub         = $false
            Leaf           = -not $hasChildren
            Folded         = $collapsedIds.Contains($row.ProcId)
            Name           = [string]$proc.Name
            PidText        = "[$($row.ProcId)]"
            Cpu            = $proc.CpuPct
            WorkingSet     = [double]$proc.WorkingSetSize
            TreeCpu        = if ($hasSample) { [double]$total.Cpu } else { $null }
            TreeRam        = [double]$total.Bytes
            PrioText       = Get-PriorityTag -Proc $proc -Class $class
            Started        = [datetime]$proc.CreationDate
            Access         = $access
            TreeCpuColor   = ''
            TreeRamColor   = ''
        })
        $index++
    }

    # The aggregates carry the color, against fixed lines (context lines stay dim).
    # RAM is judged against the physical RAM of this machine, the same way CPU is judged
    # against all its cores. The working sets of all processes sum to more than the
    # physical RAM (shared pages count once per process), so they are no reference.
    $sel = @($cells | Where-Object { -not $_.IsContext })
    if ($hasSample) {
        Set-AggregateShading -Cells $sel -ValueProperty 'TreeCpu' -ColorProperty 'TreeCpuColor' -Red 25.0 -Orange 10.0 -Negligible 1.0
    }
    Set-AggregateShading -Cells $sel -ValueProperty 'TreeRam' -ColorProperty 'TreeRamColor' -Red (0.15 * $physicalBytes) -Orange (0.05 * $physicalBytes) -Negligible 100MB

    # All columns start at one offset: just past the widest "tree + name [pid]".
    # Capped, so one very deep or very long line does not push the table off-screen.
    $natural = 0
    foreach ($c in $cells) {
        $w = $c.Row.Indent + $c.Name.Length + 1 + $c.PidText.Length
        if ($w -gt $natural) { $natural = $w }
    }
    $colStart = [Math]::Min($natural + 2, 72)
    $showAccess = @($cells | Where-Object { $_.Access -ne '' }).Count -gt 0

    if ($Pattern) {
        Write-Output "Listing ${cCyan}/${Pattern}/${cReset}"
    } else {
        Write-Output 'Listing all processes'
    }
    Write-Output ''
    # built from its code point so the file stays plain ASCII (Windows PowerShell 5.1 reads such files as ANSI)
    $sumCpu = "$([char]0x2211) CPU%"
    $sumRam = "$([char]0x2211) RAM"
    if ($Ascii) { $sumCpu = 'Tot CPU%'; $sumRam = 'Tot RAM' }
    $header = (' ' * $colStart) + $cDim + $sumCpu.PadLeft(8) + '  ' + 'CPU%'.PadLeft(6) + '  ' + 'Prio'.PadRight(6) + '  ' + $sumRam.PadLeft(10) + '  ' + 'RAM'.PadLeft(10) + '  ' + 'Up'.PadLeft(10)
    if ($showAccess) { $header += '  Access' }
    Write-Output ($header + $cReset)

    foreach ($c in $cells) {
        $dimAll = $c.IsContext
        if ($c.IsStub) {
            # a parent that has exited: dim (bold when its number is the pattern), no pid bracket
            # (the number is in its name), no own numbers - only the totals of the children it
            # brought together
            $stubName = if ($c.Row.IsMatch) { "${cBold}$($c.Name)$cReset" } else { "${cDim}$($c.Name)$cReset" }
            $head = "$($c.Row.Connector)$stubName"
            $pad = ' ' * [Math]::Max(2, $colStart - ($c.Row.Indent + $c.Name.Length))
            $stubCpuRaw = if ($null -ne $c.TreeCpu) { $c.TreeCpu.ToString('F1', $inv).PadLeft(7) + '%' } else { '       -' }
            $stubRamRaw = (Format-Ram $c.TreeRam).PadLeft(10)
            $line = $head + $pad + "${cDim}$stubCpuRaw$cReset" + '  ' + "${cDim}     -$cReset" + '  ' + (' ' * 6) + '  ' + "${cDim}$stubRamRaw$cReset" + '  ' + "${cDim}         -$cReset" + '  ' + (' ' * 10)
            if ($c.Row.GapBefore) { Write-Output '' }
            Write-Output $line
            continue
        }
        $nameText = if ($dimAll) {
            "${cDim}$($c.Name)$cReset"
        } elseif ($c.Row.IsMatch) {
            "${cBold}$($c.Name)$cReset"
        } else {
            $c.Name
        }
        $pidText = "${cDim}$($c.PidText)$cReset"

        if ($null -ne $c.TreeCpu) {
            $treeCpuRaw = $c.TreeCpu.ToString('F1', $inv).PadLeft(7) + '%'
            $cpuRaw = if ($c.Leaf) { '     -' } else { $c.Cpu.ToString('F1', $inv).PadLeft(5) + '%' }
        } else {
            $treeCpuRaw = '       -'
            $cpuRaw = '     -'
        }
        $treeRamRaw = (Format-Ram $c.TreeRam).PadLeft(10)
        $ramRaw = if ($c.Leaf) { '         -' } else { (Format-Ram $c.WorkingSet).PadLeft(10) }
        $prioRaw = $c.PrioText.PadRight(6)
        # how long it has been running; a process that appeared during the listing shows 00:00
        $upRaw = (Format-Up -Started $c.Started -At $now).PadLeft(10)
        # on a dimmed context row the whole line is dim, this column included
        $upCell = if ($dimAll) { "${cDim}$upRaw$cReset" } else { $upRaw }

        # only the numbers are colored, never the whole line - the name carries the selection
        $treeCpuCell = if ($dimAll) { "${cDim}$treeCpuRaw$cReset" } elseif ($c.TreeCpuColor) { "$($c.TreeCpuColor)$treeCpuRaw$cReset" } else { $treeCpuRaw }
        $treeRamCell = if ($dimAll) { "${cDim}$treeRamRaw$cReset" } elseif ($c.TreeRamColor) { "$($c.TreeRamColor)$treeRamRaw$cReset" } else { $treeRamRaw }
        # the own share never draws the eye: dim, and '-' for a leaf
        $cpuCell = "${cDim}$cpuRaw$cReset"
        $ramCell = "${cDim}$ramRaw$cReset"
        $prioColor = ''
        if ($dimAll) {
            $prioColor = $cDim
        } elseif ($c.PrioText -eq 'Above') {
            $prioColor = $cYellow
        } elseif ($c.PrioText -eq 'High') {
            $prioColor = $cOrange
        } elseif ($c.PrioText -eq 'RT') {
            $prioColor = $cRed
        } elseif ($c.PrioText -eq 'Below' -or $c.PrioText -eq 'Idle') {
            $prioColor = $cDim
        }
        $prioCell = if ($prioColor) { "$prioColor$prioRaw$cReset" } else { $prioRaw }

        $head = "$($c.Row.Connector)$nameText $pidText"
        $pad = ' ' * [Math]::Max(2, $colStart - ($c.Row.Indent + $c.Name.Length + 1 + $c.PidText.Length))
        $line = $head + $pad + $treeCpuCell + '  ' + $cpuCell + '  ' + $prioCell + '  ' + $treeRamCell + '  ' + $ramCell + '  ' + $upCell
        if ($showAccess) {
            # 'elevated' has a consequence (mkill and mpin will be refused on it), so it is the one
            # tag that gets a color; 'service' is ordinary background and stays dim
            $accessCell = if ($c.Access -eq 'elevated') { "${cYellow}$($c.Access)$cReset" } elseif ($c.Access) { "${cDim}$($c.Access)$cReset" } else { '' }
            $line += '  ' + $accessCell
        }

        if ($c.Row.GapBefore) { Write-Output '' }
        Write-Output $line
        if ($c.Folded) {
            # a folded branch in one line, printed where its last child would have been, so the
            # branch's following siblings stay at their own level. The note says how many processes
            # are hidden and what they add up to: the subtree minus the branch's own share (which
            # is on its row). Numbers sit exactly under the columns above.
            $branchId = $c.Row.ProcId
            $hidden = $hiddenByBranch[$branchId].Count
            $nouns = if ($hidden -eq 1) { 'process' } else { 'processes' }
            $connector = $c.Row.ChildConnector
            $connectorWidth = $c.Row.Indent + $theme.ConnectorWidth
            $label = "$hidden $nouns hidden"
            $labelPad = ' ' * [Math]::Max(2, $colStart - ($connectorWidth + $label.Length))
            $hiddenCpuRaw = if ($null -ne $c.TreeCpu) { ($c.TreeCpu - $c.Cpu).ToString('F1', $inv).PadLeft(7) + '%' } else { '       -' }
            $hiddenRamRaw = (Format-Ram ($c.TreeRam - $c.WorkingSet)).PadLeft(10)
            $hiddenLine = "${connector}${cDim}${label}$cReset" + $labelPad +
                "${cDim}$hiddenCpuRaw$cReset" + '  ' + (' ' * 6) + '  ' + (' ' * 6) + '  ' + "${cDim}$hiddenRamRaw$cReset" + '  ' + (' ' * 10) + '  ' + (' ' * 10)
            Write-Output $hiddenLine
        }
    }
    Write-Output ''

    # Summary: the selection's own numbers, each process counted once (with a pattern: matches + their trees).
    # A folded tree is still part of the total, so its processes are counted and the fact is
    # said out loud - otherwise the summary would quietly contradict the row above it.
    $ctxCount = $cells.Count - $sel.Count
    $shownRam = ($sel | Measure-Object -Property WorkingSet -Sum).Sum
    $shownCpu = 0.0
    if ($hasSample) { $shownCpu = ($sel | Where-Object { $null -ne $_.Cpu } | Measure-Object -Property Cpu -Sum).Sum }
    $hiddenCount = 0; $hiddenRam = 0.0; $hiddenCpu = 0.0; $branchCount = 0
    foreach ($branchId in $hiddenByBranch.Keys) {
        $branchCount++
        foreach ($id in $hiddenByBranch[$branchId]) {
            $hiddenCount++
            $hiddenRam += [double]$tree.ByPid[$id].WorkingSetSize
            if ($hasSample -and $null -ne $tree.ByPid[$id].CpuPct) { $hiddenCpu += [double]$tree.ByPid[$id].CpuPct }
        }
    }
    $ramSum = $shownRam + $hiddenRam
    $cpuSum = $shownCpu + $hiddenCpu
    $count = $sel.Count + $hiddenCount
    # free physical RAM, so the total can be read against what is left on the machine
    $totalsText = ''
    if ($hasSample) {
        $totalsText += 'cpu ' + $cpuSum.ToString('F1', $inv) + '%, '
    }
    $totalsText += 'ram ' + (Format-Ram $ramSum)
    if ($os -and $os.FreePhysicalMemory) { $totalsText += ', ' + (Format-Ram ([double]$os.FreePhysicalMemory * 1KB)) + ' free' }
    $foldText = ''
    if ($hiddenCount -gt 0) {
        $foldText = "$branchCount " + $(if ($branchCount -eq 1) { 'branch' } else { 'branches' }) + " folded ($hiddenCount " + $(if ($hiddenCount -eq 1) { 'process' } else { 'processes' }) + ')'
    }
    if ($Pattern) {
        $parts = @("${cBold}${matchedCount}$cReset matched", "$count in selection")
        $stubCount = @($cells | Where-Object { $_.IsStub }).Count
        $ctxShown = $ctxCount - $stubCount
        if ($ctxShown -gt 0) { $parts += "$ctxShown " + $(if ($ctxShown -eq 1) { 'parent' } else { 'parents' }) + ' as context' }
        if ($stubCount -gt 0) { $parts += "$stubCount " + $(if ($stubCount -eq 1) { 'exited parent' } else { 'exited parents' }) }
        if ($foldText) { $parts += $foldText }
        $summary = $parts -join ', '
    } else {
        $summary = "${cBold}$count$cReset processes"
        if ($foldText) { $summary += ", $foldText" }
    }
    Write-Output ''
    if ($hiddenCount -gt 0) {
        Write-Output "${cDim}There are hidden processes. Query on their parent to open a branch, or use -Full to show all.$cReset"
    }
    Write-Output "Summary: $summary  ${cDim}($totalsText)$cReset"
}

Invoke-List
