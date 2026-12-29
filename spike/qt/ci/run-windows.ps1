param(
  [Parameter(Mandatory = $true)] [string] $App,
  [Parameter(Mandatory = $true)] [string] $Out
)

$ErrorActionPreference = "Continue"
New-Item -ItemType Directory -Force $Out | Out-Null
$Out = (Resolve-Path $Out).Path
$App = (Resolve-Path $App).Path
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, WindowsBase
Add-Type -ReferencedAssemblies ([System.Windows.Automation.Automation].Assembly.Location), ([System.Windows.Automation.ControlType].Assembly.Location), ([System.Windows.Rect].Assembly.Location) -TypeDefinition @"
using System;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Text;
using System.Windows.Automation;

public static class SimplexUiaEvents {
  static readonly object gate = new object();
  static StreamWriter writer;

  static void Write(string kind, object sender) {
    double t = Stopwatch.GetTimestamp() / (double)Stopwatch.Frequency;
    string line;
    try {
      AutomationElement e = (AutomationElement)sender;
      line = String.Format(CultureInfo.InvariantCulture, "{0:F3} {1} {2} \"{3}\" process {4}", t, kind, e.Current.ControlType.ProgrammaticName, e.Current.Name, e.Current.ProcessId);
    } catch (Exception x) {
      line = String.Format(CultureInfo.InvariantCulture, "{0:F3} {1} error {2}", t, kind, x.Message);
    }
    lock (gate) {
      if (writer != null) {
        writer.WriteLine(line);
        writer.Flush();
      }
    }
  }

  public static void Start(AutomationElement window, string file) {
    writer = new StreamWriter(file, false, new UTF8Encoding(false));
    Automation.AddAutomationFocusChangedEventHandler(delegate(object s, AutomationFocusChangedEventArgs a) { Write("focus", s); });
    Automation.AddAutomationEventHandler(AutomationElement.MenuOpenedEvent, window, TreeScope.Subtree, delegate(object s, AutomationEventArgs a) { Write("menu opened", s); });
  }

  public static void Stop() {
    Automation.RemoveAllEventHandlers();
    lock (gate) {
      if (writer != null) {
        writer.Close();
        writer = null;
      }
    }
  }
}
"@
$env:QSG_INFO = "1"

function Log($line) {
  $text = "{0} {1}" -f (Get-Date -Format "HH:mm:ss"), $line
  Write-Output $text
  Add-Content -Path (Join-Path $Out "run.log") -Value $text -Encoding utf8
}

Log ("cpu: {0}, {1} logical processors" -f (Get-CimInstance Win32_Processor | Select-Object -First 1).Name, [Environment]::ProcessorCount)
Get-CimInstance Win32_VideoController | ForEach-Object { Log ("video: {0}, {1}x{2} at {3} Hz" -f $_.Name, $_.CurrentHorizontalResolution, $_.CurrentVerticalResolution, $_.CurrentRefreshRate) }

function Patterns($e) {
  ($e.GetSupportedPatterns() | ForEach-Object { $_.ProgrammaticName -replace 'PatternIdentifiers.Pattern', '' }) -join ","
}

function Window {
  $cond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, "SimpleX spike Q1")
  [System.Windows.Automation.AutomationElement]::RootElement.FindFirst([System.Windows.Automation.TreeScope]::Children, $cond)
}

function DumpUia($window, $file) {
  $lines = New-Object System.Collections.Generic.List[string]
  $walker = [System.Windows.Automation.TreeWalker]::RawViewWalker
  function Walk($e, $depth) {
    try {
      $c = $e.Current
      $lines.Add(("  " * $depth) + ("{0} `"{1}`" offscreen={2} focusable={3} patterns={4}" -f $c.ControlType.ProgrammaticName, $c.Name, $c.IsOffscreen, $c.IsKeyboardFocusable, (Patterns $e)))
    } catch {
      return
    }
    if ($depth -gt 12) { return }
    $child = $walker.GetFirstChild($e)
    while ($child) {
      Walk $child ($depth + 1)
      $child = $walker.GetNextSibling($child)
    }
  }
  Walk $window 0
  $lines | Set-Content $file -Encoding utf8
}

function Accessibility($name, $dir) {
  $script:clientProblems = @()
  $window = Window
  if (-not $window) {
    Log "${name}: no UI Automation window"
    $script:clientProblems += "no UI Automation window"
    return
  }
  DumpUia $window (Join-Path $dir "uia.txt")
  $cond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::ListItem)
  $items = @($window.FindAll([System.Windows.Automation.TreeScope]::Descendants, $cond))
  $shown = @($items | Where-Object { -not $_.Current.IsOffscreen })
  Log ("{0}: UI Automation list items {1}, on screen {2}" -f $name, $items.Count, $shown.Count)
  if ($shown.Count -gt 2) {
    $row = $shown[2]
    Log ("{0}: third row on screen `"{1}`", patterns {2}" -f $name, $row.Current.Name, (Patterns $row))
    $invoke = $null
    if ($row.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern, [ref]$invoke)) {
      $invoke.Invoke()
      Log "${name}: Invoke called"
    } else {
      Log "${name}: no Invoke pattern"
      $script:clientProblems += "no Invoke pattern on the row"
    }
    $value = $null
    if ($row.TryGetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern, [ref]$value)) {
      Log ("{0}: third row's Value pattern: value `"{1}`", read-only {2}" -f $name, $value.Current.Value, $value.Current.IsReadOnly)
    }
    $selection = $null
    if ($row.TryGetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern, [ref]$selection)) {
      Log ("{0}: third row's SelectionItem pattern: selected {1}" -f $name, $selection.Current.IsSelected)
    }
  }
  Start-Sleep -Seconds 1
  $menuCond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::Menu)
  $menus = @($window.FindAll([System.Windows.Automation.TreeScope]::Descendants, $menuCond))
  $itemCond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::MenuItem)
  $entries = @($window.FindAll([System.Windows.Automation.TreeScope]::Descendants, $itemCond))
  Log ("{0}: UI Automation menus {1} [{2}], menu items {3}: {4}" -f $name, $menus.Count, (($menus | ForEach-Object { "`"$($_.Current.Name)`"" }) -join ", "), $entries.Count, (($entries | ForEach-Object { "`"$($_.Current.Name)`" patterns $(Patterns $_)" }) -join "; "))
  if (-not ($menus | Where-Object { $_.Current.Name -eq "Actions" })) { $script:clientProblems += "no menu named Actions" }
  $entry = $entries | Where-Object { $_.Current.Name -eq "Mark read" } | Select-Object -First 1
  if (-not $entry) {
    Log "${name}: no menu item Mark read"
    $script:clientProblems += "no menu item Mark read"
    return
  }
  $invoke = $null
  if ($entry.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern, [ref]$invoke)) {
    $invoke.Invoke()
    Log "${name}: menu item Mark read invoked"
  } else {
    Log "${name}: menu item Mark read without Invoke pattern"
    $script:clientProblems += "no Invoke pattern on the menu item"
  }
}

function UiaFocusCheck($dir, $appId) {
  $script:uiaProblem = $null
  $stream = Join-Path $dir "stream.txt"
  $steps = @()
  foreach ($line in (Get-Content $stream -Encoding utf8)) {
    if ($line -match '^([0-9.]+) context menu opened by (.+?) on row') {
      $expected = if ($Matches[2] -eq "the right button") { 'ControlType.Menu "Actions"' } else { 'ControlType.MenuItem "Pin"' }
      $steps += , @("opening by $($Matches[2])", $expected)
    } elseif ($line -match '^([0-9.]+) context menu after Down: ') {
      $steps += , @("Down", 'ControlType.MenuItem "Mark read"')
    }
  }
  $file = Join-Path $dir "uia-events.txt"
  $events = @()
  if (Test-Path $file) {
    $events = @(Get-Content $file -Encoding utf8 | Where-Object { $_ -match "^[0-9.]+ focus (ControlType\.Menu(Item)? `".*`") process $appId$" } | ForEach-Object { $_ -replace "^[0-9.]+ focus (.*) process [0-9]+$", '$1' })
  }
  $opened = if (Test-Path $file) { @(Select-String -Path $file -Pattern ' menu opened ').Count } else { 0 }
  Log ("UI Automation focus events on menus and menu items, in order: {0}; menu opened events {1}" -f ($events -join ", "), $opened)
  $missing = 0
  for ($k = 0; $k -lt $steps.Count; $k++) {
    $seen = if ($k -lt $events.Count) { $events[$k] } else { "none" }
    $ok = $seen -eq $steps[$k][1]
    if (-not $ok) { $missing++ }
    Log ("UI Automation focus at the menu step {0}, {1}: {2}; expected {3}: {4}" -f ($k + 1), $steps[$k][0], $seen, $steps[$k][1], $(if ($ok) { "yes" } else { "no" }))
  }
  if ($steps.Count -eq 0 -or $missing -gt 0) { $script:uiaProblem = "a UI Automation focus event missing or out of order at a menu step" }
}

$failed = 0
function Pass($name, $backend, $a11y, $animator) {
  $dir = Join-Path $Out $name
  New-Item -ItemType Directory -Force $dir | Out-Null
  if ($backend -eq "software") { $env:QT_QUICK_BACKEND = "software" } else { Remove-Item Env:QT_QUICK_BACKEND -ErrorAction SilentlyContinue }
  if ($name -like "novsync-*") { $env:QSG_NO_VSYNC = "1" } else { Remove-Item Env:QSG_NO_VSYNC -ErrorAction SilentlyContinue }
  $hold = if ($a11y) { 90 } else { 0 }
  $arguments = @("--out", $dir, "--pass", $name, "--hold", "$hold")
  if ($animator) { $arguments += "--animator" }
  Log "${name}: backend $backend, accessibility $a11y, animator $animator"
  $p = Start-Process -FilePath $App -ArgumentList $arguments -PassThru -RedirectStandardOutput (Join-Path $dir "app.log") -RedirectStandardError (Join-Path $dir "app-err.log")
  $null = $p.Handle
  if ($a11y) {
    $window = $null
    for ($i = 0; $i -lt 120 -and -not $window; $i++) {
      Start-Sleep -Milliseconds 250
      $window = Window
    }
    if ($window) {
      [SimplexUiaEvents]::Start($window, (Join-Path $dir "uia-events.txt"))
      Log "${name}: UI Automation focus and menu opened handlers registered"
    } else {
      Log "${name}: no UI Automation window for the event handlers"
    }
    for ($i = 0; $i -lt 600 -and -not (Test-Path (Join-Path $dir "ready")); $i++) { Start-Sleep -Milliseconds 250 }
    Accessibility $name $dir
    Start-Sleep -Seconds 2
    New-Item -ItemType File -Force (Join-Path $dir "done") | Out-Null
  }
  if (-not $p.WaitForExit(240000)) {
    Log "${name}: timeout"
    $p.Kill()
    $script:failed++
  } elseif ($p.ExitCode -ne 0) {
    $script:failed++
  }
  if ($a11y) { [SimplexUiaEvents]::Stop() }
  Log "${name}: exit $($p.ExitCode)"
  $pattern = 'pass |first frame|wait check|graphics API|Graphics API|render loop|Using|adapter|open:|phase (fling|burst|churn): |phase (fling|burst|churn) (frames|frame total|frame interval|take to applied|take to frame swapped|applied to frame|layout|text measured|gui thread per block|gui thread parts|gui thread per row|records per block|mount ints)|to applied|records applied|layout errors|text item|mount:|a11y first row|memory at the end|accessibility (action|press)|focus (set|moved)|context menu|gen writes|qt (warning|critical)|qml component|row component|row moves|tap target|flick '
  $stream = Join-Path $dir "stream.txt"
  if (-not (Test-Path $stream)) {
    Log "${name}: no stream.txt"
    $script:failed++
    return
  }
  Get-Content $stream -Encoding utf8 | Select-String -Pattern $pattern | Select-Object -First 200 | ForEach-Object { Log $_.Line }
  $text = Get-Content $stream -Raw -Encoding utf8
  $problems = @()
  if ($text -notmatch 'layout errors 0,') { $problems += 'no "layout errors 0"' }
  $warnings = @(Select-String -Path $stream -Pattern 'qt (warning|critical):' | Where-Object { $_.Line -notmatch 'AtSpiAdaptor' }).Count
  if ($warnings -ne 0) { $problems += "$warnings Qt warnings" }
  $blocks = [regex]::Matches($text, 'records applied in (\d+) blocks')
  if ($blocks.Count -eq 0 -or [int]$blocks[$blocks.Count - 1].Groups[1].Value -eq 0) { $problems += 'no blocks applied' }
  if ($text -notmatch ' tap to applied: ') { $problems += 'no answer to the tap' }
  $lines = @(Get-Content $stream -Encoding utf8)
  $count = @($lines -match 'context menu opened by ').Count
  if ($count -ne 4) { $problems += "$count menu openings of 4" }
  if (@($lines -match 'context menu after the menu key: opened 1, .*focus on [A-Za-z_0-9]*MenuItem[A-Za-z_0-9]* "Pin"$').Count -eq 0) { $problems += 'no focus on the first item after the menu key' }
  if (@($lines -match 'context menu after the right button: opened 1, .*focus on QQuickPopupItem$').Count -eq 0) { $problems += 'no focus on the menu after the right button' }
  if (@($lines -match 'context menu after Down: opened 1, .*focus on [A-Za-z_0-9]*MenuItem[A-Za-z_0-9]* "Mark read"$').Count -eq 0) { $problems += 'no focus on the second item after Down' }
  if (@($lines -match 'context menu after Return: opened 0, .*focus on RowItem[A-Za-z_0-9]* row ').Count -eq 0) { $problems += 'no return to the row after Return' }
  if (@($lines -match 'context menu after Shift\+F10: opened 1, .*focus on [A-Za-z_0-9]*MenuItem[A-Za-z_0-9]* "Pin"$').Count -eq 0) { $problems += 'no focus on the first item after Shift+F10' }
  $count = @($lines -match 'context menu after Escape: opened 0, .*focus on RowItem[A-Za-z_0-9]* row ').Count
  if ($count -ne 2) { $problems += "$count returns to the row after Escape of 2" }
  $count = @($lines -match ' context menu Mark read to applied: ').Count
  if ($count -ne 2) { $problems += "$count menu choices applied of 2" }
  $count = @($lines -match ' focus kept on row ').Count
  if ($count -lt 2) { $problems += "focus kept $count times, fewer than 2" }
  $count = @($lines -match 'focus (set|moved by Tab): the row at index [0-9]+ is row ([0-9]+); the focused row is \2,').Count
  if ($count -ne 5) { $problems += "$count of 5 focus steps on the expected row" }
  if (@($lines -match "line count differs from QTextLayout's 0, truncation differs from QTextLayout's elision 0,").Count -eq 0) { $problems += 'line count or elision differs' }
  if (@($lines -match 'height differs from the engine frame by more than 0\.5 px 0,').Count -eq 0) { $problems += 'text heights differ' }
  if ($a11y) {
    UiaFocusCheck $dir $p.Id
    if ($script:uiaProblem) { $problems += $script:uiaProblem }
    if ($script:clientProblems) { $problems += $script:clientProblems }
  }
  if ($problems.Count -gt 0) {
    Log ("error: {0} failed: {1}" -f $name, ($problems -join '; '))
    $script:failed++
  }
}

Pass "warm" "rhi" $false $false
Pass "rhi-1" "rhi" $false $false
Pass "novsync-1" "rhi" $false $false
Pass "sw-1" "software" $false $false
Pass "rhi-2" "rhi" $false $false
Pass "novsync-2" "rhi" $false $false
Pass "sw-2" "software" $false $false
Pass "rhi-3" "rhi" $false $false
Pass "novsync-3" "rhi" $false $false
Pass "sw-3" "software" $false $false
Pass "a11y" "rhi" $true $false
Log "done, passes failed: $failed"
exit $failed
