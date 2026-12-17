param(
    [double]$Seconds = 28800,
    [string]$BuildDirectory = 'build/windows-device-msvc2026',
    [string]$RunDirectory = ('build/endurance/' + (Get-Date -Format 'yyyyMMdd-HHmmss')),
    [string]$QtRoot = $env:QT_ROOT,
    [string]$SoapyRuntime = $env:SDR_SOAPY_RUNTIME,
    [string]$AudioOutput = '',
    [ValidateSet('default', 'gdi')][string]$FontEngine = 'default',
    [switch]$KeepVisible,
    [switch]$TraceAudio,
    [ValidateSet('default','d3d11','warp','software')][string]$Renderer = 'default',
    [switch]$ExerciseWindow,
    [switch]$CaptureWpr,
    [switch]$DspOnly,
    [ValidateRange(1,60000)][int]$ThresholdMs = 100,
    [switch]$IqMmcss,
    [switch]$FixedAudioRate
)
$ErrorActionPreference = 'Stop'
if ($CaptureWpr) {
    if ($Seconds -gt 1800) { throw 'Use -Seconds 900 or another short duration up to 1800 for WPR' }
    if ($AudioOutput -and $AudioOutput -cne 'CABLE Input (VB-Audio Virtual Cable)') {
        throw 'BV-05 capture requires CABLE Input (VB-Audio Virtual Cable)'
    }
    $AudioOutput = 'CABLE Input (VB-Audio Virtual Cable)'
    $TraceAudio = $true
}
if (!$QtRoot -or !$SoapyRuntime) { throw 'Set -QtRoot and -SoapyRuntime or QT_ROOT and SDR_SOAPY_RUNTIME.' }
$projectRoot = Split-Path -Parent $PSScriptRoot
$reviewer = Join-Path $PSScriptRoot 'review-endurance.py'
$python = (Get-Command python -CommandType Application | Select-Object -First 1).Source
if (-not $python -or -not (Test-Path -LiteralPath $reviewer)) { throw 'Python 3 and review-endurance.py are required.' }
$runPath = [IO.Path]::GetFullPath((Join-Path $projectRoot $RunDirectory))
$binaryPath = [IO.Path]::GetFullPath((Join-Path $projectRoot "$BuildDirectory/bin/sdr_app.exe"))
if (-not [double]::IsFinite($Seconds) -or $Seconds -lt 1 -or $Seconds -gt 28800) { throw 'Duration must be 1..28800 seconds.' }
if (Test-Path -LiteralPath $runPath) { throw 'Choose a fresh output directory.' }
if (-not (Test-Path -LiteralPath $binaryPath)) { throw 'Build the receiver first.' }
$space = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($runPath))
if ($space.AvailableFreeSpace -lt ($Seconds * 96000 + 1GB)) { throw 'Insufficient disk space for WAV and logs.' }
if (Get-Process sdr_app -ErrorAction SilentlyContinue) { throw 'Another receiver is open; finish its session first.' }
New-Item -ItemType Directory -Path $runPath | Out-Null
$env:PATH = "$QtRoot/bin;$SoapyRuntime;$env:PATH"
$env:QT_QPA_PLATFORM = if ($FontEngine -eq 'gdi') { 'windows:fontengine=gdi' } else { 'windows' }
$env:QT_MEDIA_BACKEND = 'windows'
$env:QT_FORCE_STDERR_LOGGING = '1'
foreach ($name in @('QT_QUICK_BACKEND','QT_PLUGIN_PATH','QML_IMPORT_PATH','QML2_IMPORT_PATH','QT_QPA_PLATFORM_PLUGIN_PATH')) {
    [Environment]::SetEnvironmentVariable($name, $null, 'Process')
}
if ($Renderer -ne 'default') {
    $env:QSG_INFO = '1'
    $env:QSG_RHI_BACKEND = if ($Renderer -ne 'software') { 'd3d11' } else { $null }
    $env:QSG_RHI_PREFER_SOFTWARE_RENDERER = if ($Renderer -eq 'warp') { '1' } else { $null }
    if ($Renderer -eq 'software') { $env:QT_QUICK_BACKEND = 'software' }
}
$metadata = [ordered]@{
    requested_renderer = $Renderer
    exercise_window = $ExerciseWindow.IsPresent
    requested_seconds = $Seconds
    prepared_utc = [DateTimeOffset]::UtcNow.ToString('o')
    timezone = 'Europe/Moscow'
    commit = (git -C $projectRoot rev-parse HEAD)
    binary_sha256 = (Get-FileHash -LiteralPath $binaryPath).Hash
    dirty_worktree = @((git -C $projectRoot status --porcelain))
    os = (Get-CimInstance Win32_OperatingSystem | Select-Object Caption,Version,BuildNumber)
    registry_os_compatibility_name = (Get-ItemProperty 'HKLM:/SOFTWARE/Microsoft/Windows NT/CurrentVersion' | Select-Object ProductName,DisplayVersion,CurrentBuild,UBR)
    cpu = @(Get-CimInstance Win32_Processor | Select-Object Name,NumberOfCores,NumberOfLogicalProcessors)
    memory_bytes = (Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory
    graphics = @(Get-CimInstance Win32_VideoController | Select-Object Name,DriverVersion)
    power_scheme = ((powercfg /getactivescheme) -join ' ')
    free_bytes = $space.AvailableFreeSpace
    profile = 'HackRF / 2.4 MSPS / 100 MHz / WFM / gain 16 / WAV mono PCM16 48 kHz'
    iq_mmcss_requested = $IqMmcss.IsPresent
    trace_audio = $TraceAudio.IsPresent
    fixed_audio_rate = $FixedAudioRate.IsPresent
    audio_output = if ($AudioOutput) { $AudioOutput } else { 'System default' }
    font_engine = $FontEngine
    keep_visible = $KeepVisible.IsPresent
    qt = '6.10.0 msvc2022_64'
    iocp_mode_requested = if ($env:SDR_IOCP_MODE) { $env:SDR_IOCP_MODE } else { 'default' }
    runtime_path = $SoapyRuntime
    runtime_sha256 = (Get-FileHash -LiteralPath (Join-Path $SoapyRuntime 'SoapySDR.dll')).Hash
    modules = @(Get-ChildItem -LiteralPath (Join-Path (Split-Path $binaryPath) 'devices') -Filter '*.dll' | ForEach-Object {
        @{name=$_.Name;sha256=(Get-FileHash -LiteralPath $_.FullName).Hash}
    })
    measurement_limits = @('UI queued ping is a proxy; input latency not verified','Physical RF-to-audio latency not verified','WAV only; no continuous Raw IQ','No system sleep/power plan settings are changed')
}
if (Test-Path -LiteralPath (Join-Path $SoapyRuntime 'hackrf_info.exe')) {
    $hardwareInfo = & (Join-Path $SoapyRuntime 'hackrf_info.exe') 2>&1
    $metadata.hardware_versions = @($hardwareInfo | ForEach-Object { "$_" } | Where-Object { $_ -match 'hackrf_info version|libhackrf version|Firmware Version|Hardware Revision|Board ID' })
}
[IO.File]::WriteAllText((Join-Path $runPath 'environment.json'), ($metadata | ConvertTo-Json -Depth 7))
$start = [Diagnostics.ProcessStartInfo]::new()
$start.Environment['SDR_IQ_MMCSS'] = if ($IqMmcss) { '1' } else { '0' }
$start.FileName = $binaryPath
$start.WorkingDirectory = Split-Path $binaryPath
$start.UseShellExecute = $false
# The actual receiver window stays visible to exercise native rendering.
$start.ArgumentList.Add('--endurance-dir')
$start.ArgumentList.Add((Join-Path $runPath 'session'))
if ($AudioOutput) {
    $start.ArgumentList.Add('--endurance-audio-output')
    $start.ArgumentList.Add($AudioOutput)
}
if ($ExerciseWindow) { $start.ArgumentList.Add('--exercise-window') }
if ($KeepVisible) { $start.ArgumentList.Add('--endurance-keep-visible') }
$start.ArgumentList.Add('--endurance-seconds')
$start.ArgumentList.Add($Seconds.ToString([Globalization.CultureInfo]::InvariantCulture))
$start.ArgumentList.Add('--endurance-provider')
$start.ArgumentList.Add('device:org.sdr.device.hackrf:')
if ($TraceAudio) { $start.ArgumentList.Add('--trace-audio') }
if ($FixedAudioRate) { $start.ArgumentList.Add('--fixed-audio-rate') }
$start.RedirectStandardError = $true
$finish = Join-Path $runPath 'wpr-finish'
if ($CaptureWpr) {
    $watch = Join-Path $PSScriptRoot 'watch-wpr.ps1'
    $shell = Join-Path $env:ProgramFiles 'PowerShell/7/pwsh.exe'
    $limit = [Math]::Min(1800, [int][Math]::Ceiling($Seconds) + 60)
    $arguments = @('-NoProfile', '-NonInteractive', '-File', ('"{0}"' -f $watch),
                   '-RunDirectory', ('"{0}"' -f $runPath), '-LimitSeconds', $limit,
                   '-ThresholdMs', $ThresholdMs)
    if ($DspOnly) { $arguments += '-DspOnly' }
    try {
        $observer = Start-Process -FilePath $shell -ArgumentList $arguments -Verb RunAs -WindowStyle Hidden -PassThru
    } catch {
        throw "Cannot launch elevated WPR helper. Receiver not started. $($_.Exception.Message)"
    }
    $wait = [Diagnostics.Stopwatch]::StartNew()
    while (!(Test-Path -LiteralPath (Join-Path $runPath 'wpr-ready.json'))) {
        if ($observer.HasExited -or $wait.Elapsed.TotalSeconds -gt 45) {
            [IO.File]::WriteAllText($finish, 'startup failed')
            throw "WPR not ready. Check $runPath before retrying."
        }
        Start-Sleep -Milliseconds 250
    }
    if ($observer.HasExited -or (Test-Path -LiteralPath (Join-Path $runPath 'wpr-trigger.json'))) {
        throw 'WPR ended before receiver startup'
    }
}
try {
    $process = [Diagnostics.Process]::Start($start)
} catch {
    if ($CaptureWpr) { [IO.File]::WriteAllText($finish, 'receiver startup failed') }
    throw
}
$errors = $process.StandardError.ReadToEndAsync()
$state = @{pid=$process.Id;state='running';launched_utc=[DateTimeOffset]::UtcNow.ToString('o');run_directory=$runPath}
[IO.File]::WriteAllText((Join-Path $runPath 'process.json'), ($state | ConvertTo-Json))
$summaryPath = Join-Path $runPath 'session/summary.json'
while (-not $process.WaitForExit(1000)) {
    if (Test-Path -LiteralPath $summaryPath) {
        try {
            $result = Get-Content -LiteralPath $summaryPath -Raw | ConvertFrom-Json
            if ($result.state -eq 'failed' -and $state.state -ne 'failed_window_open') {
                $state.state = 'failed_window_open'
                $state.test_exit_code = 2
                [IO.File]::WriteAllText((Join-Path $runPath 'process.json'), ($state | ConvertTo-Json))
            }
        } catch { } # A summary may still be in the process of being written.
    }
}
[IO.File]::WriteAllText((Join-Path $runPath 'stderr.log'), $errors.GetAwaiter().GetResult())
$state.state = 'exited'
$state.exit_code = $process.ExitCode
$state.finished_utc = [DateTimeOffset]::UtcNow.ToString('o')
$processPath = Join-Path $runPath 'process.json'
$state.test_exit_code = 2
[IO.File]::WriteAllText($processPath, ($state | ConvertTo-Json))
if ($CaptureWpr) {
    [IO.File]::WriteAllText($finish, 'receiver exited')
    if (!$observer.WaitForExit(120000) -or !(Test-Path -LiteralPath (Join-Path $runPath 'wpr-saved.json'))) {
        Write-Warning "WPR export not confirmed. Inspect $runPath"
    }
}
$report = & {
    $PSNativeCommandUseErrorActionPreference = $false
    & $python $reviewer $runPath
}
$reviewExit = $LASTEXITCODE
$quality = ($report -join [Environment]::NewLine) | ConvertFrom-Json
if ($null -eq $quality.exit_code -or $quality.exit_code -ne $reviewExit) { throw 'Endurance review failed.' }
[IO.File]::WriteAllLines((Join-Path $runPath 'quality.json'), [string[]]$report)
$state.test_exit_code = $reviewExit
[IO.File]::WriteAllText($processPath, ($state | ConvertTo-Json))
Write-Output "Endurance process exited $($process.ExitCode), measured checks: $($quality.quality); report: $runPath"
exit $state.test_exit_code
