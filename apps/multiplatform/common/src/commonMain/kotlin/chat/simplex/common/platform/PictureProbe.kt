package chat.simplex.common.platform

import androidx.compose.runtime.staticCompositionLocalOf

val LocalPictureProbe = staticCompositionLocalOf<(String) -> Unit> { {} }

var pictureDecodeProbe: (lane: String, picture: String, requested: Long, started: Long, ended: Long) -> Unit = { _, _, _, _, _ -> }
