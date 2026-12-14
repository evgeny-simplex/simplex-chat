#include <libproc.h>
#include <mach/mach_time.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/resource.h>

int main(int argc, char **argv) {
    if (argc != 2) {
        fprintf(stderr, "usage: %s <pid>\n", argv[0]);
        return 2;
    }
    struct rusage_info_v4 ri;
    if (proc_pid_rusage(atoi(argv[1]), RUSAGE_INFO_V4, (rusage_info_t *)&ri) != 0) {
        perror("proc_pid_rusage");
        return 1;
    }
    mach_timebase_info_data_t tb;
    mach_timebase_info(&tb);
    double cpu_s = (double)(ri.ri_user_time + ri.ri_system_time) * tb.numer / tb.denom / 1e9;
    printf("{\"phys_footprint\": %llu, \"lifetime_max_phys_footprint\": %llu, \"resident_size\": %llu, \"cpu_s\": %.3f, \"timebase\": \"%u/%u\"}\n",
           ri.ri_phys_footprint, ri.ri_lifetime_max_phys_footprint, ri.ri_resident_size, cpu_s, tb.numer, tb.denom);
    return 0;
}
