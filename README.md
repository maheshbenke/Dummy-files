# Dummy-files

`DummyFiles.ps1` generates random-data files with unique timestamped names, grouped into 5-minute folders, and cleans up old ones. Works with Windows PowerShell 5.1 and PowerShell 7.

```powershell
# 5 files of 10 MB each
.\DummyFiles.ps1 -Size 10MB -Count 5

# One 1 MB file every 60 seconds for 20 minutes, into D:\Test
.\DummyFiles.ps1 -Path D:\Test -DurationMinutes 20 -IntervalSeconds 60

# Disk throughput: 50 MB/s
.\DummyFiles.ps1 -Size 1GB -MaxBytesPerSecond 50MB -WriteThrough

# IOPS: 500 writes of 4 KB per second (about 2 MB/s)
.\DummyFiles.ps1 -Size 100MB -BlockSize 4KB -MaxIOPS 500 -WriteThrough

# Same throughput cap expressed per minute
.\DummyFiles.ps1 -Size 100MB -Count 10 -MaxBytesPerMinute 300MB

# 30 files per minute (one every 2 seconds) for 10 minutes
.\DummyFiles.ps1 -FilesPerMinute 30 -DurationMinutes 10

# Preview, then delete files older than a date/time (local time)
.\DummyFiles.ps1 -Path D:\Test -Cleanup -OlderThan "2026-12-29 18:00" -WhatIf
.\DummyFiles.ps1 -Path D:\Test -Cleanup -OlderThan (Get-Date).AddHours(-2)
```

Output layout: `DummyData\20261229_2050\dummy_20261229_205243_281.dat`

Cleanup judges age by the timestamp in the file name, only deletes files matching this pattern, and removes folders it empties.

Run `Get-Help .\DummyFiles.ps1 -Detailed` for all options.