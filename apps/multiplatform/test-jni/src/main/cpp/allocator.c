#include <jni.h>
#include <malloc.h>

#ifndef M_PURGE_ALL
#define M_PURGE_ALL (-104)
#endif

JNIEXPORT jint JNICALL
Java_chat_simplex_testjni_Allocator_purgeAll(JNIEnv *env, jobject self) {
  return mallopt(M_PURGE_ALL, 0);
}
