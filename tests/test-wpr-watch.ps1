#requires -Version 7.2
# Offline tests. Never invoke WPR or launch a receiver.
$ErrorActionPreference = 'Stop'
$watch = Join-Path $PSScriptRoot '../scripts/watch-wpr.ps1'
$run = Join-Path ([IO.Path]::GetTempPath()) "sdr-wpr-$([guid]::NewGuid())"
$session = Join-Path $run 'session'
$metrics = Join-Path $session 'metrics.jsonl'
$summary = Join-Path $session 'summary.json'
[IO.Directory]::CreateDirectory($session) | Out-Null
function Assert-Reason($expected, $options = @{}) {
    $event = & $watch -RunDirectory $run -Replay @options | ConvertFrom-Json
    if ($event.reason -ne $expected) { throw "Expected $expected, got $($event.reason)" }
    return $event
}
try {
    $ok = '{"status":{"maxWorkerBlockGapMs":99,"maxDspMs":1,"overflows":0}}'
    $gap = '{"status":{"maxWorkerBlockGapMs":100,"maxDspMs":1,"overflows":0}}'
    $pause = '{"status":{"maxDspMs":100,"overflows":0}}'
    $full = '{"status":{"overflows":1}}'
    [IO.File]::WriteAllText($metrics, "$ok`n$gap`n$pause`n$ok`n")
    $hit = Assert-Reason worker_gap
    if ($hit.metrics_line -ne 2) { throw 'Skipped intermediate gap' }
    $hit = Assert-Reason dsp_pause @{ DspOnly = $true }
    if ($hit.metrics_line -ne 3) { throw 'Missed DSP pause' }
    $null = Assert-Reason no_trigger @{ ThresholdMs = 101 }
    [IO.File]::WriteAllText($metrics, ("$ok`n" * 1100) + $full)
    $null = Assert-Reason no_trigger
    [IO.File]::AppendAllText($metrics, "`n")
    $hit = Assert-Reason iq_overflow
    if ($hit.metrics_line -ne 1101) { throw 'Chunk boundary error' }
    [IO.File]::WriteAllText($metrics, "$ok`n")
    [IO.File]::WriteAllText((Join-Path $run 'process.json'), '{"state":"failed_window_open"}')
    $null = Assert-Reason process_completed
    [IO.File]::WriteAllText($summary, '{"last_streaming_status":{"overflows":1,"maxDspMs":1440}}')
    $hit = Assert-Reason iq_overflow
    if ($hit.source -ne 'summary') { throw 'Missed final status' }
    [IO.File]::WriteAllText($summary, '{"state":"duration_completed"}')
    $null = Assert-Reason summary
    if (Get-ChildItem -LiteralPath $run -Filter 'wpr-*') { throw 'Replay wrote capture state' }
    $launcher = Join-Path $PSScriptRoot '../scripts/run-endurance-windows.ps1'
    $rejected = $false
    try { & $launcher -CaptureWpr -Seconds 10 -AudioOutput 'System default' }
    catch { $rejected = $_.Exception.Message -like 'BV-05 capture requires*' }
    if (!$rejected) { throw 'Unexpected audio route accepted' }

    # Redirect only the test copy to a function. Never elevate or resolve the real WPR.
    $source = [IO.File]::ReadAllText($watch)
    $line = '$wpr = Join-Path $env:SystemRoot ''System32/wpr.exe'''
    if (!$source.Contains($line)) { throw 'WPR entry point changed' }
    $mock = [scriptblock]::Create($source.Replace($line, '$wpr = ''Invoke-TestRecorder''').Replace(
        'if ($drive.AvailableFreeSpace -lt 20GB)', 'if ($false)'))
    function Invoke-TestRecorder {
        $calls.Add($args[0])
        if ($args[-2] -ne '-instancename' -or $args[-1] -ne $instance) { throw 'Instance mismatch' }
        $global:LASTEXITCODE = 0
        if ($args[0] -eq '-start') {
            if ($case -eq 'ring' -and ($args -contains '-filemode' -or $args[1] -ne 'GeneralProfile.Light')) {
                throw 'Expected in-memory GeneralProfile.Light'
            }
            if ($case -eq 'startFailed') { $global:LASTEXITCODE = 5; return }
            if ($case -eq 'limit') { return }
            [IO.File]::WriteAllText((Join-Path $root 'wpr-finish'), 'done')
            if ($case -eq 'badMetric') {
                [IO.Directory]::CreateDirectory($session) | Out-Null
                [IO.File]::WriteAllText($metrics, "broken`n")
            }
        }
        if ($args[0] -eq '-stop') {
            if ($case -eq 'saveFailed') { $global:LASTEXITCODE = 5; return }
            [IO.File]::WriteAllText($args[1], 'simulated')
        }
    }
    foreach ($case in 'complete','startFailed','saveFailed','badMetric') {
        $folder = [IO.Directory]::CreateDirectory((Join-Path $run $case)).FullName
        $calls = [Collections.Generic.List[string]]::new()
        $failed = $false
        try { & $mock -RunDirectory $folder -LimitSeconds 1 }
        catch { $failed = $true }
        if ($failed -ne ($case -ne 'complete')) { throw "Unexpected result for $case" }
        $expected = if ($case -eq 'startFailed') { '-start' } else { '-start,-status,-stop' }
        if (($calls -join ',') -ne $expected) { throw "Unexpected WPR calls for $case" }
        $saved = Test-Path -LiteralPath (Join-Path $folder 'wpr-saved.json')
        if ($saved -ne ($case -in 'complete','badMetric')) { throw "Unexpected save result for $case" }
    }
    $folder = [IO.Directory]::CreateDirectory((Join-Path $run 'ring')).FullName
    $case = 'ring'
    $calls = [Collections.Generic.List[string]]::new()
    & $mock -RunDirectory $folder -EnduranceRing -LimitSeconds 29400
    if (($calls -join ',') -ne '-start,-status,-stop') { throw 'Ring lifecycle' }
    $rx = [IO.Directory]::CreateDirectory((Join-Path $folder 'RX/session')).FullName
    foreach ($pair in @{audioDrops='audio_drop'; audioBackendUnderruns='audio_underrun';
            audioUnderruns='audio_underrun'; gaps='iq_gap'; recordingQueueOverflows='recording_overflow';
            overflows='iq_overflow'; maxWorkerBlockGapMs='worker_gap'; maxDspMs='dsp_pause'}.GetEnumerator()) {
        $row = @{status=@{($pair.Key)=100}} | ConvertTo-Json -Compress
        [IO.File]::WriteAllText((Join-Path $rx 'metrics.jsonl'), "$row`n")
        $hit = & $watch -RunDirectory $folder -EnduranceRing -Replay | ConvertFrom-Json
        if ($hit.reason -ne $pair.Value) { throw "Missed $($pair.Key)" }
    }
    # No directory entries yet. Only the two live sessions in our own folder count.
    $limitMock = [scriptblock]::Create($mock.ToString().Replace('$trigger = Wait-Trigger', '
    function Get-WprSessions {
        @{ Path = "$temp-other/out.etl"; Bytes = 12GB }
        @{ Path = "$temp/a.etl"; Bytes = 5GB }
        @{ Path = "$temp/b.etl"; Bytes = 3GB }
    }
    $trigger = Wait-Trigger'))
    $folder = [IO.Directory]::CreateDirectory((Join-Path $run 'limit')).FullName
    $case = 'limit'
    $calls.Clear()
    & $limitMock -RunDirectory $folder -LimitSeconds 2
    $hit = Get-Content (Join-Path $folder 'wpr-trigger.json') -Raw | ConvertFrom-Json
    if ($hit.reason -ne 'size_limit' -or $hit.trace_bytes -ne 8GB -or
        ($calls -join ',') -ne '-start,-status,-stop') { throw 'Active ETW size limit missed' }
    $missingMock = [scriptblock]::Create($limitMock.ToString().Replace('Bytes = 5GB','Bytes = 0L').Replace(
        'Bytes = 3GB','Bytes = 0L').Replace('Start-Sleep -Milliseconds 500','Start-Sleep -Milliseconds 1'))
    $folder = [IO.Directory]::CreateDirectory((Join-Path $run 'missing')).FullName
    & $missingMock -RunDirectory $folder -LimitSeconds 2
    $hit = Get-Content (Join-Path $folder 'wpr-trigger.json') -Raw | ConvertFrom-Json
    if ($hit.reason -ne 'size_unavailable') { throw 'Capture continued without counters' }
    $global:LASTEXITCODE = 0
    Write-Output 'WPR trigger tests passed'
} finally {
    [IO.Directory]::Delete($run, $true)
}
