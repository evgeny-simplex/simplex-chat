package chat.simplex.spike;

import android.os.Handler;
import android.text.Layout;
import android.text.PrecomputedText;
import android.text.StaticLayout;
import android.text.TextDirectionHeuristics;
import android.text.TextPaint;
import android.text.TextUtils;
import android.util.SparseArray;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;

final class LayoutSide {
  static final class TextOut {
    final int node, role, maxLines;
    final PrecomputedText text;

    TextOut(int node, PrecomputedText text, int role, int maxLines) {
      this.node = node;
      this.text = text;
      this.role = role;
      this.maxLines = maxLines;
    }
  }

  static final class Batch {
    final int[] ops;
    final ArrayList<TextOut> texts;
    final SparseArray<String> labels;
    final long take, applied, laidOut, opened, posted;
    final int bytes, records, seq, measures;

    Batch(int[] ops, ArrayList<TextOut> texts, SparseArray<String> labels, long take, long applied, long laidOut, int bytes, int records, int seq, long opened, int measures) {
      this.ops = ops;
      this.texts = texts;
      this.labels = labels;
      this.take = take;
      this.applied = applied;
      this.laidOut = laidOut;
      this.bytes = bytes;
      this.records = records;
      this.seq = seq;
      this.opened = opened;
      this.measures = measures;
      this.posted = System.nanoTime();
    }
  }

  private static final class Entry {
    CharSequence text = "";
    int role;
    int maxLines = 1;
    PrecomputedText precomputed;
  }

  final float[] out = new float[7];
  private final float density;
  private final Typography type;
  private final Handler main;
  private final Mount mount;
  private final SparseArray<Entry> texts = new SparseArray<>();
  private ArrayList<TextOut> pendingTexts = new ArrayList<>();
  private SparseArray<String> pendingLabels = new SparseArray<>();

  LayoutSide(float density, Typography type, Handler main, Mount mount) {
    this.density = density;
    this.type = type;
    this.main = main;
    this.mount = mount;
  }

  private Entry entry(int node) {
    Entry e = texts.get(node);
    if (e == null) {
      e = new Entry();
      texts.put(node, e);
    }
    return e;
  }

  void textStyle(int node, int role, int maxLines) {
    Entry e = entry(node);
    e.role = role >= 0 && role < type.params.length ? role : 0;
    e.maxLines = maxLines > 0 ? maxLines : Integer.MAX_VALUE;
    e.precomputed = null;
  }

  void setText(int node, byte[] utf8, int[] runs) {
    Entry e = entry(node);
    e.text = Typography.spanned(utf8, runs);
    e.precomputed = null;
  }

  void setLabel(int node, byte[] utf8) {
    pendingLabels.put(node, new String(utf8, StandardCharsets.UTF_8));
  }

  void forget(int node) {
    texts.remove(node);
  }

  void measure(int node, float maxWidthDp, int mode) {
    Entry e = texts.get(node);
    if (e == null) {
      Arrays.fill(out, 0);
      return;
    }
    PrecomputedText.Params params = type.params[e.role];
    if (e.precomputed == null) {
      e.precomputed = PrecomputedText.create(e.text, params);
      pendingTexts.add(new TextOut(node, e.precomputed, e.role, e.maxLines));
    }
    TextPaint paint = params.getTextPaint();
    int width = mode == Native.WIDTH_UNBOUNDED || maxWidthDp < 0
        ? (int) Math.ceil(Layout.getDesiredWidth(e.precomputed, paint))
        : (int) Math.floor(maxWidthDp * density);
    width = Math.max(1, width);
    StaticLayout layout = StaticLayout.Builder.obtain(e.precomputed, 0, e.precomputed.length(), paint, width)
        .setMaxLines(e.maxLines)
        .setEllipsize(TextUtils.TruncateAt.END)
        .setBreakStrategy(params.getBreakStrategy())
        .setHyphenationFrequency(params.getHyphenationFrequency())
        .setTextDirection(TextDirectionHeuristics.FIRSTSTRONG_LTR)
        .setIncludePad(true)
        .build();
    int lines = layout.getLineCount();
    float longest = 0;
    for (int i = 0; i < lines; i++) longest = Math.max(longest, layout.getLineWidth(i));
    float w = mode == Native.WIDTH_EXACTLY ? width : Math.min(width, (float) Math.ceil(longest));
    out[0] = w / density;
    out[1] = layout.getHeight() / density;
    out[2] = layout.getLineBaseline(0) / density;
    out[3] = layout.getLineBaseline(lines - 1) / density;
    out[4] = layout.getLineRight(lines - 1) / density;
    out[5] = longest / density;
    out[6] = lines;
  }

  void publish(int[] ops, long take, long applied, long laidOut, int bytes, int records, int seq, long opened, int measures) {
    Batch b = new Batch(ops, pendingTexts, pendingLabels, take, applied, laidOut, bytes, records, seq, opened, measures);
    pendingTexts = new ArrayList<>();
    pendingLabels = new SparseArray<>();
    main.post(() -> mount.apply(b));
  }
}
