# Nvidia Log Watch

Some NVIDIA drivers (reported on 621.14 and 621.24) keep writing to a log file while the PC is idle. This tool watches that file and tells you whether your driver still does it.

Watched file:

```
C:\ProgramData\NVIDIA Corporation\nvtopps\nct\nvlog.nvlgstg
```

## Use

1. Run `NvLogWatch.exe`, or from the source:

```
powershell -ExecutionPolicy Bypass -File .\NvLogWatch.ps1
```

2. Leave the PC idle. Ten minutes is plenty.
3. Press **Ctrl+C** to get the verdict.

Every write is shown on screen and saved to `NvLogWatch_<date>.csv` next to the program. Under one write per minute counts as normal.

Options: `-Path` (watch a different file), `-PollMs`, `-SummarySec`, `-Quiet`.

## Requirements

Windows and an NVIDIA GPU with its driver. If you need the driver, the NVIDIA App installs it:

```
winget search "NVIDIA App"
```

or download it from https://www.nvidia.com/Download/index.aspx

## Setup
Run Nvidia-Log-Watch-Setup-Check.exe from the same folder as the program. It shows what is missing and has a button to get each item.
