#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "sandbox.h"

static double now_ms(void)
{
  struct timespec t;

  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec * 1e3 + t.tv_nsec / 1e6;
}

static int by_value(const void *a, const void *b)
{
  const double x = *(const double *)a, y = *(const double *)b;

  return (x > y) - (x < y);
}

static double percentile(double *values, int count, int percent)
{
  qsort(values, count, sizeof(*values), by_value);
  return values[(count - 1) * percent / 100];
}

static uint8_t *read_file(const char *path, size_t *size)
{
  FILE *f = fopen(path, "rb");
  uint8_t *data;

  if (!f || fseek(f, 0, SEEK_END) != 0) {
    perror(path);
    exit(1);
  }
  *size = (size_t)ftell(f);
  rewind(f);
  data = malloc(*size);
  if (!data || fread(data, 1, *size, f) != *size) {
    perror(path);
    exit(1);
  }
  fclose(f);
  return data;
}

static void write_rgba(const char *path, const uint8_t *pixels, uint32_t width, uint32_t height)
{
  FILE *f = fopen(path, "wb");

  if (!f || fprintf(f, "%u %u\n", width, height) < 0 || fwrite(pixels, 4, (size_t)width * height, f) != (size_t)width * height) {
    perror(path);
    exit(1);
  }
  fclose(f);
}

int main(int argc, char **argv)
{
  const uint64_t timeout = 10000000000ull;
  const sandbox_limits limits = {(uint64_t)(getenv("SPLIT_MEMORY_MB") ? atoi(getenv("SPLIT_MEMORY_MB")) : 128) << 20, timeout, CALL_DISPLAY, INPUT_FILE};
  const char *label, *path;
  uint32_t box_width, box_height, width = 0, height = 0;
  int rounds, i;
  size_t size;
  uint8_t *data;
  double *open_ms, *start_ms, *next_ms, *close_ms, *total_ms;

  if (argc < 6) {
    fprintf(stderr, "usage: %s <label> <picture> <box width> <box height> <rounds> [<rgba output>]\n", argv[0]);
    return 2;
  }
  label = argv[1];
  path = argv[2];
  box_width = (uint32_t)atoi(argv[3]);
  box_height = (uint32_t)atoi(argv[4]);
  rounds = atoi(argv[5]);
  data = read_file(path, &size);
  open_ms = calloc(rounds, sizeof(double));
  start_ms = calloc(rounds, sizeof(double));
  next_ms = calloc(rounds, sizeof(double));
  close_ms = calloc(rounds, sizeof(double));
  total_ms = calloc(rounds, sizeof(double));
  for (i = -3; i < rounds; i++) {
    sandbox *session = NULL;
    sandbox_header header;
    sandbox_frames frames = {0};
    uint8_t *pixels = NULL;
    uint32_t duration;
    double t0, t1, t2, t3, t4;
    int status;

    t0 = now_ms();
    status = sandbox_open(data, size, &limits, &session, &header);
    t1 = now_ms();
    if (status == 0)
      status = sandbox_start(session, box_width, box_height, PLAYBACK_STILL, timeout, &frames);
    if (status == 0 && !(pixels = malloc((size_t)frames.width * frames.height * 4)))
      status = SANDBOX_OUT_OF_MEMORY;
    t2 = now_ms();
    if (status == 0)
      status = sandbox_next(session, timeout, PIXELS_RGBA, pixels, (size_t)frames.width * 4, frames.height, &duration);
    t3 = now_ms();
    if (status != 0) {
      fprintf(stderr, "%s: status %d, %s\n", label, status, session ? sandbox_message(session) : sandbox_status_message(status));
      return 1;
    }
    sandbox_close(session);
    t4 = now_ms();
    width = frames.width;
    height = frames.height;
    if (i == rounds - 1 && argc > 6)
      write_rgba(argv[6], pixels, width, height);
    free(pixels);
    if (i >= 0) {
      open_ms[i] = t1 - t0;
      start_ms[i] = t2 - t1;
      next_ms[i] = t3 - t2;
      close_ms[i] = t4 - t3;
      total_ms[i] = t4 - t0;
    }
  }
  printf("SPLIT | %s | %u x %u | %.2f | %.2f | %.2f | %.2f | %.2f | %.2f |\n", label, width, height, percentile(open_ms, rounds, 50),
         percentile(start_ms, rounds, 50), percentile(next_ms, rounds, 50), percentile(close_ms, rounds, 50), percentile(total_ms, rounds, 50),
         percentile(total_ms, rounds, 90));
  return 0;
}
