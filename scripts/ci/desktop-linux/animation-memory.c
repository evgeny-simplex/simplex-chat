#define _GNU_SOURCE
#include <dlfcn.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static const char *probe_step = "start";
static int probe_index = -1;
static uint8_t *probe_buffer;
static size_t probe_size;

static void probe_fault(int signal, siginfo_t *info, void *context) {
    char text[256];
    int n;
    (void)context;
    n = snprintf(text, sizeof text, "PROBE signal %d at %p during %s %d; frame buffer %p-%p\n", signal, info->si_addr, probe_step, probe_index,
                 (void *)probe_buffer, (void *)(probe_buffer + probe_size));
    write(1, text, (size_t)n);
    _exit(3);
}

static void probe_maps(void) {
    char line[512];
    FILE *maps = fopen("/proc/self/maps", "r");
    Dl_info info;
    void *symbol = dlsym(RTLD_DEFAULT, "chat_image_open_file");
    if (symbol && dladdr(symbol, &info)) printf("PROBE libsimplex base %p\n", info.dli_fbase);
    while (maps && fgets(line, sizeof line, maps))
        if (strstr(line, "libsimplex") || strstr(line, "libsupport") || strstr(line, ".bss")) printf("PROBE map %s", line);
    if (maps) fclose(maps);
}

typedef struct {
    int32_t width;
    int32_t height;
    int32_t frame_count;
    int32_t loop_count;
    int32_t has_alpha;
    int32_t status;
    int32_t colour_profile;
} chat_image_info;

#define RECEIVED_MEMORY_MIB 128

#ifdef __ANDROID__
void __svfscanf(void) {}
void __vfwscanf(void) {}
void __memset_chk_fail(void) {}
void __strcpy_chk_generic(void) {}
void __strcat_chk_generic(void) {}
void __libc_globals(void) {}
void __rel_iplt_start(void) {}
void reallocarray(void) {}
#endif

extern void hs_init_with_rtsopts(int *argc, char **argv[]);
extern void hs_exit(void);
extern void *chat_image_open_file(const char *path, const char *key, const char *nonce, int max_w, int max_h, chat_image_info *info);
extern void *chat_image_open_picked_file(const char *path, int max_w, int max_h, chat_image_info *info);
extern int chat_image_next_frame(void *image, uint8_t *pixels, int row_bytes, int format);
extern void chat_image_close(void *image);

static long status_mib(const char *field) {
    char line[256];
    long kb = -1;
    size_t length = strlen(field);
    FILE *status = fopen("/proc/self/status", "r");
    if (!status) return -1;
    while (fgets(line, sizeof line, status)) {
        if (strncmp(line, field, length) == 0) {
            kb = strtol(line + length, NULL, 10);
            break;
        }
    }
    fclose(status);
    return kb / 1024;
}

static int open_picked_animation(const char *still, const char *animation, int max_w, int max_h) {
    chat_image_info info = {0};
    void *image = chat_image_open_picked_file(still, max_w, max_h, &info);
    if (!image) {
        printf("picked picture not opened: status %d\n", info.status);
        return 1;
    }
    chat_image_close(image);
    long peak = status_mib("VmPeak:");
    image = chat_image_open_picked_file(animation, max_w, max_h, &info);
    long grown = status_mib("VmPeak:") - peak;
    if (image) chat_image_close(image);
    printf("picked animation outside the bounds of animations: status %d, VmPeak grew by %ld MiB\n", info.status, grown);
    return info.status == 3 && grown < RECEIVED_MEMORY_MIB / 2 ? 0 : 1;
}

int main(int argc, char **argv) {
    if (argc < 5) {
        fprintf(stderr, "usage: %s <animation> <box width> <box height> <count>...\n", argv[0]);
        fprintf(stderr, "       %s picked <still> <animation> <box width> <box height>\n", argv[0]);
        return 2;
    }
    struct sigaction probe;
    memset(&probe, 0, sizeof probe);
    probe.sa_sigaction = probe_fault;
    probe.sa_flags = SA_SIGINFO;
    sigaction(SIGSEGV, &probe, NULL);
    sigaction(SIGBUS, &probe, NULL);
    setvbuf(stdout, NULL, _IONBF, 0);
    int rts_argc = 5;
    char *rts_argv[] = {"simplex", "+RTS", "-A64m", "-H64m", "-xn", NULL};
    char **rts = rts_argv;
    hs_init_with_rtsopts(&rts_argc, &rts);
    if (strcmp(argv[1], "picked") == 0) return argc == 6 ? open_picked_animation(argv[2], argv[3], atoi(argv[4]), atoi(argv[5])) : 2;
    int max_w = atoi(argv[2]);
    int max_h = atoi(argv[3]);
    int opened = 0;
    chat_image_info info = {0};
    void **images = calloc(1000, sizeof(void *));
    uint8_t **frames = calloc(1000, sizeof(uint8_t *));
    printf("open animations 0: VmRSS %ld MiB\n", status_mib("VmRSS:"));
    for (int i = 4; i < argc; i++) {
        int count = atoi(argv[i]);
        while (opened < count && opened < 1000) {
            probe_step = "open";
            probe_index = opened;
            void *image = chat_image_open_file(argv[1], NULL, NULL, max_w, max_h, &info);
            if (!image) {
                printf("animation %d not opened: status %d, VmRSS %ld MiB\n", opened + 1, info.status, status_mib("VmRSS:"));
                return 1;
            }
            printf("PROBE opened %d: %d x %d, %d frames\n", opened, info.width, info.height, info.frame_count);
            uint8_t *pixels = malloc((size_t) info.width * info.height * 4);
            probe_buffer = pixels;
            probe_size = (size_t) info.width * info.height * 4;
            for (int frame = 0; frame < info.frame_count && frame < 2; frame++) {
                probe_step = frame == 0 ? "next frame 0 of" : "next frame 1 of";
                if (chat_image_next_frame(image, pixels, info.width * 4, 0) < 0) {
                    printf("frame %d of animation %d not decoded, VmRSS %ld MiB\n", frame + 1, opened + 1, status_mib("VmRSS:"));
                    return 1;
                }
                printf("PROBE frame %d of %d done\n", frame, opened);
            }
            images[opened] = image;
            frames[opened] = pixels;
            opened++;
        }
        printf("open animations %d, frames of %d x %d: VmRSS %ld MiB, VmHWM %ld MiB\n", opened, info.width, info.height, status_mib("VmRSS:"), status_mib("VmHWM:"));
        fflush(stdout);
    }
    for (int i = 0; i < opened; i++) {
        chat_image_close(images[i]);
        free(frames[i]);
    }
    probe_maps();
    probe_step = "exit";
    hs_exit();
    printf("PROBE main returns after hs_exit\n");
    return 0;
}
