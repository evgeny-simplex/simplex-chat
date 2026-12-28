#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE
#endif
#include <errno.h>
#include <stdint.h>
#ifndef _WIN32
#include <time.h>
#include <unistd.h>
#endif
#ifdef __linux__
#include <fcntl.h>
#include <sched.h>
#include <stdio.h>
#endif
#ifdef __APPLE__
#include <dlfcn.h>
#include <libproc.h>
#include <pthread.h>
#endif

#ifdef __APPLE__
#ifndef RUSAGE_INFO_V6
#define RUSAGE_INFO_V6 6
#endif

typedef struct {
  struct rusage_info_v4 v4;
  uint64_t flags;
  uint64_t user_ptime;
  uint64_t system_ptime;
  uint64_t pinstructions;
  uint64_t pcycles;
  uint64_t energy_nj;
  uint64_t penergy_nj;
  uint64_t secure_time_in_system;
  uint64_t secure_ptime_in_system;
  uint64_t reserved[12];
} RusageInfoV6;
#endif

int chat_bench_set_thread(uint64_t cpu_mask, int qos)
{
#ifdef __linux__
  cpu_set_t cpus;
  int cpu;

  (void)qos;
  CPU_ZERO(&cpus);
  for (cpu = 0; cpu < CPU_SETSIZE; cpu++)
    if (cpu_mask == 0 || (cpu < 64 && ((cpu_mask >> cpu) & 1)))
      CPU_SET(cpu, &cpus);
  return sched_setaffinity(0, sizeof(cpus), &cpus) == 0 ? 0 : -errno;
#elif defined(__APPLE__)
  (void)cpu_mask;
  return -pthread_set_qos_class_self_np(qos ? (qos_class_t)qos : QOS_CLASS_DEFAULT, 0);
#else
  (void)cpu_mask;
  (void)qos;
  return -ENOSYS;
#endif
}

int chat_bench_current_cpu(void)
{
#ifdef __linux__
  return sched_getcpu();
#elif defined(__APPLE__)
  size_t cpu;

  return pthread_cpu_number_np(&cpu) == 0 ? (int)cpu : -1;
#else
  return -1;
#endif
}

#ifndef _WIN32
static int64_t clock_ns(clockid_t clock)
{
  struct timespec t;

  return clock_gettime(clock, &t) == 0 ? (int64_t)t.tv_sec * 1000000000 + t.tv_nsec : -1;
}
#endif

int64_t chat_bench_thread_cpu_ns(void)
{
#ifdef _WIN32
  return -1;
#else
  return clock_ns(CLOCK_THREAD_CPUTIME_ID);
#endif
}

int64_t chat_bench_process_cpu_ns(void)
{
#ifdef _WIN32
  return -1;
#else
  return clock_ns(CLOCK_PROCESS_CPUTIME_ID);
#endif
}

int64_t chat_bench_peak_memory(void)
{
#ifdef __linux__
  FILE *status = fopen("/proc/self/status", "r");
  char line[256];
  long long kib = -1;

  if (!status)
    return -1;
  while (kib < 0 && fgets(line, sizeof(line), status))
    sscanf(line, "VmHWM: %lld kB", &kib);
  fclose(status);
  return kib < 0 ? -1 : (int64_t)kib * 1024;
#elif defined(__APPLE__)
  struct rusage_info_v4 usage;

  if (proc_pid_rusage(getpid(), RUSAGE_INFO_V4, (rusage_info_t *)&usage) != 0)
    return -1;
  return (int64_t)(usage.ri_interval_max_phys_footprint ? usage.ri_interval_max_phys_footprint : usage.ri_lifetime_max_phys_footprint);
#else
  return -1;
#endif
}

int chat_bench_reset_peak_memory(void)
{
#ifdef __linux__
  const int fd = open("/proc/self/clear_refs", O_WRONLY);
  int status;

  if (fd < 0)
    return -errno;
  status = write(fd, "5", 1) == 1 ? 0 : -errno;
  close(fd);
  return status;
#elif defined(__APPLE__)
  int (*reset)(pid_t) = (int (*)(pid_t))dlsym(RTLD_DEFAULT, "proc_reset_footprint_interval");

  if (!reset)
    return -ENOSYS;
  return reset(getpid()) == 0 ? 0 : -errno;
#else
  return -ENOSYS;
#endif
}

int64_t chat_bench_energy_nj(void)
{
#ifdef __APPLE__
  RusageInfoV6 usage;

  return proc_pid_rusage(getpid(), RUSAGE_INFO_V6, (rusage_info_t *)&usage) == 0 ? (int64_t)usage.energy_nj : -1;
#else
  return -1;
#endif
}
