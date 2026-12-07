package chat.simplex.app

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.WindowState
import chat.simplex.common.platform.PlaybackSpeed
import chat.simplex.common.simplexWindowState
import chat.simplex.common.ui.theme.SimpleXTheme
import chat.simplex.common.ui.theme.appColors
import chat.simplex.common.views.chat.item.BubblePreview
import chat.simplex.common.views.chat.item.LocalTerminalLayout
import chat.simplex.common.views.chat.item.PreviewVoiceMessage
import org.jetbrains.skia.EncodedImageFormat
import java.io.File
import kotlin.math.sqrt
import kotlin.test.Test

class BubblesDiagTest {
  @Test
  fun diagBubbles320() {
    simplexWindowState.windowState = WindowState(size = DpSize(320.dp, 1100.dp))
    for (playing in listOf(false, true)) {
      val image = renderScene(width = 320, height = 1100) {
        CompositionLocalProvider(LocalDensity provides Density(1f, 1.5f)) {
          SimpleXTheme { VoiceBubbles(playing) }
        }
      }
      File("build/snapshots").mkdirs()
      File("build/snapshots", "bubbles-option4-font-150-width-320-${if (playing) "playing" else "stopped"}.png").writeBytes(image.encodeToData(EncodedImageFormat.PNG)!!.bytes)
    }
  }
}

private class VoiceRowCase(val terminal: Boolean, val sent: Boolean, val hasText: Boolean, val start: Dp, val end: Dp)

private val avatarInset = 8.dp + 37.dp * sqrt(1.5f) + 4.dp

private val cases = listOf(
  VoiceRowCase(terminal = false, sent = false, hasText = false, 12.dp, 12.dp),
  VoiceRowCase(terminal = false, sent = true, hasText = false, 12.dp, 12.dp),
  VoiceRowCase(terminal = false, sent = false, hasText = false, avatarInset, 12.dp),
  VoiceRowCase(terminal = false, sent = false, hasText = true, 12.dp, 76.dp),
  VoiceRowCase(terminal = false, sent = true, hasText = true, 76.dp, 12.dp),
  VoiceRowCase(terminal = false, sent = false, hasText = true, avatarInset, 66.dp),
  VoiceRowCase(terminal = true, sent = false, hasText = false, 0.dp, 0.dp),
  VoiceRowCase(terminal = true, sent = true, hasText = false, 0.dp, 0.dp),
  VoiceRowCase(terminal = true, sent = false, hasText = true, 0.dp, 0.dp),
)

@Composable
private fun VoiceBubbles(playing: Boolean) {
  Column(Modifier.width(320.dp).background(MaterialTheme.colors.background)) {
    for (case in cases) {
      CompositionLocalProvider(LocalTerminalLayout provides case.terminal) {
        BubblePreview {
          Box(
            Modifier.fillMaxWidth().padding(start = case.start, end = case.end, top = 4.dp, bottom = 4.dp),
            contentAlignment = if (case.sent && !case.terminal) Alignment.CenterEnd else Alignment.CenterStart
          ) {
            if (case.hasText) {
              Column(Modifier.width(IntrinsicSize.Max).background(if (case.sent) MaterialTheme.appColors.sentMessage else MaterialTheme.appColors.receivedMessage)) {
                PreviewVoiceMessage(sent = case.sent, playing = playing, progressMs = if (playing) 8_000 else 0, speed = PlaybackSpeed.X1, hasText = true)
              }
            } else {
              PreviewVoiceMessage(sent = case.sent, playing = playing, progressMs = if (playing) 8_000 else 0, speed = PlaybackSpeed.X1)
            }
          }
        }
      }
      Box(Modifier.fillMaxWidth().height(1.dp).background(Color.LightGray))
    }
  }
}
