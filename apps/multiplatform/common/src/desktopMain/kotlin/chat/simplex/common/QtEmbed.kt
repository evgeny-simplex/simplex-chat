package chat.simplex.common

import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.awt.SwingPanel
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.unit.dp
import chat.simplex.common.platform.desktopPlatform
import chat.simplex.common.ui.theme.SimpleXTheme
import chat.simplex.common.views.chat.item.ItemAction
import chat.simplex.common.views.helpers.AlertManager
import chat.simplex.common.views.helpers.DefaultDropdownMenu
import com.sun.jna.Callback
import com.sun.jna.Library
import com.sun.jna.Native
import java.awt.Canvas
import java.awt.Component
import java.awt.Graphics
import java.awt.GraphicsEnvironment
import java.awt.KeyboardFocusManager
import java.awt.event.ComponentAdapter
import java.awt.event.ComponentEvent
import java.awt.event.FocusEvent
import java.awt.event.FocusListener
import java.awt.event.HierarchyEvent
import java.io.File
import java.nio.file.Files
import java.nio.file.Paths
import java.nio.file.StandardOpenOption
import java.util.concurrent.CompletableFuture
import javax.swing.SwingUtilities

val qtProbeMode: String? = System.getenv("SIMPLEX_QT_PROBE")

private val probeLogFile = System.getenv("SXQT_LOG")?.let { Paths.get(it) }

private fun probeLog(line: String) {
  val text = "qt-probe ${System.currentTimeMillis()} $line"
  System.err.println(text)
  probeLogFile?.let { Files.writeString(it, text + "\n", StandardOpenOption.CREATE, StandardOpenOption.APPEND) }
}

private interface SxQt : Library {
  fun interface EventCallback : Callback {
    fun invoke(event: Int, text: String?)
  }

  fun sxqt_start(qtDir: String, scale: Double, callback: EventCallback): Int
  fun sxqt_attach(parent: Long, width: Int, height: Int, scale: Double)
  fun sxqt_resize(width: Int, height: Int, scale: Double)
  fun sxqt_focus(edge: Int)
  fun sxqt_detach()
}

private enum class QtEvent(val code: Int) { Ready(1), TabOut(2), FocusRequest(3) }

private enum class QtFocusEdge(val code: Int) { Current(0), First(1), Last(2) }

private object QtEmbed {
  private val dir = File(System.getProperty("compose.application.resources.dir"), "qt")
  private val library = File(if (desktopPlatform.isWindows()) dir else File(dir, "lib"), System.mapLibraryName("sxqt"))
  private val sxqt: SxQt by lazy { Native.load(library.absolutePath, SxQt::class.java) }
  @Volatile private var host: QtHost? = null

  private val callback = SxQt.EventCallback { code, text ->
    val event = QtEvent.entries.firstOrNull { it.code == code }
    probeLog("qt event $event $text")
    SwingUtilities.invokeLater {
      when (event) {
        QtEvent.TabOut -> host?.tabOut(forward = text == "next")
        QtEvent.FocusRequest -> host?.requestFocus()
        QtEvent.Ready, null -> {}
      }
    }
  }

  private val started: CompletableFuture<Unit> by lazy {
    val scale = GraphicsEnvironment.getLocalGraphicsEnvironment().defaultScreenDevice.defaultConfiguration.defaultTransform.scaleX
    CompletableFuture.supplyAsync {
      val start = System.nanoTime()
      val result = sxqt.sxqt_start(dir.absolutePath, scale, callback)
      probeLog("qt started: result $result, scale $scale, ${(System.nanoTime() - start) / 1_000_000} ms including library load")
    }
  }

  init {
    KeyboardFocusManager.getCurrentKeyboardFocusManager().addPropertyChangeListener { e ->
      if (e.propertyName == "focusOwner" || e.propertyName == "focusedWindow") {
        probeLog("awt ${e.propertyName}: ${describe(e.newValue as? Component)}")
      }
    }
  }

  fun attach(canvas: QtHost) {
    host = canvas
    val parent = Native.getComponentID(canvas)
    val scale = canvas.graphicsConfiguration.defaultTransform.scaleX
    probeLog("attach: native window $parent, size ${canvas.width}x${canvas.height}, scale $scale")
    started.thenRun {
      if (host === canvas) sxqt.sxqt_attach(parent, canvas.width, canvas.height, scale)
    }
  }

  fun resize(canvas: QtHost) {
    if (host === canvas && started.isDone) {
      sxqt.sxqt_resize(canvas.width, canvas.height, canvas.graphicsConfiguration.defaultTransform.scaleX)
    }
  }

  fun focus(canvas: QtHost, edge: QtFocusEdge) {
    if (host === canvas) started.thenRun { sxqt.sxqt_focus(edge.code) }
  }

  fun detach(canvas: QtHost) {
    if (host !== canvas) return
    host = null
    if (started.isDone) sxqt.sxqt_detach()
  }
}

private fun describe(component: Component?): String =
  if (component == null) "none" else "${component.javaClass.name}${component.name?.let { " \"$it\"" } ?: ""}"

private val xembed = desktopPlatform.isLinux() && System.getenv("SXQT_XEMBED") != "0"

private class QtHost : Canvas() {
  private var pendingTabOut: Boolean? = null

  init {
    name = "qt-host"
    isFocusable = true
    enableInputMethods(false)
    background = java.awt.Color.WHITE
    addFocusListener(object : FocusListener {
      override fun focusGained(e: FocusEvent) {
        probeLog("canvas focus gained: cause ${e.cause}, opposite ${describe(e.oppositeComponent)}, temporary ${e.isTemporary}")
        val forward = pendingTabOut
        pendingTabOut = null
        if (forward != null) traverse(forward) else QtEmbed.focus(this@QtHost, focusEdge(e.cause))
      }

      override fun focusLost(e: FocusEvent) {
        probeLog("canvas focus lost: cause ${e.cause}, opposite ${describe(e.oppositeComponent)}, temporary ${e.isTemporary}")
      }
    })
    addComponentListener(object : ComponentAdapter() {
      override fun componentResized(e: ComponentEvent) = QtEmbed.resize(this@QtHost)
    })
    addHierarchyListener { e ->
      if ((e.changeFlags and HierarchyEvent.SHOWING_CHANGED.toLong()) != 0L && isShowing) QtEmbed.attach(this)
    }
  }

  override fun addNotify() {
    if (xembed) System.setProperty("sun.awt.xembedserver", "true")
    try {
      super.addNotify()
    } finally {
      if (xembed) System.clearProperty("sun.awt.xembedserver")
    }
  }

  override fun removeNotify() {
    QtEmbed.detach(this)
    super.removeNotify()
  }

  override fun paint(g: Graphics) {}

  override fun update(g: Graphics) {}

  fun tabOut(forward: Boolean) {
    if (isFocusOwner) {
      traverse(forward)
    } else {
      pendingTabOut = forward
      requestFocus()
    }
  }

  private fun traverse(forward: Boolean) {
    val manager = KeyboardFocusManager.getCurrentKeyboardFocusManager()
    if (forward) manager.focusNextComponent(this) else manager.focusPreviousComponent(this)
  }
}

private fun focusEdge(cause: FocusEvent.Cause): QtFocusEdge = when (cause) {
  FocusEvent.Cause.TRAVERSAL_FORWARD -> QtFocusEdge.First
  FocusEvent.Cause.TRAVERSAL_BACKWARD -> QtFocusEdge.Last
  else -> QtFocusEdge.Current
}

@Composable
fun QtProbeOverlay() {
  Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopEnd) {
    Box(Modifier.fillMaxHeight().fillMaxWidth(0.5f)) {
      SimpleXTheme {
        QtProbePane()
      }
    }
  }
}

@Composable
private fun QtProbePane() {
  var showQt by remember { mutableStateOf(qtProbeMode == "shown") }
  val menu = remember { mutableStateOf(false) }
  val above = remember { mutableStateOf("") }
  val below = remember { mutableStateOf("") }
  Surface(Modifier.fillMaxSize(), color = MaterialTheme.colors.background) {
    Column(Modifier.fillMaxSize().padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
      Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Box {
          ProbeButton("Compose menu") { menu.value = true }
          DefaultDropdownMenu(menu) {
            listOf("Menu item one", "Menu item two", "Menu item three", "Menu item four", "Menu item five").forEach {
              ItemAction(it) { menu.value = false }
            }
          }
        }
        ProbeButton("Compose alert") {
          AlertManager.shared.showAlertMsg("Compose alert", "A Compose dialog over the Qt view")
        }
        ProbeButton(if (showQt) "Hide Qt view" else "Show Qt view") { showQt = !showQt }
      }
      ProbeField(above, "Compose field above")
      Box(Modifier.fillMaxWidth().weight(1f)) {
        if (showQt) {
          SwingPanel(factory = { QtHost() }, modifier = Modifier.fillMaxSize())
        }
      }
      ProbeField(below, "Compose field below")
    }
  }
}

@Composable
private fun ProbeButton(text: String, onClick: () -> Unit) {
  Button(onClick, Modifier.width(150.dp).height(36.dp), contentPadding = PaddingValues(0.dp)) {
    Text(text, maxLines = 1)
  }
}

@Composable
private fun ProbeField(value: MutableState<String>, placeholder: String) {
  var focused by remember { mutableStateOf(false) }
  BasicTextField(
    value.value,
    { value.value = it },
    Modifier
      .fillMaxWidth()
      .height(44.dp)
      .onFocusChanged { focused = it.isFocused }
      .border(if (focused) 2.dp else 1.dp, if (focused) MaterialTheme.colors.primary else MaterialTheme.colors.secondary, RoundedCornerShape(6.dp))
      .padding(horizontal = 10.dp, vertical = 12.dp),
    singleLine = true,
    textStyle = MaterialTheme.typography.body1.copy(color = MaterialTheme.colors.onBackground),
    cursorBrush = SolidColor(MaterialTheme.colors.primary),
    decorationBox = { inner ->
      Box {
        if (value.value.isEmpty()) Text(placeholder, color = MaterialTheme.colors.secondary)
        inner()
      }
    }
  )
}
