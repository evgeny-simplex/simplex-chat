package chat.simplex.spike;

import android.graphics.drawable.GradientDrawable;
import android.util.Log;
import android.util.SparseArray;
import android.view.Choreographer;
import android.view.View;
import android.view.accessibility.AccessibilityNodeInfo;
import android.view.animation.DecelerateInterpolator;
import android.widget.ScrollView;
import android.widget.TextView;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.HashSet;

final class Mount {
  private static final int[] NONE = new int[0];
  private static final long MOVE_MS = 250, FADE_MS = 200;

  private final MainActivity activity;
  private final ScrollView scroll;
  private final ListHost host;
  private final Stats stats;
  private final Typography type;
  private final float density;
  private final DecelerateInterpolator decelerate = new DecelerateInterpolator();

  private int cap = 1 << 15;
  private boolean[] live = new boolean[cap];
  private boolean[] textKind = new boolean[cap];
  private int[] parent = new int[cap], rowOf = new int[cap], paint = new int[cap], actions = new int[cap], tapAction = new int[cap], py = new int[cap], ph = new int[cap];
  private float[] fx = new float[cap], fy = new float[cap], fw = new float[cap], fh = new float[cap], radius = new float[cap];
  private int[][] kids = new int[cap][];
  private LayoutSide.TextOut[] text = new LayoutSide.TextOut[cap];
  private String[] label = new String[cap];

  private int[] rowOrder = NONE;
  private int count, requestedTo;
  private final SparseArray<RowView> attached = new SparseArray<>();
  private final HashMap<Long, ArrayDeque<RowView>> pool = new HashMap<>();
  private final HashSet<Integer> animateIn = new HashSet<>(), still = new HashSet<>();
  private final ArrayList<Integer> touched = new ArrayList<>();
  private final HashSet<Integer> touchedSet = new HashSet<>();
  private int[] movedIds = new int[64];
  private int[] movedFrom = new int[64];
  private int moved, rowsPx, rowsMoved, rowsMovedResized;
  private final int[] scratch = new int[64];
  private final boolean[] scratchText = new boolean[64];
  private boolean framePosted, firstApplied;
  private long tapNs;
  private String tapKind;
  private int tapRow, created, recycled;

  private final Choreographer.FrameCallback visibleUpdate = t -> {
    framePosted = false;
    updateVisible();
  };

  Mount(MainActivity activity, ScrollView scroll, ListHost host, Stats stats, Typography type, float density) {
    this.activity = activity;
    this.scroll = scroll;
    this.host = host;
    this.stats = stats;
    this.type = type;
    this.density = density;
    Arrays.fill(kids, NONE);
    scroll.setOnScrollChangeListener((v, x, y, ox, oy) -> {
      if (!framePosted) {
        framePosted = true;
        Choreographer.getInstance().postFrameCallback(visibleUpdate);
      }
    });
  }

  private boolean live(int id) {
    return id > 0 && id < cap && live[id];
  }

  private void ensure(int id) {
    if (id < cap) return;
    int n = cap;
    while (n <= id) n *= 2;
    live = Arrays.copyOf(live, n);
    textKind = Arrays.copyOf(textKind, n);
    parent = Arrays.copyOf(parent, n);
    rowOf = Arrays.copyOf(rowOf, n);
    paint = Arrays.copyOf(paint, n);
    actions = Arrays.copyOf(actions, n);
    tapAction = Arrays.copyOf(tapAction, n);
    py = Arrays.copyOf(py, n);
    ph = Arrays.copyOf(ph, n);
    fx = Arrays.copyOf(fx, n);
    fy = Arrays.copyOf(fy, n);
    fw = Arrays.copyOf(fw, n);
    fh = Arrays.copyOf(fh, n);
    radius = Arrays.copyOf(radius, n);
    kids = Arrays.copyOf(kids, n);
    Arrays.fill(kids, cap, n, NONE);
    text = Arrays.copyOf(text, n);
    label = Arrays.copyOf(label, n);
    cap = n;
  }

  private void touch(int row) {
    if (live(row) && touchedSet.add(row)) touched.add(row);
  }

  void apply(LayoutSide.Batch b) {
    long start = System.nanoTime();
    int[] o = b.ops;
    int frames = 0, bound = 0;
    for (int i = 0; i < o.length; ) {
      switch (o[i]) {
        case Native.OP_CREATE:
          create(o[i + 1], o[i + 2], o[i + 3], o[i + 4]);
          i += 5;
          break;
        case Native.OP_DROP:
          drop(o[i + 1], o[i + 2]);
          i += 3;
          break;
        case Native.OP_MOVE:
          if (o[i + 2] == 0) {
            still.add(o[i + 1]);
          } else if (live(o[i + 1]) && attached.get(o[i + 1]) == null) {
            animateIn.add(o[i + 1]);
          }
          i += 3;
          break;
        case Native.OP_FRAME:
          frame(o[i + 1], Float.intBitsToFloat(o[i + 2]), Float.intBitsToFloat(o[i + 3]), Float.intBitsToFloat(o[i + 4]), Float.intBitsToFloat(o[i + 5]));
          frames++;
          i += 6;
          break;
        case Native.OP_CHILDREN: {
          int id = o[i + 1], n = o[i + 2];
          int[] c = Arrays.copyOfRange(o, i + 3, i + 3 + n);
          if (id == Native.ROOT) {
            rowOrder = c;
          } else if (live(id)) {
            kids[id] = c;
            touch(rowOf[id]);
          }
          i += 3 + n;
          break;
        }
        case Native.OP_PAINT: {
          int id = o[i + 1];
          if (live(id)) {
            paint[id] = o[i + 2];
            radius[id] = Float.intBitsToFloat(o[i + 3]);
            touch(rowOf[id]);
          }
          i += 4;
          break;
        }
        case Native.OP_A11Y: {
          int id = o[i + 1];
          if (live(id)) {
            actions[id] = o[i + 3];
            touch(rowOf[id]);
          }
          i += 4;
          break;
        }
        case Native.OP_INPUT:
          if (live(o[i + 1])) tapAction[o[i + 1]] = o[i + 2];
          i += 4;
          break;
        case Native.OP_LIST:
          count = o[i + 2];
          i += 5;
          break;
        default:
          throw new IllegalStateException("op " + o[i] + " at " + i);
      }
    }
    for (LayoutSide.TextOut t : b.texts) {
      if (live(t.node)) {
        text[t.node] = t;
        touch(rowOf[t.node]);
      }
    }
    boolean tapAnswered = false;
    for (int k = 0; k < b.labels.size(); k++) {
      int id = b.labels.keyAt(k);
      if (live(id)) {
        label[id] = b.labels.valueAt(k);
        touch(rowOf[id]);
        tapAnswered |= id == tapRow && tapNs != 0;
      }
    }
    placeRows();
    long ops = System.nanoTime();
    for (int row : touched) {
      RowView v = attached.get(row);
      if (v != null && live(row)) {
        bind(v, row);
        bound++;
      }
    }
    touched.clear();
    touchedSet.clear();
    long binds = System.nanoTime();
    for (int k = 0; k < moved; k++) {
      RowView v = attached.get(movedIds[k]);
      if (v == null) continue;
      place(v, movedIds[k]);
      if (still.contains(movedIds[k])) {
        v.animate().cancel();
        v.setTranslationY(0);
        continue;
      }
      v.setTranslationY(v.getTranslationY() + movedFrom[k] - py[movedIds[k]]);
      v.animate().translationY(0).setDuration(MOVE_MS).setInterpolator(decelerate).start();
    }
    moved = 0;
    still.clear();
    long moves = System.nanoTime();
    updateContentHeight();
    updateVisible();
    long end = System.nanoTime();
    stats.block(b, frames, bound, start, ops, binds, moves, end);
    if (tapAnswered) {
      Log.i("stream", String.format("%s to applied: %.2f ms", tapKind, (end - tapNs) / 1e6));
      tapNs = 0;
    }
    if (!firstApplied) {
      firstApplied = true;
      activity.firstApplied(end);
    }
  }

  private void create(int id, int kind, int parentId, int animation) {
    ensure(id);
    live[id] = true;
    textKind[id] = kind == Native.KIND_TEXT;
    parent[id] = parentId;
    rowOf[id] = parentId == Native.ROOT ? id : live(parentId) ? rowOf[parentId] : 0;
    kids[id] = NONE;
    paint[id] = 0;
    actions[id] = 0;
    tapAction[id] = 0;
    fx[id] = fy[id] = fw[id] = fh[id] = radius[id] = 0;
    py[id] = ph[id] = 0;
    text[id] = null;
    label[id] = null;
    if (parentId == Native.ROOT) {
      if (animation != 0) animateIn.add(id);
    } else {
      touch(rowOf[id]);
    }
  }

  private void drop(int id, int animation) {
    if (!live(id)) return;
    int row = rowOf[id];
    if (row == id) {
      RowView v = attached.get(id);
      if (v != null) {
        attached.remove(id);
        if (animation != 0) {
          v.animate().alpha(0f).setDuration(FADE_MS).withEndAction(() -> detach(v)).start();
        } else {
          detach(v);
        }
      }
      animateIn.remove(id);
    } else {
      touch(row);
    }
    kill(id);
  }

  private void kill(int id) {
    live[id] = false;
    for (int k : kids[id]) if (live(k)) kill(k);
    kids[id] = NONE;
    text[id] = null;
    label[id] = null;
  }

  private void frame(int id, float x, float y, float w, float h) {
    if (!live(id) && id != Native.ROOT) return;
    if (id != Native.ROOT && rowOf[id] == id) {
      if (fw[id] != w || fh[id] != h) touch(id);
    } else if (id != Native.ROOT) {
      touch(rowOf[id]);
    }
    fx[id] = x;
    fy[id] = y;
    fw[id] = w;
    fh[id] = h;
  }

  private void placeRows() {
    int y = 0;
    for (int row : rowOrder) {
      int h = grid(fh[row] * density, true, false);
      if (ph[row] != 0 && py[row] != y) {
        rowsMoved++;
        if (ph[row] != h) rowsMovedResized++;
        if (attached.get(row) != null) {
          if (moved == movedIds.length) {
            movedIds = Arrays.copyOf(movedIds, moved * 2);
            movedFrom = Arrays.copyOf(movedFrom, moved * 2);
          }
          movedIds[moved] = row;
          movedFrom[moved++] = py[row];
        }
      }
      py[row] = y;
      ph[row] = h;
      y += h;
    }
    rowsPx = y;
  }

  private static int grid(double value, boolean up, boolean down) {
    double whole = Math.floor(value), fraction = value - whole;
    if (fraction < 0.0001) return (int) whole;
    if (fraction > 0.9999 || up) return (int) whole + 1;
    if (down) return (int) whole;
    return (int) whole + (fraction - 0.5 > -0.0001 ? 1 : 0);
  }

  private static int size(double start, double size, boolean text) {
    if (text && Math.abs(Math.rint(size) - size) < 0.0001) return (int) Math.rint(size);
    return grid(start + size, text, false) - grid(start, false, text);
  }

  private int collect(int id, int n) {
    for (int k : kids[id]) {
      if (!live(k)) continue;
      if (textKind[k] || paint[k] != 0) {
        scratch[n] = k;
        scratchText[n++] = textKind[k];
      }
      n = collect(k, n);
    }
    return n;
  }

  private static long shapeOf(boolean[] texts, int n) {
    long s = 1;
    for (int j = 0; j < n; j++) s = s * 3 + (texts[j] ? 1 : 2);
    return s;
  }

  private RowView obtain(long shape, int n) {
    ArrayDeque<RowView> q = pool.get(shape);
    if (q != null && !q.isEmpty()) return q.pop();
    created++;
    RowView v = new RowView(activity, this, shape, scratchText, n);
    v.setOnClickListener(this::tapped);
    return v;
  }

  private void tapped(View view) {
    RowView v = (RowView) view;
    input(v, Native.EV_TAP, tapAction[v.node], "tap");
  }

  void input(RowView v, int event, int action, String kind) {
    tapNs = System.nanoTime();
    tapRow = v.node;
    tapKind = kind;
    Log.i("stream", kind + " on row " + v.node);
    Native.event(event, v.node, action, 0);
  }

  private void bind(RowView v, int row) {
    int n = collect(row, 0);
    if (shapeOf(scratchText, n) != v.shape) {
      attached.remove(row);
      detach(v);
      attach(row, false);
      return;
    }
    fill(v, row, n);
  }

  private void fill(RowView v, int row, int n) {
    v.node = row;
    for (int j = 0; j < n; j++) {
      int id = scratch[j];
      float ax = 0, ay = 0;
      for (int k = id; k != row && k > 0; k = parent[k]) {
        ax += fx[k];
        ay += fy[k];
      }
      double x = ax * density, y = ay * density;
      v.lx[j] = grid(x, false, textKind[id]);
      v.ly[j] = grid(y, false, textKind[id]);
      v.lr[j] = v.lx[j] + size(x, fw[id] * density, textKind[id]);
      v.lb[j] = v.ly[j] + size(y, fh[id] * density, textKind[id]);
      View c = v.getChildAt(j);
      if (textKind[id]) {
        LayoutSide.TextOut t = text[id];
        if (t != null && v.bound[j] != t) {
          TextView tv = (TextView) c;
          tv.setTextMetricsParams(t.text.getParams());
          tv.setMaxLines(t.maxLines);
          tv.setTextColor(type.colors[t.role]);
          tv.setText(t.text);
          v.bound[j] = t;
        }
      } else {
        GradientDrawable g = (GradientDrawable) c.getBackground();
        g.setColor(type.paint(paint[id]));
        g.setCornerRadius(radius[id] * density);
      }
    }
    v.setContentDescription(label[row]);
    v.actions = actions[row];
    place(v, row);
  }

  private void place(RowView v, int row) {
    int top = py[row], h = ph[row], w = host.getWidth();
    v.ypx = top;
    v.hpx = h;
    v.measure(View.MeasureSpec.makeMeasureSpec(w, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(h, View.MeasureSpec.EXACTLY));
    v.layout(0, top, w, top + h);
  }

  private void attach(int row, boolean fadeIn) {
    int n = collect(row, 0);
    RowView v = obtain(shapeOf(scratchText, n), n);
    fill(v, row, n);
    v.setAlpha(fadeIn ? 0f : 1f);
    v.setTranslationY(0);
    host.attach(v);
    attached.put(row, v);
    if (fadeIn) v.animate().alpha(1f).setDuration(FADE_MS).start();
    host.invalidate();
  }

  private void detach(RowView v) {
    v.animate().cancel();
    host.detach(v);
    v.setAlpha(1f);
    v.setTranslationY(0);
    ArrayDeque<RowView> q = pool.get(v.shape);
    if (q == null) pool.put(v.shape, q = new ArrayDeque<>());
    q.push(v);
    recycled++;
    host.invalidate();
  }

  private void updateContentHeight() {
    int n = rowOrder.length;
    float rows = fh[Native.ROOT];
    float average = n > 0 ? rows / n : 80;
    int h = rowsPx + Math.round(Math.max(0, count - n) * average * density);
    if (h != host.contentHeight) {
      host.contentHeight = h;
      host.requestLayout();
    }
  }

  private int firstEndingAfter(int y) {
    int lo = 0, hi = rowOrder.length;
    while (lo < hi) {
      int mid = (lo + hi) >>> 1;
      int r = rowOrder[mid];
      if (py[r] + ph[r] < y) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  private void updateVisible() {
    int height = scroll.getHeight();
    if (height == 0) return;
    int top = scroll.getScrollY();
    int from = top - height, to = top + 2 * height;
    for (int k = attached.size() - 1; k >= 0; k--) {
      int row = attached.keyAt(k);
      if (!live(row) || py[row] + ph[row] < from || py[row] > to) {
        RowView v = attached.valueAt(k);
        attached.removeAt(k);
        detach(v);
      }
    }
    for (int i = firstEndingAfter(from); i < rowOrder.length; i++) {
      int row = rowOrder[i];
      if (py[row] > to) break;
      if (live(row) && attached.get(row) == null) attach(row, animateIn.contains(row));
    }
    animateIn.clear();
    int bottom = firstEndingAfter(top + height);
    int wanted = Math.min(count, rowOrder.length + 40);
    if (rowOrder.length < count && bottom > rowOrder.length - 20 && requestedTo < wanted) {
      requestedTo = wanted;
      Native.event(Native.EV_RANGE, Native.ROOT, 0, wanted);
    }
  }

  void report() {
    Log.i("stream", "mount: rows " + rowOrder.length + " of " + count + ", attached " + attached.size() + ", row views created " + created + ", recycled " + recycled + ", views in the list " + viewCount() + "; rows moved in pixels " + rowsMoved + ", of them with a changed pixel height " + rowsMovedResized);
    if (rowOrder.length == 0) return;
    RowView v = attached.get(rowOrder[0]);
    if (v == null) return;
    AccessibilityNodeInfo info = v.createAccessibilityNodeInfo();
    StringBuilder actionsText = new StringBuilder();
    for (AccessibilityNodeInfo.AccessibilityAction a : info.getActionList()) actionsText.append(' ').append(a.getId()).append(':').append(a.getLabel());
    Log.i("stream", "a11y first row: class " + info.getClassName() + ", description \"" + info.getContentDescription() + "\", clickable " + info.isClickable() + ", focusable " + info.isFocusable() + ", children " + info.getChildCount() + ", actions" + actionsText);
    info.recycle();
  }

  private int viewCount() {
    int n = 0;
    for (int i = 0; i < host.getChildCount(); i++) n += 1 + ((RowView) host.getChildAt(i)).getChildCount();
    return n;
  }

  RowView row(int i) {
    return i >= 0 && i < rowOrder.length ? attached.get(rowOrder[i]) : null;
  }
}
