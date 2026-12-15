#define _GNU_SOURCE
#include <dlfcn.h>
#include <unistd.h>

#include "bench.h"

#define RESERVED (TAG_SIZE + GCM_IV_SIZE)

struct core {
  char *(*decrypt_media)(const char *, uint8_t *, int);
  char *(*encrypt_media)(void *, const char *, uint8_t *, int);
  int (*json_length)(const char *);
  void *ctrl;
  char key[48];
  uint8_t frame[MAX_SIZE + RESERVED];
  uint8_t sealed_frame[MAX_SIZE + RESERVED];
};

static struct state bench;
static struct evp core_evp;
static struct crypton core_crypton;
static struct core core;

static void *load(const char *dir, const char *name) {
  char path[512];
  snprintf(path, sizeof path, "%s/%s", dir, name);
  void *h = dlopen(path, RTLD_NOW | RTLD_GLOBAL);
  if (!h) printf("error\t%s\tdlopen\t%s\t%s\n", bench.label, name, dlerror());
  return h;
}

static void *symbol(void *h, const char *name) {
  void *p = h ? dlsym(h, name) : NULL;
  Dl_info d;
  printf("symbol\t%s\t%s\t%s\n", bench.label, name, p && dladdr(p, &d) && d.dli_fname ? d.dli_fname : "missing");
  return p;
}

static int load_evp(void *h) {
  core_evp.ctx_new = (EVP_CIPHER_CTX *(*)(void)) symbol(h, "EVP_CIPHER_CTX_new");
  core_evp.ctx_free = (void (*)(EVP_CIPHER_CTX *)) symbol(h, "EVP_CIPHER_CTX_free");
  core_evp.aes_256_gcm = (const EVP_CIPHER *(*)(void)) symbol(h, "EVP_aes_256_gcm");
  core_evp.chacha20_poly1305 = (const EVP_CIPHER *(*)(void)) symbol(h, "EVP_chacha20_poly1305");
  core_evp.encrypt_init = (int (*)(EVP_CIPHER_CTX *, const EVP_CIPHER *, ENGINE *, const unsigned char *, const unsigned char *)) symbol(h, "EVP_EncryptInit_ex");
  core_evp.encrypt_update = (int (*)(EVP_CIPHER_CTX *, unsigned char *, int *, const unsigned char *, int)) symbol(h, "EVP_EncryptUpdate");
  core_evp.encrypt_final = (int (*)(EVP_CIPHER_CTX *, unsigned char *, int *)) symbol(h, "EVP_EncryptFinal_ex");
  core_evp.decrypt_init = (int (*)(EVP_CIPHER_CTX *, const EVP_CIPHER *, ENGINE *, const unsigned char *, const unsigned char *)) symbol(h, "EVP_DecryptInit_ex");
  core_evp.decrypt_update = (int (*)(EVP_CIPHER_CTX *, unsigned char *, int *, const unsigned char *, int)) symbol(h, "EVP_DecryptUpdate");
  core_evp.decrypt_final = (int (*)(EVP_CIPHER_CTX *, unsigned char *, int *)) symbol(h, "EVP_DecryptFinal_ex");
  core_evp.ctrl = (int (*)(EVP_CIPHER_CTX *, int, int, void *)) symbol(h, "EVP_CIPHER_CTX_ctrl");
  core_evp.version = (const char *(*)(int)) symbol(h, "OpenSSL_version");
  return core_evp.ctx_new && core_evp.ctx_free && core_evp.aes_256_gcm && core_evp.encrypt_init && core_evp.encrypt_update
      && core_evp.encrypt_final && core_evp.decrypt_init && core_evp.decrypt_update && core_evp.decrypt_final && core_evp.ctrl;
}

static int load_crypton(void *h) {
  core_crypton.aes_initkey = (__typeof__(core_crypton.aes_initkey)) symbol(h, "crypton_aes_initkey");
  core_crypton.gcm_init = (__typeof__(core_crypton.gcm_init)) symbol(h, "crypton_aes_gcm_init");
  core_crypton.gcm_encrypt = (__typeof__(core_crypton.gcm_encrypt)) symbol(h, "crypton_aes_gcm_encrypt");
  core_crypton.gcm_decrypt = (__typeof__(core_crypton.gcm_decrypt)) symbol(h, "crypton_aes_gcm_decrypt");
  core_crypton.gcm_finish = (__typeof__(core_crypton.gcm_finish)) symbol(h, "crypton_aes_gcm_finish");
  core_crypton.xsalsa_init = (__typeof__(core_crypton.xsalsa_init)) symbol(h, "crypton_xsalsa_init");
  core_crypton.xsalsa_derive = (__typeof__(core_crypton.xsalsa_derive)) symbol(h, "crypton_xsalsa_derive");
  core_crypton.salsa_generate = (__typeof__(core_crypton.salsa_generate)) symbol(h, "crypton_salsa_generate");
  core_crypton.salsa_combine = (__typeof__(core_crypton.salsa_combine)) symbol(h, "crypton_salsa_combine");
  core_crypton.poly1305_init = (__typeof__(core_crypton.poly1305_init)) symbol(h, "crypton_poly1305_init");
  core_crypton.poly1305_update = (__typeof__(core_crypton.poly1305_update)) symbol(h, "crypton_poly1305_update");
  core_crypton.poly1305_finalize = (__typeof__(core_crypton.poly1305_finalize)) symbol(h, "crypton_poly1305_finalize");
  return core_crypton.aes_initkey && core_crypton.gcm_init && core_crypton.gcm_encrypt && core_crypton.gcm_decrypt
      && core_crypton.gcm_finish && core_crypton.xsalsa_init && core_crypton.xsalsa_derive && core_crypton.salsa_generate
      && core_crypton.salsa_combine && core_crypton.poly1305_init && core_crypton.poly1305_update && core_crypton.poly1305_finalize;
}

static void base64url(char *out, const uint8_t *in, size_t n) {
  static const char alphabet[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
  size_t i = 0;
  for (; i + 3 <= n; i += 3, out += 4) {
    uint32_t v = (uint32_t) in[i] << 16 | (uint32_t) in[i + 1] << 8 | in[i + 2];
    out[0] = alphabet[v >> 18 & 63];
    out[1] = alphabet[v >> 12 & 63];
    out[2] = alphabet[v >> 6 & 63];
    out[3] = alphabet[v & 63];
  }
  if (i < n) {
    uint32_t v = (uint32_t) in[i] << 16 | (i + 1 < n ? (uint32_t) in[i + 1] << 8 : 0);
    out[0] = alphabet[v >> 18 & 63];
    out[1] = alphabet[v >> 12 & 63];
    out[2] = i + 1 < n ? alphabet[v >> 6 & 63] : '=';
    out[3] = '=';
    out += 4;
  }
  *out = '\0';
}

static int start_haskell(void *app) {
  void (*init)(int *, char ***) = (void (*)(int *, char ***)) symbol(app, "hs_init_with_rtsopts");
  core.decrypt_media = (char *(*)(const char *, uint8_t *, int)) symbol(app, "chat_decrypt_media");
  core.encrypt_media = (char *(*)(void *, const char *, uint8_t *, int)) symbol(app, "chat_encrypt_media");
  core.json_length = (int (*)(const char *)) symbol(app, "chat_json_length");
  if (!init || !core.decrypt_media || !core.json_length) return 0;
  static char *argv[] = {"simplex", "+RTS", "-A64m", "-H64m", "-xn", NULL};
  int argc = 5;
  char **args = argv;
  uint64_t begin = now_ns();
  init(&argc, &args);
  printf("info\t%s\ths_init_ms\t%.1f\n", bench.label, (now_ns() - begin) / 1e6);
  base64url(core.key, bench.key, sizeof bench.key);
  return 1;
}

static int haskell_started(void *app) {
  static int started = -1;
  if (started < 0) started = start_haskell(app);
  return started;
}

static int seal_frame(struct state *s) {
  int failed = s->evp ? evp_seal(s) : crypton_gcm_seal(s);
  memcpy(core.sealed_frame, s->sealed, s->size + TAG_SIZE);
  memcpy(core.sealed_frame + s->size + TAG_SIZE, s->nonce, GCM_IV_SIZE);
  return failed;
}

static int core_ffi(struct state *s) {
  return core.json_length("a") != 1;
}

static int core_copy(struct state *s) {
  memcpy(core.frame, core.sealed_frame, s->size + RESERVED);
  return 0;
}

static int core_open(struct state *s) {
  memcpy(core.frame, core.sealed_frame, s->size + RESERVED);
  char *r = core.decrypt_media(core.key, core.frame, (int) (s->size + RESERVED));
  int failed = !r || r[0];
  free(r);
  return failed;
}

static int core_seal(struct state *s) {
  char *r = core.encrypt_media(core.ctrl, core.key, core.frame, (int) (s->size + RESERVED));
  int failed = !r || r[0];
  free(r);
  return failed;
}

static void run_core(void) {
  if (bench.evp && !evp_start(&bench, bench.evp->aes_256_gcm())) bench.evp = NULL;
  if (!bench.evp && !bench.crypton) {
    printf("error\t%s\tcore\tno cipher to seal frames\n", bench.label);
    return;
  }
  if (bench.crypton) crypton_keysetup(&bench);
  bench.size = 1;
  measure(&bench, "core", "ffi", "chat_json_length", core_ffi);
  for (size_t i = 0; i < sizeof sizes / sizeof sizes[0]; i++) {
    bench.size = sizes[i];
    int opened = seal_frame(&bench) == 0 && core_open(&bench) == 0 && same(core.frame, bench.plain, bench.size);
    printf("check\t%s\tcore\tchat_decrypt_media opens a frame sealed by %s, %zu bytes\t%s\n", bench.label,
           bench.evp ? "openssl" : "crypton", bench.size, opened ? "ok" : "FAIL");
    if (!opened) continue;
    measure(&bench, "core", "aes256gcm", "copy", core_copy);
    measure(&bench, "core", "aes256gcm", "open", core_open);
  }
}

static void run_core_seal(void *app, const char *prefix) {
  char *(*migrate)(const char *, const char *, const char *, void **) =
    (char *(*)(const char *, const char *, const char *, void **)) symbol(app, "chat_migrate_init");
  if (!migrate || !core.encrypt_media) return;
  uint64_t begin = now_ns();
  char *r = migrate(prefix, "", "yesUp", &core.ctrl);
  printf("info\t%s\tchat_migrate_init_ms\t%.1f\t%.300s\n", bench.label, (now_ns() - begin) / 1e6, r ? r : "(null)");
  free(r);
  if (!core.ctrl) return;
  for (size_t i = 0; i < sizeof sizes / sizeof sizes[0]; i++) {
    bench.size = sizes[i];
    memcpy(core.frame, bench.plain, bench.size);
    measure(&bench, "core", "aes256gcm", "seal", core_seal);
  }
}

int main(int argc, char **argv) {
  if (argc < 6) {
    fprintf(stderr, "usage: corebench <label> <cpu or -1> <library dir> <database prefix> evp|crypton|core|seal...\n");
    return 2;
  }
  start(&bench, argv[1]);
  pin(atoi(argv[2]));
  void *app = load(argv[3], "libapp-lib.so");
  if (!app) return 1;
  void *crypto = symbol(app, "EVP_aes_256_gcm") ? app : load(argv[3], "libcrypto.so");
  if (load_evp(crypto)) {
    bench.evp = &core_evp;
    unsigned int *armcap = (unsigned int *) symbol(crypto, "OPENSSL_armcap_P");
    if (core_evp.version) printf("info\t%s\topenssl\t%s\t%s\t%s\n", bench.label, core_evp.version(0), core_evp.version(3), core_evp.version(1));
    if (evp_start(&bench, core_evp.aes_256_gcm()) && armcap) printf("info\t%s\topenssl_armcap\t0x%x\n", bench.label, *armcap);
  }
  if (load_crypton(app)) bench.crypton = &core_crypton;
  if (bench.evp && bench.crypton) check_gcm(&bench, "core");
  for (int i = 5; i < argc; i++) {
    int available = !strcmp(argv[i], "evp") ? bench.evp != NULL
                  : !strcmp(argv[i], "crypton") ? bench.crypton != NULL
                  : (!strcmp(argv[i], "core") || !strcmp(argv[i], "seal")) && haskell_started(app);
    if (!available) printf("error\t%s\tunavailable\t%s\n", bench.label, argv[i]);
    else if (!strcmp(argv[i], "evp")) run_evp(&bench, "core-openssl");
    else if (!strcmp(argv[i], "crypton")) run_crypton(&bench, "core-crypton");
    else if (!strcmp(argv[i], "core")) run_core();
    else run_core_seal(app, argv[4]);
  }
  fflush(stdout);
  _exit(0);
}
