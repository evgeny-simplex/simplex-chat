param([string]$Msi, [string]$Out)

$ErrorActionPreference = 'Continue'
New-Item -ItemType Directory -Force $Out | Out-Null
$Out = (Resolve-Path $Out).Path
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

function Save-Screen($path) {
  try {
    $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
    $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($b.Left, $b.Top, 0, 0, $bmp.Size)
    $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose()
    $bmp.Dispose()
    "screenshot ${path}: $($b.Width)x$($b.Height)"
  } catch {
    "screenshot ${path} failed: $($_.Exception.Message)"
  }
}

function Show-Windows() {
  Get-Process | Where-Object { $_.MainWindowTitle } | Select-Object Id, ProcessName, MainWindowTitle | Format-Table -AutoSize | Out-String -Width 200
}

function Show-Data($data) {
  "data directory:"
  Get-ChildItem $data -ErrorAction SilentlyContinue | Select-Object Name, Length | Format-Table -AutoSize | Out-String -Width 200
}

"MSI: $Msi, $((Get-Item $Msi).Length) bytes"
$inst = Start-Process msiexec.exe -ArgumentList "/i `"$Msi`" /qn /l*v `"$Out\msi-install.log`"" -Wait -PassThru
"msiexec exit code: $($inst.ExitCode)"
$exe = Get-ChildItem 'C:\Program Files\SimpleX', 'C:\Program Files (x86)\SimpleX' -Recurse -Filter SimpleX.exe -ErrorAction SilentlyContinue | Select-Object -First 1
"installed launcher: $($exe.FullName)"
$root = $exe.DirectoryName
Get-ChildItem "$root\app\resources" -Recurse | Select-Object FullName, Length | Format-Table -AutoSize | Out-String -Width 300
$cfg = Get-Content "$root\app\SimpleX.cfg"
$cfg
$appdir = "$root\app"
function Expand-CfgValue($s) { $s.Replace('$APPDIR', $appdir).Replace('$ROOTDIR', $root).Replace('$BINDIR', $root) }
$cp = ($cfg | Where-Object { $_ -like 'app.classpath=*' } | ForEach-Object { Expand-CfgValue $_.Substring(14) }) -join ';'
$main = ($cfg | Where-Object { $_ -like 'app.mainclass=*' } | ForEach-Object { $_.Substring(14) }) | Select-Object -First 1
$opts = @($cfg | Where-Object { $_ -like 'java-options=*' } | ForEach-Object { Expand-CfgValue $_.Substring(13) })
$javaArgs = (@($opts) + @('-cp', $cp, $main) | ForEach-Object { '"' + $_ + '"' }) -join ' '
$data = Join-Path $env:APPDATA 'SimpleX'

"=== start 1: the app's Java runtime with the launcher's options, output captured"
Remove-Item $data -Recurse -Force -ErrorAction SilentlyContinue
$java = Start-Process "$root\runtime\bin\java.exe" -ArgumentList $javaArgs -WorkingDirectory $root -RedirectStandardOutput "$Out\java-stdout.txt" -RedirectStandardError "$Out\java-stderr.txt" -PassThru
Start-Sleep -Seconds 90
"alive at 90 s: $(-not $java.HasExited)"
if ($java.HasExited) { "exit code: $($java.ExitCode)" }
Show-Data $data
if (-not $java.HasExited) { Stop-Process -Id $java.Id -Force }
Start-Sleep -Seconds 5
"stdout:"
Get-Content "$Out\java-stdout.txt" -ErrorAction SilentlyContinue | Select-Object -First 200
"stderr:"
Get-Content "$Out\java-stderr.txt" -ErrorAction SilentlyContinue | Select-Object -First 200

"=== start 2: the installed SimpleX.exe launcher"
Remove-Item $data -Recurse -Force -ErrorAction SilentlyContinue
$app = Start-Process $exe.FullName -WorkingDirectory $root -PassThru
Start-Sleep -Seconds 60
Save-Screen "$Out\screen-60s.png"
"alive at 60 s: $(-not $app.HasExited)"
Show-Windows
Start-Sleep -Seconds 60
Save-Screen "$Out\screen-120s.png"
$alive = -not $app.HasExited
"alive at 120 s: $alive"
if ($app.HasExited) { "exit code: $($app.ExitCode)" }
Show-Windows
Show-Data $data
$chat = Join-Path $data 'simplex_v1_chat.db'
$agent = Join-Path $data 'simplex_v1_agent.db'
$databases = (Test-Path $chat) -and (Test-Path $agent)
"chat and agent databases: $databases"
if (-not $app.HasExited) { Stop-Process -Id $app.Id -Force }
if (-not ($alive -and $databases)) { exit 1 }
exit 0
