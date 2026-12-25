# Runs in the guest at the first logon of Administrator (PowerShell 4 or later).
# Runs the probes from the volume labelled SXDATA, writes results to SXDATA\results, then shuts down.
$ErrorActionPreference = 'Continue'
$data = (Get-WmiObject Win32_Volume | Where-Object { $_.Label -eq 'SXDATA' } | Select-Object -First 1).DriveLetter
$out = Join-Path $data 'results'
New-Item -ItemType Directory -Force $out | Out-Null
Add-Type 'using System; using System.Runtime.InteropServices; public static class X { [DllImport("kernel32.dll")] public static extern ulong GetEnabledXStateFeatures(); }'
New-Item -Force 'HKLM:\SOFTWARE\Microsoft\Windows\Windows Error Reporting' | Out-Null
Set-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\Windows Error Reporting' -Name DontShowUI -Value 1 -Type DWord

function Check([string]$name, $value) {
  Write-Host "CHECK $name = $value"
  Add-Content -Encoding UTF8 (Join-Path $out 'checks.txt') "$name = $value"
}

$os = Get-WmiObject Win32_OperatingSystem
Check 'Windows' "$($os.Caption) $($os.Version)"
Check 'CPU' (Get-WmiObject Win32_Processor | Select-Object -First 1).Name
$xstate = [X]::GetEnabledXStateFeatures()
Check 'XState features enabled by Windows (hex)' ('{0:X}' -f $xstate)
Check 'AVX-512 state enabled by Windows (XState bits 5-7)' (($xstate -band 0xE0) -eq 0xE0)

$probes = Join-Path $data 'probes'
foreach ($p in 'probe-c-base', 'probe-c-patched', 'probe-hs-base', 'probe-hs-patched') {
  $since = Get-Date
  $log = Join-Path $out "$p.txt"
  $proc = Start-Process -FilePath (Join-Path $probes "$p.exe") -WorkingDirectory $probes -NoNewWindow -Wait -PassThru `
    -RedirectStandardOutput $log -RedirectStandardError (Join-Path $out "$p-stderr.txt")
  Check "$p - exit code" ('0x{0:X8}' -f $proc.ExitCode)
  Check "$p - output" ((@(Get-Content -LiteralPath $log -ErrorAction SilentlyContinue)) -join ' / ')
  Check "$p - stderr" ((@(Get-Content -LiteralPath (Join-Path $out "$p-stderr.txt") -ErrorAction SilentlyContinue)) -join ' / ')
  Start-Sleep -Seconds 5
  $crashes = @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'Application Error'; StartTime = $since } -ErrorAction SilentlyContinue |
    ForEach-Object { ($_.Message -split "`n" | Select-Object -First 8) -join ' / ' })
  Check "$p - Application Error events" $(if ($crashes) { $crashes -join ' || ' } else { 'none' })
}

Check 'done' (Get-Date -Format o)
shutdown.exe /s /t 5 /f
