//
//  hs_init.c
//  SimpleXChat
//
//  Created by Evgeny on 22/11/2023.
//  Copyright © 2023 SimpleX Chat. All rights reserved.
//

#include "hs_init.h"
#include <errno.h>
#include <stdarg.h>
#include <stdio.h>
#include <sys/mman.h>
#include <mach/mach.h>

#define GIB (1024.0 * 1024.0 * 1024.0)
#define RESERVATION (((size_t)4 << 30) + ((size_t)2 << 20))
#define MAX_RESERVATIONS 16

static size_t append(char *out, size_t size, size_t used, const char *format, ...) {
    va_list args;
    int n;
    if (used >= size) return used;
    va_start(args, format);
    n = vsnprintf(out + used, size - used, format, args);
    va_end(args);
    return n < 0 ? used : used + (size_t)n;
}

void measure_address_space(const char *process, char *out, size_t size) {
    task_vm_info_data_t vm;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    kern_return_t kr = task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vm, &count);
    uint64_t end = kr == KERN_SUCCESS ? vm.max_address : 0;
    size_t used = append(out, size, 0, "%s: task_info %d, count %u, addresses %.3f to %.3f GiB, physical footprint %.1f MiB; free gaps of 256 MiB or more:",
                         process, kr, count, kr == KERN_SUCCESS ? vm.min_address / GIB : -1.0, end / GIB,
                         kr == KERN_SUCCESS ? vm.phys_footprint / 1048576.0 : -1.0);
    vm_address_t address = 0, previous = 0;
    for (;;) {
        vm_size_t region = 0;
        vm_region_basic_info_data_64_t info;
        mach_msg_type_number_t info_count = VM_REGION_BASIC_INFO_COUNT_64;
        mach_port_t object = MACH_PORT_NULL;
        if (vm_region_64(mach_task_self(), &address, &region, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&info, &info_count, &object) != KERN_SUCCESS)
            break;
        if (address - previous >= ((vm_size_t)256 << 20))
            used = append(out, size, used, " %.3f-%.3f", previous / GIB, address / GIB);
        previous = address + region;
        address = previous;
    }
    if (end > previous && end - previous >= ((uint64_t)256 << 20))
        used = append(out, size, used, " %.3f-%.3f", previous / GIB, end / GIB);
    used = append(out, size, used, " (last region ends at %.3f GiB)", previous / GIB);

    void *reserved[MAX_RESERVATIONS];
    int n = 0, error = 0;
    while (n < MAX_RESERVATIONS) {
        void *p = mmap(NULL, RESERVATION, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
        if (p == MAP_FAILED) {
            error = errno;
            break;
        }
        reserved[n++] = p;
    }
    used = append(out, size, used, "; reservations of 4 GiB + 2 MiB: %d, then errno %d", n, error);
    for (int i = 0; i < n; i++) {
        used = append(out, size, used, " %s%.3f", i ? "" : "at ", (uintptr_t)reserved[i] / GIB);
        munmap(reserved[i], RESERVATION);
    }

    size_t low = 0, high = (size_t)64 << 30, step = (size_t)64 << 20;
    while (high - low > step) {
        size_t middle = low + ((high - low) / 2 + step - 1) / step * step;
        void *p = mmap(NULL, middle, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
        if (p == MAP_FAILED) {
            high = middle;
        } else {
            munmap(p, middle);
            low = middle;
        }
    }
    append(out, size, used, "; largest single reservation %.3f GiB", low / GIB);
}

extern void hs_init_with_rtsopts(int * argc, char **argv[]);

void haskell_init(void) {
    int argc = 5;
    char *argv[] = {
        "simplex",
        "+RTS", // requires `hs_init_with_rtsopts`
        "-A64m", // chunk size for new allocations
        "-H64m", // initial heap size
        "-xn", // non-moving GC
        0
    };
    char **pargv = argv;
    hs_init_with_rtsopts(&argc, &pargv);
}

void haskell_init_nse(void) {
    int argc = 7;
    char *argv[] = {
        "simplex",
        "+RTS", // requires `hs_init_with_rtsopts`
        "-A256k", // chunk size for new allocations
        "-H512k", // initial heap size
        "-F0.5", // heap growth triggering GC
        "-Fd0.3", // memory return
        "-c", // compacting garbage collector
        0
    };
    char **pargv = argv;
    hs_init_with_rtsopts(&argc, &pargv);
}

void haskell_init_se(void) {
    int argc = 7;
    char *argv[] = {
        "simplex",
        "+RTS", // requires `hs_init_with_rtsopts`
        "-A1m", // chunk size for new allocations
        "-H1m", // initial heap size
        "-F0.5", // heap growth triggering GC
        "-Fd1", // memory return
        "-c", // compacting garbage collector
        0
    };
    char **pargv = argv;
    hs_init_with_rtsopts(&argc, &pargv);
}
