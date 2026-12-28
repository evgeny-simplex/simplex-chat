package chat.simplex.spike;

import android.app.Activity;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.graphics.Rect;
import android.os.Build;
import android.os.Bundle;
import android.os.Debug;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.Looper;
import android.os.Process;
import android.util.Log;
import android.view.Display;
import android.view.FrameMetrics;
import android.view.ViewTreeObserver;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.ScrollView;

public final class MainActivity extends Activity {
  private final Stats stats = new Stats();
  private long createdNs;
  private volatile long firstAppliedNs;
  private volatile boolean openLogged;
  private boolean started;
  private int tapIndex = -1;
  private ScrollView scroll;
  private Mount mount;
  private Typography type;
  private float density;
  private HandlerThread frames;

  private final BroadcastReceiver commands = new BroadcastReceiver() {
    @Override
    public void onReceive(Context context, Intent intent) {
      command(intent.getStringExtra("cmd"));
    }
  };

  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    createdNs = System.nanoTime();
    stats.phase("open");
    density = getResources().getDisplayMetrics().density;
    type = new Typography(getResources().getDisplayMetrics());
    scroll = new ScrollView(this);
    scroll.setBackgroundColor(0xffffffff);
    ListHost host = new ListHost(this);
    scroll.addView(host, new FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.WRAP_CONTENT));
    setContentView(scroll);
    mount = new Mount(this, scroll, host, stats, type, density);
    pinRate();
    float rate = getWindowManager().getDefaultDisplay().getRefreshRate();
    stats.budget((long) (1e9 / rate));
    Log.i("stream", "display refresh rate " + rate + " Hz, density " + density + ", ABI " + Build.SUPPORTED_ABIS[0] + ", " + Build.MODEL + ", Android " + Build.VERSION.RELEASE);
    frames = new HandlerThread("frames");
    frames.start();
    getWindow().addOnFrameMetricsAvailableListener(this::frame, new Handler(frames.getLooper()));
    IntentFilter filter = new IntentFilter("chat.simplex.spike.CMD");
    if (Build.VERSION.SDK_INT >= 33) {
      registerReceiver(commands, filter, Context.RECEIVER_EXPORTED);
    } else {
      registerReceiver(commands, filter);
    }
    scroll.getViewTreeObserver().addOnGlobalLayoutListener(new ViewTreeObserver.OnGlobalLayoutListener() {
      @Override
      public void onGlobalLayout() {
        if (started || scroll.getWidth() == 0) return;
        started = true;
        scroll.getViewTreeObserver().removeOnGlobalLayoutListener(this);
        startLayout();
      }
    });
  }

  private void pinRate() {
    Display d = getWindowManager().getDefaultDisplay();
    Display.Mode now = d.getMode();
    StringBuilder modes = new StringBuilder();
    int pinned = 0;
    for (Display.Mode m : d.getSupportedModes()) {
      modes.append(' ').append(m.getModeId()).append(':').append(m.getPhysicalWidth()).append('x').append(m.getPhysicalHeight()).append('@').append(m.getRefreshRate());
      if (m.getPhysicalWidth() == now.getPhysicalWidth() && m.getPhysicalHeight() == now.getPhysicalHeight() && Math.abs(m.getRefreshRate() - 60f) < 1f) pinned = m.getModeId();
    }
    if (pinned != 0) {
      WindowManager.LayoutParams lp = getWindow().getAttributes();
      lp.preferredDisplayModeId = pinned;
      getWindow().setAttributes(lp);
    }
    Log.i("stream", "display modes" + modes + "; active " + now.getModeId() + "; preferred mode " + pinned);
  }

  private void logMode(String phase) {
    Display d = getWindowManager().getDefaultDisplay();
    Log.i("stream", "display at " + phase + ": mode " + d.getMode().getModeId() + ", " + d.getMode().getRefreshRate() + " Hz, refresh rate " + d.getRefreshRate() + " Hz");
  }

  private void startLayout() {
    float widthDp = scroll.getWidth() / density;
    LayoutSide side = new LayoutSide(density, type, new Handler(Looper.getMainLooper()), mount);
    boolean haskell = "haskell".equals(getIntent().getStringExtra("producer"));
    Thread t = new Thread(() -> {
      try {
        Process.setThreadPriority(Process.THREAD_PRIORITY_DISPLAY);
      } catch (RuntimeException e) {
        Log.i("stream", "layout thread priority unchanged: " + e);
      }
      Native.layoutLoop(side, density, widthDp, haskell);
    }, "stream-layout");
    t.start();
    Log.i("stream", "layout thread started, width " + widthDp + " dp");
  }

  void firstApplied(long ns) {
    firstAppliedNs = ns;
    Log.i("stream", String.format("open: first block applied %.2f ms after onCreate", (ns - createdNs) / 1e6));
  }

  private void frame(android.view.Window window, FrameMetrics m, int dropped) {
    long total = m.getMetric(FrameMetrics.TOTAL_DURATION);
    long ui = m.getMetric(FrameMetrics.INPUT_HANDLING_DURATION) + m.getMetric(FrameMetrics.ANIMATION_DURATION) + m.getMetric(FrameMetrics.LAYOUT_MEASURE_DURATION) + m.getMetric(FrameMetrics.DRAW_DURATION);
    boolean deadlines = Build.VERSION.SDK_INT >= 31;
    long vsync = m.getMetric(FrameMetrics.INTENDED_VSYNC_TIMESTAMP);
    stats.frame(total, ui, deadlines ? m.getMetric(FrameMetrics.DEADLINE) : -1, deadlines ? m.getMetric(FrameMetrics.GPU_DURATION) : -1, dropped, vsync);
    if (!openLogged && firstAppliedNs != 0 && vsync >= firstAppliedNs) {
      openLogged = true;
      Log.i("stream", String.format("open: first frame with rows ended %.2f ms after onCreate", (vsync + total - createdNs) / 1e6));
    }
  }

  private void command(String cmd) {
    if (cmd == null) return;
    logMode(cmd);
    Log.i("stream", "command " + cmd);
    switch (cmd) {
      case "burst":
        stats.phase("burst");
        Native.event(Native.EV_COMMAND, 0, Native.CMD_BURST, 0);
        break;
      case "churn":
        stats.phase("churn");
        Native.event(Native.EV_COMMAND, 0, Native.CMD_CHURN, 0);
        break;
      case "top":
        stats.phase("tap");
        scroll.scrollTo(0, 0);
        scroll.postDelayed(this::logTapTarget, 500);
        break;
      case "a11y": {
        stats.phase("a11y");
        int index = tapIndex >= 0 ? tapIndex + 1 : 1;
        RowView v = mount.row(index);
        boolean done = v != null && v.performAccessibilityAction(RowView.ACTION_IDS[1], null);
        Log.i("stream", "accessibility action Mark read on the row at index " + index + ": " + (done ? "performed on row " + v.node : "no row"));
        break;
      }
      case "report":
        stats.phase("end");
        mount.report();
        Native.report();
        Native.event(Native.EV_COMMAND, 0, Native.CMD_REPORT, 0);
        Debug.MemoryInfo mi = new Debug.MemoryInfo();
        Debug.getMemoryInfo(mi);
        Runtime rt = Runtime.getRuntime();
        Log.i("stream", "memory: total PSS " + mi.getTotalPss() + " kB, Java heap used " + (rt.totalMemory() - rt.freeMemory()) / 1024 + " kB, native heap allocated " + Debug.getNativeHeapAllocatedSize() / 1024 + " kB");
        break;
      default:
        stats.phase(cmd);
    }
  }

  private void logTapTarget() {
    Rect visible = new Rect();
    scroll.getWindowVisibleDisplayFrame(visible);
    int[] at = new int[2];
    for (int i = 0; i < 10; i++) {
      RowView v = mount.row(i);
      if (v == null) continue;
      v.getLocationOnScreen(at);
      if (at[1] < visible.top) continue;
      tapIndex = i;
      Log.i("stream", "tap target " + (at[0] + v.getWidth() / 2) + " " + (at[1] + v.getHeight() / 2) + " row " + v.node + " at index " + i + ", status bar bottom " + visible.top);
      return;
    }
    tapIndex = -1;
    Log.i("stream", "tap target: none below the status bar bottom " + visible.top);
  }
}
