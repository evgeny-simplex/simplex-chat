#define BUILD "20261215"
#define HIDDEN __attribute__((visibility("hidden")))
#undef inline
#define INLINE __inline__ __attribute__((always_inline))
#define THREAD_LOCAL __thread
#define PACKAGE_NAME "libjpeg-turbo"
#define VERSION "3.2.2"
#define SIZEOF_SIZE_T __SIZEOF_SIZE_T__

#if __SIZEOF_SIZE_T__ == __SIZEOF_LONG__
#define HAVE_BUILTIN_CTZL
#endif

#define FALLTHROUGH __attribute__((fallthrough));

#ifndef BITS_IN_JSAMPLE
#define BITS_IN_JSAMPLE 8
#endif

#undef C_ARITH_CODING_SUPPORTED
#undef D_ARITH_CODING_SUPPORTED
#undef WITH_SIMD

#if BITS_IN_JSAMPLE == 8
#define D_ARITH_CODING_SUPPORTED 1
#ifdef __wasm_simd128__
#define WITH_SIMD 1
#endif
#define SIMD_ARCHITECTURE NONE
#endif
