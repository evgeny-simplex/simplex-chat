#include <stdio.h>

#include "stream.h"

int main(void) {
  if (simplex_stream_open(1, 1024) != 0) return 1;
  uint32_t s = 1;
  for (int i = 0; i < 3; i++) {
    uint64_t t = simplex_stream_now();
    int ready = simplex_stream_wait(&s, 1, 50000000);
    printf("a wait of 50 ms on an empty stream returned %d after %.2f ms\n", ready, (double)(simplex_stream_now() - t) / 1e6);
  }
  return 0;
}
