#include <dlfcn.h>
#include <mach-o/loader.h>
#include <mach/mach.h>
#include <malloc/malloc.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <unistd.h>

typedef void *chat_ctrl;
extern void haskell_init(void);
extern void haskell_init_nse(void);
extern void hs_init_with_rtsopts(int *argc, char **argv[]);
extern char *chat_migrate_init_key(char *path, char *key, int keepKey, char *confirm, int backgroundMode, chat_ctrl *ctrl);
extern char *chat_close_store(chat_ctrl ctl);
extern char *chat_reopen_store(chat_ctrl ctl);
extern char *chat_send_cmd_retry(chat_ctrl ctl, char *cmd, int retryNum);
extern char *chat_recv_msg_wait(chat_ctrl ctl, int wait);
extern int sqlite3_config(int option, ...);
extern long long sqlite3_memory_used(void);
extern long long sqlite3_memory_highwater(int reset);
extern unsigned long mblocks_allocated, peak_mblocks_allocated;

static const int sqlite_config_memstatus = 9;
static int nse_stats = 0;

static long long now_ms(void) {
    struct timeval tv;
    gettimeofday(&tv, NULL);
    return tv.tv_sec * 1000LL + tv.tv_usec / 1000;
}

static const char *pages_dir;
static int dump_data;
static int notifications = 1;
static char kinds[16][8] = {"text"};
static int n_kinds = 1;

static void read_kinds(const char *list) {
    if (!list || !*list) return;
    n_kinds = 0;
    const char *p = list;
    while (*p && n_kinds < 16) {
        size_t len = strcspn(p, ",");
        snprintf(kinds[n_kinds++], sizeof(kinds[0]), "%.*s", (int)len, p);
        p += len;
        if (*p == ',') p++;
    }
}

static const char *kind_at(int i) { return kinds[(i - 1) % n_kinds]; }

static void write_file(const char *path, const void *bytes, size_t n) {
    FILE *f = fopen(path, "wb");
    if (!f) return;
    fwrite(bytes, 1, n, f);
    fclose(f);
}

static void record_pages(const char *name, int dump) {
    Dl_info info;
    if (!dladdr((void *)chat_migrate_init_key, &info)) return;
    const struct mach_header_64 *header = info.dli_fbase;
    const struct load_command *cmd = (const struct load_command *)(header + 1);
    const struct segment_command_64 *segments[16];
    int count = 0;
    intptr_t slide = 0;
    for (uint32_t i = 0; i < header->ncmds; i++) {
        if (cmd->cmd == LC_SEGMENT_64) {
            const struct segment_command_64 *seg = (const struct segment_command_64 *)cmd;
            if (strcmp(seg->segname, "__TEXT") == 0) slide = (intptr_t)header - (intptr_t)seg->vmaddr;
            if (strncmp(seg->segname, "__DATA", 6) == 0 && count < 16) segments[count++] = seg;
        }
        cmd = (const struct load_command *)((const char *)cmd + cmd->cmdsize);
    }
    size_t page = (size_t)getpagesize();
    char path[1200];
    snprintf(path, sizeof(path), "%s/segments.txt", pages_dir);
    FILE *list = fopen(path, "w");
    for (int i = 0; i < count; i++) {
        const struct segment_command_64 *seg = segments[i];
        char *addr = (char *)(uintptr_t)(seg->vmaddr + slide);
        size_t pages = (seg->vmsize + page - 1) / page;
        char *vec = calloc(pages, 1);
        if (mincore(addr, seg->vmsize, vec) == 0) {
            snprintf(path, sizeof(path), "%s/%s.%.16s.mincore", pages_dir, name, seg->segname);
            write_file(path, vec, pages);
        }
        free(vec);
        if (list) fprintf(list, "%.16s %llx %llu %zu\n", seg->segname, seg->vmaddr, seg->vmsize, page);
        if (dump && strcmp(seg->segname, "__DATA") == 0) {
            snprintf(path, sizeof(path), "%s/%s.%.16s.bin", pages_dir, name, seg->segname);
            write_file(path, addr, seg->vmsize);
        }
    }
    if (list) fclose(list);
}

static void print_stats(const char *name) {
    malloc_statistics_t heap;
    malloc_zone_statistics(NULL, &heap);
    printf("STATS %s sqlite %lld sqlite_max %lld malloc %zu malloc_max %zu mblocks %lu mblocks_max %lu\n", name,
           sqlite3_memory_used(), sqlite3_memory_highwater(0), heap.size_in_use, heap.max_size_in_use,
           mblocks_allocated, peak_mblocks_allocated);
}

static void print_vm_info(const char *name, const char *when) {
    task_vm_info_data_t t;
    mach_msg_type_number_t n = TASK_VM_INFO_COUNT;
    struct rusage ru;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&t, &n) != KERN_SUCCESS) return;
    if (getrusage(RUSAGE_SELF, &ru) != 0) return;
    printf("VMINFO %s %s footprint %llu internal %llu reusable %llu compressed %llu user_us %lld sys_us %lld"
           " minflt %ld\n", name, when,
           (unsigned long long)t.phys_footprint, (unsigned long long)t.internal,
           (unsigned long long)t.reusable, (unsigned long long)t.compressed,
           (long long)ru.ru_utime.tv_sec * 1000000 + ru.ru_utime.tv_usec,
           (long long)ru.ru_stime.tv_sec * 1000000 + ru.ru_stime.tv_usec, ru.ru_minflt);
}

static void mark(const char *name, int pause_s, int dump) {
    if (pages_dir) record_pages(name, dump);
    if (nse_stats) print_stats(name);
    if (nse_stats) print_vm_info(name, "at");
    printf("MARK %s %lld\n", name, now_ms());
    fflush(stdout);
    if (pause_s > 0) {
        sleep(pause_s);
        if (nse_stats) print_vm_info(name, "after");
    }
}

static void mark_cycle(const char *name, int cycle, int pause_s) {
    char numbered[64];
    snprintf(numbered, sizeof(numbered), "%s%d", name, cycle);
    mark(numbered, pause_s, 0);
}

static void fail(const char *msg) {
    printf("FAIL %s\n", msg);
    fflush(stdout);
    exit(1);
}

static chat_ctrl open_db(const char *db, int background) {
    chat_ctrl ctrl = NULL;
    char *r = chat_migrate_init_key((char *)db, "OtD0zbW3vE6ZKiTQh3n2rJ8yA9pXcL5uF1mG7sN4kHw=", 1, "yesUp", background, &ctrl);
    printf("DB %s: %.300s\n", db, r ? r : "(null)");
    free(r);
    if (!ctrl) fail("no chat controller");
    return ctrl;
}

static char *cmd(chat_ctrl c, const char *s) {
    char *r = chat_send_cmd_retry(c, (char *)s, 0);
    printf("CMD %.120s -> %.400s\n", s, r ? r : "(null)");
    fflush(stdout);
    return r;
}

static void cmd_(chat_ctrl c, const char *s) { free(cmd(c, s)); }

typedef struct {
    chat_ctrl ctrl;
    const char *name;
    volatile int stop;
    volatile int connected;
    volatile int ntf_message;
    volatile int new_items;
    volatile int suspended;
    volatile int snd_sent;
    volatile int invited;
    volatile int joined;
    volatile int member_joined;
    volatile int file_uploaded;
    pthread_t thread;
} receiver;

static void *receive_loop(void *arg) {
    receiver *r = arg;
    while (!r->stop) {
        char *m = chat_recv_msg_wait(r->ctrl, 1000000);
        if (m && *m) {
            printf("EVT %s %lld %.200s\n", r->name, now_ms(), m);
            fflush(stdout);
            if (strstr(m, "contactConnected")) r->connected++;
            if (strstr(m, "ntfMessage")) r->ntf_message++;
            if (strstr(m, "newChatItems")) r->new_items++;
            if (strstr(m, "chatSuspended")) r->suspended++;
            if (strstr(m, "sndSent")) r->snd_sent++;
            if (strstr(m, "receivedGroupInvitation")) r->invited++;
            if (strstr(m, "userJoinedGroup")) r->joined++;
            if (strstr(m, "joinedGroupMember")) r->member_joined++;
            if (strstr(m, "sndFileCompleteXFTP")) r->file_uploaded++;
        }
        free(m);
    }
    return NULL;
}

static void start_receiver(receiver *r, chat_ctrl ctrl, const char *name) {
    memset(r, 0, sizeof(*r));
    r->ctrl = ctrl;
    r->name = name;
    pthread_create(&r->thread, NULL, receive_loop, r);
}

static int wait_for(volatile int *counter, int min, int secs) {
    long long deadline = now_ms() + secs * 1000LL;
    while (*counter < min) {
        if (now_ms() > deadline) return 0;
        usleep(50000);
    }
    return 1;
}

static char *json_string_after(const char *json, const char *key) {
    const char *p = strstr(json, key);
    if (!p) return NULL;
    p = strchr(p + strlen(key), '"');
    if (!p) return NULL;
    const char *e = strchr(p + 1, '"');
    if (!e) return NULL;
    return strndup(p + 1, e - p - 1);
}

static char *base64url(const unsigned char *b, size_t n) {
    static const char *t = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
    char *o = malloc(4 * ((n + 2) / 3) + 1), *q = o;
    for (size_t i = 0; i < n; i += 3) {
        unsigned v = b[i] << 16 | (i + 1 < n ? b[i + 1] << 8 : 0) | (i + 2 < n ? b[i + 2] : 0);
        *q++ = t[v >> 18 & 63];
        *q++ = t[v >> 12 & 63];
        *q++ = i + 1 < n ? t[v >> 6 & 63] : '=';
        *q++ = i + 2 < n ? t[v & 63] : '=';
    }
    *q = 0;
    return o;
}

static int sql_rows(chat_ctrl c, const char *query, char **rows, int max) {
    char *r = cmd(c, query);
    const char *p = r ? strstr(r, "\"rows\"") : NULL;
    if (p) p = strchr(p, '[');
    int n = -1;
    while (p && n < max) {
        const char *s = strchr(p, '"'), *close = strchr(p, ']');
        if (!s || (close && close < s)) break;
        const char *e = strchr(s + 1, '"');
        if (!e) break;
        if (n >= 0) rows[n] = strndup(s + 1, e - s - 1);
        n++;
        p = e + 1;
    }
    free(r);
    return n < 0 ? 0 : n;
}

static void write_reqs(chat_ctrl a, const char *path) {
    char *conns[8], *queues[16];
    int n_conns = sql_rows(a, "/sql chat SELECT CASE WHEN contact_id IS NULL THEN 'group' ELSE 'contact' END || ' ' || hex(agent_conn_id) FROM connections WHERE contact_id IS NOT NULL OR group_member_id IS NOT NULL", conns, 8);
    int n_queues = sql_rows(a, "/sql agent SELECT hex(conn_id) || ' ' || rcv_queue_id FROM rcv_queues WHERE deleted = 0", queues, 16);
    FILE *f = fopen(path, "w");
    int written = 0;
    for (int i = 0; i < n_conns; i++) {
        char *hex = strchr(conns[i], ' ');
        if (!hex) continue;
        *hex++ = 0;
        size_t hex_len = strlen(hex);
        for (int j = 0; j < n_queues; j++) {
            if (strncmp(queues[j], hex, hex_len) != 0 || queues[j][hex_len] != ' ') continue;
            unsigned char *bytes = malloc(hex_len / 2);
            for (size_t k = 0; k < hex_len / 2; k++) sscanf(hex + 2 * k, "%2hhx", &bytes[k]);
            char *conn_id = base64url(bytes, hex_len / 2);
            fprintf(f, "%s %s:%s:2026-01-01T00:00:00Z\n", conns[i], conn_id, queues[j] + hex_len + 1);
            printf("REQ %s %s:%s\n", conns[i], conn_id, queues[j] + hex_len + 1);
            written++;
            free(bytes);
            free(conn_id);
            break;
        }
    }
    fclose(f);
    for (int i = 0; i < n_conns; i++) free(conns[i]);
    for (int j = 0; j < n_queues; j++) free(queues[j]);
    if (written < 2) fail("no receive queue of the contact or the group");
}

static void read_reqs(const char *path, char *contact, char *group, size_t size) {
    char line[2048];
    FILE *f = fopen(path, "r");
    if (!f) return;
    while (fgets(line, sizeof(line), f)) {
        line[strcspn(line, "\n")] = 0;
        if (strncmp(line, "contact ", 8) == 0) snprintf(contact, size, "%s", line + 8);
        if (strncmp(line, "group ", 6) == 0) snprintf(group, size, "%s", line + 6);
    }
    fclose(f);
}

static void init_rts(int argc, char **argv) {
    if (argc == 0) {
        haskell_init_nse();
        return;
    }
    int n = argc + 2;
    char **args = calloc(n + 1, sizeof(char *));
    args[0] = "simplex";
    args[1] = "+RTS";
    for (int i = 0; i < argc; i++) args[i + 2] = argv[i];
    char **pargs = args;
    hs_init_with_rtsopts(&n, &pargs);
}

static void file_paths(chat_ctrl c, const char *db) {
    char base[1024], files[1100], tmp[1100], assets[1100], command[4000];
    snprintf(base, sizeof(base), "%s", db);
    char *slash = strrchr(base, '/');
    if (slash) *slash = 0;
    snprintf(files, sizeof(files), "%s/files", base);
    snprintf(tmp, sizeof(tmp), "%s/tmp", base);
    snprintf(assets, sizeof(assets), "%s/assets", base);
    mkdir(files, 0755);
    mkdir(tmp, 0755);
    mkdir(assets, 0755);
    snprintf(command, sizeof(command), "/set file paths {\"appFilesFolder\":\"%s\",\"appTempFolder\":\"%s\",\"appAssetsFolder\":\"%s\"}", files, tmp, assets);
    cmd_(c, command);
}

static int setup(const char *db_a, const char *db_b) {
    haskell_init();
    chat_ctrl a = open_db(db_a, 0), b = open_db(db_b, 0);
    cmd_(a, "/create user alice");
    cmd_(b, "/create user bob");
    cmd_(a, "/_start");
    cmd_(b, "/_start");
    receiver ra, rb;
    start_receiver(&ra, a, "alice");
    start_receiver(&rb, b, "bob");
    char *inv = cmd(a, "/c");
    char *link = inv ? json_string_after(inv, "\"connFullLink\"") : NULL;
    if (!link) fail("no invitation link");
    char command[8192];
    snprintf(command, sizeof(command), "/c %s", link);
    cmd_(b, command);
    if (!wait_for(&ra.connected, 1, 120) || !wait_for(&rb.connected, 1, 120)) fail("contacts not connected");
    cmd_(b, "/g team");
    cmd_(b, "/a team alice");
    if (!wait_for(&ra.invited, 1, 120)) fail("no group invitation");
    cmd_(a, "/j team");
    if (!wait_for(&ra.joined, 1, 120) || !wait_for(&rb.member_joined, 1, 120)) fail("group not joined");
    sleep(3);
    char path[1100];
    snprintf(path, sizeof(path), "%s.req", db_a);
    write_reqs(a, path);
    cmd_(a, "/_stop");
    cmd_(b, "/_stop");
    ra.stop = rb.stop = 1;
    pthread_join(ra.thread, NULL);
    pthread_join(rb.thread, NULL);
    free(chat_close_store(a));
    free(chat_close_store(b));
    printf("SETUP OK\n");
    return 0;
}

static int send_messages(const char *db_b, const char *text, int count) {
    haskell_init();
    chat_ctrl b = open_db(db_b, 0);
    cmd_(b, "/_start");
    receiver rb;
    start_receiver(&rb, b, "bob");
    sleep(3);
    char command[4096], file[1100];
    int files = 0;
    for (int i = 1; i <= count; i++) {
        const char *kind = kind_at(i);
        if (strcmp(kind, "group") == 0) {
            snprintf(command, sizeof(command), "#team %s %d", text, i);
        } else if (strcmp(kind, "file") == 0) {
            snprintf(file, sizeof(file), "%s-file-%lld-%d.txt", db_b, now_ms(), i);
            FILE *f = fopen(file, "w");
            for (int k = 0; k < 200; k++) fprintf(f, "%s %d line %d\n", text, i, k);
            fclose(f);
            snprintf(command, sizeof(command), "/f @alice %s", file);
            files++;
        } else {
            snprintf(command, sizeof(command), "@alice %s %d", text, i);
        }
        cmd_(b, command);
    }
    if (!wait_for(&rb.file_uploaded, files, 180)) printf("NOTE %d of %d files uploaded\n", rb.file_uploaded, files);
    if (!wait_for(&rb.snd_sent, count, 60)) printf("NOTE %d sndSent events for %d messages\n", rb.snd_sent, count);
    cmd_(b, "/_stop");
    rb.stop = 1;
    pthread_join(rb.thread, NULL);
    free(chat_close_store(b));
    printf("SENT OK\n");
    return 0;
}

static void receive_notification(chat_ctrl c, receiver *r, const char *req, int cycle) {
    char command[4096];
    cmd_(c, "/u");
    cmd_(c, "/_ntf conns AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA");
    if (!req[0]) return;
    cmd_(c, "/u");
    snprintf(command, sizeof(command), "/_ntf conn messages %s", req);
    cmd_(c, command);
    if (!wait_for(&r->ntf_message, cycle, 30)) printf("NOTE no ntfMessage event\n");
    printf("RECEIVED items=%d ntfMessage=%d\n", r->new_items, r->ntf_message);
}

static void suspend_chat(chat_ctrl c, receiver *r, int cycle) {
    cmd_(c, "/_app suspend 4000000");
    if (!wait_for(&r->suspended, cycle, 6)) printf("NOTE no chatSuspended event\n");
    free(chat_close_store(c));
}

static const char *req_of(int cycle, const char *contact, const char *group) {
    return strcmp(kind_at(cycle), "group") == 0 ? group : contact;
}

static void limit_sqlite_cache(chat_ctrl c) {
    const char *kib = getenv("NSE_SQLITE_CACHE");
    if (!kib || !*kib) return;
    char command[128];
    snprintf(command, sizeof(command), "/sql chat PRAGMA cache_size = -%d", atoi(kib));
    cmd_(c, command);
    snprintf(command, sizeof(command), "/sql agent PRAGMA cache_size = -%d", atoi(kib));
    cmd_(c, command);
}

static void print_keep_cafs(void) {
    const char *keep = dlsym(RTLD_DEFAULT, "keepCAFs");
    if (keep) printf("RTS keepCAFs %d\n", *keep);
    else printf("RTS keepCAFs not exported\n");
}

static int nse(const char *db, int pause_s, int rts_argc, char **rts_argv) {
    char path[1100], contact[2048] = "", group[2048] = "";
    snprintf(path, sizeof(path), "%s.req", db);
    read_reqs(path, contact, group, sizeof(contact));
    nse_stats = 1;
    printf("SQLITE memstatus %d\n", sqlite3_config(sqlite_config_memstatus, 1));
    mark("launched", pause_s, dump_data);
    mark("starting", 0, 0);
    init_rts(rts_argc, rts_argv);
    print_keep_cafs();
    chat_ctrl c = open_db(db, 1);
    limit_sqlite_cache(c);
    cmd_(c, "/u");
    file_paths(c, db);
    cmd_(c, "/_files_encrypt on");
    cmd_(c, "/_start main=off snd_files=off");
    receiver r;
    start_receiver(&r, c, "nse");
    mark("started", pause_s, 0);
    mark("handling", 0, 0);
    receive_notification(c, &r, req_of(1, contact, group), 1);
    mark("handled", pause_s, dump_data);
    mark("suspending", 0, 0);
    suspend_chat(c, &r, 1);
    mark("suspended", pause_s, 0);
    for (int cycle = 2; cycle <= notifications; cycle++) {
        mark_cycle("activating", cycle, 0);
        free(chat_reopen_store(c));
        cmd_(c, "/_app activate restore=off");
        limit_sqlite_cache(c);
        receive_notification(c, &r, req_of(cycle, contact, group), cycle);
        mark_cycle("handled", cycle, pause_s);
        mark_cycle("suspending", cycle, 0);
        suspend_chat(c, &r, cycle);
        mark_cycle("suspended", cycle, pause_s);
    }
    r.stop = 1;
    pthread_join(r.thread, NULL);
    mark("end", 0, 0);
    return 0;
}

int main(int argc, char **argv) {
    setvbuf(stdout, NULL, _IOLBF, 0);
    const char *pages = getenv("NSE_PAGES"), *dump = getenv("NSE_DUMP"), *ntfs = getenv("NSE_NOTIFICATIONS");
    pages_dir = pages && *pages ? pages : NULL;
    dump_data = dump && *dump;
    if (ntfs && atoi(ntfs) > 1) notifications = atoi(ntfs);
    read_kinds(getenv("NSE_KINDS"));
    if (argc >= 4 && strcmp(argv[1], "setup") == 0) return setup(argv[2], argv[3]);
    if (argc >= 4 && strcmp(argv[1], "send") == 0) return send_messages(argv[2], argv[3], argc >= 5 ? atoi(argv[4]) : 1);
    if (argc >= 4 && strcmp(argv[1], "nse") == 0) return nse(argv[2], atoi(argv[3]), argc - 4, argv + 4);
    fprintf(stderr, "usage: %s setup <db a> <db b> | send <db b> <text> [count] | nse <db a> <pause s> [RTS options]\n", argv[0]);
    return 2;
}
