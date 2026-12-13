#include <dlfcn.h>
#include <stdio.h>

int main(int argc, char **argv) {
    for (int i = 1; i < argc; i++) {
        void *h = dlopen(argv[i], RTLD_NOW | RTLD_LOCAL | RTLD_FIRST);
        printf("dlopen %s: %s\n", argv[i], h ? "loaded" : dlerror());
    }
    return 0;
}
