package chat.simplex.spike;

import android.util.Log;
import java.util.Arrays;
import java.util.Locale;

final class Stats {
  static final class Series {
    private long[] values = new long[256];
    private int n;

    void add(long v) {
      if (n == values.length) values = Arrays.copyOf(values, n * 2);
      values[n++] = v;
    }

    int count() {
      return n;
    }

    int over(long limit) {
      int k = 0;
      for (int j = 0; j < n; j++) if (values[j] > limit) k++;
      return k;
    }

    String ms() {
      if (n == 0) return "none";
      long[] s = Arrays.copyOf(values, n);
      Arrays.sort(s);
      return String.format(Locale.ROOT, "p50 %.2f p90 %.2f p99 %.2f max %.2f ms (n %d)", at(s, 0.5) / 1e6, at(s, 0.9) / 1e6, at(s, 0.99) / 1e6, s[n - 1] / 1e6, n);
    }

    String plain() {
      if (n == 0) return "none";
      long[] s = Arrays.copyOf(values, n);
      Arrays.sort(s);
      return String.format(Locale.ROOT, "p50 %d p90 %d max %d", at(s, 0.5), at(s, 0.9), s[n - 1]);
    }

    private static long at(long[] sorted, double q) {
      return sorted[Math.max(0, (int) Math.ceil(q * sorted.length) - 1)];
    }
  }

  static final class Phase {
    final String name;
    final Series firstWriteToTake = new Series(), applyTree = new Series(), layout = new Series(), queue = new Series();
    final Series main = new Series(), takeToApplied = new Series(), records = new Series(), bytes = new Series(), measures = new Series();
    final Series mainOps = new Series(), mainBinds = new Series(), mainMoves = new Series(), mainVisible = new Series();
    final Series opInts = new Series(), frameOps = new Series(), rowBinds = new Series();
    final Series frameTotal = new Series(), frameUi = new Series(), frameGpu = new Series();
    int over16, overBudget, overDouble, droppedReported, withDeadline, overDeadline, overDoubleDeadline;
    long lastVsync, vsyncPeriod = Long.MAX_VALUE;

    Phase(String name) {
      this.name = name;
    }
  }

  private Phase current = new Phase("start");
  private long budgetNs = 16_666_667;

  synchronized void budget(long ns) {
    budgetNs = ns;
  }

  synchronized void block(LayoutSide.Batch b, int frames, int bound, long mainStart, long ops, long binds, long moves, long mainEnd) {
    Phase p = current;
    p.opInts.add(b.ops.length);
    p.frameOps.add(frames);
    p.rowBinds.add(bound);
    if (b.opened != 0) p.firstWriteToTake.add(b.take - b.opened);
    p.applyTree.add(b.applied - b.take);
    p.layout.add(b.laidOut - b.applied);
    p.queue.add(mainStart - b.posted);
    p.main.add(mainEnd - mainStart);
    p.mainOps.add(ops - mainStart);
    p.mainBinds.add(binds - ops);
    p.mainMoves.add(moves - binds);
    p.mainVisible.add(mainEnd - moves);
    p.takeToApplied.add(mainEnd - b.take);
    p.records.add(b.records);
    p.bytes.add(b.bytes);
    p.measures.add(b.measures);
  }

  synchronized void frame(long total, long ui, long deadline, long gpu, int dropped, long vsync) {
    Phase p = current;
    long gap = vsync - p.lastVsync;
    if (p.lastVsync != 0 && gap > 4_000_000 && gap < p.vsyncPeriod) p.vsyncPeriod = gap;
    p.lastVsync = vsync;
    p.frameTotal.add(total);
    p.frameUi.add(ui);
    if (total > 16_700_000) p.over16++;
    if (total > budgetNs) p.overBudget++;
    if (total > 2 * budgetNs) p.overDouble++;
    if (deadline > 0) {
      p.withDeadline++;
      if (total > deadline) p.overDeadline++;
      if (total > 2 * deadline) p.overDoubleDeadline++;
    }
    if (gpu >= 0) p.frameGpu.add(gpu);
    p.droppedReported += dropped;
  }

  synchronized void phase(String name) {
    log(current);
    current = new Phase(name);
  }

  private void log(Phase p) {
    String n = p.name;
    Log.i("stream", "phase " + n + ": blocks " + p.main.count() + ", budget " + String.format(Locale.ROOT, "%.2f", budgetNs / 1e6) + " ms");
    Log.i("stream", "phase " + n + " first write to take: " + p.firstWriteToTake.ms());
    Log.i("stream", "phase " + n + " take to applied: " + p.takeToApplied.ms());
    Log.i("stream", "phase " + n + " apply to tree: " + p.applyTree.ms());
    Log.i("stream", "phase " + n + " layout: " + p.layout.ms());
    Log.i("stream", "phase " + n + " main queue: " + p.queue.ms());
    Log.i("stream", "phase " + n + " main thread: " + p.main.ms());
    Log.i("stream", "phase " + n + " main thread parts: ops " + p.mainOps.ms() + "; row binds " + p.mainBinds.ms() + "; moves " + p.mainMoves.ms() + "; visible rows " + p.mainVisible.ms());
    Log.i("stream", "phase " + n + " records per block: " + p.records.plain() + "; bytes per block: " + p.bytes.plain() + "; texts measured per block: " + p.measures.plain());
    Log.i("stream", "phase " + n + " mount ints per block: " + p.opInts.plain() + "; frames per block: " + p.frameOps.plain() + "; attached rows bound per block: " + p.rowBinds.plain());
    int frames = p.frameTotal.count();
    Log.i("stream", "phase " + n + " frames: " + frames + ", over 16.7 ms " + p.over16 + ", over budget " + p.overBudget + ", over twice the budget " + p.overDouble + ", dropped reports " + p.droppedReported);
    Log.i("stream", "phase " + n + " frame total: " + p.frameTotal.ms());
    Log.i("stream", "phase " + n + " frame ui thread: " + p.frameUi.ms());
    long period = p.vsyncPeriod;
    if (period != Long.MAX_VALUE) Log.i("stream", String.format(Locale.ROOT, "phase %s vsync: period %.2f ms (%.1f Hz), frames %d, over one vsync %d", n, period / 1e6, 1e9 / period, frames, p.frameTotal.over(period)));
    Log.i("stream", "phase " + n + " frame deadline: frames with a deadline " + p.withDeadline + ", over the deadline " + p.overDeadline + ", over twice the deadline " + p.overDoubleDeadline + "; gpu " + p.frameGpu.ms());
  }
}
