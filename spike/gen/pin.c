#define _GNU_SOURCE

#include "gen.h"

#ifndef __linux__

int simplex_gen_pin_little(void) {
  return 0;
}

#else

#include <sched.h>
#include <stdio.h>

#define CORTEX_A55 0xd05

int simplex_gen_pin_little(void) {
  FILE *f = fopen("/proc/cpuinfo", "r");
  if (f == NULL) return 0;
  cpu_set_t set;
  CPU_ZERO(&set);
  char line[256];
  int cpu = -1, n = 0;
  unsigned part;
  while (fgets(line, sizeof line, f) != NULL) {
    if (sscanf(line, "processor : %d", &cpu) == 1) continue;
    if (cpu >= 0 && cpu < CPU_SETSIZE && sscanf(line, "CPU part : %x", &part) == 1 && part == CORTEX_A55) {
      CPU_SET(cpu, &set);
      n++;
    }
  }
  fclose(f);
  return n > 0 && sched_setaffinity(0, sizeof set, &set) == 0 ? n : 0;
}

#endif
