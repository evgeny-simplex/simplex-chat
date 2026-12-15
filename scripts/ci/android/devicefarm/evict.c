// Evicts the cached pages of every regular file under the given paths: fdatasync, then
// posix_fadvise(POSIX_FADV_DONTNEED), which needs only a descriptor of the file, not root.
// Prints the resident size before and after, counted by mincore.
// Build: clang --target=armv7a-linux-android26 -O2 -static evict.c -o evict

#define _GNU_SOURCE
#include <fcntl.h>
#include <ftw.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

static long page;
static long long files, total, before, after, failed;

static long long resident(int fd, off_t size) {
  const off_t window = 64 << 20;
  unsigned char *v = malloc(window / page);
  long long n = 0;
  if (!v) return -1;
  for (off_t off = 0; off < size; off += window) {
    size_t len = size - off < window ? (size_t)(size - off) : (size_t)window;
    void *m = mmap(NULL, len, PROT_READ, MAP_SHARED, fd, off);
    if (m == MAP_FAILED) {
      n = -1;
      break;
    }
    int ok = mincore(m, len, v) == 0;
    if (ok)
      for (size_t i = 0; i < (len + page - 1) / page; i++) n += v[i] & 1;
    munmap(m, len);
    if (!ok) {
      n = -1;
      break;
    }
  }
  free(v);
  return n < 0 ? -1 : n * page;
}

static int visit(const char *path, const struct stat *st, int type, struct FTW *ftw) {
  (void)ftw;
  if (type != FTW_F || !S_ISREG(st->st_mode) || st->st_size == 0) return 0;
  int fd = open(path, O_RDONLY | O_CLOEXEC);
  if (fd < 0) {
    failed++;
    return 0;
  }
  long long b = resident(fd, st->st_size);
  fdatasync(fd);
  int r = posix_fadvise(fd, 0, 0, POSIX_FADV_DONTNEED);
  long long a = resident(fd, st->st_size);
  close(fd);
  files++;
  total += st->st_size;
  if (b > 0) before += b;
  if (a > 0) after += a;
  if (r != 0 || st->st_size >= 4 << 20) printf("%s: %lld bytes, resident %lld -> %lld%s\n", path, (long long)st->st_size, b, a, r ? ", fadvise failed" : "");
  return 0;
}

int main(int argc, char **argv) {
  page = sysconf(_SC_PAGESIZE);
  for (int i = 1; i < argc; i++) nftw(argv[i], visit, 16, FTW_PHYS);
  printf("evicted: %lld files, %lld MB, resident %lld MB -> %lld MB, %lld not opened\n", files, total >> 20, before >> 20, after >> 20, failed);
  return 0;
}
