#define _GNU_SOURCE
#include <sys/auxv.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <sys/utsname.h>
#include <unistd.h>

#include <openssl/crypto.h>
#include <openssl/evp.h>
#include <sodium.h>

#include "bench.h"

#ifndef AT_HWCAP2
#define AT_HWCAP2 26
#endif

extern unsigned int OPENSSL_armcap_P;

static const struct evp linked_evp = {
  EVP_CIPHER_CTX_new,
  EVP_CIPHER_CTX_free,
  EVP_aes_256_gcm,
  EVP_chacha20_poly1305,
  EVP_EncryptInit_ex,
  EVP_EncryptUpdate,
  EVP_EncryptFinal_ex,
  EVP_DecryptInit_ex,
  EVP_DecryptUpdate,
  EVP_DecryptFinal_ex,
  EVP_CIPHER_CTX_ctrl,
  OpenSSL_version,
};

static const struct crypton linked_crypton = {
  crypton_aes_initkey,
  crypton_aes_gcm_init,
  crypton_aes_gcm_encrypt,
  crypton_aes_gcm_decrypt,
  crypton_aes_gcm_finish,
  crypton_xsalsa_init,
  crypton_xsalsa_derive,
  crypton_salsa_generate,
  crypton_salsa_combine,
  crypton_poly1305_init,
  crypton_poly1305_update,
  crypton_poly1305_finalize,
};

static struct state bench;
static crypto_aead_aes256gcm_state sodium_aes;
static uint8_t fresh_nonce[24];
static uint8_t *page;
static size_t page_size;

static int sodium_xchacha_seal(struct state *s) {
  return crypto_aead_xchacha20poly1305_ietf_encrypt(s->sealed, NULL, s->plain, s->size, NULL, 0, NULL, s->nonce, s->key);
}

static int sodium_xchacha_open(struct state *s) {
  return crypto_aead_xchacha20poly1305_ietf_decrypt(s->opened, NULL, NULL, s->sealed, s->size + TAG_SIZE, NULL, 0, s->nonce, s->key);
}

static int sodium_sbox_seal(struct state *s) {
  return crypto_secretbox_easy(s->sealed, s->plain, s->size, s->nonce, s->key);
}

static int sodium_sbox_open(struct state *s) {
  return crypto_secretbox_open_easy(s->opened, s->sealed, s->size + TAG_SIZE, s->nonce, s->key);
}

static int sodium_aes_keysetup(struct state *s) {
  return crypto_aead_aes256gcm_beforenm(&sodium_aes, s->key);
}

static int sodium_aes_seal(struct state *s) {
  return crypto_aead_aes256gcm_encrypt_afternm(s->sealed, NULL, s->plain, s->size, NULL, 0, NULL, s->nonce, &sodium_aes);
}

static int sodium_aes_open(struct state *s) {
  return crypto_aead_aes256gcm_decrypt_afternm(s->opened, NULL, NULL, s->sealed, s->size + TAG_SIZE, NULL, 0, s->nonce, &sodium_aes);
}

static int sodium_nonce(struct state *s) {
  randombytes_buf(fresh_nonce, sizeof fresh_nonce);
  return 0;
}

static int lock_unlock(struct state *s) {
  return mlock(page, page_size) || munlock(page, page_size);
}

static int map_lock_unmap(struct state *s) {
  uint8_t *p = mmap(NULL, page_size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  return p == MAP_FAILED || mlock(p, page_size) || munmap(p, page_size);
}

static void print_info(void) {
  struct utsname u;
  uname(&u);
  unsigned long hwcap = getauxval(AT_HWCAP), hwcap2 = getauxval(AT_HWCAP2);
  printf("info\t%s\tmachine\t%s\n", bench.label, u.machine);
  printf("info\t%s\tcpus\t%ld\n", bench.label, sysconf(_SC_NPROCESSORS_CONF));
  printf("info\t%s\thwcap\t0x%lx\tneon=%d\n", bench.label, hwcap, (hwcap & (1UL << 12)) != 0);
  printf("info\t%s\thwcap2\t0x%lx\taes=%d\tpmull=%d\tsha1=%d\tsha2=%d\tcrc32=%d\n", bench.label, hwcap2,
         (hwcap2 & 1) != 0, (hwcap2 & 2) != 0, (hwcap2 & 4) != 0, (hwcap2 & 8) != 0, (hwcap2 & 16) != 0);
  OPENSSL_init_crypto(0, NULL);
  printf("info\t%s\topenssl\t%s\n", bench.label, OpenSSL_version(OPENSSL_VERSION));
  printf("info\t%s\topenssl_platform\t%s\n", bench.label, OpenSSL_version(OPENSSL_PLATFORM));
  printf("info\t%s\topenssl_cflags\t%s\n", bench.label, OpenSSL_version(OPENSSL_CFLAGS));
  printf("info\t%s\topenssl_armcap\t0x%x\tneon=%d\taes=%d\tpmull=%d\n", bench.label, OPENSSL_armcap_P,
         (OPENSSL_armcap_P & 1) != 0, (OPENSSL_armcap_P & 4) != 0, (OPENSSL_armcap_P & 32) != 0);
  printf("info\t%s\tsodium\t%s\tneon=%d\tarmcrypto=%d\taes256gcm=%d\n", bench.label, sodium_version_string(),
         sodium_runtime_has_neon(), sodium_runtime_has_armcrypto(), crypto_aead_aes256gcm_is_available());
}

static void print_mlock(void) {
  struct rlimit r;
  getrlimit(RLIMIT_MEMLOCK, &r);
  printf("info\t%s\tmemlock_limit\t%llu\t%llu\n", bench.label, (unsigned long long) r.rlim_cur, (unsigned long long) r.rlim_max);
  page_size = (size_t) sysconf(_SC_PAGESIZE);
  page = mmap(NULL, page_size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  uint64_t begin = now_ns();
  int failed = mlock(page, page_size);
  uint64_t first = now_ns() - begin;
  printf("info\t%s\tmlock_first\t%s\t%llu\n", bench.label, failed ? strerror(errno) : "ok", (unsigned long long) first);
  printf("info\t%s\tmadvise_dontdump\t%s\n", bench.label, madvise(page, page_size, MADV_DONTDUMP) ? strerror(errno) : "ok");
  if (failed) return;
  munlock(page, page_size);
  bench.size = page_size;
  measure(&bench, "posix", "page", "mlock+munlock", lock_unlock);
  measure(&bench, "posix", "page", "mmap+mlock+munmap", map_lock_unmap);
}

static void print_checks(void) {
  static uint8_t expected[MAX_SIZE + TAG_SIZE];
  uint8_t zero[16] = {0}, subkey[32];
  check_gcm(&bench, "linked");
  bench.size = 1024;
  crypton_sbox_seal(&bench);
  memcpy(expected, bench.sealed, bench.size + TAG_SIZE);
  crypto_core_hsalsa20(subkey, zero, bench.key, NULL);
  crypto_secretbox_easy(bench.sealed, bench.plain, bench.size, bench.nonce, subkey);
  printf("check\t%s\tlinked\tcrypton xsalsa20poly1305 equals sodium secretbox with hsalsa20(key, 0)\t%s\n", bench.label,
         same(expected, bench.sealed, bench.size + TAG_SIZE) ? "ok" : "FAIL");
}

static void run_sodium(void) {
  measure_sizes(&bench, "sodium", "xchacha20poly1305", sodium_xchacha_seal, sodium_xchacha_open);
  measure_sizes(&bench, "sodium", "xsalsa20poly1305", sodium_sbox_seal, sodium_sbox_open);
  bench.size = sizeof fresh_nonce;
  measure(&bench, "sodium", "random", "nonce", sodium_nonce);
  if (!crypto_aead_aes256gcm_is_available()) return;
  bench.size = sizeof bench.key;
  measure(&bench, "sodium", "aes256gcm", "keysetup", sodium_aes_keysetup);
  measure_sizes(&bench, "sodium", "aes256gcm", sodium_aes_seal, sodium_aes_open);
}

static void run_openssl(void) {
  OPENSSL_init_crypto(0, NULL);
  printf("info\t%s\topenssl_armcap\t0x%x\n", bench.label, OPENSSL_armcap_P);
  run_evp(&bench, "openssl");
}

int main(int argc, char **argv) {
  if (argc < 4) {
    fprintf(stderr, "usage: encbench <label> <cpu or -1> info|mlock|check|sodium|openssl|crypton...\n");
    return 2;
  }
  if (sodium_init() < 0) return 1;
  start(&bench, argv[1]);
  pin(atoi(argv[2]));
  bench.evp = &linked_evp;
  bench.crypton = &linked_crypton;
  for (int i = 3; i < argc; i++) {
    if (!strcmp(argv[i], "info")) print_info();
    else if (!strcmp(argv[i], "mlock")) print_mlock();
    else if (!strcmp(argv[i], "check")) print_checks();
    else if (!strcmp(argv[i], "sodium")) run_sodium();
    else if (!strcmp(argv[i], "openssl")) run_openssl();
    else if (!strcmp(argv[i], "crypton")) run_crypton(&bench, "crypton");
    else printf("error\t%s\tsection\t%s\n", bench.label, argv[i]);
  }
  return 0;
}
