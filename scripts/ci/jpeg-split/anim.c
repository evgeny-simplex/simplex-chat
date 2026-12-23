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

int main(int argc, char **argv)
{
  const uint64_t timeout = 10000000000ull;
  const sandbox_limits limits = {(uint64_t)128 << 20, timeout, CALL_DISPLAY, INPUT_FILE};
  sandbox *session = NULL;
  sandbox_header header;
  sandbox_frames frames = {0};
  uint8_t *pixels, *data;
  uint32_t duration;
  double *frame_ms;
  size_t size;
  int count, i, status;

  if (argc < 6) {
    fprintf(stderr, "usage: %s <label> <animation> <box width> <box height> <frames>\n", argv[0]);
    return 2;
  }
  count = atoi(argv[5]);
  data = read_file(argv[2], &size);
  frame_ms = calloc(count, sizeof(double));
  status = sandbox_open(data, size, &limits, &session, &header);
  if (status == 0)
    status = sandbox_start(session, (uint32_t)atoi(argv[3]), (uint32_t)atoi(argv[4]), PLAYBACK_ANIMATION, timeout, &frames);
  if (status != 0 || !(pixels = malloc((size_t)frames.width * frames.height * 4))) {
    fprintf(stderr, "%s: status %d\n", argv[1], status);
    return 1;
  }
  for (i = -3; i < count; i++) {
    const double t0 = now_ms();

    if ((status = sandbox_next(session, timeout, PIXELS_RGBA, pixels, (size_t)frames.width * 4, frames.height, &duration)) != 0) {
      fprintf(stderr, "%s: status %d, %s\n", argv[1], status, sandbox_message(session));
      return 1;
    }
    if (i >= 0)
      frame_ms[i] = now_ms() - t0;
  }
  sandbox_close(session);
  printf("| %s | %u x %u | %u x %u | %.2f | %.2f | %.2f |\n", argv[1], header.width, header.height, frames.width, frames.height,
         percentile(frame_ms, count, 50), percentile(frame_ms, count, 90), 2.0 * frames.width * frames.height * 4 / 1048576);
  return 0;
}
