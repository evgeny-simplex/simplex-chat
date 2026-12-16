# Probes Qt Quick inside the desktop app's Compose window on Windows; runs main, hardware, scale2 and layers in turn.
# With -Video, records a session in two segments instead, seg1.mkv and seg2.mkv with their captions, by $env:FFMPEG.
# Usage: scripts/ci/qt-embed/windows-probe.ps1 -App <app dir> -Out <output dir> [-Video]

param(
  [Parameter(Mandatory = $true)] [string] $App,
  [Parameter(Mandatory = $true)] [string] $Out,
  [switch] $Video
)

$ErrorActionPreference = "Continue"
New-Item -ItemType Directory -Force $Out | Out-Null
$Out = (Resolve-Path $Out).Path
$probeLog = Join-Path $Out "probe.log"
$checks = Join-Path $Out "checks.txt"
$commands = Join-Path $Out "commands.txt"
Set-Content $checks "" -Encoding utf8
Set-Content $probeLog "" -Encoding utf8
$env:SXQT_COMMANDS = $commands
$preeditKana = -join ([char[]](0x306B, 0x307B, 0x3093, 0x3054))
$committedKanji = -join ([char[]](0x65E5, 0x672C, 0x8A9E))
$script:shotIndex = 0
$script:scale = 1

Add-Type -AssemblyName System.Drawing, System.Windows.Forms, UIAutomationClient, UIAutomationTypes
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class Win {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }
  [StructLayout(LayoutKind.Sequential)] public struct GUITHREADINFO {
    public int cbSize; public int flags;
    public IntPtr hwndActive, hwndFocus, hwndCapture, hwndMenuOwner, hwndMoveSize, hwndCaret;
    public RECT rcCaret;
  }
  public delegate bool EnumProc(IntPtr hwnd, IntPtr lParam);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string cls, string title);
  [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h, ref POINT p);
  [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr h, int x, int y, int w, int hh, bool repaint);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint flags, int dx, int dy, int data, UIntPtr extra);
  [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
  [DllImport("user32.dll")] public static extern bool GetGUIThreadInfo(uint tid, ref GUITHREADINFO info);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder sb, int n);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder sb, int n);
  [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr h, EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] public static extern IntPtr GetParent(IntPtr h);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")] public static extern IntPtr GetWindowLongPtr(IntPtr h, int index);
  [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern IntPtr GetKeyboardLayout(uint tid);
  [DllImport("imm32.dll")] public static extern IntPtr ImmGetDefaultIMEWnd(IntPtr h);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);

  public static string TopWindows() {
    var sb = new StringBuilder();
    EnumWindows((h, l) => {
      uint pid;
      GetWindowThreadProcessId(h, out pid);
      RECT r;
      GetWindowRect(h, out r);
      sb.AppendFormat("{0:X} pid={1} visible={2} class={3} text=\"{4}\" rect={5},{6} {7}x{8}\n",
        h.ToInt64(), pid, IsWindowVisible(h), ClassOf(h), TextOf(h), r.Left, r.Top, r.Right - r.Left, r.Bottom - r.Top);
      return true;
    }, IntPtr.Zero);
    return sb.ToString();
  }

  public static string ClassOf(IntPtr h) { var sb = new StringBuilder(256); GetClassName(h, sb, 256); return sb.ToString(); }
  public static string TextOf(IntPtr h) { var sb = new StringBuilder(256); GetWindowText(h, sb, 256); return sb.ToString(); }

  public static string Tree(IntPtr root) {
    var sb = new StringBuilder();
    Walk(root, 0, sb);
    return sb.ToString();
  }

  static void Walk(IntPtr h, int depth, StringBuilder sb) {
    RECT r;
    GetWindowRect(h, out r);
    uint pid;
    uint tid = GetWindowThreadProcessId(h, out pid);
    sb.AppendFormat("{0}{1:X} class={2} text=\"{3}\" rect={4},{5} {6}x{7} thread={8} style={9:X}\n",
      new string(' ', depth * 2), h.ToInt64(), ClassOf(h), TextOf(h), r.Left, r.Top, r.Right - r.Left, r.Bottom - r.Top, tid,
      GetWindowLongPtr(h, -16).ToInt64());
    EnumChildWindows(h, (c, l) => { if (GetParent(c) == h) Walk(c, depth + 1, sb); return true; }, IntPtr.Zero);
  }

  public static IntPtr FocusHwnd() {
    var info = new GUITHREADINFO();
    info.cbSize = Marshal.SizeOf(info);
    return GetGUIThreadInfo(0, ref info) ? info.hwndFocus : IntPtr.Zero;
  }

  public static string Focus() {
    IntPtr h = FocusHwnd();
    uint pid;
    uint tid = GetWindowThreadProcessId(h, out pid);
    return string.Format("focus window {0:X} class={1} thread={2} layout={3:X}", h.ToInt64(), ClassOf(h), tid, GetKeyboardLayout(tid).ToInt64());
  }
}
"@

function Log($line) {
  $text = "{0} {1}" -f (Get-Date -Format "HH:mm:ss"), $line
  Write-Host $text
  Add-Content (Join-Path $Out "steps.log") $text -Encoding utf8
}

function Check($what, [scriptblock] $test) {
  $result = if (& $test) { "PASS $what" } else { "FAIL $what" }
  Write-Host $result
  Add-Content $checks $result -Encoding utf8
}

function Shot($name) {
  $script:shotIndex++
  $file = Join-Path $Out ("{0:D2}-{1}.png" -f $script:shotIndex, $name)
  $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $bmp = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
  $bmp.Save($file, [System.Drawing.Imaging.ImageFormat]::Png)
  $g.Dispose()
  $bmp.Dispose()
  Log "shot $(Split-Path $file -Leaf)"
}

function Click($x, $y) {
  [void][Win]::SetCursorPos($x, $y)
  Start-Sleep -Milliseconds 150
  [Win]::mouse_event(0x2, 0, 0, 0, [UIntPtr]::Zero)
  [Win]::mouse_event(0x4, 0, 0, 0, [UIntPtr]::Zero)
  Start-Sleep 1
  Log "click $x,$y; $([Win]::Focus())"
}

function Keys($keys) {
  [System.Windows.Forms.SendKeys]::SendWait($keys)
  Start-Sleep 1
  if ($Video) {
    Log "keys $keys; $([Win]::Focus())"
  } else {
    Log "keys $keys; $([Win]::Focus()); uia focus: $(UiaFocus)"
  }
}

function Wheel($delta, $count) {
  for ($i = 0; $i -lt $count; $i++) {
    [Win]::mouse_event(0x800, 0, 0, $delta, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 120
  }
  Start-Sleep 1
  Log "wheel $delta x $count"
}

function QtState {
  $line = Select-String -Path $probeLog -Pattern 'sxqt .* state ' -Encoding utf8 | Select-Object -Last 1
  if ($line) { $line.Line } else { "" }
}

function StateShows($text) {
  for ($i = 0; $i -lt 20; $i++) {
    if ((QtState).Contains($text)) { return $true }
    Start-Sleep -Milliseconds 250
  }
  return $false
}

function StateValue($name) {
  $m = [regex]::Match((QtState), "$name=([^ ]+)")
  if ($m.Success) { $m.Groups[1].Value } else { $null }
}

function Now { [DateTimeOffset]::Now.ToUnixTimeMilliseconds() }

function FirstAfter($pattern, $since) {
  foreach ($m in Select-String -Path $probeLog -Pattern $pattern -Encoding utf8) {
    $t = [long]($m.Line.Split(" ")[1])
    if ($t -ge $since) { return $t - $since }
  }
  return "never"
}

function ComposeValue($name) {
  $prefix = "compose field `"$name`": `""
  $m = Select-String -Path $probeLog -Pattern $prefix -SimpleMatch -Encoding utf8 | Select-Object -Last 1
  if (-not $m) { return $null }
  $start = $m.Line.IndexOf($prefix) + $prefix.Length
  $m.Line.Substring($start, $m.Line.Length - $start - 1)
}

function ComposeIs($name, $value) {
  for ($i = 0; $i -lt 20; $i++) {
    if ((ComposeValue $name) -ceq $value) { return $true }
    Start-Sleep -Milliseconds 250
  }
  Log "compose field `"$name`" is `"$(ComposeValue $name)`", expected `"$value`""
  return $false
}

function ProbeCommand($line) {
  Add-Content $commands $line -Encoding ascii
  Log "command $line"
}

function QtDrawn($what) {
  $s = $script:scale
  $w = 180 * $s
  $h = 20 * $s
  $bmp = New-Object System.Drawing.Bitmap $w, $h
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.CopyFromScreen($script:paneX + 24 * $s, $script:qtTop + 6 * $s, 0, 0, $bmp.Size)
  $g.Dispose()
  $green = 0
  for ($i = 0; $i -lt $w; $i++) {
    for ($j = 0; $j -lt $h; $j++) {
      $c = $bmp.GetPixel($i, $j)
      if ($c.G -gt $c.R + 40 -and $c.G -gt $c.B + 20) { $green++ }
    }
  }
  $bmp.Dispose()
  Log "${what}: $green green pixels of the Qt title on screen"
  return $green -ge 20
}

function UiaFocus {
  try {
    $c = [System.Windows.Automation.AutomationElement]::FocusedElement.Current
    "{0} `"{1}`" class={2}" -f $c.ControlType.ProgrammaticName, $c.Name, $c.ClassName
  } catch { "error $_" }
}

function DumpUia($name) {
  $lines = New-Object System.Collections.Generic.List[string]
  $walker = [System.Windows.Automation.TreeWalker]::RawViewWalker
  function Walk($e, $depth) {
    try {
      $c = $e.Current
      $r = $c.BoundingRectangle
      $lines.Add(("  " * $depth) + ("{0} `"{1}`" class={2} framework={3} focusable={4} focused={5} rect={6},{7} {8}x{9}" -f `
        $c.ControlType.ProgrammaticName, $c.Name, $c.ClassName, $c.FrameworkId, $c.IsKeyboardFocusable, $c.HasKeyboardFocus,
        [int]$r.X, [int]$r.Y, [int]$r.Width, [int]$r.Height))
    } catch {
      $lines.Add(("  " * $depth) + "error $_")
      return
    }
    if ($depth -gt 14) { return }
    $child = $walker.GetFirstChild($e)
    while ($child) {
      Walk $child ($depth + 1)
      $child = $walker.GetNextSibling($child)
    }
  }
  Walk ([System.Windows.Automation.AutomationElement]::FromHandle($script:hwnd)) 0
  $lines | Set-Content (Join-Path $Out "uia-$name.txt") -Encoding utf8
  Log "UIA tree saved ($name): $($lines.Count) elements"
}

function QtFieldValue {
  try {
    $root = [System.Windows.Automation.AutomationElement]::FromHandle($script:hwnd)
    $condition = New-Object System.Windows.Automation.PropertyCondition ([System.Windows.Automation.AutomationElement]::NameProperty), "Qt message"
    $field = $root.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $condition)
    $field.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value
  } catch { "error $_" }
}

function Memory($name) {
  $script:proc.Refresh()
  $qt = $script:proc.Modules | Where-Object { $_.FileName -like "*\resources\qt\*" }
  $qtBytes = ($qt | ForEach-Object { (Get-Item $_.FileName).Length } | Measure-Object -Sum).Sum
  $line = "== {0}: working set {1:N1} MB, private {2:N1} MB, modules {3}, Qt modules {4} ({5:N1} MB of files)" -f `
    $name, ($script:proc.WorkingSet64 / 1MB), ($script:proc.PrivateMemorySize64 / 1MB), $script:proc.Modules.Count, @($qt).Count, ($qtBytes / 1MB)
  Log $line
  Add-Content (Join-Path $Out "memory.txt") $line -Encoding utf8
  $qt | ForEach-Object { "{0} {1}" -f (Get-Item $_.FileName).Length, $_.FileName } | Set-Content (Join-Path $Out "qt-modules-$name.txt") -Encoding utf8
}

function Layout {
  $r = New-Object 'Win+RECT'
  [void][Win]::GetClientRect($script:hwnd, [ref]$r)
  $p = New-Object 'Win+POINT'
  [void][Win]::ClientToScreen($script:hwnd, [ref]$p)
  $s = $script:scale
  $w = $r.Right
  $h = $r.Bottom
  $paneWidth = [int][Math]::Floor($w / 2 + 0.5)
  $paneX = $p.X + $w - $paneWidth
  $script:paneX = $paneX
  $script:menuX = $paneX + 87 * $s
  $script:alertX = $paneX + 245 * $s
  $script:toggleX = $paneX + 403 * $s
  $script:buttonsY = $p.Y + 30 * $s
  $script:fieldX = $paneX + [int]($paneWidth / 2)
  $script:aboveY = $p.Y + 78 * $s
  $script:belowY = $p.Y + $h - 34 * $s
  $script:qtTop = $p.Y + 108 * $s
  $script:qtBottom = $p.Y + $h - 64 * $s
  $script:qtFieldY = $script:qtBottom - 30 * $s
  $script:qtSize = "{0}x{1}" -f [int](($paneWidth - 24 * $s) / $s), [int](($h - 172 * $s) / $s)
  Log "client $($p.X),$($p.Y) ${w}x$h; pane at $paneX; Qt area $($script:qtTop)-$($script:qtBottom), $($script:qtSize)"
}

function RowY($index) { $script:qtTop + (31 + 32 + 64 * $index) * $script:scale }

function StartApp($tag, $probe, $javaOptions, $softwareQt, $qtScale) {
  $env:SIMPLEX_QT_PROBE = $probe
  $env:SXQT_LOG = $probeLog
  if ($softwareQt) { $env:SXQT_SOFTWARE = "1" } else { Remove-Item Env:SXQT_SOFTWARE -ErrorAction SilentlyContinue }
  if ($qtScale) { $env:QT_SCALE_FACTOR = $qtScale } else { Remove-Item Env:QT_SCALE_FACTOR -ErrorAction SilentlyContinue }
  $env:JAVA_TOOL_OPTIONS = $javaOptions
  Set-Content $commands "" -Encoding ascii
  Log "start ${tag}: probe $probe, JVM options '$javaOptions', software Qt $softwareQt, QT_SCALE_FACTOR $qtScale"
  $started = Get-Date
  $script:launcher = Start-Process -FilePath (Join-Path $App "SimpleX.exe") -PassThru `
    -RedirectStandardOutput (Join-Path $Out "app-$tag-stdout.log") -RedirectStandardError (Join-Path $Out "app-$tag-stderr.log")
  $script:proc = $script:launcher
  $script:hwnd = [IntPtr]::Zero
  for ($i = 0; $i -lt 360; $i++) {
    $h = [Win]::FindWindow("SunAwtFrame", "SimpleX")
    if ($h -ne [IntPtr]::Zero -and [Win]::IsWindowVisible($h)) { $script:hwnd = $h; break }
    Start-Sleep -Milliseconds 500
  }
  if ($script:hwnd -eq [IntPtr]::Zero) {
    Log "error: no app window"
    Diagnose $tag
    return $false
  }
  [uint32]$owner = 0
  [void][Win]::GetWindowThreadProcessId($script:hwnd, [ref]$owner)
  $script:proc = Get-Process -Id $owner
  $null = $script:proc.Handle
  Log "window $($script:hwnd) of process $owner (launcher $($script:launcher.Id)) after $([int]((Get-Date) - $started).TotalMilliseconds) ms"
  Start-Sleep 15
  $screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  [void][Win]::MoveWindow($script:hwnd, 0, 0, [Math]::Min(1366, $screen.Width), [Math]::Min(768, $screen.Height - 40), $true)
  [void][Win]::SetForegroundWindow($script:hwnd)
  Start-Sleep 3
  Layout
  return $true
}

function Diagnose($tag) {
  Shot "no-window-$tag"
  $script:proc.Refresh()
  if ($script:proc.HasExited) {
    Log "process $($script:proc.Id) exited with code $($script:proc.ExitCode)"
  } else {
    Log "process $($script:proc.Id) is running: working set $([int]($script:proc.WorkingSet64 / 1MB)) MB, threads $($script:proc.Threads.Count), main window '$($script:proc.MainWindowTitle)'"
    $script:proc.Modules | ForEach-Object { $_.FileName } | Set-Content (Join-Path $Out "modules-$tag.txt") -Encoding utf8
  }
  [Win]::TopWindows() | Set-Content (Join-Path $Out "top-windows-$tag.txt") -Encoding utf8
  Get-ChildItem -Recurse "$env:APPDATA\SimpleX", "$env:LOCALAPPDATA\SimpleX" -ErrorAction SilentlyContinue |
    ForEach-Object { "{0} {1}" -f $_.Length, $_.FullName } | Set-Content (Join-Path $Out "appdata-$tag.txt") -Encoding utf8
  Get-ChildItem -Recurse -Filter "hs_err_pid*.log" $App, $PWD.Path, $env:TEMP -ErrorAction SilentlyContinue | Copy-Item -Destination $Out
  Get-WinEvent -FilterHashtable @{ LogName = "Application"; StartTime = (Get-Date).AddMinutes(-5) } -ErrorAction SilentlyContinue |
    Where-Object { $_.ProviderName -match "Application Error|Windows Error Reporting|Application Hang" } |
    Format-List TimeCreated, ProviderName, Message | Out-File (Join-Path $Out "events-$tag.txt") -Encoding utf8
}

function StopApp {
  Stop-Process -Id $script:proc.Id -Force -ErrorAction SilentlyContinue
  Stop-Process -Id $script:launcher.Id -Force -ErrorAction SilentlyContinue
  Start-Sleep 3
  Log "app stopped"
}

function ShowQt {
  Memory "before-qt"
  $clicked = Get-Date
  Click $script:toggleX $script:buttonsY
  for ($i = 0; $i -lt 60; $i++) {
    if (Select-String -Path $probeLog -Pattern 'qt event Ready' -Quiet) { break }
    Start-Sleep -Milliseconds 500
  }
  Log "Qt view shown: first frame event $([int]((Get-Date) - $clicked).TotalMilliseconds) ms after the click"
  Select-String -Path $probeLog -Pattern 'sxqt .* (started|attached)|qt started|qt event Ready' | ForEach-Object { $_.Line } |
    Add-Content (Join-Path $Out "timings.txt") -Encoding utf8
  Start-Sleep 5
  Memory "after-qt"
}

function FocusAndTyping {
  Click $script:fieldX $script:aboveY
  Keys "above"
  Check "typing reaches the Compose field above" { ComposeIs "Compose field above" "above" }
  Shot "compose-field-above-typed"
  Keys "{TAB}"
  Check "Tab from the Compose field above focuses the first Qt row" { StateShows "focusItem=QQuickRectangle/:Alice Wong" }
  Check "the Qt window is Qt's focus window after Tab" { StateShows "focusWindow=view" }
  Shot "tab-into-qt"
  Keys "{DOWN}{DOWN}"
  Check "Down Down moves the Qt list to the third row" { StateShows "currentIndex=2" }
  Check "UI Automation reports the third Qt row focused" { (UiaFocus).Contains("Carol Diaz") }
  Shot "qt-list-down-down"
  Keys "{TAB}"
  Check "Tab moves to the Qt text field" { StateShows "focusItem=QQuickTextInput/field" }
  Keys "hello qt"
  Check "typing reaches the Qt text field" { StateShows 'field="hello qt"' }
  Check "typing in Qt does not reach the Compose field above" { ComposeIs "Compose field above" "above" }
  Log "Qt field over UI Automation: $(QtFieldValue)"
  Shot "qt-field-typed"
  Keys "{TAB}"
  Check "Tab from the Qt text field leaves Qt" { StateShows "focusWindow=none" }
  Keys "below"
  Check "typing after Tab out reaches the Compose field below" { ComposeIs "Compose field below" "below" }
  Check "typing after Tab out does not reach Qt" { (QtState).Contains('field="hello qt"') }
  Shot "compose-field-below-typed"
  Keys "+{TAB}"
  Check "Shift+Tab from the Compose field below returns to the Qt text field" { StateShows "focusItem=QQuickTextInput/field" }
  Keys "+{TAB}"
  Check "Shift+Tab moves to the Qt list" { StateShows "focusItem=QQuickRectangle/:Carol Diaz" }
  Keys "+{TAB}"
  Check "Shift+Tab from the Qt list leaves Qt" { StateShows "focusWindow=none" }
  Keys "X"
  Check "Shift+Tab out reaches the Compose field above" { ComposeIs "Compose field above" "aboveX" }
  Shot "shift-tab-out"
  Click $script:fieldX (RowY 4)
  Check "a click on the fifth Qt row selects it" { StateShows "currentIndex=4" }
  Check "Qt is focused after the click" { StateShows "focusWindow=view" }
  Shot "qt-row-clicked"
  Click $script:fieldX $script:qtFieldY
  Keys " click"
  Check "a click on the Qt field and typing reach it" { StateShows 'field="hello qt click"' }
  Click $script:fieldX $script:belowY
  Keys "Z"
  Check "a click on the Compose field below takes the typing" { ComposeIs "Compose field below" "belowZ" }
  Check "typing after the click on Compose does not reach Qt" { (QtState).Contains('field="hello qt click"') }
  Check "Qt is not focused after the click on Compose" { StateShows "focusWindow=none" }
  Shot "click-back-to-compose"
}

function AwtFocusOwner {
  $m = Select-String -Path $probeLog -Pattern 'awt focusOwner: [^n]' -Encoding utf8 | Select-Object -Last 1
  if ($m) { $m.Line } else { "" }
}

function ClickFocus {
  Click $script:fieldX $script:aboveY
  Click $script:fieldX (RowY 1)
  Log "AWT focus after the first click into Qt: $(AwtFocusOwner)"
  Check "the first click from Compose into a Qt row moves AWT's focus to the Qt canvas" { (AwtFocusOwner).Contains("QtHost") }
  Click $script:fieldX $script:aboveY
  Keys "{TAB}"
  Click $script:fieldX (RowY 3)
  $typed = Now
  Keys "q"
  Check "after Tab into Qt and a click on a row, a key reaches Qt" { (FirstAfter '^sxqt [0-9]+ key 81$' $typed) -ne "never" }
  Click $script:fieldX (RowY 2)
  Click $script:fieldX (RowY 4)
  Click $script:fieldX $script:qtFieldY
  Keys "^a{BACKSPACE}three"
  Check "after three clicks into Qt, typing reaches the Qt field" { StateShows 'field="three"' }
}

function SmbConnections {
  @(Get-NetTCPConnection -RemotePort 445, 139 -ErrorAction SilentlyContinue | Where-Object { $_.State -ne "Listen" }).Count
}

function FocusAfterRemoval {
  Click $script:fieldX (RowY 1)
  Log "AWT focus before the removal: $(AwtFocusOwner)"
  ProbeCommand "toggle-qt"
  Start-Sleep 2
  ProbeCommand "toggle-qt"
  Start-Sleep 3
  Click $script:fieldX $script:aboveY
  Click $script:fieldX (RowY 2)
  Log "AWT focus after Qt was removed while focused, shown again, and clicked from Compose: $(AwtFocusOwner)"
  Check "after Qt is removed while focused and shown again, a click from Compose into a row moves AWT's focus to the canvas" { (AwtFocusOwner).Contains("QtHost") }
}

function MaliciousRows($tag) {
  Click $script:fieldX (RowY 0)
  for ($i = 0; $i -lt 14; $i++) {
    [System.Windows.Forms.SendKeys]::SendWait("{DOWN}")
    Start-Sleep -Milliseconds 300
    if ($i -eq 11) { $script:focusAtMallory = UiaFocus }
  }
  Start-Sleep 3
  Shot "malicious-rows-$tag"
  Get-NetTCPConnection -RemotePort 445, 139 -ErrorAction SilentlyContinue | Format-Table -AutoSize | Out-File (Join-Path $Out "smb-$tag.txt") -Encoding utf8
  for ($i = 0; $i -lt 14; $i++) { [System.Windows.Forms.SendKeys]::SendWait("{UP}") }
  Start-Sleep 1
}

function Privacy {
  MaliciousRows "filtered"
  $smb = SmbConnections
  Log "SMB connections: $($script:smbBefore) before the app, $smb after the malicious rows; UIA focus at row 12: $($script:focusAtMallory)"
  Check "a listener runs on the malicious row's address" { @(Get-NetTCPConnection -LocalPort 8765 -State Listen -ErrorAction SilentlyContinue).Count -gt 0 }
  Check "no connection reached the listener of the malicious row's URL" { -not (Test-Path $listenerLog) -or (Get-Content $listenerLog).Count -eq 0 }
  Check "no SMB connection follows the file URL with a host" { $smb -le $script:smbBefore }
  Check "the image loader refused the malicious http URL" { Select-String -Path $probeLog -Pattern "url refused: http://127.0.0.1:8765/avatar.png" -SimpleMatch -Quiet }
  Check "the image loader refused the file URL with a host" { Select-String -Path $probeLog -Pattern "url refused: file://127.0.0.1/share/avatar.png" -SimpleMatch -Quiet }
  Check "the image loader refused the hostless file URL of a UNC path" { Select-String -Path $probeLog -Pattern 'url refused: file:.*127\.0\.0\.1/share/x\.png' -Quiet }
  Check "the malicious name reaches UI Automation as literal text" { $script:focusAtMallory.Contains('Mallory <img src=') }
}

function Unfiltered {
  $before = SmbConnections
  $env:SXQT_UNFILTERED = "1"
  if (StartApp "unfiltered" "shown" "" $true $null) {
    MaliciousRows "unfiltered"
    $smb = SmbConnections
    $heard = if (Test-Path $listenerLog) { (Get-Content $listenerLog).Count } else { 0 }
    Log "control without the filters: SMB connections $before before, $smb after; listener connections $heard"
    Check "control: without the filters, the file URL with a host opens an SMB connection" { $smb -gt $before }
    Check "control: without the filters, the http URL reaches the listener" { $heard -gt 0 }
    StopApp
  }
  Remove-Item Env:SXQT_UNFILTERED
}

function WheelKeepsFocus {
  Click $script:fieldX $script:belowY
  Keys "^a{BACKSPACE}"
  Keys "w1"
  [void][Win]::SetCursorPos($script:fieldX, (RowY 2))
  Start-Sleep 1
  Wheel -120 3
  Keys "w2"
  Check "a wheel scroll over Qt leaves the keyboard focus in Compose" { ComposeIs "Compose field below" "w1w2" }
  Check "Qt does not take focus on a wheel scroll" { (QtState).Contains("focusWindow=none") }
  Wheel 120 3
}

function QtFieldFocused {
  Click $script:fieldX $script:qtFieldY
  Keys "^a{BACKSPACE}"
}

function Clipboard {
  QtFieldFocused
  Keys "clip-from-qt"
  Keys "^a^c"
  Click $script:fieldX $script:belowY
  Keys "^a^v"
  Check "text copied in the Qt field pastes into a Compose field" { ComposeIs "Compose field below" "clip-from-qt" }
  Click $script:fieldX $script:aboveY
  Keys "^a{BACKSPACE}"
  Keys "clip-from-compose"
  Keys "^a^c"
  QtFieldFocused
  Keys "^v"
  Check "text copied in a Compose field pastes into the Qt field" { StateShows 'field="clip-from-compose"' }
  Shot "clipboard"
}

function ClickNow($x, $y) {
  [void][Win]::SetCursorPos($x, $y)
  [Win]::mouse_event(0x2, 0, 0, 0, [UIntPtr]::Zero)
  [Win]::mouse_event(0x4, 0, 0, 0, [UIntPtr]::Zero)
}

function Report($report, $lines) {
  foreach ($line in $lines) {
    Log $line
    Add-Content $report $line -Encoding utf8
  }
}

function BlockThreads {
  $report = Join-Path $Out "blocking.txt"
  Click $script:fieldX $script:belowY
  Keys "^a{BACKSPACE}"
  QtFieldFocused
  ProbeCommand "block-qt 2000"
  Start-Sleep -Milliseconds 300
  $clicked = Now
  ClickNow $script:fieldX $script:belowY
  Start-Sleep -Milliseconds 200
  $typed = Now
  [System.Windows.Forms.SendKeys]::SendWait("abc")
  $wheeled = Now
  [void][Win]::SetCursorPos($script:fieldX, $script:aboveY)
  [Win]::mouse_event(0x800, 0, 0, -120, [UIntPtr]::Zero)
  $clickedAgain = Now
  ClickNow $script:fieldX $script:aboveY
  Start-Sleep 3
  Report $report @(
    "Qt thread blocked 2 s with Qt focused; delays in Compose:",
    "  click on the Compose field below: $(FirstAfter '^qt-probe [0-9]+ awt press on' $clicked) ms",
    "  focus to Compose: $(FirstAfter '^qt-probe [0-9]+ awt focusOwner: org.jetbrains' $clicked) ms",
    "  first key: $(FirstAfter '^qt-probe [0-9]+ awt key A on' $typed) ms",
    "  wheel: $(FirstAfter '^qt-probe [0-9]+ awt wheel on' $wheeled) ms",
    "  second click: $(FirstAfter '^qt-probe [0-9]+ awt press on' $clickedAgain) ms")
  Check "a click focuses Compose and every key reaches it while the Qt thread is blocked" { ComposeIs "Compose field below" "abc" }
  Click $script:fieldX $script:belowY
  Keys "^a{BACKSPACE}"
  ProbeCommand "block-qt 2000"
  Start-Sleep -Milliseconds 300
  $typed = Now
  [System.Windows.Forms.SendKeys]::SendWait("def")
  $wheeled = Now
  [void][Win]::SetCursorPos($script:fieldX, (RowY 2))
  Start-Sleep -Milliseconds 50
  [void][Win]::SetCursorPos($script:fieldX, $script:belowY)
  [Win]::mouse_event(0x800, 0, 0, -120, [UIntPtr]::Zero)
  Start-Sleep -Milliseconds 200
  $crossed = Now
  [System.Windows.Forms.SendKeys]::SendWait("ghi")
  Start-Sleep 3
  Report $report @(
    "Qt thread blocked 2 s with Compose focused; delays in Compose:",
    "  first key: $(FirstAfter '^qt-probe [0-9]+ awt key D on' $typed) ms",
    "  wheel after the cursor crossed Qt: $(FirstAfter '^qt-probe [0-9]+ awt wheel on' $wheeled) ms",
    "  key after the cursor crossed Qt: $(FirstAfter '^qt-probe [0-9]+ awt key G on' $crossed) ms")
  Check "every key reaches Compose, focused, while the Qt thread is blocked" { ComposeIs "Compose field below" "defghi" }
  foreach ($block in "block-ui", "block-host") {
    QtFieldFocused
    ProbeCommand "$block 2000"
    Start-Sleep -Milliseconds 300
    $clicked = Now
    ClickNow $script:fieldX $script:qtFieldY
    Start-Sleep -Milliseconds 200
    $typed = Now
    [System.Windows.Forms.SendKeys]::SendWait("xyz")
    $wheeled = Now
    [void][Win]::SetCursorPos($script:fieldX, (RowY 2))
    [Win]::mouse_event(0x800, 0, 0, -120, [UIntPtr]::Zero)
    Start-Sleep 3
    Report $report @(
      "$block 2 s with Qt focused; delays in Qt:",
      "  click on the Qt field: $(FirstAfter '^sxqt [0-9]+ press$' $clicked) ms",
      "  first key: $(FirstAfter '^sxqt [0-9]+ key 88$' $typed) ms",
      "  wheel: $(FirstAfter '^sxqt [0-9]+ wheel ' $wheeled) ms")
    Check "every key reaches Qt during $block" { StateShows 'field="xyz"' }
    Wheel 120 1
  }
  Select-String -Path $probeLog -Pattern 'thread (un)?blocked' -Encoding utf8 | ForEach-Object { $_.Line } | Add-Content $report -Encoding utf8
}

function MinimiseRestore {
  [void][Win]::ShowWindow($script:hwnd, 6)
  Start-Sleep 2
  Shot "minimised"
  [void][Win]::ShowWindow($script:hwnd, 9)
  [void][Win]::SetForegroundWindow($script:hwnd)
  Start-Sleep 3
  Layout
  Shot "restored-after-minimise"
  Check "the Qt view is drawn after the window is minimised and restored" { QtDrawn "after restore" }
}

function Reshow {
  [void][Win]::SetCursorPos($script:fieldX, (RowY 2))
  Start-Sleep 1
  Wheel -120 3
  $before = StateValue "contentY"
  Click $script:toggleX $script:buttonsY
  Start-Sleep 2
  Shot "qt-hidden"
  Log "Qt hidden, drawn: $(QtDrawn 'hidden')"
  $clicked = Now
  Click $script:toggleX $script:buttonsY
  Start-Sleep 3
  Shot "qt-shown-again"
  $after = StateValue "contentY"
  $line = "shown again: first frame $(FirstAfter 'qt event Ready' $clicked) ms after the click; contentY before hiding $before, after showing again $after"
  Log $line
  Add-Content (Join-Path $Out "timings.txt") $line -Encoding utf8
  Check "the Qt view is drawn again after it was hidden" { QtDrawn "shown again" }
  Check "the Qt list keeps its scroll position ($before) across hide and show" { $before -and $after -and ([double]$before -gt 0) -and ([Math]::Abs([double]$before - [double]$after) -lt 1) }
}

function TrayAndExit {
  ProbeCommand "close-behavior MinimizeToTray"
  Start-Sleep 1
  [void][Win]::PostMessage($script:hwnd, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)
  Start-Sleep 3
  Shot "hidden-to-tray"
  Check "closing the window with hide to tray hides it" { -not [Win]::IsWindowVisible($script:hwnd) }
  ProbeCommand "show-window"
  Start-Sleep 3
  Shot "shown-from-tray"
  Check "the window shows again, as from the tray" { [Win]::IsWindowVisible($script:hwnd) }
  Check "the Qt view is drawn after the window returns from the tray" { QtDrawn "after the tray" }
  ProbeCommand "close-behavior Quit"
  Start-Sleep 1
  $closed = Get-Date
  [void][Win]::PostMessage($script:hwnd, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)
  if ($script:proc.WaitForExit(20000)) {
    Log "the app exited with code $($script:proc.ExitCode) $([int]((Get-Date) - $closed).TotalMilliseconds) ms after the window was closed; launcher exited $($script:launcher.HasExited)"
    Check "the app exits with code 0 after closing its window, with the Qt thread running" { $script:proc.ExitCode -eq 0 }
  } else {
    Add-Content $checks "FAIL the app exits within 20 s of closing its window, with the Qt thread running" -Encoding utf8
    Shot "exit-hung"
  }
}

function AddJapanese {
  try {
    $list = Get-WinUserLanguageList
    $list.Add("ja-JP")
    Set-WinUserLanguageList $list -Force
  } catch { Log "adding ja-JP failed: $_" }
  Get-WinUserLanguageList | Format-List | Out-File (Join-Path $Out "languages.txt") -Encoding utf8
}

function SwitchInputLanguage {
  [Win]::keybd_event(0xA4, 0, 0, [UIntPtr]::Zero)
  [Win]::keybd_event(0xA0, 0, 0, [UIntPtr]::Zero)
  [Win]::keybd_event(0xA0, 0, 2, [UIntPtr]::Zero)
  [Win]::keybd_event(0xA4, 0, 2, [UIntPtr]::Zero)
}

function JapaneseInput {
  SwitchInputLanguage
  Start-Sleep 2
  $focus = [Win]::FocusHwnd()
  $ime = [Win]::ImmGetDefaultIMEWnd($focus)
  [void][Win]::SendMessage($ime, 0x0283, [IntPtr]6, [IntPtr]1)
  Start-Sleep 1
  Log "after the language switch: $([Win]::Focus()); IME open status $([Win]::SendMessage($ime, 0x0283, [IntPtr]5, [IntPtr]0))"
}

function InputMethod {
  AddJapanese
  Click $script:fieldX $script:qtFieldY
  Keys "^a{BACKSPACE}"
  JapaneseInput
  Keys "nihongo"
  Shot "ime-composing"
  Log "composing: $(QtState)"
  Check "the Windows IME composes in the Qt field: preedit exactly the kana, the field still empty" { StateShows "field=`"`" preedit=`"$preeditKana`"" }
  Keys " "
  Keys "{ENTER}"
  Shot "ime-committed"
  Log "Qt field after the IME: $(QtState); over UI Automation: $(QtFieldValue)"
  Check "the Windows IME commits exactly the kanji into the Qt field" { StateShows "field=`"$committedKanji`" preedit=`"`"" }
  SwitchInputLanguage
}

function Scrolling {
  [void][Win]::SetCursorPos($script:fieldX, (RowY 2))
  Start-Sleep 1
  $before = StateValue "contentY"
  Wheel -120 5
  $after = StateValue "contentY"
  Log "5 wheel notches: contentY $before -> $after"
  Check "the mouse wheel over the Qt list scrolls it down" { [double]$after -gt [double]$before }
  Shot "wheel-scrolled"
  Wheel 120 5
  $before = StateValue "contentY"
  Wheel -30 8
  $after = StateValue "contentY"
  Log "8 quarter notches, as a precision touchpad sends them: contentY $before -> $after"
  Check "quarter-notch wheel deltas, as from a touchpad, scroll the Qt list down" { [double]$after -gt [double]$before }
  Wheel 120 5
}

function Stacking {
  Click $script:alertX $script:buttonsY
  [void][Win]::SetCursorPos(5, 5)
  Start-Sleep 1
  Shot "compose-alert-over-qt"
  Keys "{ENTER}"
  Click $script:menuX $script:buttonsY
  Shot "compose-menu-over-qt"
  Keys "{ESC}"
  Shot "compose-menu-after-escape"
  Click $script:fieldX $script:belowY
  Click $script:menuX $script:buttonsY
  Click $script:fieldX $script:belowY
  Click $script:alertX $script:buttonsY
  [void][Win]::SetCursorPos(5, 5)
  Shot "compose-alert-after-menu"
  Keys "{ENTER}"
  Click $script:menuX $script:buttonsY
  $clicked = Now
  Click $script:alertX $script:buttonsY
  [void][Win]::SetCursorPos(5, 5)
  Shot "compose-alert-clicked-with-menu-open"
  Start-Sleep 4
  Shot "compose-alert-clicked-with-menu-open-5s"
  $dialog = FirstAfter 'awt focusedWindow: javax.swing.JDialog' $clicked
  Log "one click on the alert button while the menu is open: a dialog window focused after $dialog ms"
  if ($dialog -ne "never") { Keys "{ENTER}" } else { Click $script:fieldX $script:belowY }
  [void][Win]::SetCursorPos($script:alertX + 5, $script:buttonsY)
  Start-Sleep 2
  Shot "compose-tooltip-over-qt"
  [void][Win]::SetCursorPos(5, 5)
  Start-Sleep 1
}

function ResizeAndMove {
  [void][Win]::MoveWindow($script:hwnd, 0, 0, 900, 650, $true)
  Start-Sleep 3
  Layout
  Shot "resized-smaller"
  Check "the Qt view follows the window's resize to $($script:qtSize)" { StateShows "geometry=0,0 $($script:qtSize) " }
  [void][Win]::MoveWindow($script:hwnd, 80, 60, 900, 650, $true)
  Start-Sleep 3
  Shot "moved"
  [Win]::Tree($script:hwnd) | Set-Content (Join-Path $Out "hwnd-tree-moved.txt") -Encoding utf8
  $screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  [void][Win]::MoveWindow($script:hwnd, 0, 0, [Math]::Min(1366, $screen.Width), [Math]::Min(768, $screen.Height - 40), $true)
  Start-Sleep 3
  Layout
}

function RecordStart($name) {
  $script:segment = Join-Path $Out "$name.mkv"
  $script:captions = Join-Path $Out "$name.captions"
  [System.IO.File]::WriteAllText($script:captions, "")
  [void][Win]::SetCursorPos(200, 400)
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $env:FFMPEG
  $psi.Arguments = "-hide_banner -nostats -loglevel warning -f gdigrab -framerate 25 -draw_mouse 1 -i desktop -c:v libx264 -preset ultrafast -crf 12 -pix_fmt yuv444p -y `"$($script:segment)`""
  $psi.UseShellExecute = $false
  $psi.RedirectStandardInput = $true
  $script:recorder = [System.Diagnostics.Process]::Start($psi)
  $script:recordingSince = Now
  Log "recording $name"
  Start-Sleep 1
}

function RecordStop {
  $script:recorder.StandardInput.Write("q")
  $script:recorder.StandardInput.Flush()
  if (-not $script:recorder.WaitForExit(30000)) {
    Log "ffmpeg did not stop within 30 s; killed"
    $script:recorder.Kill()
  }
  Log "recorded $(Split-Path $script:segment -Leaf): $((Get-Item $script:segment).Length) bytes, ffmpeg exit code $($script:recorder.ExitCode)"
}

function Caption($text) {
  $at = (Now) - $script:recordingSince
  [System.IO.File]::AppendAllText($script:captions, "$at $text`n")
  Log "caption at $at ms: $text"
}

function TypeSlowly($text) {
  foreach ($c in $text.ToCharArray()) {
    [System.Windows.Forms.SendKeys]::SendWait([string]$c)
    Start-Sleep -Milliseconds 70
  }
  Start-Sleep 1
  Log "typed $text; $([Win]::Focus())"
}

function ResizeSteps($fromW, $fromH, $toW, $toH) {
  for ($i = 1; $i -le 8; $i++) {
    [void][Win]::MoveWindow($script:hwnd, 0, 0, [int]($fromW + ($toW - $fromW) * $i / 8), [int]($fromH + ($toH - $fromH) * $i / 8), $true)
    Start-Sleep -Milliseconds 250
  }
}

function VideoDefaultLayers {
  $screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $w = [Math]::Min(1366, $screen.Width)
  $h = [Math]::Min(768, $screen.Height - 40)
  RecordStart "seg1"
  Caption "Windows: the SimpleX desktop app (Compose). Right half: a Compose pane with buttons and two Compose fields"
  Start-Sleep 3
  Caption "Show Qt view: a Qt Quick list appears as a native child window inside the Compose window"
  Click $script:toggleX $script:buttonsY
  Start-Sleep 3
  Caption "Mouse wheel over the Qt list: Qt scrolls it. Mallory's HTML name shows as plain text; the hostile avatar URLs are refused"
  [void][Win]::SetCursorPos($script:fieldX, (RowY 3))
  Start-Sleep -Milliseconds 500
  Wheel -120 8
  Start-Sleep -Milliseconds 500
  Wheel 120 8
  Caption "Click on the Compose field above, then typing: the keys go to Compose"
  Click $script:fieldX $script:aboveY
  TypeSlowly "typed in Compose"
  Caption "Tab: the focus moves from Compose into the Qt list; Down, Down moves the Qt selection"
  Keys "{TAB}"
  Keys "{DOWN}{DOWN}"
  Caption "Tab: to the Qt text field; the keys go to Qt"
  Keys "{TAB}"
  TypeSlowly "typed in Qt"
  Caption "Tab: the focus leaves Qt for the Compose field below"
  Keys "{TAB}"
  TypeSlowly "back in Compose"
  Caption "Shift+Tab: back into the Qt field"
  Keys "+{TAB}"
  Caption "Click on a Qt row, then on a Compose field: the focus follows each click"
  Click $script:fieldX (RowY 4)
  Click $script:fieldX $script:belowY
  TypeSlowly " again"
  Caption "Input method in the Qt field: the Windows Japanese IME, with its preedit"
  Click $script:fieldX $script:qtFieldY
  Keys "^a{BACKSPACE}"
  JapaneseInput
  TypeSlowly "nihongo"
  Start-Sleep -Milliseconds 1500
  Caption "Space converts the preedit to kanji; Enter commits it into the Qt field"
  Keys " "
  Start-Sleep -Milliseconds 500
  Keys "{ENTER}"
  Start-Sleep 1
  SwitchInputLanguage
  Caption "Compose menu, default layers: drawn in Compose's own canvas, so the Qt window covers its lower items"
  Click $script:menuX $script:buttonsY
  Start-Sleep 3
  Keys "{ESC}"
  Caption "Compose alert, default layers: the dialog and its dim layer are under the Qt window"
  Click $script:alertX $script:buttonsY
  [void][Win]::SetCursorPos(200, 400)
  Start-Sleep 3
  Keys "{ENTER}"
  Caption "Window resized: the Qt view follows the Compose layout"
  ResizeSteps $w $h ([int]($w * 3 / 4)) ([int]($h * 4 / 5))
  Start-Sleep -Milliseconds 1500
  ResizeSteps ([int]($w * 3 / 4)) ([int]($h * 4 / 5)) $w $h
  Start-Sleep -Milliseconds 1500
  Caption "App zoom 1.5, the Appearance setting: the Qt rows grow, but Qt's canvas lands at 2/3 of its place and size, and its area turns black"
  ProbeCommand "zoom 1.5"
  Start-Sleep 4
  Caption "App zoom 1.0 again: the canvas returns to its place"
  ProbeCommand "zoom 1"
  Start-Sleep -Milliseconds 2500
  RecordStop
}

function VideoWindowLayers {
  RecordStart "seg2"
  Caption "App restarted with Compose's WINDOW layers: each popup is a window of its own"
  Start-Sleep 3
  Caption "Compose menu over the Qt view"
  Click $script:menuX $script:buttonsY
  Start-Sleep 3
  Caption "Escape pressed: the menu stays open"
  Keys "{ESC}"
  Start-Sleep -Milliseconds 1500
  Caption "Click on Compose content: the menu closes"
  Click $script:fieldX $script:belowY
  Start-Sleep 1
  Caption "Compose alert over the Qt view; its dim layer does not cover Qt"
  Click $script:alertX $script:buttonsY
  [void][Win]::SetCursorPos(200, 400)
  Start-Sleep 3
  Keys "{ENTER}"
  Caption "Tooltip of the alert button over the Qt view"
  [void][Win]::SetCursorPos($script:alertX + 5, $script:buttonsY)
  Start-Sleep -Milliseconds 3500
  [void][Win]::SetCursorPos(200, 400)
  Start-Sleep 1
  RecordStop
}

Log "screen $([System.Windows.Forms.Screen]::PrimaryScreen.Bounds)"

if ($Video) {
  if (-not $env:FFMPEG -or -not (Test-Path $env:FFMPEG)) {
    Log "error: FFMPEG does not name ffmpeg.exe"
    exit 1
  }
  AddJapanese
  if (StartApp "main" "1" "" $true $null) {
    VideoDefaultLayers
    StopApp
  }
  if (StartApp "layers" "shown" "-Dcompose.layers.type=WINDOW" $true $null) {
    VideoWindowLayers
    StopApp
  }
  exit 0
}

$listenerLog = Join-Path $Out "listener.log"
$listenerJob = Start-Job -ArgumentList $listenerLog -ScriptBlock {
  param($log)
  $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 8765)
  $listener.Start()
  while ($true) {
    $client = $listener.AcceptTcpClient()
    Add-Content $log ("connection at " + (Get-Date -Format o)) -Encoding utf8
    $client.Close()
  }
}
Start-Sleep 3
$script:smbBefore = SmbConnections
Log "listener job $($listenerJob.State); SMB connections before the app: $($script:smbBefore)"

if (-not (StartApp "main" "1" "" $true $null)) {
  StopApp
  Get-Content $checks
  exit 0
}
Shot "pane-before-qt"
ShowQt
Shot "qt-shown"
[Win]::Tree($script:hwnd) | Set-Content (Join-Path $Out "hwnd-tree-shown.txt") -Encoding utf8
Check "a Qt window is a child window inside the app window" { (Get-Content (Join-Path $Out "hwnd-tree-shown.txt")) -match "class=Qt" }
DumpUia "shown"
Check "UI Automation lists the Qt rows with names under the app window" { (Get-Content (Join-Path $Out "uia-shown.txt") -Encoding utf8) -match 'ListItem "Alice Wong, See you at ten tomorrow, 10:42"' }
FocusAndTyping
DumpUia "after-focus"
ClickFocus
WheelKeepsFocus
Scrolling
Privacy
Clipboard
BlockThreads
Stacking
ResizeAndMove
MinimiseRestore
InputMethod
Reshow
FocusAfterRemoval
TrayAndExit
StopApp

if (StartApp "hardware" "shown" "" $false $null) {
  Shot "qt-shown-default-graphics"
  Select-String -Path $probeLog -Pattern 'graphics api' | Select-Object -Last 1 | ForEach-Object { Log $_.Line }
  StopApp
}

$script:scale = 2
if (StartApp "scale2" "shown" "-Dsun.java2d.uiScale=2" $true "2") {
  Shot "qt-shown-scale-2"
  Log "state at scale 2: $(QtState)"
  Check "Qt runs at device pixel ratio 2 beside Compose at scale 2" { StateShows "dpr=2" }
  StopApp
}
$script:scale = 1

if (StartApp "layers" "shown" "-Dcompose.layers.type=WINDOW" $true $null) {
  Stacking
  StopApp
}

Unfiltered
Stop-Job $listenerJob
Receive-Job $listenerJob -ErrorAction SilentlyContinue | Out-File (Join-Path $Out "listener-job.txt") -Encoding utf8

Get-Content $checks
