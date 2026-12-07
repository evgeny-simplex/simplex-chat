package chat.simplex.app

import androidx.compose.material.LocalTextStyle
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.runComposeUiTest
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.sp
import chat.simplex.common.ui.theme.SimpleXTheme
import kotlin.test.Test

@OptIn(ExperimentalTestApi::class)
class TimeWidthDiagTest {
  @Test
  fun printWidths() = runComposeUiTest {
    setContent {
      SimpleXTheme {
        val measurer = rememberTextMeasurer()
        val style = LocalTextStyle.current.copy(fontSize = 12.sp)
        for (s in listOf("0.85×", "0,85×", "1.4×", "1×", "9:05", "09:05", "10:15", "21:45", "23:59", "9:05 AM", "10:15 AM", "12:59 PM")) {
          println("DIAG-WIDTH desktop \"$s\" ${measurer.measure(s, style).size.width}")
        }
      }
    }
    waitForIdle()
  }
}
