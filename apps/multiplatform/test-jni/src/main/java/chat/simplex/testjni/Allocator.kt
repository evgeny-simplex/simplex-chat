package chat.simplex.testjni

object Allocator {
  init {
    System.loadLibrary("test-jni")
  }

  external fun purge(): Int

  external fun purgeAll(): Int
}
