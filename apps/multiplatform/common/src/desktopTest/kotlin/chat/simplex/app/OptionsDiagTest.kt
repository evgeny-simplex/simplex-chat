package chat.simplex.app

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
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
import androidx.compose.ui.unit.dp
import chat.simplex.common.platform.PlaybackSpeed
import chat.simplex.common.ui.theme.SimpleXTheme
import chat.simplex.common.views.chat.item.BubblePreview
import chat.simplex.common.views.chat.item.LocalTerminalLayout
import chat.simplex.common.views.chat.item.PreviewVoiceMessage
import chat.simplex.common.views.chat.item.voiceSliderOption
import org.jetbrains.skia.EncodedImageFormat
import java.io.File
import kotlin.test.Test

class OptionsDiagTest {
  @Test
  fun diagOptions() {
    try {
      for ((name, option) in listOf("current" to 0, "reserve-88" to 1, "min-44" to 2, "min-44-reserve" to 3)) {
        voiceSliderOption = option
        for (width in listOf(380, 340)) {
          for (playing in listOf(false, true)) {
            val image = renderScene(width = width, height = 760) {
              CompositionLocalProvider(LocalDensity provides Density(1f, 1.5f)) {
                SimpleXTheme { VoiceRows(playing, width) }
              }
            }
            File("build/snapshots").mkdirs()
            File("build/snapshots", "options-$name-font-150-width-$width-${if (playing) "playing" else "stopped"}.png").writeBytes(image.encodeToData(EncodedImageFormat.PNG)!!.bytes)
          }
        }
      }
    } finally {
      voiceSliderOption = 0
    }
  }
}

@Composable
private fun VoiceRows(playing: Boolean, width: Int) {
  Column(Modifier.width(width.dp).background(MaterialTheme.colors.background)) {
    for (terminal in listOf(true, false)) {
      for (sent in listOf(false, true)) {
        CompositionLocalProvider(LocalTerminalLayout provides terminal) {
          BubblePreview {
            Box(
              Modifier.fillMaxWidth().padding(horizontal = if (terminal) 0.dp else 12.dp, vertical = 4.dp),
              contentAlignment = if (sent && !terminal) Alignment.CenterEnd else Alignment.CenterStart
            ) {
              PreviewVoiceMessage(sent = sent, playing = playing, progressMs = if (playing) 8_000 else 0, speed = PlaybackSpeed.X1)
            }
          }
        }
        Box(Modifier.fillMaxWidth().height(1.dp).background(Color.LightGray))
      }
    }
  }
}
