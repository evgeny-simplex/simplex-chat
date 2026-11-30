#define _GNU_SOURCE
#include <errno.h>
#include <setjmp.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

#ifndef MAP_FIXED_NOREPLACE
#define MAP_FIXED_NOREPLACE 0x100000
#endif

#define GiB (1UL << 30)
#define PAGE 4096UL
#define MASK44 ((1UL << 44) - 1)
#define RTS_HINT 0x4200000000UL

static sigjmp_buf jump;
static volatile uintptr_t fault_addr;
static volatile int fault_code;

static void on_fault(int sig, siginfo_t *info, void *context) {
  (void)sig;
  (void)context;
  fault_addr = (uintptr_t)info->si_addr;
  fault_code = info->si_code;
  siglongjmp(jump, 1);
}

static void *map_at(uintptr_t at, size_t len, int prot, int flags) {
  void *p = mmap((void *)at, len, prot, MAP_PRIVATE | MAP_ANONYMOUS | flags, -1, 0);
  if (p == MAP_FAILED) {
    printf("  mmap %#lx size %#zx failed: %s\n", (unsigned long)at, len, strerror(errno));
    return NULL;
  }
  if (at != 0 && (uintptr_t)p != at) {
    printf("  mmap %#lx size %#zx placed at %p instead\n", (unsigned long)at, len, p);
    munmap(p, len);
    return NULL;
  }
  return p;
}

#define ENTRIES 8
#define ENTRY_SIZE 0x100

static void *code_at(uintptr_t at) {
  void *p = map_at(at, PAGE, PROT_READ | PROT_WRITE, MAP_FIXED_NOREPLACE);
  if (p == NULL) return NULL;
  for (int k = 0; k < ENTRIES; k++) {
    char *e = (char *)p + k * ENTRY_SIZE;
#if defined(__aarch64__)
    const uint32_t code[] = {0x52800000 | ((uint32_t)(40 + k) << 5), 0xd65f03c0};
#else
    const uint8_t code[] = {0xb8, (uint8_t)(40 + k), 0x00, 0x00, 0x00, 0xc3};
#endif
    memcpy(e, code, sizeof code);
  }
  __builtin___clear_cache((char *)p, (char *)p + PAGE);
  if (mprotect(p, PAGE, PROT_READ | PROT_EXEC) != 0) {
    printf("  mprotect %p failed: %s\n", p, strerror(errno));
    return NULL;
  }
  return p;
}

static void call(const char *what, void *page, int entry) {
  void *p = (char *)page + entry * ENTRY_SIZE;
  if (sigsetjmp(jump, 1)) {
    printf("  %-44s %p: fault code %d addr %#lx\n", what, p, fault_code, (unsigned long)fault_addr);
    return;
  }
  int r = ((int (*)(void))p)();
  printf("  %-44s %p: returned %d\n", what, p, r);
}

static void page_alias(const char *name, uintptr_t code, uintptr_t other) {
  printf("%s: code %#lx, PROT_NONE page %#lx (code mod 2^44 %#lx, page mod 2^44 %#lx)\n", name, (unsigned long)code,
         (unsigned long)other, (unsigned long)(code & MASK44), (unsigned long)(other & MASK44));
  void *c = code_at(code);
  if (c == NULL) return;
  call("before the PROT_NONE page", c, 0);
  void *n = map_at(other, PAGE, PROT_NONE, MAP_FIXED_NOREPLACE | MAP_NORESERVE);
  if (n != NULL) {
    call("after the PROT_NONE page, entry seen before", c, 0);
    call("after the PROT_NONE page, new entry", c, 1);
    munmap(n, PAGE);
    call("after its munmap, new entry", c, 2);
    mprotect(c, PAGE, PROT_READ | PROT_EXEC);
    call("after mprotect of the code page, new entry", c, 3);
  }
  munmap(c, PAGE);
}

static void reservation(const char *name, size_t size, uintptr_t code) {
  printf("%s: reservation %#lx size %#zx, code %#lx (mod 2^44 %#lx, %s the reservation)\n", name, RTS_HINT, size,
         (unsigned long)code, (unsigned long)(code & MASK44),
         (code & MASK44) >= RTS_HINT && (code & MASK44) < RTS_HINT + size ? "inside" : "outside");
  void *c = code_at(code);
  if (c == NULL) return;
  call("before the reservation", c, 0);
  void *r = map_at(RTS_HINT, size, PROT_NONE, MAP_NORESERVE);
  if (r != NULL) {
    call("after the reservation, entry seen before", c, 0);
    call("after the reservation, new entry", c, 1);
    munmap(r, size);
    call("after its munmap, new entry", c, 2);
  }
  munmap(c, PAGE);
}

int main(void) {
  struct sigaction sa;
  memset(&sa, 0, sizeof sa);
  sa.sa_sigaction = on_fault;
  sa.sa_flags = SA_SIGINFO | SA_NODEFER;
  sigemptyset(&sa.sa_mask);
  sigaction(SIGSEGV, &sa, NULL);
  sigaction(SIGBUS, &sa, NULL);
  setvbuf(stdout, NULL, _IOLBF, 0);
#if defined(__aarch64__)
  printf("arch aarch64\n");
#else
  printf("arch x86_64\n");
#endif
  const uintptr_t code = 0x750000000000UL;
  page_alias("alias mod 2^44", code, code & MASK44);
  page_alias("alias mod 2^44, plus 2^44", code + 0x10000, (code & MASK44) + (1UL << 44) + 0x10000);
  page_alias("alias mod 2^43 only", 0x7d0000020000UL, 0x7d0000020000UL & ((1UL << 43) - 1));
  page_alias("adjacent residue", code + 0x30000, ((code + 0x30000) & MASK44) + PAGE);
  const uintptr_t high = 0x700000000000UL;
  reservation("9.14 size, inside", (1UL << 40) + (1UL << 20), high + RTS_HINT + 512 * GiB);
  reservation("9.14 size, outside", (1UL << 40) + (1UL << 20), high + RTS_HINT + 1088 * GiB);
  reservation("9.6.3 size, inside", (1UL << 38) + (1UL << 20), high + RTS_HINT + 128 * GiB);
  reservation("9.6.3 size, outside", (1UL << 38) + (1UL << 20), high + RTS_HINT + 512 * GiB);
  printf("done\n");
  return 0;
}
