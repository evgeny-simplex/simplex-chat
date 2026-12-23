package chat.simplex.app

import android.graphics.Bitmap
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import chat.simplex.common.platform.PictureOrigin
import chat.simplex.common.platform.PictureScope
import chat.simplex.common.platform.chatPictureBox
import chat.simplex.common.platform.decodeReceivedPicture
import chat.simplex.common.platform.pictureSize
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import kotlin.math.roundToInt

@RunWith(AndroidJUnit4::class)
class PictureRowsTest {
  @get:Rule
  val compose = createEmptyComposeRule()

  @Test
  fun rows() {
    val context = InstrumentationRegistry.getInstrumentation().targetContext
    val dir = File(context.filesDir, "rows")
    val metrics = context.resources.displayMetrics
    val widthDp = minOf(500f, metrics.widthPixels / metrics.density - 100f)
    val widthPx = (widthDp * metrics.density).roundToInt()
    var shown by mutableStateOf<ImageBitmap?>(null)
    ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
      scenario.onActivity {
        it.setContent { shown?.let { bitmap -> Image(bitmap, null, Modifier.width(widthDp.dp).testTag("row"), contentScale = ContentScale.FillWidth) } }
      }
      for (file in dir.listFiles { f -> f.name.endsWith(".jpg") }!!.sortedBy { it.name }) {
        val size = pictureSize(file.path, null)!!
        for ((variant, box) in listOf("today" to halvedBox(size), "d2" to chatPictureBox(widthPx))) {
          val bitmap = decodeReceivedPicture(file.path, file.path, null, PictureOrigin.Others, box, PictureScope())!!.first
          scenario.onActivity { shown = bitmap }
          compose.waitForIdle()
          val shot = compose.onNodeWithTag("row").captureToImage().asAndroidBitmap()
          File(dir, "${file.nameWithoutExtension}-$variant.png").outputStream().use { shot.compress(Bitmap.CompressFormat.PNG, 100, it) }
          println("ROWS ${file.name} $variant ${bitmap.width}x${bitmap.height} shown ${shot.width}x${shot.height} density ${metrics.density}")
        }
      }
    }
  }

  private fun halvedBox(picture: IntSize): IntSize {
    var scale = 1
    while (picture.width / 2 / scale >= 1000 && picture.height / 2 / scale >= 1000) scale *= 2
    return IntSize((picture.width + scale - 1) / scale, (picture.height + scale - 1) / scale)
  }
}
