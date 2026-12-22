#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <jpeglib.h>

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

static uint8_t *decode(const uint8_t *data, size_t size, unsigned int num, unsigned int denom, uint32_t *width, uint32_t *height)
{
  struct jpeg_decompress_struct cinfo;
  struct jpeg_error_mgr jerr;
  JSAMPROW rows[16];
  uint8_t *pixels;
  size_t stride;
  int i, count;

  cinfo.err = jpeg_std_error(&jerr);
  jpeg_create_decompress(&cinfo);
  jpeg_mem_src(&cinfo, data, (unsigned long)size);
  jpeg_read_header(&cinfo, TRUE);
  cinfo.scale_num = num;
  cinfo.scale_denom = denom;
  cinfo.out_color_space = JCS_EXT_RGBA;
  cinfo.dct_method = JDCT_ISLOW;
  cinfo.do_fancy_upsampling = TRUE;
  jpeg_start_decompress(&cinfo);
  *width = cinfo.output_width;
  *height = cinfo.output_height;
  stride = (size_t)cinfo.output_width * 4;
  pixels = malloc(stride * cinfo.output_height);
  while (cinfo.output_scanline < cinfo.output_height) {
    count = (int)(cinfo.output_height - cinfo.output_scanline < 16 ? cinfo.output_height - cinfo.output_scanline : 16);
    for (i = 0; i < count; i++)
      rows[i] = pixels + (cinfo.output_scanline + i) * stride;
    jpeg_read_scanlines(&cinfo, rows, (JDIMENSION)count);
  }
  jpeg_finish_decompress(&cinfo);
  jpeg_destroy_decompress(&cinfo);
  return pixels;
}

int main(int argc, char **argv)
{
  const char *label;
  unsigned int num, denom;
  uint32_t width = 0, height = 0;
  int rounds, i;
  size_t size;
  uint8_t *data, *pixels;
  double *decode_ms;

  if (argc < 6) {
    fprintf(stderr, "usage: %s <label> <picture> <scale numerator> <scale denominator> <rounds> [<rgba output>]\n", argv[0]);
    return 2;
  }
  label = argv[1];
  data = read_file(argv[2], &size);
  num = (unsigned int)atoi(argv[3]);
  denom = (unsigned int)atoi(argv[4]);
  rounds = atoi(argv[5]);
  decode_ms = calloc(rounds, sizeof(double));
  for (i = -3; i < rounds; i++) {
    const double start = now_ms();

    pixels = decode(data, size, num, denom, &width, &height);
    if (i >= 0)
      decode_ms[i] = now_ms() - start;
    if (i == rounds - 1 && argc > 6) {
      FILE *f = fopen(argv[6], "wb");

      if (!f || fprintf(f, "%u %u\n", width, height) < 0 || fwrite(pixels, 4, (size_t)width * height, f) != (size_t)width * height) {
        perror(argv[6]);
        return 1;
      }
      fclose(f);
    }
    free(pixels);
  }
  printf("NATIVE | %s | %u x %u | %.2f | %.2f |\n", label, width, height, percentile(decode_ms, rounds, 50), percentile(decode_ms, rounds, 90));
  return 0;
}
