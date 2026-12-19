package chat.simplex.common.platform

import androidx.compose.runtime.staticCompositionLocalOf

val LocalPictureProbe = staticCompositionLocalOf<(String) -> Unit> { {} }
