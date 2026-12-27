<#
_proctree.ps1 - the shared base of mpin.ps1, mps.ps1 and mkill.ps1.

Not a command. Each script dot-sources it into its own script scope (so nothing
leaks into the interactive session); it only defines functions:

  New-ProcRegex        compile the pattern; refuse one that matches every name
  Find-ProcMatches     the pids a pattern selects (a name regex, or a bare number = pid)
  Get-LogicalCpuCount  true logical processor count
  New-ProcTheme        ANSI colors + tree glyphs
  Get-ProcSnapshot     Win32_Process rows, optionally with a CPU% sample
  Get-ProcTree         expand seeds to their whole descendant tree
  Get-ProcTreeRows     flatten that tree in print order
  Show-ToolHelp        print a tool's header comment, which is its help text (-h)

Selection model, identical for all three tools: the regex hits ("matches", shown
bold) plus every descendant of theirs ("targets"). Windows does not tie a child's
lifetime to its parent's, so an action must always cover the full subtree.
A parent link is trusted only if the parent is older than the child - Windows
reuses PIDs aggressively, and an orphan's ParentProcessId may name a stranger.

Version 0.3.0 - home and releases: https://github.com/CHerSun/mass-process-management
#>

function New-ProcRegex {
    param([string]$Pattern, [string]$Verb)

    # Compiled once up front: a bad pattern must fail before anything is touched.
    try {
        $regex = [regex]::new($Pattern, [Text.RegularExpressions.RegexOptions]::IgnoreCase)
    } catch {
        $reason = if ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message }
        throw "Invalid regex pattern '$Pattern': $reason"
    }
    if ($regex.IsMatch('')) {
        # e.g. 'zcode|' or '(zcode)?' - these would hit every process on the machine
        throw "Regex pattern '$Pattern' matches every process name - refusing to $Verb everything."
    }
    return $regex
}

function Find-ProcMatches {
    param([object[]]$Snapshot, [string]$Pattern, [regex]$NameRegex)

    # The one selection rule shared by mpin, mps and mkill. Returns the pids the pattern selects:
    #  - a name pattern: every process whose image name matches (as before)
    #  - a bare number (e.g. '14052'): every process whose pid OR parent pid is that number.
    #    The parent-pid half needs no special case for a parent that has exited: its children
    #    still carry its number as ParentProcessId, so 'mkill 14052' selects what that launcher
    #    left behind, and 'mkill 788' selects wininit.exe and its direct children.
    # What is then ACTED ON is the selection plus all its descendants (the tree, as for a name),
    # so a pid selects a tree, not a process - to kill exactly one process use Stop-Process.
    # A number can never select "everything", so the match-all guard in New-ProcRegex is kept
    # for names only and a pid pattern is never handed to it as a regex.
    # Returns a HashSet[uint32]. The comma is essential: without it PowerShell unrolls a one-element
    # list to a bare number and an empty one to $null, and the caller's .Contains breaks.
    $pids = [System.Collections.Generic.HashSet[uint32]]::new()
    if ($Pattern -match '^\d+$') {
        $wanted = [uint32]$Pattern
        foreach ($proc in $Snapshot) {
            if ([uint32]$proc.ProcessId -eq $wanted -or [uint32]$proc.ParentProcessId -eq $wanted) { [void]$pids.Add([uint32]$proc.ProcessId) }
        }
        return ,$pids
    }
    foreach ($proc in $Snapshot) {
        if ($proc.Name -and $NameRegex.IsMatch($proc.Name)) { [void]$pids.Add([uint32]$proc.ProcessId) }
    }
    return ,$pids
}

function Show-ToolHelp {
    param([string]$Path)

    # The header comment of a tool is its help text, written to be read as it is. The same
    # comment is comment-based help, so PowerShell's own view of it ('-?', 'help <tool>') shows
    # the same text; the keyword lines are not printed here.
    $text = [IO.File]::ReadAllText($Path)
    $start = $text.IndexOf('<#')
    $end = $text.IndexOf('#>')
    if ($start -lt 0 -or $end -le $start) { return }
    foreach ($helpLine in ($text.Substring($start + 2, $end - $start - 2).Trim() -split '\r?\n')) {
        if ($helpLine -match '^\.(SYNOPSIS|DESCRIPTION|PARAMETER|EXAMPLE)\b') { continue }
        Write-Output $helpLine.TrimEnd()
    }
}

function Get-LogicalCpuCount {
    # Win32_ComputerSystem reports true system logical processors even when this
    # shell itself is already pinned to a subset of CPUs ([Environment]::ProcessorCount
    # would answer with the size of that subset).
    $totalCpus = (Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue).NumberOfLogicalProcessors
    if (-not $totalCpus) { $totalCpus = [Environment]::ProcessorCount }
    return [int]$totalCpus
}

function New-ProcTheme {
    param([switch]$Ascii)

    # ANSI colors (pwsh 7+ automatically strips $PSStyle when output is redirected)
    $useStyle = ($PSVersionTable.PSVersion.Major -ge 7) -and ($null -ne (Get-Variable -Name PSStyle -ErrorAction SilentlyContinue))
    if ($useStyle) {
        $cReset  = $PSStyle.Reset
        $cBold   = $PSStyle.Bold
        $cDim    = $PSStyle.Foreground.BrightBlack
        $cGreen  = $PSStyle.Foreground.Green
        $cYellow = $PSStyle.Foreground.Yellow
        $cRed    = $PSStyle.Foreground.Red
        $cCyan   = $PSStyle.Foreground.Cyan
        $cOrange = $PSStyle.Foreground.FromRgb(255, 140, 0)
    } else {
        $cReset = $cBold = $cDim = $cGreen = $cYellow = $cRed = $cCyan = $cOrange = ''
    }

    $useUnicode = (-not $Ascii) -and ([Console]::OutputEncoding.WebName -eq 'utf-8')
    if ($useUnicode) {
        $glyphMid  = "$([char]0x251C)$([char]0x2500) "
        $glyphEnd  = "$([char]0x2514)$([char]0x2500) "
        $glyphPipe = "$([char]0x2502)  "
        $glyphGap  = '   '
    } else {
        $glyphMid  = '|-- '
        $glyphEnd  = '\-- '
        $glyphPipe = '|   '
        $glyphGap  = '    '
    }

    return [pscustomobject]@{
        Reset  = $cReset
        Bold   = $cBold
        Dim    = $cDim
        Green  = $cGreen
        Yellow = $cYellow
        Red    = $cRed
        Cyan   = $cCyan
        Orange = $cOrange

        GlyphMid  = $glyphMid
        GlyphEnd  = $glyphEnd
        GlyphPipe = $glyphPipe
        GlyphGap  = $glyphGap

        # Visible widths, for callers that align columns after the tree
        PipeWidth      = $glyphPipe.Length
        ConnectorWidth = $glyphEnd.Length
    }
}

function Get-ProcSnapshot {
    param([ValidateRange(0, [int]::MaxValue)][int]$SampleMs = 0)

    # One Win32_Process read. Its fields cover 100% of processes, including the
    # ones Get-Process is not allowed to open (Priority there is the raw base
    # priority, readable where the priority class is not).
    #
    # Openable is a free guess at "this shell can open the process": WMI could read
    # the command line or image path of every such process and of no other (measured
    # 314/314) - except a process in its first moments, which has neither yet.
    #
    # With -SampleMs: a second read, CpuPct attached to every row (percent of
    # the whole machine, Task Manager style). The provider walks the process
    # table during the call, so time-stamp whole calls and use the midpoint
    # between the two reads as the sample interval.
    if ($SampleMs -gt 0) {
        $t0 = Get-Date
        $first = @{}
        foreach ($p in (Get-CimInstance Win32_Process)) { $first[[uint32]$p.ProcessId] = $p }
        $t1 = Get-Date
        Start-Sleep -Milliseconds $SampleMs
    }
    $t2 = Get-Date
    $all = @(Get-CimInstance Win32_Process)
    $t3 = Get-Date

    if ($SampleMs -gt 0) {
        # midpoint to midpoint: the mean of start-to-start and end-to-end
        $elapsed = (($t2 - $t0).TotalSeconds + ($t3 - $t1).TotalSeconds) / 2
        $logical = Get-LogicalCpuCount
    }

    $rows = [System.Collections.Generic.List[object]]::new()
    foreach ($p in $all) {
        $cpu = $null
        if ($SampleMs -gt 0) {
            $cpu = 0.0
            $prev = $first[[uint32]$p.ProcessId]
            if ($prev -and ($prev.CreationDate -eq $p.CreationDate)) {
                # CPU times are 100 ns units; a process born between the two reads counts as 0
                $delta = ([double]$p.UserModeTime + [double]$p.KernelModeTime) - ([double]$prev.UserModeTime + [double]$prev.KernelModeTime)
                if ($delta -gt 0 -and $elapsed -gt 0) {
                    $cpu = $delta / ($elapsed * 1e7) * 100 / $logical
                }
            }
        }
        $rows.Add([pscustomobject]@{
            ProcessId       = $p.ProcessId
            ParentProcessId = $p.ParentProcessId
            Name            = $p.Name
            CreationDate    = $p.CreationDate
            SessionId       = $p.SessionId
            Priority        = $p.Priority
            Openable        = [bool]($p.ExecutablePath -or $p.CommandLine)
            WorkingSetSize  = $p.WorkingSetSize
            CpuPct          = $cpu
        })
    }
    return $rows
}

function Get-ProcTree {
    param(
        [object[]]$Snapshot,
        [uint32[]]$SeedIds,
        [switch]$WithAncestors,
        [switch]$WithStubs,
        [datetime]$BootTime = [datetime]::MinValue
    )

    $byPid = @{}
    $childrenByPid = @{}
    foreach ($proc in $Snapshot) {
        $procId = [uint32]$proc.ProcessId
        $parentId = [uint32]$proc.ParentProcessId
        $byPid[$procId] = $proc
        if (-not $childrenByPid.ContainsKey($parentId)) {
            $childrenByPid[$parentId] = [System.Collections.Generic.List[object]]::new()
        }
        $childrenByPid[$parentId].Add($proc)
    }

    $targetIds = [System.Collections.Generic.HashSet[uint32]]::new()
    $queue = [System.Collections.Generic.Queue[uint32]]::new()
    foreach ($seed in $SeedIds) {
        if ($targetIds.Add($seed)) { $queue.Enqueue($seed) }
    }

    # Expand to all valid descendants (guarding against Windows PID reuse via CreationDate)
    $treeChildren = @{}
    $hasValidParentInTree = [System.Collections.Generic.HashSet[uint32]]::new()

    while ($queue.Count -gt 0) {
        $curId = $queue.Dequeue()
        $curProc = $byPid[$curId]
        if (-not $childrenByPid.ContainsKey($curId)) { continue }

        foreach ($child in $childrenByPid[$curId]) {
            $childId = [uint32]$child.ProcessId
            if ($childId -eq $curId) { continue }
            if ($curProc.CreationDate -and $child.CreationDate -and ($child.CreationDate -lt $curProc.CreationDate)) {
                continue
            }
            if (-not $treeChildren.ContainsKey($curId)) {
                $treeChildren[$curId] = [System.Collections.Generic.List[uint32]]::new()
            }
            if (-not $treeChildren[$curId].Contains($childId)) {
                $treeChildren[$curId].Add($childId)
            }
            [void]$hasValidParentInTree.Add($childId)
            if ($targetIds.Add($childId)) {
                $queue.Enqueue($childId)
            }
        }
    }

    $roots = @(
        foreach ($procId in $targetIds) {
            if (-not $hasValidParentInTree.Contains($procId)) { $byPid[$procId] }
        }
    ) | Sort-Object CreationDate, ProcessId
    $roots = @($roots)

    $contextIds = [System.Collections.Generic.HashSet[uint32]]::new()
    if ($WithAncestors -and $roots.Count -gt 0) {
        # Hang each root's ancestor chain above it, dimmed context for mps. Only the
        # chain itself - no siblings. Chains that share an ancestor merge there.
        $topIds = [System.Collections.Generic.HashSet[uint32]]::new()
        foreach ($r in $roots) { [void]$topIds.Add([uint32]$r.ProcessId) }

        foreach ($r in $roots) {
            $curId = [uint32]$r.ProcessId
            while ($true) {
                $cur = $byPid[$curId]
                $parentId = [uint32]$cur.ParentProcessId
                # 0 (Idle) and 4 (System) are everyone's ancestors - no information in them
                if ($parentId -le 4 -or -not $byPid.ContainsKey($parentId)) { break }
                $parent = $byPid[$parentId]
                if ($cur.CreationDate -and $parent.CreationDate -and ($cur.CreationDate -lt $parent.CreationDate)) { break }

                if (-not $treeChildren.ContainsKey($parentId)) {
                    $treeChildren[$parentId] = [System.Collections.Generic.List[uint32]]::new()
                }
                if (-not $treeChildren[$parentId].Contains($curId)) {
                    $treeChildren[$parentId].Add($curId)
                }
                [void]$topIds.Remove($curId)

                if ($contextIds.Contains($parentId) -or $targetIds.Contains($parentId)) { break }
                [void]$contextIds.Add($parentId)
                [void]$topIds.Add($parentId)
                $curId = $parentId
            }
        }

        $roots = @(
            foreach ($procId in $topIds) { $byPid[$procId] }
        ) | Sort-Object CreationDate, ProcessId
        $roots = @($roots)
    }

    # Stub parents (opt-in, mps only). Windows keeps only a parent PID, and a launcher that has
    # exited leaves its children looking unrelated: 'conhost.exe' and the 'git.exe' it hosts
    # print as two separate roots. When two or more processes point at the same pid that is not
    # running, that pid was one parent, so a placeholder row brings them back under it. A single
    # orphan gets none in a full listing: an app whose launcher exited is normal and a stub would
    # only be noise. With -WithAncestors (a listing with a pattern) the parents of the selection
    # are drawn anyway, so the exited parent of a single selected process gets its row as well.
    # Two groups get none either: children that all started within the first two minutes after
    # boot ($BootTime; the session's own launchers - smss, winlogon's, csrss's - exit by design,
    # and a stub there would sit on top of the whole system and desktop trees), and children
    # that were not all started within ten minutes of each other (pids are reused, so a long
    # span means two different parents that happened to get the same number).
    $stubIds = [System.Collections.Generic.HashSet[uint32]]::new()
    if ($WithStubs) {
        # how many children a dead parent pid needs for a row: one is enough where the parents
        # are drawn anyway (see above)
        $minKids = 2
        if ($WithAncestors) { $minKids = 1 }
        $byDeadPid = @{}
        foreach ($procId in $targetIds) {
            $me = $byPid[$procId]
            $parentId = [uint32]$me.ParentProcessId
            if ($parentId -le 4 -or $byPid.ContainsKey($parentId)) { continue }
            if (-not $byDeadPid.ContainsKey($parentId)) { $byDeadPid[$parentId] = [System.Collections.Generic.List[uint32]]::new() }
            $byDeadPid[$parentId].Add($procId)
        }
        $stubByPid = @{}
        foreach ($parentId in @($byDeadPid.Keys)) {
            $kids = @($byDeadPid[$parentId] | Sort-Object { $byPid[$_].CreationDate })
            if ($kids.Count -lt $minKids) { continue }
            $first = $byPid[$kids[0]].CreationDate
            $last = $byPid[$kids[-1]].CreationDate
            if ($first -and $last -and (($last - $first).TotalMinutes -gt 10)) { continue }
            if ($BootTime -ne [datetime]::MinValue -and $last -and (($last - $BootTime).TotalSeconds -lt 120)) { continue }
            $stubByPid[$parentId] = [pscustomobject]@{
                ProcessId       = $parentId
                ParentProcessId = [uint32]0
                Name            = "<exited $parentId>"
                CreationDate    = $first
                SessionId       = $byPid[$kids[0]].SessionId
                Priority        = $null
                ExecutablePath  = $null
                CommandLine     = $null
                Openable        = $false
                WorkingSetSize  = [uint64]0
                CpuPct          = $null
                IsStub          = $true
            }
            [void]$stubIds.Add($parentId)
        }
        if ($stubIds.Count -gt 0) {
            # only processes that are printed as roots may move under a stub; a child that already
            # hangs under a live parent stays where it is
            $rootIds = [System.Collections.Generic.HashSet[uint32]]::new()
            foreach ($r in $roots) { [void]$rootIds.Add([uint32]$r.ProcessId) }
            $adopted = [System.Collections.Generic.HashSet[uint32]]::new()
            foreach ($parentId in $stubIds) {
                $treeChildren[$parentId] = [System.Collections.Generic.List[uint32]]::new()
                foreach ($kid in $byDeadPid[$parentId]) {
                    if (-not $rootIds.Contains($kid)) { continue }
                    $treeChildren[$parentId].Add($kid)
                    [void]$adopted.Add($kid)
                }
            }
            # a stub that ended up with fewer children than that is not worth a row
            foreach ($parentId in @($stubIds)) {
                if ($treeChildren[$parentId].Count -lt $minKids) {
                    [void]$stubIds.Remove($parentId)
                    $null = $treeChildren.Remove($parentId)
                } else {
                    $byPid[$parentId] = $stubByPid[$parentId]
                }
            }
            $roots = @(
                foreach ($r in $roots) {
                    if ($adopted.Contains([uint32]$r.ProcessId) -and $stubIds.Contains([uint32]$byPid[[uint32]$r.ProcessId].ParentProcessId)) { continue }
                    $r
                }
            )
            $roots = @(@($roots) + @($stubIds | ForEach-Object { $stubByPid[$_] })) | Sort-Object CreationDate, ProcessId
            $roots = @($roots)
        }
    }

    return [pscustomobject]@{
        ByPid         = $byPid
        ChildrenByPid = $childrenByPid
        TargetIds     = $targetIds
        ContextIds    = $contextIds
        TreeChildren  = $treeChildren
        Roots         = $roots
        StubIds       = $stubIds
    }
}

function Get-ProcTreeRows {
    param($Tree, $Theme, [System.Collections.Generic.HashSet[uint32]]$MatchedIds)

    # Flattens the tree in print order. Every row carries its rendered connector
    # and Indent (the connector's visible width), so callers only format the node.
    $rows = [System.Collections.Generic.List[object]]::new()
    $visited = [System.Collections.Generic.HashSet[uint32]]::new()
    $treeChildren = $Tree.TreeChildren
    $contextIds = $Tree.ContextIds

    # Explicit stack of frames: id, prefix, isRoot, isLast, depth, printedParentId
    $stack = [System.Collections.Generic.Stack[object]]::new()
    $roots = @($Tree.Roots)
    for ($i = $roots.Count - 1; $i -ge 0; $i--) {
        [object[]]$frame = @([uint32]$roots[$i].ProcessId, '', $true, $true, 0, [uint32]0)
        $stack.Push($frame)
    }

    $rootIndex = 0
    $prevHadChildren = $false
    while ($stack.Count -gt 0) {
        [object[]]$frame = $stack.Pop()
        $procId = [uint32]$frame[0]
        $prefix = [string]$frame[1]
        $isRoot = [bool]$frame[2]
        $isLast = [bool]$frame[3]
        $depth = [int]$frame[4]
        $printedParentId = [uint32]$frame[5]
        if (-not $visited.Add($procId)) { continue }

        $hasChildren = $treeChildren.ContainsKey($procId) -and ($treeChildren[$procId].Count -gt 0)
        $gapBefore = $false
        if ($isRoot) {
            $gapBefore = ($rootIndex -gt 0) -and ($prevHadChildren -or $hasChildren)
            $rootIndex++
            $prevHadChildren = $hasChildren
        }

        $connector = ''
        $indent = 0
        if (-not $isRoot) {
            $glyph = if ($isLast) { $Theme.GlyphEnd } else { $Theme.GlyphMid }
            $connector = "$($Theme.Dim)$prefix$glyph$($Theme.Reset)"
            $indent = ($depth - 1) * $Theme.PipeWidth + $Theme.ConnectorWidth
        }

        $rows.Add([pscustomobject]@{
            ProcId    = $procId
            Proc      = $Tree.ByPid[$procId]
            IsRoot    = $isRoot
            IsMatch   = $MatchedIds.Contains($procId)
            IsContext = $contextIds.Contains($procId)
            GapBefore = $gapBefore
            Connector = $connector
            Indent    = $indent
            # the parent as PRINTED (0 for a root). This is the tree the reader sees: it can differ
            # from the process table's ParentProcessId, which is refused when the pid was reused.
            ParentId  = $printedParentId
        })

        if ($hasChildren) {
            $childProcs = @($treeChildren[$procId] | ForEach-Object { $Tree.ByPid[$_] } | Sort-Object CreationDate, ProcessId)
            $nextPrefix = if ($isRoot) {
                ''
            } elseif ($isLast) {
                $prefix + $Theme.GlyphGap
            } else {
                $prefix + $Theme.GlyphPipe
            }
            # the connector a child of this row starts with (its prefix plus the end glyph), for
            # callers that print an extra line under a branch as if it were its last child
            $rows[$rows.Count - 1] | Add-Member -NotePropertyName ChildConnector -NotePropertyValue "$($Theme.Dim)$nextPrefix$($Theme.GlyphEnd)$($Theme.Reset)"
            for ($i = $childProcs.Count - 1; $i -ge 0; $i--) {
                [object[]]$childFrame = @([uint32]$childProcs[$i].ProcessId, $nextPrefix, $false, ($i -eq ($childProcs.Count - 1)), ($depth + 1), $procId)
                $stack.Push($childFrame)
            }
        }
    }
    return $rows
}
