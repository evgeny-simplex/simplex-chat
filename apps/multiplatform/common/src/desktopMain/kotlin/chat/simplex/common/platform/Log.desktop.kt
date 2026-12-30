package chat.simplex.common.platform

import chat.simplex.common.model.ChatController.appPrefs
import java.io.File
import java.io.FileOutputStream
import java.io.PrintWriter
import java.time.LocalDateTime
import java.time.format.DateTimeFormatter

actual object Log {
  actual fun d(tag: String, text: String) { if (debugLogEnabled) println("D: $text") }
  actual fun e(tag: String, text: String) { if (appPrefs.logLevel.get() <= LogLevel.ERROR || !appPrefs.developerTools.get()) println("E: $text") }
  actual fun i(tag: String, text: String) { if (appPrefs.logLevel.get() <= LogLevel.INFO && appPrefs.developerTools.get()) println("I: $text") }
  actual fun w(tag: String, text: String) { if (appPrefs.logLevel.get() <= LogLevel.WARNING || !appPrefs.developerTools.get()) println("W: $text") }
}

private val readMoreTraceTime = DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm:ss.SSS")

private val readMoreTraceFile: PrintWriter? by lazy {
  try {
    PrintWriter(FileOutputStream(File(System.getProperty("user.home"), "read-more-trace.log"), true), true)
  } catch (e: Exception) {
    null
  }
}

actual fun appendReadMoreTrace(line: String) {
  synchronized(readMoreTraceTime) {
    readMoreTraceFile?.println("${LocalDateTime.now().format(readMoreTraceTime)} $line")
  }
}
