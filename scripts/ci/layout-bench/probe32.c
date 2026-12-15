#include <stdio.h>
#include <sys/utsname.h>

int main(void) {
  struct utsname u;
  if (uname(&u) != 0) {
    return 2;
  }
  printf("pointer size %u bytes, machine %s, kernel %s %s\n", (unsigned)sizeof(void *), u.machine, u.sysname, u.release);
  return sizeof(void *) == 4 ? 0 : 1;
}
