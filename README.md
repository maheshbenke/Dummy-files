# Dummy-files

`DummyFiles.ps1` generates random-data files with unique timestamped names, grouped into 5-minute folders, and cleans up old ones. Works with Windows PowerShell 5.1 and PowerShell 7.

```powershell
# 5 files of 10 MB each
.\DummyFiles.ps1 -Size 10MB -Count 5

# One 1 MB file every 60 seconds for 20 minutes, into D:\Test
.\DummyFiles.ps1 -Path D:\Test -DurationMinutes 20 -IntervalSeconds 60

# Preview, then delete files older than a date/time (local time)
.\DummyFiles.ps1 -Path D:\Test -Cleanup -OlderThan "2026-12-29 18:00" -WhatIf
.\DummyFiles.ps1 -Path D:\Test -Cleanup -OlderThan (Get-Date).AddHours(-2)
```

Output layout: `DummyData\20261229_2050\dummy_20261229_205243_281.dat`

Cleanup judges age by the timestamp in the file name, only deletes files matching this pattern, and removes folders it empties.

Run `Get-Help .\DummyFiles.ps1 -Detailed` for all options.