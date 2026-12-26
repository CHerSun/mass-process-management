# mass-process-management

A personal set of PowerShell scripts to manage processes in bulk on Windows.

Windows has no good command-line tooling for that. Task Manager is all clicking, and `tasklist` / `taskkill` do not show a tree. Meanwhile programs spawn a lot of processes - like ZCode, which spawns 44 for me - and I don't want to herd them by hand every time I want something done to them.

![mps listing the processes of one program](docs/mps.png)

## The tools

Each tool takes a regular expression (or a pid) and acts on the whole process tree below what it selects, because on Windows killing a parent leaves its children running.

| Tool    | What it does                                                                                                                                              |
|---------|-----------------------------------------------------------------------------------------------------------------------------------------------------------|
| `mps`   | **mass ps** - lists processes as a tree. The companion to look first: it shows exactly what `mkill` or `mpin` would act on. Orphaned processes are easy to find, because their already exited parents are shown as `<exited N>`. |
| `mpin`  | **mass pin** - sets CPU affinity and priority for a whole tree, to keep background processes contained. Especially things heavy on CPU, like video encoding or 3D rendering. |
| `mkill` | **mass kill** - kills stray things en masse, together with everything they started.                                                                      |

`_proctree.ps1` is the base script library the three share: selection, tree building and output. Keep it next to them.

The `m` stands for *mass*. It also keeps the names clear of PowerShell's built-in `ps` and `kill` aliases.

One of the goals is that the output looks pleasing. To my liking, at least.

## Install

1. Get the four files - `mps.ps1`, `mpin.ps1`, `mkill.ps1` and `_proctree.ps1` - from a [release](../../releases/latest) or straight from the repository, and put them in any folder that is on your `PATH`.
2. Let PowerShell run scripts: `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`. Files that arrived in a zip from the browser may also need `Unblock-File`.
3. Type `mps`, `mpin` or `mkill` in a PowerShell console.

The scripts run in PowerShell 7 (colours need 7.2 or later) and in Windows PowerShell 5.1.

## Usage

```powershell
mps                            # the whole tree, with bushy branches folded
mps steam                      # every steam.exe in bold with its tree, the parents above it dimmed
mkill node -DryRun             # look first: what mkill would kill
mkill node                     # kill node.exe and everything it started
mpin ffmpeg Idle -Cpus 0-1     # keep the video encoder on two cores, at the lowest priority
mpin blender BelowNormal -Cpus 2,3
```

A bare number is a pid: `mkill 14052` kills what that process started, even if it has exited itself.

Every argument is explained in the scripts themselves: `mps -h`, `mpin -h`, `mkill -h` (or `-?`). That is also where the columns, the colours and the few things `mkill` refuses to do are described.

## Contributing

Issues and pull requests are welcome - see [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
