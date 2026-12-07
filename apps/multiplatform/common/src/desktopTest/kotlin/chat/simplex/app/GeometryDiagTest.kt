package chat.simplex.app

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.ui.graphics.Color
import org.jetbrains.skia.EncodedImageFormat
import java.io.File
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.runComposeUiTest
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import chat.simplex.common.platform.PlaybackSpeed
import chat.simplex.common.ui.theme.SimpleXTheme
import chat.simplex.common.views.chat.item.LocalTerminalLayout
import chat.simplex.common.views.chat.item.PreviewVoiceMessage
import kotlin.test.Test
import kotlin.test.fail

@OptIn(ExperimentalTestApi::class)
class GeometryDiagTest {
  private class Geometry(val slider: Float?, val under: Boolean, val height: Float)

  private fun geometry(fontScale: Float, width: Int, playing: Boolean, themed: Boolean): Geometry {
    var g: Geometry? = null
    runComposeUiTest {
      setContent {
        CompositionLocalProvider(LocalDensity provides Density(1f, fontScale), LocalTerminalLayout provides true) {
          if (themed) {
            SimpleXTheme { Box(Modifier.width(width.dp).testTag("row")) { Voice(playing) } }
          } else {
            Box(Modifier.width(width.dp).testTag("row")) { Voice(playing) }
          }
        }
      }
      val range = SemanticsMatcher.keyIsDefined(SemanticsProperties.ProgressBarRangeInfo)
      val play = onAllNodes(hasClickAction() and !range).fetchSemanticsNodes().first().boundsInRoot
      val slider = onAllNodes(range).fetchSemanticsNodes().firstOrNull()?.boundsInRoot
      g = Geometry(slider?.width, slider != null && slider.top >= play.bottom, onNodeWithTag("row").fetchSemanticsNode().boundsInRoot.height)
    }
    return g!!
  }

  @Test
  fun diagGeometry() {
    val lines = mutableListOf<String>()
    for (themed in listOf(true, false)) {
      for (scale in listOf(1f, 1.3f, 1.5f)) {
        val narrow = (200..600 step 4).filter { w -> geometry(scale, w, true, themed).let { it.under || (it.slider ?: 0f) < 88f } }
        val playing = geometry(scale, 402, true, themed)
        val stopped = geometry(scale, 402, false, themed)
        lines += "${if (themed) "themed" else "unthemed"} font $scale: slider under or narrower than 88 up to ${narrow.lastOrNull()}; at 402 slider ${playing.slider} ${if (playing.under) "under" else "beside"}, row height stopped ${stopped.height} playing ${playing.height}"
      }
    }
    fail("DIAG " + lines.joinToString(" | "))
  }

  @Test
  fun diagRenders() {
    for ((themed, width) in listOf(true to 380, true to 402, false to 402)) {
      for (playing in listOf(false, true)) {
        val image = renderScene(width = width, height = 200) {
          CompositionLocalProvider(LocalDensity provides Density(1f, 1.5f), LocalTerminalLayout provides true) {
            Box(Modifier.width(width.dp).background(Color.White)) {
              if (themed) SimpleXTheme { Voice(playing) } else Voice(playing)
            }
          }
        }
        File("build/snapshots").mkdirs()
        File("build/snapshots", "diag-${if (themed) "themed" else "unthemed"}-font-150-width-$width-${if (playing) "playing" else "stopped"}.png").writeBytes(image.encodeToData(EncodedImageFormat.PNG)!!.bytes)
      }
    }
  }

  @Composable
  private fun Voice(playing: Boolean) = PreviewVoiceMessage(sent = false, playing = playing, progressMs = if (playing) 8_000 else 0, speed = PlaybackSpeed.X1)
}
