// Kernels whose time, compiled for armeabi-v7a and run under the emulator's ARM translation, against the same code
// compiled for x86_64, estimates the slowdown that translation adds to the app's native code (the core):
// integer sorting, allocation with pointer chasing, hashing, and calls through function pointers, which GHC's code
// makes for every tail call.
// Build: clang --target=<armv7a|x86_64>-linux-android26 -O2 -static translation.c -o translation-<abi>

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static double now_ms(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec * 1e3 + t.tv_nsec / 1e6;
}

static uint32_t rng = 12345;
static uint32_t next(void) {
  rng ^= rng << 13;
  rng ^= rng >> 17;
  rng ^= rng << 5;
  return rng;
}

static int cmp(const void *a, const void *b) {
  uint32_t x = *(const uint32_t *)a, y = *(const uint32_t *)b;
  return x < y ? -1 : x > y;
}

static uint64_t sort_kernel(void) {
  enum { N = 200000 };
  static uint32_t a[N];
  uint64_t s = 0;
  for (int r = 0; r < 5; r++) {
    for (int i = 0; i < N; i++) a[i] = next();
    qsort(a, N, sizeof a[0], cmp);
    s += a[N / 2];
  }
  return s;
}

struct node {
  struct node *next;
  uint64_t v;
  char pad[16];
};

static uint64_t alloc_kernel(void) {
  uint64_t s = 0;
  for (int r = 0; r < 20; r++) {
    struct node *head = NULL;
    for (int i = 0; i < 100000; i++) {
      struct node *n = malloc(sizeof *n);
      n->v = next();
      n->next = head;
      head = n;
    }
    for (struct node *n = head; n; n = n->next) s += n->v;
    while (head) {
      struct node *n = head->next;
      free(head);
      head = n;
    }
  }
  return s;
}

static uint64_t hash_kernel(void) {
  enum { N = 1 << 20 };
  static uint8_t buf[N];
  for (int i = 0; i < N; i++) buf[i] = (uint8_t)next();
  uint64_t h = 1469598103934665603ULL;
  for (int r = 0; r < 30; r++)
    for (int i = 0; i < N; i++) h = (h ^ buf[i]) * 1099511628211ULL;
  return h;
}

typedef uint64_t (*step_fn)(uint64_t);
static uint64_t f0(uint64_t x) { return x * 3 + 1; }
static uint64_t f1(uint64_t x) { return x >> 1; }
static uint64_t f2(uint64_t x) { return x ^ (x << 7); }
static uint64_t f3(uint64_t x) { return x + 0x9e3779b97f4a7c15ULL; }

static uint64_t indirect_kernel(void) {
  step_fn fs[4] = {f0, f1, f2, f3};
  volatile step_fn *table = fs;
  uint64_t x = 1;
  for (int i = 0; i < 50000000; i++) x = table[(x ^ i) & 3](x);
  return x;
}

int main(void) {
  struct {
    const char *name;
    uint64_t (*fn)(void);
  } ks[] = {{"sort", sort_kernel}, {"alloc", alloc_kernel}, {"hash", hash_kernel}, {"indirect", indirect_kernel}};
  for (unsigned k = 0; k < sizeof ks / sizeof ks[0]; k++) {
    double best = 1e18;
    uint64_t r = 0;
    for (int rep = 0; rep < 3; rep++) {
      double t = now_ms();
      r += ks[k].fn();
      double d = now_ms() - t;
      if (d < best) best = d;
    }
    printf("%s %.1f ms (%llu)\n", ks[k].name, best, (unsigned long long)(r & 0xffff));
  }
  return 0;
}
