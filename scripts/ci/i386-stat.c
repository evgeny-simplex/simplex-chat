#if defined(WITH_RTS)
#define IN_STG_CODE 0
#include <Rts.h>
#endif
#include <fcntl.h>
#include <sys/stat.h>

char stat_bytes[sizeof(struct stat)];

int stat_at(int dir, const char *path, struct stat *buf) {
  return fstatat(dir, path, buf, 0);
}
