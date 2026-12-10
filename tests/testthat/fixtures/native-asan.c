/* The sanitized target of the preload tests (Stage E3): compiled by the
 * test helper with clang -fsanitize=address,fuzzer-no-link, so it carries
 * inline 8-bit counters that register with whichever libFuzzer the global
 * scope gives it when it is loaded. One defect, a heap overflow, behind the
 * prefix "ZUFZ", as zufuzz's docker/fixture/zufuzzasan has. Never part of
 * the package. */

#include <R.h>
#include <Rinternals.h>

#include <stdlib.h>
#include <string.h>

SEXP zflf_asan_consume(SEXP data) {
    R_xlen_t n = XLENGTH(data);
    const unsigned char *p = RAW(data);
    if (n < 4) {
        return ScalarInteger(0);
    }
    if (!(p[0] == 'Z' && p[1] == 'U' && p[2] == 'F' && p[3] == 'Z')) {
        return ScalarInteger(1);
    }
    /* The remainder, copied into 8 bytes without checking that it fits. */
    char *buf = malloc(8);
    if (buf == NULL) {
        return ScalarInteger(-1);
    }
    memcpy(buf, p + 4, (size_t) (n - 4));
    int out = buf[0];
    free(buf);
    return ScalarInteger(out);
}
