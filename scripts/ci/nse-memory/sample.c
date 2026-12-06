#include <libproc.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/time.h>
#include <unistd.h>

static long long now_ms(void) {
    struct timeval tv;
    gettimeofday(&tv, NULL);
    return tv.tv_sec * 1000LL + tv.tv_usec / 1000;
}

static pid_t find_process(const char *path_part, const char *exe_suffix, int print_all) {
    int n = proc_listallpids(NULL, 0);
    if (n <= 0) return 0;
    int cap = n + 256;
    pid_t *pids = calloc(cap, sizeof(pid_t));
    n = proc_listallpids(pids, cap * (int)sizeof(pid_t));
    pid_t found = 0;
    char path[PROC_PIDPATHINFO_MAXSIZE];
    size_t suffix_len = strlen(exe_suffix);
    for (int i = 0; i < n && (print_all || !found); i++) {
        if (pids[i] <= 0) continue;
        int len = proc_pidpath(pids[i], path, sizeof(path));
        if (len <= 0 || (size_t)len < suffix_len) continue;
        if (strstr(path, path_part) && strcmp(path + len - suffix_len, exe_suffix) == 0) {
            found = pids[i];
            if (print_all) printf("%d\n", found);
        }
    }
    free(pids);
    return found;
}

int main(int argc, char **argv) {
    if (argc == 3) {
        find_process(argv[1], argv[2], 1);
        return 0;
    }
    if (argc != 6) {
        fprintf(stderr, "usage: %s <path part> <executable suffix> [<wait s> <sample s> <csv>]\n", argv[0]);
        return 2;
    }
    const char *path_part = argv[1];
    const char *exe_suffix = argv[2];
    long long wait_ms = atoll(argv[3]) * 1000;
    long long sample_ms = atoll(argv[4]) * 1000;
    FILE *csv = fopen(argv[5], "w");
    if (!csv) {
        perror(argv[5]);
        return 2;
    }
    long long start = now_ms();
    pid_t pid = 0;
    while (!(pid = find_process(path_part, exe_suffix, 0))) {
        if (now_ms() - start > wait_ms) {
            fprintf(stderr, "no process %s in %s after %s s\n", exe_suffix, path_part, argv[3]);
            return 1;
        }
        usleep(2000);
    }
    long long found = now_ms();
    printf("%d\n", pid);
    fflush(stdout);
    fprintf(csv, "epoch_ms,phys_footprint,lifetime_max_phys_footprint,resident_size,wired_size\n");
    struct rusage_info_v4 ri;
    while (now_ms() - found < sample_ms) {
        if (proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&ri) != 0) {
            fprintf(stderr, "process %d ended after %lld ms\n", pid, now_ms() - found);
            break;
        }
        fprintf(csv, "%lld,%llu,%llu,%llu,%llu\n", now_ms(), ri.ri_phys_footprint, ri.ri_lifetime_max_phys_footprint,
                ri.ri_resident_size, ri.ri_wired_size);
        fflush(csv);
        usleep(10000);
    }
    fclose(csv);
    return 0;
}
