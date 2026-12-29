param(
  [Parameter(Mandatory = $true)] [string] $App,
  [Parameter(Mandatory = $true)] [string] $Out
)

$ErrorActionPreference = "Continue"
New-Item -ItemType Directory -Force $Out | Out-Null
$Out = (Resolve-Path $Out).Path
$App = (Resolve-Path $App).Path
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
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
  $window = Window
  if (-not $window) {
    Log "${name}: no UI Automation window"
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
  Log ("{0}: UI Automation menus {1}, menu items {2}: {3}" -f $name, $menus.Count, $entries.Count, (($entries | ForEach-Object { "`"$($_.Current.Name)`" patterns $(Patterns $_)" }) -join "; "))
  $entry = $entries | Where-Object { $_.Current.Name -eq "Mark read" } | Select-Object -First 1
  if (-not $entry) {
    Log "${name}: no menu item Mark read"
    return
  }
  $invoke = $null
  if ($entry.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern, [ref]$invoke)) {
    $invoke.Invoke()
    Log "${name}: menu item Mark read invoked"
  } else {
    Log "${name}: menu item Mark read without Invoke pattern"
  }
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
