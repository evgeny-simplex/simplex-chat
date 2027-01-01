#include <mach/mach.h>
#include <mach/mach_time.h>
#include <mach/mach_vm.h>
#include <mach/vm_page_size.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/sysctl.h>

#define MIB (1024.0 * 1024.0)

static const size_t total = (size_t)256 << 20;
static const size_t middle_offset = (size_t)64 << 20;
static const size_t middle_size = (size_t)128 << 20;

static void fill(char *p, size_t n, uint64_t seed)
{
    uint64_t x = seed * 0x9e3779b97f4a7c15ull | 1;
    for (size_t i = 0; i + 8 <= n; i += 8) {
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        memcpy(p + i, &x, 8);
    }
}

static void report(char variant, const char *step, char *first_piece)
{
    task_vm_info_data_t t;
    mach_msg_type_number_t tn = TASK_VM_INFO_COUNT;
    task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&t, &tn);

    vm_statistics64_data_t h;
    mach_msg_type_number_t hn = HOST_VM_INFO64_COUNT;
    host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&h, &hn);
    double pg = (double)vm_kernel_page_size;

    double obj_resident = -1;
    int obj_refs = -1, share_mode = -1;
    if (first_piece != NULL) {
        mach_vm_address_t a = (mach_vm_address_t)first_piece;
        mach_vm_size_t s = 0;
        vm_region_top_info_data_t top;
        mach_msg_type_number_t cn = VM_REGION_TOP_INFO_COUNT;
        mach_port_t obj = MACH_PORT_NULL;
        if (mach_vm_region(mach_task_self(), &a, &s, VM_REGION_TOP_INFO, (vm_region_info_t)&top, &cn, &obj) == KERN_SUCCESS) {
            obj_resident = (double)(top.private_pages_resident + top.shared_pages_resident) * (double)vm_page_size / MIB;
            obj_refs = (int)top.ref_count;
            share_mode = top.share_mode;
        }
    }

    printf("%c %-18s footprint=%8.1f internal=%8.1f compressed=%8.1f | host internal=%8.1f compressor=%8.1f free=%8.1f | object resident=%8.1f refs=%d share_mode=%d\n",
           variant, step,
           t.phys_footprint / MIB, t.internal / MIB, t.compressed / MIB,
           h.internal_page_count * pg / MIB, h.compressor_page_count * pg / MIB, h.free_count * pg / MIB,
           obj_resident, obj_refs, share_mode);
    fflush(stdout);
}

static void pressure(char variant, char *first_piece)
{
    uint64_t memsize = 0;
    size_t len = sizeof(memsize);
    sysctlbyname("hw.memsize", &memsize, &len, NULL, 0);
    vm_statistics64_data_t h;
    mach_msg_type_number_t hn = HOST_VM_INFO64_COUNT;
    host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&h, &hn);
    uint64_t compressor0 = h.compressor_page_count;
    const size_t chunk = (size_t)256 << 20;
    char *chunks[256];
    int n = 0;
    while (n < 256 && (uint64_t)n * chunk < memsize + ((uint64_t)2 << 30)) {
        char *c = mmap(NULL, chunk, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
        if (c == MAP_FAILED) {
            break;
        }
        fill(c, chunk, 100 + n);
        chunks[n++] = c;
        hn = HOST_VM_INFO64_COUNT;
        host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&h, &hn);
        if ((h.compressor_page_count - compressor0) * (uint64_t)vm_kernel_page_size >= ((uint64_t)1 << 30)) {
            break;
        }
    }
    printf("%c ballast %d MiB\n", variant, n * 256);
    report(variant, "under pressure", first_piece);
    for (int i = 0; i < n; i++) {
        munmap(chunks[i], chunk);
    }
    report(variant, "ballast released", first_piece);
}

static double now_us(void)
{
    static mach_timebase_info_data_t tb;
    if (tb.denom == 0) {
        mach_timebase_info(&tb);
    }
    return (double)mach_absolute_time() * tb.numer / tb.denom / 1000.0;
}

static double advise_all(char *base, size_t size, int n, int advice)
{
    double t0 = now_us();
    for (int i = 0; i < n; i++) {
        if (madvise(base + (size_t)i * size, size, advice) != 0) {
            perror("madvise");
            break;
        }
    }
    return (now_us() - t0) / n;
}

static double touch_all(char *base, size_t bytes)
{
    volatile char *v = base;
    double t0 = now_us();
    for (size_t off = 0; off < bytes; off += vm_page_size) {
        v[off] = (char)(off >> 14);
    }
    return (now_us() - t0) / (double)(bytes / vm_page_size);
}

static void timing(char *p)
{
    static const size_t sizes[] = {(size_t)16 << 10, (size_t)64 << 10, (size_t)1 << 20};
    char *m = p + middle_offset;
    for (unsigned k = 0; k < sizeof(sizes) / sizeof(sizes[0]); k++) {
        size_t size = sizes[k];
        int n = middle_size / size < 1000 ? (int)(middle_size / size) : 1000;
        size_t bytes = (size_t)n * size;

        fill(m, bytes, 3);
        double touch_plain = touch_all(m, bytes);
        double reusable = advise_all(m, size, n, MADV_FREE_REUSABLE);
        double touch_released = touch_all(m, bytes);
        double reuse_after_store = advise_all(m, size, n, MADV_FREE_REUSE);

        fill(m, bytes, 4);
        advise_all(m, size, n, MADV_FREE_REUSABLE);
        double reuse_before_store = advise_all(m, size, n, MADV_FREE_REUSE);
        double touch_reused = touch_all(m, bytes);

        double reuse_unreleased = advise_all(m, size, n, MADV_FREE_REUSE);
        madvise(p, middle_offset, MADV_FREE_REUSABLE);
        double reuse_unreleased_other = advise_all(m, size, n, MADV_FREE_REUSE);
        madvise(p, middle_offset, MADV_FREE_REUSE);

        printf("i size=%zuK calls=%d us/call: reusable=%.2f reuse_after_store=%.2f reuse_before_store=%.2f"
               " reuse_unreleased=%.2f reuse_unreleased_other_reusable=%.2f"
               " | us/page: store=%.3f store_after_reusable=%.3f store_after_reuse=%.3f\n",
               size >> 10, n, reusable, reuse_after_store, reuse_before_store,
               reuse_unreleased, reuse_unreleased_other,
               touch_plain, touch_released, touch_reused);
        fflush(stdout);
    }
    report('i', "after timing", p);
}

static double footprint_kib(void)
{
    task_vm_info_data_t t;
    mach_msg_type_number_t tn = TASK_VM_INFO_COUNT;
    task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&t, &tn);
    return t.phys_footprint / 1024.0;
}

static void unaligned(char *p)
{
    char *m = p + middle_offset;
    size_t size = (size_t)1 << 20;
    size_t edge = 4096;

    fill(m, size, 5);
    double written = footprint_kib();
    madvise(m, size, MADV_FREE_REUSABLE);
    double released = footprint_kib();
    fill(m, size, 6);
    double stored = footprint_kib();
    int r = madvise(m + edge, size - 2 * edge, MADV_FREE_REUSE);
    int e = r != 0 ? errno : 0;
    double reused = footprint_kib();
    printf("j unaligned REUSE: result=%d errno=%d | KiB against written: released=%+.0f stored=%+.0f reused=%+.0f\n",
           r, e, released - written, stored - written, reused - written);

    fill(m, size, 7);
    written = footprint_kib();
    r = madvise(m + edge, size - 2 * edge, MADV_FREE_REUSABLE);
    e = r != 0 ? errno : 0;
    released = footprint_kib();
    madvise(m, size, MADV_FREE_REUSE);
    printf("j unaligned REUSABLE: result=%d errno=%d | KiB against written: released=%+.0f (page %zu KiB)\n",
           r, e, released - written, (size_t)vm_page_size / 1024);
    fflush(stdout);
}

int main(int argc, char **argv)
{
    if (argc < 2) {
        fprintf(stderr, "usage: %s a|b|c|d|e|f|g|h|i|j [pressure]\n", argv[0]);
        return 2;
    }
    char variant = argv[1][0];
    int with_pressure = argc > 2;
    char *p = mmap(NULL, total, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
    if (p == MAP_FAILED) {
        perror("mmap");
        return 1;
    }
    char *m = p + middle_offset;
    report(variant, "mapped", p);
    fill(p, total, 1);
    report(variant, "written", p);
    if (variant == 'i') {
        timing(p);
        munmap(p, total);
        return 0;
    }
    if (variant == 'j') {
        unaligned(p);
        munmap(p, total);
        return 0;
    }

    mach_vm_address_t addr = (mach_vm_address_t)m;
    switch (variant) {
    case 'a':
    case 'f':
        if (mmap(m, middle_size, PROT_READ | PROT_WRITE, MAP_FIXED | MAP_ANON | MAP_PRIVATE, -1, 0) == MAP_FAILED) {
            perror("mmap MAP_FIXED");
        }
        break;
    case 'g':
        if (mach_vm_deallocate(mach_task_self(), addr, middle_size) != KERN_SUCCESS) {
            fprintf(stderr, "mach_vm_deallocate failed\n");
        }
        break;
    case 'h':
        if (mach_vm_deallocate(mach_task_self(), (mach_vm_address_t)p, total) != KERN_SUCCESS) {
            fprintf(stderr, "mach_vm_deallocate failed\n");
        }
        p = NULL;
        break;
    case 'b':
    case 'c':
        if (madvise(m, middle_size, MADV_FREE_REUSABLE) != 0) {
            perror("madvise MADV_FREE_REUSABLE");
        }
        break;
    case 'd':
        if (mach_vm_deallocate(mach_task_self(), addr, middle_size) != KERN_SUCCESS
            || mach_vm_allocate(mach_task_self(), &addr, middle_size, VM_FLAGS_FIXED) != KERN_SUCCESS) {
            fprintf(stderr, "mach_vm_deallocate or mach_vm_allocate failed\n");
        }
        break;
    case 'e':
        munmap(p, total);
        p = NULL;
        break;
    }
    report(variant, "released", p);

    if (with_pressure && p != NULL) {
        pressure(variant, p);
    }
    if (variant == 'a' || variant == 'c' || variant == 'd' || variant == 'f') {
        fill(m, middle_size, 2);
        report(variant, "written again", p);
    }
    if (variant == 'f') {
        if (mmap(m, middle_size, PROT_READ | PROT_WRITE, MAP_FIXED | MAP_ANON | MAP_PRIVATE, -1, 0) == MAP_FAILED) {
            perror("mmap MAP_FIXED");
        }
        report(variant, "released again", p);
    }
    if (variant == 'c') {
        if (madvise(m, middle_size, MADV_FREE_REUSE) != 0) {
            perror("madvise MADV_FREE_REUSE");
        }
        report(variant, "reused", p);
    }
    if (p != NULL) {
        munmap(p, total);
        report(variant, "unmapped", NULL);
    }
    return 0;
}
