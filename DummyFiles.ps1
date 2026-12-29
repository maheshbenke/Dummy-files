<#
.SYNOPSIS
    Generates timestamped dummy files in time-window folders, or cleans up old ones.

.DESCRIPTION
    Generate (default): writes files of random data named dummy_yyyyMMdd_HHmmss_fff.dat
    into folders named yyyyMMdd_HHmm, one folder per time window (5 minutes by default).

    Cleanup (-Cleanup): deletes generated files whose name timestamp is earlier than
    -OlderThan, then removes folders emptied by the deletion. Other files are not touched.

    All timestamps are local time.

.PARAMETER Path
    Root output folder. Default: .\DummyData

.PARAMETER Size
    Size of each file, e.g. 500KB, 10MB, 1GB. Default: 1MB

.PARAMETER Count
    Files per batch. Default: 1

.PARAMETER DurationMinutes
    Keep creating batches for this long. 0 (default) creates a single batch.

.PARAMETER IntervalSeconds
    Pause between batches when -DurationMinutes is used. Default: 30, or 0 when
    any rate limit below is given.

.PARAMETER MaxBytesPerSecond
    Disk write throughput cap, e.g. 500KB or 50MB. 0 (default) is unlimited.

.PARAMETER MaxBytesPerMinute
    The same cap expressed per minute, e.g. 300MB. Use only one of the two.

.PARAMETER MaxIOPS
    Cap on write operations per second. Each operation writes -BlockSize bytes, so
    throughput is at most MaxIOPS x BlockSize. 0 (default) is unlimited. File create
    and other metadata I/O is not counted.

.PARAMETER BlockSize
    Bytes per write operation, e.g. 4KB, 64KB, 1MB (max 64MB). Default: 1MB, or
    smaller when needed to keep a throughput cap smooth.

.PARAMETER WriteThrough
    Ask the OS to commit each write to disk instead of only caching it, so that
    the limits and reported figures reflect disk I/O more closely.

.PARAMETER FilesPerMinute
    Cap on how many files are started per minute, evenly spaced. 0 (default) is
    unlimited. With -DurationMinutes, no paced file starts after the duration ends.

.PARAMETER FolderMinutes
    Length of each folder's time window. Default: 5

.PARAMETER Cleanup
    Switch to cleanup mode.

.PARAMETER OlderThan
    Cleanup cutoff, e.g. "2026-12-29 18:00" or (Get-Date).AddHours(-2)

.EXAMPLE
    .\DummyFiles.ps1 -Size 10MB -Count 5

.EXAMPLE
    .\DummyFiles.ps1 -Size 1MB -DurationMinutes 20 -IntervalSeconds 60

.EXAMPLE
    .\DummyFiles.ps1 -Size 1GB -MaxBytesPerSecond 50MB -WriteThrough

.EXAMPLE
    .\DummyFiles.ps1 -Size 100MB -BlockSize 4KB -MaxIOPS 500 -WriteThrough

.EXAMPLE
    .\DummyFiles.ps1 -FilesPerMinute 30 -DurationMinutes 10

.EXAMPLE
    .\DummyFiles.ps1 -Cleanup -OlderThan "2026-12-29 18:00" -WhatIf
#>
[CmdletBinding(DefaultParameterSetName = 'Generate', SupportsShouldProcess)]
param(
    [string]$Path = (Join-Path '.' 'DummyData'),

    [Parameter(ParameterSetName = 'Generate')]
    [ValidateRange(0, 1099511627776)]
    [long]$Size = 1MB,

    [Parameter(ParameterSetName = 'Generate')]
    [ValidateRange(1, 100000)]
    [int]$Count = 1,

    [Parameter(ParameterSetName = 'Generate')]
    [ValidateRange(0, 525600)]
    [int]$DurationMinutes = 0,

    [Parameter(ParameterSetName = 'Generate')]
    [ValidateRange(0, 86400)]
    [int]$IntervalSeconds = 30,

    [Parameter(ParameterSetName = 'Generate')]
    [ValidateRange(0, 1099511627776)]
    [long]$MaxBytesPerSecond = 0,

    [Parameter(ParameterSetName = 'Generate')]
    [ValidateRange(0, 1099511627776)]
    [long]$MaxBytesPerMinute = 0,

    [Parameter(ParameterSetName = 'Generate')]
    [ValidateRange(0, 1000000)]
    [int]$MaxIOPS = 0,

    [Parameter(ParameterSetName = 'Generate')]
    [ValidateRange(1, 67108864)]
    [int]$BlockSize = 1MB,

    [Parameter(ParameterSetName = 'Generate')]
    [switch]$WriteThrough,

    [Parameter(ParameterSetName = 'Generate')]
    [ValidateRange(0, 60000)]
    [double]$FilesPerMinute = 0,

    [Parameter(ParameterSetName = 'Generate')]
    [ValidateRange(1, 1440)]
    [int]$FolderMinutes = 5,

    [Parameter(ParameterSetName = 'Cleanup', Mandatory)]
    [switch]$Cleanup,

    [Parameter(ParameterSetName = 'Cleanup', Mandatory)]
    [datetime]$OlderThan
)

$ErrorActionPreference = 'Stop'
$stampFormat = 'yyyyMMdd_HHmmss_fff'
$culture = [Globalization.CultureInfo]::InvariantCulture
# .NET APIs do not follow PowerShell's current location, so resolve to a full path.
$root = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)

function Wait-Until([double]$Seconds) {
    $ms = [int](($Seconds - $clock.Elapsed.TotalSeconds) * 1000)
    if ($ms -gt 0) { Start-Sleep -Milliseconds $ms }
}

function New-DummyFile {
    $time = Get-Date
    while ($true) {
        if ($time -le $script:lastTime) { $time = $script:lastTime.AddMilliseconds(1) }
        $script:lastTime = $time

        $minute = [int][math]::Floor($time.TimeOfDay.TotalMinutes / $FolderMinutes) * $FolderMinutes
        $folder = Join-Path $root $time.Date.AddMinutes($minute).ToString('yyyyMMdd_HHmm', $culture)
        $file = Join-Path $folder ('dummy_{0}.dat' -f $time.ToString($stampFormat, $culture))

        if (-not $PSCmdlet.ShouldProcess($file, "Create $Size byte file")) { return }
        [void][IO.Directory]::CreateDirectory($folder)
        try {
            # CreateNew never overwrites, even if another instance picked the same name.
            # A buffer size of 1 stops .NET merging small writes, so one block is one write.
            $stream = New-Object IO.FileStream($file, [IO.FileMode]::CreateNew,
                [IO.FileAccess]::Write, [IO.FileShare]::Read, 1, $fileOptions)
            break
        }
        catch [IO.IOException] {
            if (-not (Test-Path -LiteralPath $file)) { throw }
        }
    }

    $complete = $false
    try {
        # Forget idle time (beyond 100 ms) so it cannot be spent as a burst.
        $script:due = [math]::Max($script:due, $clock.Elapsed.TotalSeconds - 0.1)
        $remaining = $Size
        while ($remaining -gt 0) {
            $length = [int][math]::Min($remaining, $buffer.Length)
            $random.NextBytes($buffer)
            $stream.Write($buffer, 0, $length)
            $remaining -= $length
            $script:totalBytes += $length
            $script:totalWrites++
            if ($throttled) {
                $cost = 0.0
                if ($bytesPerSecond) { $cost = $length / $bytesPerSecond }
                if ($MaxIOPS) { $cost = [math]::Max($cost, 1.0 / $MaxIOPS) }
                $script:due += $cost
                Wait-Until $script:due
            }
        }
        $complete = $true
    }
    finally {
        $stream.Dispose()
        # Do not leave partial files behind (disk full, Ctrl+C).
        if (-not $complete) { Remove-Item -LiteralPath $file -Force }
    }
    Get-Item -LiteralPath $file
}

function Remove-OldDummyFile {
    if (-not (Test-Path -LiteralPath $root -PathType Container)) {
        Write-Warning "Folder not found: $root"
        return
    }

    $deleted = 0
    $folders = Get-ChildItem -LiteralPath $root -Directory |
        Where-Object { $_.Name -match '^\d{8}_\d{4}$' -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) }

    foreach ($folder in $folders) {
        $removedHere = 0
        foreach ($file in Get-ChildItem -LiteralPath $folder.FullName -File) {
            if ($file.Name -notmatch '^dummy_(\d{8}_\d{6}_\d{3})\.dat$') { continue }
            $stamp = [datetime]::MinValue
            if (-not [datetime]::TryParseExact($Matches[1], $stampFormat, $culture, 'None', [ref]$stamp)) { continue }

            if ($stamp -lt $OlderThan -and $PSCmdlet.ShouldProcess($file.FullName, 'Delete')) {
                Remove-Item -LiteralPath $file.FullName -Force
                $removedHere++
            }
        }
        $deleted += $removedHere

        if ($removedHere -and -not (Get-ChildItem -LiteralPath $folder.FullName -Force)) {
            Remove-Item -LiteralPath $folder.FullName
        }
    }
    Write-Host "Deleted $deleted file(s) older than $($OlderThan.ToString('yyyy-MM-dd HH:mm:ss', $culture))."
}

if ($Cleanup) {
    Remove-OldDummyFile
    return
}

if ($MaxBytesPerSecond -and $MaxBytesPerMinute) {
    throw 'Use either -MaxBytesPerSecond or -MaxBytesPerMinute, not both.'
}
$bytesPerSecond = [double]$MaxBytesPerSecond
if ($MaxBytesPerMinute) { $bytesPerSecond = $MaxBytesPerMinute / 60 }
$throttled = $bytesPerSecond -or $MaxIOPS

$random = New-Object Random
# Small chunks (about 10 per second) keep a throttled write smooth.
if ($bytesPerSecond -and -not $PSBoundParameters.ContainsKey('BlockSize')) {
    $BlockSize = [math]::Max(1, [math]::Min(1MB, [math]::Floor($bytesPerSecond / 10)))
}
$buffer = New-Object byte[] $BlockSize
$fileOptions = [IO.FileOptions]::None
if ($WriteThrough) { $fileOptions = [IO.FileOptions]::WriteThrough }
if (($throttled -or $FilesPerMinute) -and -not $PSBoundParameters.ContainsKey('IntervalSeconds')) {
    $IntervalSeconds = 0
}
$script:lastTime = [datetime]::MinValue
$script:due = 0.0
$script:totalBytes = 0L
$script:totalWrites = 0L
$clock = [Diagnostics.Stopwatch]::StartNew()
$end = (Get-Date).AddMinutes($DurationMinutes)
$nextSlot = 0.0
$pastEnd = $false

while ($true) {
    for ($i = 0; $i -lt $Count; $i++) {
        if ($FilesPerMinute -and -not $WhatIfPreference) {
            if ($DurationMinutes -and $nextSlot -ge $DurationMinutes * 60) { $pastEnd = $true; break }
            Wait-Until $nextSlot
            $nextSlot += 60 / $FilesPerMinute
            # If writing is slower than the requested rate, do not burst to catch up.
            if ($nextSlot -lt $clock.Elapsed.TotalSeconds) { $nextSlot = $clock.Elapsed.TotalSeconds }
        }
        New-DummyFile
        if ($throttled -and $DurationMinutes -and (Get-Date) -ge $end) { $pastEnd = $true; break }
    }

    $secondsLeft = ($end - (Get-Date)).TotalSeconds
    if ($pastEnd -or $secondsLeft -le 0 -or $WhatIfPreference) { break }
    Start-Sleep -Milliseconds ([int](1000 * [math]::Min($IntervalSeconds, $secondsLeft)))
    if ((Get-Date) -ge $end) { break }
}

if (-not $WhatIfPreference) {
    $seconds = [math]::Max($clock.Elapsed.TotalSeconds, 0.001)
    Write-Host ([string]::Format($culture, 'Wrote {0:N2} MB in {1:N1} s: average {2:N2} MB/s, {3:N0} IOPS.',
            $script:totalBytes / 1MB, $seconds, $script:totalBytes / 1MB / $seconds, $script:totalWrites / $seconds))
}
