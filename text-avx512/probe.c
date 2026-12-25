#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <cpuid.h>
#include <sys/types.h>

bool has_avx512_vl_bw(void);
ssize_t _hs_text_measure_off(const uint8_t *src, size_t off, size_t len, size_t cnt);

int main(void) {
  setvbuf(stdout, NULL, _IONBF, 0);
  uint32_t eax = 0, ebx = 0, ecx = 0, edx = 0;
  __get_cpuid(1, &eax, &ebx, &ecx, &edx);
  const int osxsave = (ecx >> 27) & 1;
  uint32_t xcr0 = 0, xcr0_hi = 0;
  if (osxsave) __asm__ ("xgetbv" : "=a" (xcr0), "=d" (xcr0_hi) : "c" (0));
  eax = ebx = ecx = edx = 0;
  __get_cpuid_count(7, 0, &eax, &ebx, &ecx, &edx);
  printf("cpuid.1:ecx.osxsave=%d xcr0=0x%x cpuid.7:ebx.avx512bw=%u avx512vl=%u\n",
         osxsave, xcr0, (ebx >> 30) & 1, (ebx >> 31) & 1);
  printf("has_avx512_vl_bw=%d\n", has_avx512_vl_bw());
  static uint8_t buf[4096];
  for (size_t i = 0; i < sizeof buf; i++) buf[i] = (i % 3 == 2) ? 'a' : (i % 3 == 0 ? 0xC3 : 0xA9);
  printf("measure_off(4095 bytes, cnt=5000)=%zd (expected -2730)\n",
         _hs_text_measure_off(buf, 0, sizeof buf - 1, 5000));
  printf("measure_off(4095 bytes, cnt=1000)=%zd (expected 1500)\n",
         _hs_text_measure_off(buf, 0, sizeof buf - 1, 1000));
  return 0;
}
