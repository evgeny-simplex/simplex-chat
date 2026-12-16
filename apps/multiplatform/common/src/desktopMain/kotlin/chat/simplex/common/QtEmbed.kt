package chat.simplex.common

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.TooltipArea
import androidx.compose.foundation.TooltipPlacement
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
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.dp
import chat.simplex.common.model.ChatController
import chat.simplex.common.model.CloseBehavior
import chat.simplex.common.platform.desktopPlatform
import chat.simplex.common.ui.theme.SimpleXTheme
import chat.simplex.common.views.chat.item.ItemAction
import chat.simplex.common.views.helpers.AlertManager
import chat.simplex.common.views.helpers.DefaultDropdownMenu
import chat.simplex.common.views.helpers.desktopDensityScaleMultiplier
import chat.simplex.common.views.helpers.fontSizeMultiplier
import com.sun.jna.Callback
import com.sun.jna.Library
import com.sun.jna.Native
import java.awt.AWTEvent
import java.awt.Canvas
import java.awt.Component
import java.awt.Graphics
import java.awt.GraphicsEnvironment
import java.awt.KeyboardFocusManager
import java.awt.Toolkit
import java.awt.event.ComponentAdapter
import java.awt.event.ComponentEvent
import java.awt.event.FocusEvent
import java.awt.event.FocusListener
import java.awt.event.HierarchyEvent
import java.awt.event.KeyEvent
import java.awt.event.MouseEvent
import java.io.File
import java.nio.file.Files
import java.nio.file.Paths
import java.nio.file.StandardOpenOption
import java.util.concurrent.CompletableFuture
import javax.swing.SwingUtilities
import kotlin.concurrent.thread

val qtProbeMode: String? = System.getenv("SIMPLEX_QT_PROBE")

private val probeShowQt = mutableStateOf(qtProbeMode == "shown")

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
  fun sxqt_set_zoom(zoom: Double, fontScale: Double)
  fun sxqt_block(ms: Int)
  fun sxqt_block_host(ms: Int)
  fun sxqt_host_focus(focused: Int)
}

private enum class QtEvent(val code: Int) { Ready(1), TabOut(2), FocusRequest(3) }

private enum class QtFocusEdge(val code: Int) { Current(0), First(1), Last(2) }

private object QtEmbed {
  private val dir = File(System.getProperty("compose.application.resources.dir"), "qt")
  private val library = File(if (desktopPlatform.isWindows()) dir else File(dir, "lib"), System.mapLibraryName("sxqt"))
  private val sxqt: SxQt by lazy { Native.load(library.absolutePath, SxQt::class.java) }
  @Volatile private var host: QtHost? = null
  @Volatile private var zoom = 1.0 to 1.0
  @Volatile var hostCreatedAt = 0L

  private val callback = SxQt.EventCallback { code, text ->
    val event = QtEvent.entries.firstOrNull { it.code == code }
    probeLog("qt event $event $text")
    if (event == QtEvent.Ready) probeLog("qt first frame ${System.currentTimeMillis() - hostCreatedAt} ms after the canvas was created")
    SwingUtilities.invokeLater {
      when (event) {
        QtEvent.TabOut -> host?.tabOut(forward = text == "next")
        QtEvent.FocusRequest -> host?.let { if (it.isFocusOwner) focus(it, QtFocusEdge.Current) else it.requestFocus(FocusEvent.Cause.MOUSE_EVENT) }
        QtEvent.Ready, null -> {}
      }
    }
  }

  private val started: CompletableFuture<Unit> by lazy {
    val scale = GraphicsEnvironment.getLocalGraphicsEnvironment().defaultScreenDevice.defaultConfiguration.defaultTransform.scaleX
    CompletableFuture.supplyAsync {
      val start = System.nanoTime()
      val result = sxqt.sxqt_start(dir.absolutePath, scale, callback)
      startedDone = true
      probeLog("qt started: result $result, scale $scale, ${(System.nanoTime() - start) / 1_000_000} ms including library load")
    }
  }
  @Volatile private var startedDone = false

  init {
    KeyboardFocusManager.getCurrentKeyboardFocusManager().addPropertyChangeListener { e ->
      if (e.propertyName == "focusOwner" || e.propertyName == "focusedWindow") {
        probeLog("awt ${e.propertyName}: ${describe(e.newValue as? Component)}")
      }
    }
    Toolkit.getDefaultToolkit().addAWTEventListener({ e ->
      when (e.id) {
        KeyEvent.KEY_PRESSED -> probeLog("awt key ${KeyEvent.getKeyText((e as KeyEvent).keyCode)} on ${describe(e.component)}")
        MouseEvent.MOUSE_PRESSED -> probeLog("awt press on ${describe((e as MouseEvent).component)}")
        MouseEvent.MOUSE_WHEEL -> probeLog("awt wheel on ${describe((e as MouseEvent).component)}")
      }
    }, AWTEvent.KEY_EVENT_MASK or AWTEvent.MOUSE_EVENT_MASK or AWTEvent.MOUSE_WHEEL_EVENT_MASK)
    System.getenv("SXQT_COMMANDS")?.let { path -> thread(isDaemon = true, name = "qt-probe-commands") { runCommands(File(path)) } }
  }

  private fun runCommands(file: File) {
    var done = 0
    while (true) {
      val lines = if (file.exists()) file.readLines().filter { it.isNotBlank() } else emptyList()
      lines.drop(done).forEach { line ->
        val (command, argument) = line.trim().split(" ").let { it[0] to it.getOrElse(1) { "" } }
        probeLog("command $command $argument")
        when (command) {
          "block-qt" -> if (startedDone) sxqt.sxqt_block(argument.toInt())
          "block-host" -> if (startedDone) sxqt.sxqt_block_host(argument.toInt())
          "block-ui" -> SwingUtilities.invokeLater {
            probeLog("ui thread blocked for $argument ms")
            Thread.sleep(argument.toLong())
            probeLog("ui thread unblocked")
          }
          "close-behavior" -> SwingUtilities.invokeLater { ChatController.appPrefs.closeBehavior.set(CloseBehavior.valueOf(argument)) }
          "show-window" -> SwingUtilities.invokeLater { showWindow() }
          "toggle-qt" -> SwingUtilities.invokeLater { probeShowQt.value = !probeShowQt.value }
          "zoom" -> SwingUtilities.invokeLater { ChatController.appPrefs.densityScale.set(argument.toFloat()) }
        }
      }
      done = lines.size
      Thread.sleep(100)
    }
  }

  fun attach(canvas: QtHost) {
    host = canvas
    val parent = Native.getComponentID(canvas)
    val scale = canvas.graphicsConfiguration.defaultTransform.scaleX
    probeLog("attach: native window $parent, size ${canvas.width}x${canvas.height}, scale $scale")
    started.thenRun {
      if (host === canvas) {
        sxqt.sxqt_set_zoom(zoom.first, zoom.second)
        sxqt.sxqt_host_focus(if (canvas.isFocusOwner) 1 else 0)
        sxqt.sxqt_attach(parent, canvas.width, canvas.height, scale)
      }
    }
  }

  fun setZoom(densityScale: Float, fontScale: Float) {
    zoom = densityScale.toDouble() to fontScale.toDouble()
    if (startedDone) sxqt.sxqt_set_zoom(zoom.first, zoom.second)
  }

  fun resize(canvas: QtHost) {
    if (host === canvas && started.isDone) {
      sxqt.sxqt_resize(canvas.width, canvas.height, canvas.graphicsConfiguration.defaultTransform.scaleX)
    }
  }

  fun hostFocus(canvas: QtHost, focused: Boolean) {
    if (host === canvas && startedDone) sxqt.sxqt_host_focus(if (focused) 1 else 0)
  }

  fun focus(canvas: QtHost, edge: QtFocusEdge) {
    if (host === canvas) started.thenRun { sxqt.sxqt_focus(edge.code) }
  }

  fun detach(canvas: QtHost) {
    if (host !== canvas) return
    host = null
    if (started.isDone) {
      sxqt.sxqt_host_focus(0)
      sxqt.sxqt_detach()
    }
  }
}

private fun describe(component: Component?): String =
  if (component == null) "none" else "${component.javaClass.name}${component.name?.let { " \"$it\"" } ?: ""}"

private val xembed = desktopPlatform.isLinux() && System.getenv("SXQT_XEMBED") != "0"

private class QtHost : Canvas() {
  private var pendingTabOut: Boolean? = null

  init {
    QtEmbed.hostCreatedAt = System.currentTimeMillis()
    name = "qt-host"
    isFocusable = true
    enableInputMethods(false)
    background = java.awt.Color.WHITE
    addFocusListener(object : FocusListener {
      override fun focusGained(e: FocusEvent) {
        probeLog("canvas focus gained: cause ${e.cause}, opposite ${describe(e.oppositeComponent)}, temporary ${e.isTemporary}")
        QtEmbed.hostFocus(this@QtHost, true)
        val forward = pendingTabOut
        pendingTabOut = null
        if (forward != null) traverse(forward) else QtEmbed.focus(this@QtHost, focusEdge(e.cause))
      }

      override fun focusLost(e: FocusEvent) {
        probeLog("canvas focus lost: cause ${e.cause}, opposite ${describe(e.oppositeComponent)}, temporary ${e.isTemporary}")
        QtEmbed.hostFocus(this@QtHost, false)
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

  override fun requestFocus() {
    probeLog("canvas focus request without a cause ignored")
  }

  fun tabOut(forward: Boolean) {
    if (isFocusOwner) {
      traverse(forward)
    } else {
      pendingTabOut = forward
      requestFocus(FocusEvent.Cause.UNKNOWN)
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

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun QtProbePane() {
  var showQt by probeShowQt
  val menu = remember { mutableStateOf(false) }
  val above = remember { mutableStateOf("") }
  val below = remember { mutableStateOf("") }
  val zoom = desktopDensityScaleMultiplier
  val fontScale = fontSizeMultiplier
  LaunchedEffect(zoom, fontScale) { QtEmbed.setZoom(zoom, fontScale) }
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
        TooltipArea(
          tooltip = {
            Surface(elevation = 4.dp, shape = RoundedCornerShape(4.dp)) {
              Text("Compose tooltip over the Qt view", Modifier.padding(8.dp))
            }
          },
          delayMillis = 300,
          tooltipPlacement = TooltipPlacement.CursorPoint(offset = DpOffset(0.dp, 100.dp))
        ) {
          ProbeButton("Compose alert") {
            AlertManager.shared.showAlertMsg("Compose alert", "A Compose dialog over the Qt view")
          }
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
    {
      value.value = it
      probeLog("compose field \"$placeholder\": \"$it\"")
    },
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
