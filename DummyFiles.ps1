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
    Pause between batches when -DurationMinutes is used. Default: 30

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
    [ValidateRange(1, 86400)]
    [int]$IntervalSeconds = 30,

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
            $stream = New-Object IO.FileStream($file, [IO.FileMode]::CreateNew)
            break
        }
        catch [IO.IOException] {
            if (-not (Test-Path -LiteralPath $file)) { throw }
        }
    }

    $complete = $false
    try {
        $remaining = $Size
        while ($remaining -gt 0) {
            $length = [int][math]::Min($remaining, $buffer.Length)
            $random.NextBytes($buffer)
            $stream.Write($buffer, 0, $length)
            $remaining -= $length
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

$random = New-Object Random
$buffer = New-Object byte[] (1MB)
$script:lastTime = [datetime]::MinValue
$end = (Get-Date).AddMinutes($DurationMinutes)

while ($true) {
    for ($i = 0; $i -lt $Count; $i++) { New-DummyFile }

    $secondsLeft = ($end - (Get-Date)).TotalSeconds
    if ($secondsLeft -le 0 -or $WhatIfPreference) { break }
    Start-Sleep -Milliseconds ([int](1000 * [math]::Min($IntervalSeconds, $secondsLeft)))
    if ((Get-Date) -ge $end) { break }
}
