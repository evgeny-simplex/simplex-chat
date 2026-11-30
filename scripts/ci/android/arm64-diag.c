#if defined(__aarch64__)
#define _GNU_SOURCE
#include <android/log.h>
#include <dlfcn.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/system_properties.h>
#include <sys/ucontext.h>
#include <sys/uio.h>
#include <unistd.h>

#define DIAG(...) __android_log_print(ANDROID_LOG_ERROR, "SIMPLEX-DIAG", __VA_ARGS__)

static struct sigaction diag_old_segv, diag_old_bus;

static int diag_peek(unsigned long addr, unsigned long *out) {
  struct iovec local = {out, sizeof *out};
  struct iovec remote = {(void *)addr, sizeof *out};
  if (addr < 0x10000) return 0;
  return process_vm_readv(getpid(), &local, 1, &remote, 1, 0) == (ssize_t)sizeof *out;
}

static void diag_where(char *buf, size_t n, unsigned long a) {
  Dl_info info;
  buf[0] = '\0';
  if (a < 0x10000 || !dladdr((void *)a, &info) || info.dli_fname == NULL) return;
  const char *f = strrchr(info.dli_fname, '/');
  f = f != NULL ? f + 1 : info.dli_fname;
  if (info.dli_sname != NULL)
    snprintf(buf, n, "%s+0x%lx %s+0x%lx", f, a - (unsigned long)info.dli_fbase, info.dli_sname, a - (unsigned long)info.dli_saddr);
  else
    snprintf(buf, n, "%s+0x%lx", f, a - (unsigned long)info.dli_fbase);
}

static void diag_words(const char *what, unsigned long base, int from, int to) {
  char wn[320];
  for (int i = from; i < to; i++) {
    unsigned long a = base + 8UL * (unsigned long)i, w = 0;
    if (!diag_peek(a, &w)) {
      DIAG("%s[%d] @%016lx unreadable", what, i, a);
      continue;
    }
    diag_where(wn, sizeof wn, w);
    DIAG("%s[%d] @%016lx = %016lx %s", what, i, a, w, wn);
  }
}

static void diag_maps(const unsigned long *addrs, int n) {
  FILE *f = fopen("/proc/self/maps", "r");
  char line[512];
  if (f == NULL) {
    DIAG("maps: not readable");
    return;
  }
  while (fgets(line, sizeof line, f) != NULL) {
    unsigned long lo, hi;
    int hit = strstr(line, "base.apk") != NULL || strstr(line, "libsimplex") != NULL || strstr(line, "libsupport") != NULL ||
              strstr(line, "app-lib") != NULL;
    if (!hit && sscanf(line, "%lx-%lx", &lo, &hi) == 2)
      for (int i = 0; i < n; i++)
        if (addrs[i] >= lo && addrs[i] < hi) hit = 1;
    if (hit) {
      line[strcspn(line, "\n")] = '\0';
      DIAG("maps: %s", line);
    }
  }
  fclose(f);
}

static void diag_signal(int sig, siginfo_t *info, void *context) {
  const mcontext_t *m = &((const ucontext_t *)context)->uc_mcontext;
  char wn[320];
  unsigned long addrs[36];
  int n = 0;
  DIAG("signal %d code %d addr %016lx (tid %d, pid %d)", sig, info->si_code, (unsigned long)info->si_addr, gettid(), getpid());
  diag_where(wn, sizeof wn, m->pc);
  DIAG("pc = %016lx %s", (unsigned long)m->pc, wn);
  DIAG("sp = %016lx pstate = %016lx fault_address = %016lx", (unsigned long)m->sp, (unsigned long)m->pstate, (unsigned long)m->fault_address);
  for (int i = 0; i < 31; i++) {
    diag_where(wn, sizeof wn, m->regs[i]);
    DIAG("x%d = %016lx %s", i, (unsigned long)m->regs[i], wn);
    addrs[n++] = m->regs[i];
  }
  addrs[n++] = m->pc;
  addrs[n++] = m->sp;
  addrs[n++] = (unsigned long)info->si_addr;
  diag_words("lr", m->regs[30] - 32, 0, 5);
  diag_words("x16", m->regs[16], -2, 3);
  diag_words("x17", m->regs[17], -2, 3);
  diag_words("sp", m->sp, 0, 32);
  diag_maps(addrs, n);
  DIAG("end of diagnostics");
  sigaction(sig, sig == SIGSEGV ? &diag_old_segv : &diag_old_bus, NULL);
}

void hs_init_with_rtsopts(int *argc, char **argv[]);

void diag_hs_init_with_rtsopts(int *argc, char **argv[]) {
  static char *args[16];
  static char base_opt[48], value[PROP_VALUE_MAX];
  unsigned long rts = (unsigned long)&hs_init_with_rtsopts, residue = rts & ((1UL << 44) - 1), base = 0;
  int n = 0;
  for (int i = 0; i < *argc && n < 12; i++) args[n++] = (*argv)[i];
  if (__system_property_get("debug.simplex.heap", value) > 0 && strcmp(value, "default") != 0) {
    if (strcmp(value, "cover") == 0) base = (residue - (1UL << 30)) & ~((1UL << 20) - 1);
    if (strcmp(value, "avoid") == 0) base = (residue + (64UL << 30)) & ~((1UL << 20) - 1);
    if (base != 0) {
      snprintf(base_opt, sizeof base_opt, "-xb0x%lx", base);
      args[n++] = base_opt;
    }
    args[n++] = "-xr2G";
  }
  args[n] = NULL;
  DIAG("heap %s: hs_init_with_rtsopts %016lx, mod 2^44 %#lx, heap base %#lx", value[0] ? value : "default", rts, residue, base);
  for (int i = 0; i < n; i++) DIAG("rts argv[%d] = %s", i, args[i]);
  *argc = n;
  char **p = args;
  hs_init_with_rtsopts(argc, &p);
  *argv = p;
}

__attribute__((constructor)) static void diag_install(void) {
  char value[PROP_VALUE_MAX];
  if (__system_property_get("debug.simplex.handler", value) > 0 && strcmp(value, "0") == 0) {
    DIAG("signal handlers left out (pid %d)", getpid());
    return;
  }
  struct sigaction sa;
  memset(&sa, 0, sizeof sa);
  sa.sa_sigaction = diag_signal;
  sa.sa_flags = SA_SIGINFO | SA_ONSTACK;
  sigemptyset(&sa.sa_mask);
  sigaction(SIGSEGV, &sa, &diag_old_segv);
  sigaction(SIGBUS, &sa, &diag_old_bus);
  DIAG("signal handlers installed (pid %d)", getpid());
}
#endif
