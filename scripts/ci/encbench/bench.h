#include <errno.h>
#include <sched.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "crypton_aes.h"
#include "crypton_poly1305.h"
#include "crypton_xsalsa.h"

#define TAG_SIZE 16
#define GCM_IV_SIZE 12
#define MAX_SIZE 16384
#define BATCHES 101
#define BATCH_NS 200000ULL
#define WARMUP_NS 100000000ULL
#define EVP_GET_TAG 0x10
#define EVP_SET_TAG 0x11

typedef struct evp_cipher_ctx_st EVP_CIPHER_CTX;
typedef struct evp_cipher_st EVP_CIPHER;
typedef struct engine_st ENGINE;

struct evp {
  EVP_CIPHER_CTX *(*ctx_new)(void);
  void (*ctx_free)(EVP_CIPHER_CTX *);
  const EVP_CIPHER *(*aes_256_gcm)(void);
  const EVP_CIPHER *(*chacha20_poly1305)(void);
  int (*encrypt_init)(EVP_CIPHER_CTX *, const EVP_CIPHER *, ENGINE *, const unsigned char *, const unsigned char *);
  int (*encrypt_update)(EVP_CIPHER_CTX *, unsigned char *, int *, const unsigned char *, int);
  int (*encrypt_final)(EVP_CIPHER_CTX *, unsigned char *, int *);
  int (*decrypt_init)(EVP_CIPHER_CTX *, const EVP_CIPHER *, ENGINE *, const unsigned char *, const unsigned char *);
  int (*decrypt_update)(EVP_CIPHER_CTX *, unsigned char *, int *, const unsigned char *, int);
  int (*decrypt_final)(EVP_CIPHER_CTX *, unsigned char *, int *);
  int (*ctrl)(EVP_CIPHER_CTX *, int, int, void *);
  const char *(*version)(int);
};

struct crypton {
  __typeof__(crypton_aes_initkey) *aes_initkey;
  __typeof__(crypton_aes_gcm_init) *gcm_init;
  __typeof__(crypton_aes_gcm_encrypt) *gcm_encrypt;
  __typeof__(crypton_aes_gcm_decrypt) *gcm_decrypt;
  __typeof__(crypton_aes_gcm_finish) *gcm_finish;
  __typeof__(crypton_xsalsa_init) *xsalsa_init;
  __typeof__(crypton_xsalsa_derive) *xsalsa_derive;
  __typeof__(crypton_salsa_generate) *salsa_generate;
  __typeof__(crypton_salsa_combine) *salsa_combine;
  __typeof__(crypton_poly1305_init) *poly1305_init;
  __typeof__(crypton_poly1305_update) *poly1305_update;
  __typeof__(crypton_poly1305_finalize) *poly1305_finalize;
};

struct state {
  const char *label;
  size_t size;
  uint8_t key[32];
  uint8_t nonce[24];
  uint8_t plain[MAX_SIZE];
  uint8_t sealed[MAX_SIZE + TAG_SIZE];
  uint8_t opened[MAX_SIZE + TAG_SIZE];
  const struct evp *evp;
  EVP_CIPHER_CTX *enc;
  EVP_CIPHER_CTX *dec;
  const struct crypton *crypton;
  aes_key aes;
  void *extra;
};

typedef int (*op_f)(struct state *);

static const size_t sizes[] = {128, 512, 1024, 4096, 16384};

static inline uint64_t now_ns(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (uint64_t) t.tv_sec * 1000000000ULL + (uint64_t) t.tv_nsec;
}

static inline void fill(uint8_t *p, size_t n, uint32_t seed) {
  for (size_t i = 0; i < n; i++) {
    seed ^= seed << 13;
    seed ^= seed >> 17;
    seed ^= seed << 5;
    p[i] = (uint8_t) seed;
  }
}

static inline void start(struct state *s, const char *label) {
  s->label = label;
  fill(s->key, sizeof s->key, 1);
  fill(s->nonce, sizeof s->nonce, 2);
  fill(s->plain, sizeof s->plain, 3);
  printf("# op label lib cipher op size median_ns p10_ns p90_ns mean_ns batch cpu\n");
}

static inline void pin(int cpu) {
  if (cpu < 0) return;
  cpu_set_t set;
  CPU_ZERO(&set);
  CPU_SET(cpu, &set);
  if (sched_setaffinity(0, sizeof set, &set) != 0) printf("error\taffinity\t%d\t%s\n", cpu, strerror(errno));
}

static inline int same(const uint8_t *a, const uint8_t *b, size_t n) {
  uint8_t d = 0;
  for (size_t i = 0; i < n; i++) d |= a[i] ^ b[i];
  return d == 0;
}

static inline uint64_t run_batch(struct state *s, const char *lib, const char *cipher, const char *name, op_f op, unsigned n) {
  uint64_t begin = now_ns();
  for (unsigned i = 0; i < n; i++)
    if (op(s) != 0) {
      printf("error\t%s\t%s\t%s\t%s\t%zu\n", s->label, lib, cipher, name, s->size);
      exit(1);
    }
  return now_ns() - begin;
}

static inline int compare_doubles(const void *a, const void *b) {
  double x = *(const double *) a, y = *(const double *) b;
  return (x > y) - (x < y);
}

static inline void measure(struct state *s, const char *lib, const char *cipher, const char *name, op_f op) {
  unsigned n = 1;
  while (run_batch(s, lib, cipher, name, op, n) < BATCH_NS) n *= 2;
  uint64_t warm = now_ns() + WARMUP_NS;
  while (now_ns() < warm) run_batch(s, lib, cipher, name, op, n);
  double per_op[BATCHES];
  uint64_t total = 0;
  for (int i = 0; i < BATCHES; i++) {
    uint64_t t = run_batch(s, lib, cipher, name, op, n);
    total += t;
    per_op[i] = (double) t / n;
  }
  qsort(per_op, BATCHES, sizeof per_op[0], compare_doubles);
  printf("op\t%s\t%s\t%s\t%s\t%zu\t%.0f\t%.0f\t%.0f\t%.0f\t%u\t%d\n", s->label, lib, cipher, name, s->size,
         per_op[BATCHES / 2], per_op[BATCHES / 10], per_op[BATCHES - 1 - BATCHES / 10],
         (double) total / ((double) n * BATCHES), n, sched_getcpu());
  fflush(stdout);
}

static inline void measure_sizes(struct state *s, const char *lib, const char *cipher, op_f seal, op_f open) {
  for (size_t i = 0; i < sizeof sizes / sizeof sizes[0]; i++) {
    s->size = sizes[i];
    measure(s, lib, cipher, "seal", seal);
    measure(s, lib, cipher, "open", open);
  }
}

static inline int evp_start(struct state *s, const EVP_CIPHER *cipher) {
  if (s->enc) s->evp->ctx_free(s->enc);
  if (s->dec) s->evp->ctx_free(s->dec);
  s->enc = s->evp->ctx_new();
  s->dec = s->evp->ctx_new();
  return s->enc && s->dec
      && s->evp->encrypt_init(s->enc, cipher, NULL, s->key, s->nonce)
      && s->evp->decrypt_init(s->dec, cipher, NULL, s->key, s->nonce);
}

static inline int evp_keysetup(struct state *s) {
  return !s->evp->encrypt_init(s->enc, NULL, NULL, s->key, NULL);
}

static inline int evp_seal(struct state *s) {
  int n, m;
  return !(s->evp->encrypt_init(s->enc, NULL, NULL, NULL, s->nonce)
        && s->evp->encrypt_update(s->enc, s->sealed, &n, s->plain, (int) s->size)
        && s->evp->encrypt_final(s->enc, s->sealed + n, &m)
        && s->evp->ctrl(s->enc, EVP_GET_TAG, TAG_SIZE, s->sealed + s->size));
}

static inline int evp_open(struct state *s) {
  int n, m;
  return !(s->evp->decrypt_init(s->dec, NULL, NULL, NULL, s->nonce)
        && s->evp->decrypt_update(s->dec, s->opened, &n, s->sealed, (int) s->size)
        && s->evp->ctrl(s->dec, EVP_SET_TAG, TAG_SIZE, s->sealed + s->size)
        && s->evp->decrypt_final(s->dec, s->opened + n, &m) > 0);
}

static inline void run_evp(struct state *s, const char *lib) {
  const char *names[] = {"aes256gcm", "chacha20poly1305"};
  const EVP_CIPHER *ciphers[] = {s->evp->aes_256_gcm(), s->evp->chacha20_poly1305 ? s->evp->chacha20_poly1305() : NULL};
  for (int c = 0; c < 2; c++) {
    if (!ciphers[c]) continue;
    if (!evp_start(s, ciphers[c])) {
      printf("error\t%s\t%s\t%s\tinit\n", s->label, lib, names[c]);
      continue;
    }
    s->size = sizeof s->key;
    measure(s, lib, names[c], "keysetup", evp_keysetup);
    measure_sizes(s, lib, names[c], evp_seal, evp_open);
  }
}

static inline void crypton_xsalsa20(const struct crypton *c, crypton_salsa_context *st, uint8_t rs[32], const uint8_t key[32], const uint8_t nonce[24]) {
  uint8_t first[24] = {0};
  memcpy(first + 16, nonce, 8);
  c->xsalsa_init(st, 20, 32, key, 24, first);
  c->xsalsa_derive(st, 16, nonce + 8);
  c->salsa_generate(rs, st, 32);
}

static inline int crypton_sbox_seal(struct state *s) {
  crypton_salsa_context st;
  uint8_t rs[32];
  poly1305_ctx p;
  crypton_xsalsa20(s->crypton, &st, rs, s->key, s->nonce);
  s->crypton->salsa_combine(s->sealed + TAG_SIZE, &st, s->plain, (uint32_t) s->size);
  s->crypton->poly1305_init(&p, (poly1305_key *) rs);
  s->crypton->poly1305_update(&p, s->sealed + TAG_SIZE, (uint32_t) s->size);
  s->crypton->poly1305_finalize(s->sealed, &p);
  return 0;
}

static inline int crypton_sbox_open(struct state *s) {
  crypton_salsa_context st;
  uint8_t rs[32], tag[TAG_SIZE];
  poly1305_ctx p;
  crypton_xsalsa20(s->crypton, &st, rs, s->key, s->nonce);
  s->crypton->poly1305_init(&p, (poly1305_key *) rs);
  s->crypton->poly1305_update(&p, s->sealed + TAG_SIZE, (uint32_t) s->size);
  s->crypton->poly1305_finalize(tag, &p);
  s->crypton->salsa_combine(s->opened, &st, s->sealed + TAG_SIZE, (uint32_t) s->size);
  return !same(tag, s->sealed, TAG_SIZE);
}

static inline int crypton_keysetup(struct state *s) {
  s->crypton->aes_initkey(&s->aes, s->key, sizeof s->key);
  return 0;
}

static inline int crypton_gcm_seal(struct state *s) {
  aes_gcm g;
  s->crypton->gcm_init(&g, &s->aes, s->nonce, GCM_IV_SIZE);
  s->crypton->gcm_encrypt(s->sealed, &g, &s->aes, s->plain, (uint32_t) s->size);
  s->crypton->gcm_finish(s->sealed + s->size, &g, &s->aes);
  return 0;
}

static inline int crypton_gcm_open(struct state *s) {
  aes_gcm g;
  uint8_t tag[TAG_SIZE];
  s->crypton->gcm_init(&g, &s->aes, s->nonce, GCM_IV_SIZE);
  s->crypton->gcm_decrypt(s->opened, &g, &s->aes, s->sealed, (uint32_t) s->size);
  s->crypton->gcm_finish(tag, &g, &s->aes);
  return !same(tag, s->sealed + s->size, TAG_SIZE);
}

static inline void run_crypton(struct state *s, const char *lib) {
  s->size = sizeof s->key;
  measure(s, lib, "aes256gcm", "keysetup", crypton_keysetup);
  measure_sizes(s, lib, "aes256gcm", crypton_gcm_seal, crypton_gcm_open);
  measure_sizes(s, lib, "xsalsa20poly1305", crypton_sbox_seal, crypton_sbox_open);
}

static inline void check_gcm(struct state *s, const char *lib) {
  static uint8_t expected[MAX_SIZE + TAG_SIZE];
  s->size = 1024;
  crypton_keysetup(s);
  int sealed = evp_start(s, s->evp->aes_256_gcm()) && evp_seal(s) == 0;
  memcpy(expected, s->sealed, s->size + TAG_SIZE);
  crypton_gcm_seal(s);
  printf("check\t%s\t%s\tcrypton aes256gcm equals openssl aes256gcm\t%s\n", s->label, lib,
         sealed && same(expected, s->sealed, s->size + TAG_SIZE) ? "ok" : "FAIL");
}
