#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

static void show_cmdline(void) {
  char line[4096];
  FILE *f = fopen("/proc/cmdline", "r");
  if (f && fgets(line, sizeof line, f)) printf("init: cmdline: %s", line);
  if (f) fclose(f);
}

static void show_flags(void) {
  static const char *wanted[] = { "xsave", "avx", "avx2", "avx512f", "avx512bw", "avx512vl" };
  static char line[16384];
  FILE *f = fopen("/proc/cpuinfo", "r");
  if (!f) return;
  printf("init: kernel cpuinfo flags:");
  while (fgets(line, sizeof line, f)) {
    if (strncmp(line, "flags", 5) != 0) continue;
    for (char *t = strtok(strchr(line, ':') + 1, " \n"); t; t = strtok(NULL, " \n"))
      for (size_t i = 0; i < sizeof wanted / sizeof *wanted; i++)
        if (strcmp(t, wanted[i]) == 0) printf(" %s", t);
    break;
  }
  printf("\n");
  fclose(f);
}

int main(void) {
  mkdir("/dev", 0755);
  mkdir("/proc", 0755);
  mount("devtmpfs", "/dev", "devtmpfs", 0, NULL);
  mount("proc", "/proc", "proc", 0, NULL);
  int fd = open("/dev/console", O_RDWR);
  if (fd >= 0) {
    dup2(fd, 0);
    dup2(fd, 1);
    dup2(fd, 2);
  }
  setvbuf(stdout, NULL, _IONBF, 0);
  show_cmdline();
  show_flags();
  const char *probes[] = { "/probe-base", "/probe-patched" };
  for (size_t i = 0; i < sizeof probes / sizeof *probes; i++) {
    printf("init: run %s\n", probes[i]);
    pid_t pid = fork();
    if (pid == 0) {
      execl(probes[i], probes[i], (char *)NULL);
      _exit(127);
    }
    int status = 0;
    waitpid(pid, &status, 0);
    if (WIFSIGNALED(status)) printf("init: %s killed by signal %d\n", probes[i], WTERMSIG(status));
    else printf("init: %s exit %d\n", probes[i], WEXITSTATUS(status));
  }
  sync();
  reboot(RB_POWER_OFF);
  return 0;
}
