package chat.simplex.common.views.chat.item

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.Colors
import androidx.compose.material.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.RememberObserver
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.IntrinsicMeasurable
import androidx.compose.ui.layout.IntrinsicMeasureScope
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.Measurable
import androidx.compose.ui.layout.MeasurePolicy
import androidx.compose.ui.layout.MeasureResult
import androidx.compose.ui.layout.MeasureScope
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.text
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextMeasurer
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import chat.simplex.common.model.ModelBlock
import chat.simplex.common.model.ModelLayout
import chat.simplex.common.model.ModelRoot
import chat.simplex.common.platform.Log
import chat.simplex.common.platform.TAG
import chat.simplex.common.platform.chatModelEvent
import chat.simplex.common.platform.viewLayout
import chat.simplex.common.platform.viewLayoutFree
import chat.simplex.common.platform.viewLayoutNew
import java.nio.ByteBuffer
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

const val WIDGET_SPIKE_TEXT = "widget spike"
private val WIDGET_WIDTH = 260.dp

class ViewNode(
  val id: Int,
  val parent: Int,
  val text: String?,
  val role: Int,
  val maxLines: Int,
  val background: Int,
  val radius: Float,
  val tap: Int?,
  val label: String?,
)

class ModelView(val bytes: ByteBuffer, val nodes: List<ViewNode>)

object WidgetModel : ModelRoot<ModelView>(ModelLayout.TYPE_WIDGET, ModelLayout.VIEW_SIZE) {
  override fun decode(b: ModelBlock): ModelView {
    val start = System.nanoTime()
    val view = decodeView(b.copy())
    WidgetStats.add("decode", System.nanoTime() - start)
    WidgetStats.decoded(b.size)
    return view
  }
}

private class NodeRecords(val id: Int, val kind: Int, val parentId: Int) {
  var text: String? = null
  var role = 0
  var maxLines = Int.MAX_VALUE
  var background = 0
  var radius = 0f
  var tap: Int? = null
  var label: String? = null
}

fun decodeView(bytes: ByteBuffer): ModelView {
  val end = ModelLayout.VIEW_SIZE + bytes.getInt(ModelLayout.VIEW_RECORDS)
  fun utf8(off: Int, len: Int): String {
    val a = ByteArray(len)
    val b = bytes.duplicate()
    b.position(end + off)
    b.get(a)
    return String(a, Charsets.UTF_8)
  }
  val records = ArrayList<NodeRecords>()
  val index = HashMap<Int, Int>()
  var off = ModelLayout.VIEW_SIZE
  while (off + 8 <= end) {
    val op = bytes.getShort(off + ModelLayout.REC_OP).toInt() and 0xffff
    val size = bytes.getShort(off + ModelLayout.REC_SIZE).toInt() and 0xffff
    if (size < 8) break
    val node = bytes.getInt(off + ModelLayout.REC_NODE)
    if (op == ModelLayout.OP_NODE) {
      index[node] = records.size
      records.add(NodeRecords(node, bytes.getShort(off + ModelLayout.NODE_KIND).toInt(), bytes.getInt(off + ModelLayout.NODE_PARENT)))
    } else {
      val r = index[node]?.let { records[it] }
      if (r != null) when (op) {
        ModelLayout.OP_STYLE -> when (bytes.getShort(off + ModelLayout.STYLE_PROP).toInt()) {
          ModelLayout.S_TEXT_ROLE -> r.role = bytes.getFloat(off + ModelLayout.STYLE_VALUE).toInt()
          ModelLayout.S_MAX_LINES -> r.maxLines = bytes.getFloat(off + ModelLayout.STYLE_VALUE).toInt()
        }
        ModelLayout.OP_PAINT -> {
          r.background = bytes.getShort(off + ModelLayout.PAINT_BACKGROUND).toInt()
          r.radius = bytes.getFloat(off + ModelLayout.PAINT_RADIUS)
        }
        ModelLayout.OP_TEXT -> r.text = utf8(bytes.getInt(off + ModelLayout.TEXT_OFF), bytes.getInt(off + ModelLayout.TEXT_LEN))
        ModelLayout.OP_A11Y -> r.label = utf8(bytes.getInt(off + ModelLayout.A11Y_LABEL_OFF), bytes.getInt(off + ModelLayout.A11Y_LABEL_LEN))
        ModelLayout.OP_INPUT -> r.tap = bytes.getInt(off + ModelLayout.INPUT_TAP)
      }
    }
    off += size
  }
  return ModelView(bytes, records.map {
    ViewNode(it.id, index[it.parentId] ?: -1, if (it.kind == ModelLayout.KIND_TEXT) it.text ?: "" else null, it.role, it.maxLines, it.background, it.radius, it.tap, it.label)
  })
}

class ViewMeasurer(view: ModelView, private val textMeasurer: TextMeasurer, private val styles: (Int) -> TextStyle, private val density: Density) {
  @JvmField val out = FloatArray(7)
  private val texts = view.nodes.filter { it.text != null }.associateBy { it.id }

  fun measure(node: Int, maxWidth: Float, mode: Int) {
    val start = System.nanoTime()
    val n = texts[node]
    if (n == null) {
      out.fill(0f)
      return
    }
    val d = density.density
    val constraints = if (mode == MODE_UNBOUNDED || maxWidth < 0) Constraints() else Constraints(maxWidth = max(1, floor(maxWidth * d).toInt()))
    val r = textLayout(n, constraints)
    var longest = 0f
    for (i in 0 until r.lineCount) longest = max(longest, r.getLineRight(i) - r.getLineLeft(i))
    val w = if (mode == MODE_EXACTLY) constraints.maxWidth.toFloat() else min(r.size.width.toFloat(), ceil(longest))
    out[0] = w / d
    out[1] = r.size.height / d
    out[2] = r.firstBaseline / d
    out[3] = r.lastBaseline / d
    out[4] = r.getLineRight(r.lineCount - 1) / d
    out[5] = longest / d
    out[6] = r.lineCount.toFloat()
    WidgetStats.add("measure-text", System.nanoTime() - start)
  }

  fun textLayout(n: ViewNode, constraints: Constraints): TextLayoutResult =
    textMeasurer.measure(AnnotatedString(n.text ?: ""), styles(n.role), overflow = TextOverflow.Ellipsis, maxLines = n.maxLines, constraints = constraints, density = density)

  private companion object {
    const val MODE_EXACTLY = 0
    const val MODE_UNBOUNDED = 2
  }
}

class ViewMount : RememberObserver {
  private var layout = 0L
  private var laidOut: ModelView? = null
  val texts = HashMap<Int, TextLayoutResult>()

  fun layout(view: ModelView, width: Float, measurer: ViewMeasurer): FloatArray? {
    if (layout == 0L) {
      layout = viewLayoutNew()
      WidgetStats.mounted()
    }
    val rebuild = view !== laidOut
    val start = System.nanoTime()
    val frames = viewLayout(layout, view.bytes, rebuild, width, measurer)
    WidgetStats.add(if (rebuild) "layout-build" else "layout", System.nanoTime() - start)
    laidOut = view
    return frames
  }

  override fun onRemembered() {}

  override fun onForgotten() = free()

  override fun onAbandoned() = free()

  private fun free() {
    if (layout == 0L) return
    viewLayoutFree(layout)
    layout = 0L
    laidOut = null
    texts.clear()
    WidgetStats.disposed()
  }
}

private class ViewMeasurePolicy(val view: ModelView, val mount: ViewMount, val measurer: ViewMeasurer) : MeasurePolicy {
  override fun MeasureScope.measure(measurables: List<Measurable>, constraints: Constraints): MeasureResult {
    val start = System.nanoTime()
    val width = min(constraints.maxWidth, WIDGET_WIDTH.roundToPx())
    val frames = mount.layout(view, width / density, measurer)
    if (frames == null || measurables.size != view.nodes.size) return layout(width, 0) {}
    val n = view.nodes.size
    val x = FloatArray(n)
    val y = FloatArray(n)
    for (i in 0 until n) {
      val p = view.nodes[i].parent
      x[i] = frames[4 * i] + if (p >= 0) x[p] else 0f
      y[i] = frames[4 * i + 1] + if (p >= 0) y[p] else 0f
    }
    val placed = measurables.mapIndexed { i, m ->
      val left = (x[i] * density).roundToInt()
      val top = (y[i] * density).roundToInt()
      val right = ((x[i] + frames[4 * i + 2]) * density).roundToInt()
      val bottom = ((y[i] + frames[4 * i + 3]) * density).roundToInt()
      val node = view.nodes[i]
      if (node.text != null) mount.texts[node.id] = measurer.textLayout(node, Constraints(maxWidth = max(1, right - left)))
      m.measure(Constraints.fixed(max(0, right - left), max(0, bottom - top))) to IntOffset(left, top)
    }
    val height = placed.firstOrNull()?.first?.height ?: 0
    val errors = frames[4 * n].toInt()
    if (errors > 0) Log.e(TAG, "widget-spike layout errors: $errors")
    WidgetStats.add("measure", System.nanoTime() - start)
    return layout(width, height) { placed.forEach { (p, o) -> p.place(o) } }
  }

  override fun IntrinsicMeasureScope.minIntrinsicWidth(measurables: List<IntrinsicMeasurable>, height: Int): Int = WIDGET_WIDTH.roundToPx()

  override fun IntrinsicMeasureScope.maxIntrinsicWidth(measurables: List<IntrinsicMeasurable>, height: Int): Int = WIDGET_WIDTH.roundToPx()

  override fun IntrinsicMeasureScope.minIntrinsicHeight(measurables: List<IntrinsicMeasurable>, width: Int): Int = heightAt(width)

  override fun IntrinsicMeasureScope.maxIntrinsicHeight(measurables: List<IntrinsicMeasurable>, width: Int): Int = heightAt(width)

  private fun IntrinsicMeasureScope.heightAt(width: Int): Int {
    val frames = mount.layout(view, min(width, WIDGET_WIDTH.roundToPx()) / density, measurer) ?: return 0
    return (frames[3] * density).roundToInt()
  }
}

@Composable
fun WidgetSpikeView() {
  val view = WidgetModel.observe() ?: return
  val density = LocalDensity.current
  val colors = MaterialTheme.colors
  val textMeasurer = rememberTextMeasurer()
  val styles = remember(colors) { widgetTextStyles(colors) }
  val mount = remember { ViewMount() }
  val measurer = remember(view, textMeasurer, styles, density) { ViewMeasurer(view, textMeasurer, styles, density) }
  Layout(
    content = { view.nodes.forEach { ViewNodeContent(it, mount, colors) } },
    modifier = Modifier
      .padding(horizontal = 12.dp, vertical = 8.dp)
      .drawWithContent {
        val start = System.nanoTime()
        drawContent()
        WidgetStats.add("draw", System.nanoTime() - start)
        WidgetStats.drawn()
      },
    measurePolicy = remember(view, mount, measurer) { ViewMeasurePolicy(view, mount, measurer) }
  )
}

@Composable
private fun ViewNodeContent(n: ViewNode, mount: ViewMount, colors: Colors) {
  val text = n.text
  val tap = n.tap
  val label = n.label ?: ""
  Box(
    Modifier
      .then(if (n.background != 0) Modifier.background(paintColor(n.background, colors), RoundedCornerShape(n.radius.dp)) else Modifier)
      .then(if (tap != null) Modifier.semantics { contentDescription = label }.clickable(role = Role.Button) { WidgetEvents.tap(n.id, tap) } else Modifier)
      .then(
        if (text != null) {
          Modifier
            .semantics { this.text = AnnotatedString(text) }
            .drawBehind { mount.texts[n.id]?.let { drawText(it, color = textColor(n.role, colors)) } }
        } else {
          Modifier
        }
      )
  )
}

private fun widgetTextStyles(colors: Colors): (Int) -> TextStyle {
  val body = TextStyle(fontSize = 15.sp, color = colors.onSurface)
  val title = TextStyle(fontSize = 16.sp, fontWeight = FontWeight.Medium, color = colors.onSurface)
  val button = TextStyle(fontSize = 15.sp, fontWeight = FontWeight.Medium, color = colors.onPrimary)
  return { role ->
    when (role) {
      1 -> title
      2 -> button
      else -> body
    }
  }
}

private fun paintColor(role: Int, colors: Colors): Color = when (role) {
  2 -> colors.primary
  else -> colors.primary.copy(alpha = 0.1f)
}

private fun textColor(role: Int, colors: Colors): Color = if (role == 2) colors.onPrimary else colors.onSurface

object WidgetEvents {
  fun tap(node: Int, action: Int) {
    val start = System.nanoTime()
    val r = chatModelEvent(ModelLayout.TYPE_WIDGET, 0, ModelLayout.EV_TAP, node, action)
    val posted = System.nanoTime() - start
    WidgetStats.add("tap-post", posted)
    WidgetStats.tapped(start)
    Log.i(TAG, "widget-spike tap: posted with result $r in ${posted / 1000} us")
  }
}

object WidgetStats {
  private val samples = LinkedHashMap<String, ArrayList<Long>>()
  private var mounts = 0
  private var disposals = 0
  private var tapAt = 0L
  private var drawPending = false
  private var lastSize = 0

  fun add(what: String, ns: Long) {
    samples.getOrPut(what) { ArrayList() }.add(ns)
  }

  fun mounted() {
    mounts++
  }

  fun disposed() {
    disposals++
    report("dispose")
  }

  fun tapped(at: Long) {
    tapAt = at
  }

  fun decoded(size: Int) {
    lastSize = size
    if (tapAt != 0L) {
      add("tap-decoded", System.nanoTime() - tapAt)
      drawPending = true
    }
  }

  fun drawn() {
    if (!drawPending) return
    add("tap-drawn", System.nanoTime() - tapAt)
    drawPending = false
    tapAt = 0L
    report("tap")
  }

  private fun report(event: String) {
    val parts = samples.map { (what, values) ->
      val s = values.sorted()
      "$what n=${s.size} p50=${us(s[s.size / 2])} p90=${us(s[min(s.size - 1, s.size * 9 / 10)])} max=${us(s.last())}"
    }
    Log.i(TAG, "widget-spike $event: value $lastSize bytes, mounts $mounts, disposals $disposals; ${parts.joinToString("; ")}")
  }

  private fun us(ns: Long) = "${ns / 1000}us"
}
