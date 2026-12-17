#requires -Version 7.2
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$RunDirectory,
    [switch]$EnduranceRing,
    [ValidateRange(1, 29400)][int]$LimitSeconds = 960,
    [ValidateRange(1, 60000)][int]$ThresholdMs = 100,
    [switch]$DspOnly,
    [switch]$Replay
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$root = (Resolve-Path -LiteralPath $RunDirectory).ProviderPath
if (!$EnduranceRing -and $LimitSeconds -gt 1800) { throw 'File capture limited to 1800 seconds' }
$runPath = if ($EnduranceRing) { Join-Path $root 'RX' } else { $root }
$session = Join-Path $runPath 'session'
$metrics = Join-Path $session 'metrics.jsonl'
$summary = Join-Path $session 'summary.json'
$processPath = Join-Path $runPath 'process.json'
$cursor = @{ offset = 0L; line = 0 }
$instance = 'SDRNext-' + [guid]::NewGuid().ToString('N')

function Read-RunJson($path) {
    if (![IO.File]::Exists($path)) { return }
    try { [IO.File]::ReadAllText($path) | ConvertFrom-Json }
    catch { return } # Writer may still be replacing process.json or summary.json.
}

function Get-StallEvent($status, $source, $utc, $elapsed) {
    if ($status.overflows -gt 0) { $reason = 'iq_overflow' }
    elseif ($EnduranceRing -and $status.gaps -gt 0) { $reason = 'iq_gap' }
    elseif ($EnduranceRing -and $status.recordingQueueOverflows -gt 0) { $reason = 'recording_overflow' }
    elseif ($EnduranceRing -and $status.audioDrops -gt 0) { $reason = 'audio_drop' }
    elseif ($EnduranceRing -and ($status.audioUnderruns -gt 0 -or $status.audioBackendUnderruns -gt 0)) { $reason = 'audio_underrun' }
    elseif ($status.maxDspMs -ge $ThresholdMs) { $reason = 'dsp_pause' }
    elseif (!$DspOnly -and $status.maxWorkerBlockGapMs -ge $ThresholdMs) { $reason = 'worker_gap' }
    else { return }
    return @{ reason = $reason; source = $source; event_utc = $utc; elapsed_seconds = $elapsed
              max_dsp_ms = $status.maxDspMs; max_worker_gap_ms = $status.maxWorkerBlockGapMs
              overflows = $status.overflows; metrics_line = $cursor.line }
}

function Read-NewMetrics {
    if (![IO.File]::Exists($metrics)) { return }
    $stream = [IO.File]::Open($metrics, 'Open', 'Read', 'ReadWrite')
    try {
        if ($stream.Length -lt $cursor.offset) { throw 'Metrics file truncated' }
        $stream.Position = $cursor.offset
        # Resume at the last LF, including when a UTF-8 character is split across writes.
        $bytes = [byte[]]::new(65536)
        while (($count = $stream.Read($bytes, 0, $bytes.Length)) -gt 0) {
            $end = [array]::LastIndexOf($bytes, [byte]10, $count - 1, $count)
            if ($end -lt 0) {
                if ($count -eq $bytes.Length) { throw 'Metrics line too long' }
                break
            }
            $cursor.offset += $end + 1
            $stream.Position = $cursor.offset
            foreach ($line in [Text.Encoding]::UTF8.GetString($bytes, 0, $end).Split([char]10)) {
                $cursor.line++
                $row = $line | ConvertFrom-Json
                if (!$row.status) { throw "Missing status on line $($cursor.line)" }
                $hit = Get-StallEvent $row.status 'metrics' $row.utc $row.elapsed_seconds
                if ($hit) { return $hit }
            }
        }
    } finally { $stream.Dispose() }
}

function Get-Trigger {
    $hit = Read-NewMetrics
    if ($hit) { return $hit }
    $result = Read-RunJson $summary
    if ($result) {
        $hit = Get-StallEvent $result.last_streaming_status 'summary' $result.finished_utc $result.elapsed_seconds
        if ($hit) { return $hit }
        return @{ reason = 'summary'; state = $result.state }
    }
    $receiver = Read-RunJson $processPath
    if ($receiver -and $receiver.state -ne 'running') { return @{ reason = 'process_completed' } }
}

if ($Replay) {
    $event = Get-Trigger
    if (!$event) { $event = @{ reason = 'no_trigger' } }
    $event | ConvertTo-Json
    return
}

function Write-Marker($kind, $data) {
    $data.instance = $instance
    $data.utc = [DateTimeOffset]::UtcNow.ToString('o')
    $file = Join-Path $root "wpr-$kind.json"
    [IO.File]::WriteAllText("$file.tmp", ($data | ConvertTo-Json))
    [IO.File]::Move("$file.tmp", $file)
}

function Wait-Trigger {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while ($clock.Elapsed.TotalSeconds -lt $LimitSeconds) {
        $hit = Get-Trigger
        if ($hit) {
            $hit.detected_utc = [DateTimeOffset]::UtcNow.ToString('o')
            # Keep the lead-up and the following overflow, not just the first stalled block.
            if (!$EnduranceRing -and $hit.source -eq 'metrics') {
                $until = [Math]::Min($LimitSeconds, $clock.Elapsed.TotalSeconds + 5)
                while ($clock.Elapsed.TotalSeconds -lt $until) {
                    if (Get-TraceLimit) { break }
                    Start-Sleep -Milliseconds 500
                }
            }
            return $hit
        }
        if ([IO.File]::Exists((Join-Path $root 'wpr-finish'))) { return @{ reason = 'launcher_finished' } }
        $receiver = Read-RunJson $processPath
        if (!$receiver -and $clock.Elapsed.TotalSeconds -gt 60) { return @{ reason = 'startup_timeout' } }
        if ($receiver.pid -and !(Get-Process -Id $receiver.pid -ErrorAction SilentlyContinue)) {
            return @{ reason = 'receiver_exited' }
        }
        $limit = Get-TraceLimit
        if ($limit) { return @{ reason = $limit } }
        Start-Sleep -Milliseconds 500
    }
    return @{ reason = 'time_limit' }
}

function Get-WprSessions {
    if (!('SdrEtwUsage' -as [type])) {
        Add-Type -TypeDefinition '
using System;
using System.Runtime.InteropServices;
public static class SdrEtwUsage {
    // EVENT_TRACE_PROPERTIES followed by space for both 1024-character names.
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public class Properties {
        public uint Size = (uint)Marshal.SizeOf<Properties>();
        [MarshalAs(UnmanagedType.ByValArray, SizeConst = 44)] public byte[] WnodeTail = new byte[44];
        public uint BufferKiB, Minimum, Maximum, FileLimit, Mode, Flush, Flags, Age;
        public uint Count, Free, Lost, Written, LogLost, RealTimeLost;
        public IntPtr LoggerThread;
        public uint FileOffset, NameOffset;
        [MarshalAs(UnmanagedType.ByValArray, SizeConst = 2048)] public char[] Names = new char[2048];
    }
    [DllImport("advapi32.dll", ExactSpelling = true)]
    static extern uint QueryAllTracesW([In] IntPtr[] buffers, uint capacity, out uint count);
    public class Entry { public string Path; public long Bytes; }
    public static Entry[] Read() {
        var buffers = new IntPtr[256];
        int size = Marshal.SizeOf<Properties>();
        IntPtr block = Marshal.AllocHGlobal(size * buffers.Length);
        try {
            var empty = new Properties();
            for (int i = 0; i < buffers.Length; ++i) {
                buffers[i] = IntPtr.Add(block, i * size);
                Marshal.StructureToPtr(empty, buffers[i], false);
            }
            uint error = QueryAllTracesW(buffers, (uint)buffers.Length, out uint count);
            if (error != 0) throw new System.ComponentModel.Win32Exception((int)error);
            var results = new System.Collections.Generic.List<Entry>();
            for (int i = 0; i < count; ++i) {
                var info = Marshal.PtrToStructure<Properties>(buffers[i]);
                if (info.FileOffset == 0 || info.FileOffset >= size) continue;
                var file = IntPtr.Add(buffers[i], (int)info.FileOffset);
                results.Add(new Entry { Path = Marshal.PtrToStringUni(file),
                    Bytes = (long)info.BufferKiB * 1024 * info.Written });
            }
            return results.ToArray();
        } finally { Marshal.FreeHGlobal(block); }
    }
}'
    }
    [SdrEtwUsage]::Read()
}

$usage = @{ bytes = 0L; missing = 0 }
function Get-TraceLimit {
    if ($drive.AvailableFreeSpace -lt 10GB) { return 'disk_reserve' }
    if ($EnduranceRing) { return }
    # Directory metadata may stay at zero until WPR closes its file handles.
    $files = (Get-ChildItem -LiteralPath $temp -Recurse -File | Measure-Object Length -Sum).Sum
    $live = 0L
    $prefix = $temp + [IO.Path]::DirectorySeparatorChar
    foreach ($entry in Get-WprSessions) {
        if (!$entry.Path) { continue }
        $path = $entry.Path -replace '^\\[\\?]\?\\', ''
        if ([IO.Path]::GetFullPath($path).StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
            $live += $entry.Bytes
        }
    }
    $usage.bytes = [Math]::Max($live, [long]$files)
    if ($usage.bytes -ge 8GB) { return 'size_limit' }
    if ($live -gt 0) { $usage.missing = 0 }
    elseif (++$usage.missing -ge 10) { return 'size_unavailable' }
}

$wpr = Join-Path $env:SystemRoot 'System32/wpr.exe'
$temp = Join-Path $root 'wpr-temp'
$etl = Join-Path $root 'scheduler.etl'
$drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($root))
$started = $false
$trigger = @{ reason = 'observer_error' }
try {
    if ($drive.AvailableFreeSpace -lt 20GB) { throw 'WPR requires 20 GiB free for capture and merge' }
    if ([IO.File]::Exists($etl) -or [IO.Directory]::Exists($session)) { throw 'Use a fresh capture directory' }
    New-Item -ItemType Directory -Path $temp -ErrorAction Stop | Out-Null
    if ($EnduranceRing) {
        $profile = 'GeneralProfile.Light'
        & $wpr -start $profile -instancename $instance *> (Join-Path $root 'wpr-start.txt')
    } else {
        $profile = 'GeneralProfile.Verbose'
        & $wpr -start $profile -filemode -recordtempto $temp -instancename $instance *> (Join-Path $root 'wpr-start.txt')
    }
    if ($LASTEXITCODE) { throw "WPR start failed ($LASTEXITCODE)" }
    $started = $true
    Write-Marker ready @{ profile = $profile; threshold_ms = $ThresholdMs; dsp_only = $DspOnly.IsPresent
                          limit_seconds = $LimitSeconds; ring = $EnduranceRing.IsPresent }
    $trigger = Wait-Trigger
} catch {
    Write-Marker error @{ error = $_.Exception.Message }
    throw
} finally {
    if ($started) {
        try {
            $trigger.receiver_pid = (Read-RunJson $processPath).pid
            if (!$EnduranceRing) { $trigger.trace_bytes = $usage.bytes }
            Write-Marker trigger $trigger
            & $wpr -status -instancename $instance *> (Join-Path $root 'wpr-status.txt')
        } finally {
            & $wpr -stop $etl -instancename $instance *> (Join-Path $root 'wpr-stop.txt')
            $code = $LASTEXITCODE
            if ($code -or ![IO.File]::Exists($etl) -or ([IO.FileInfo]$etl).Length -le 0) {
                Write-Marker failed @{ exit_code = $code; reason = $trigger.reason }
                throw "WPR save failed for $instance ($code)"
            }
            Write-Marker saved @{ reason = $trigger.reason; bytes = ([IO.FileInfo]$etl).Length }
        }
    }
}
