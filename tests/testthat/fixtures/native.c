/* Native fixtures for the signal tests: each routine ends the process by
 * the signal it is named for, when called on the input "zf". Compiled by
 * the test helper with R CMD SHLIB, never part of the package. */

#include <R.h>
#include <Rinternals.h>

#include <fcntl.h>
#include <signal.h>
#include <stdint.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <unistd.h>

/* SIGSEGV: a store through a null pointer. */
SEXP zflf_fx_null(void) {
    volatile int *p = NULL;
    *p = 1;
    return R_NilValue;
}

/* SIGILL: an undefined instruction. __builtin_trap() is one (ud2) on
 * x86-64, but on arm64 it is brk, which raises SIGTRAP; udf #0 is the
 * architecture's permanently undefined instruction. */
SEXP zflf_fx_ill(void) {
#if defined(__x86_64__) || defined(__i386__)
    __asm__ volatile("ud2");
#elif defined(__aarch64__)
    __asm__ volatile("udf #0");
#else
    raise(SIGILL);
#endif
    return R_NilValue;
}

/* SIGBUS: a read from a page of a mapping that lies wholly past the end of
 * its file, which is SIGBUS on Linux and on macOS. A misaligned access
 * is not: x86-64 and arm64 both allow it for ordinary loads. */
SEXP zflf_fx_bus(void) {
    char path[] = "/tmp/zflf-bus-XXXXXX";
    int fd = mkstemp(path);
    if (fd < 0) {
        Rf_error("mkstemp failed");
    }
    unlink(path);
    long page = sysconf(_SC_PAGESIZE);
    if (ftruncate(fd, page) != 0) {
        Rf_error("ftruncate failed");
    }
    volatile char *map =
        (volatile char *) mmap(NULL, (size_t) page, PROT_READ, MAP_SHARED, fd, 0);
    if (map == (volatile char *) MAP_FAILED) {
        Rf_error("mmap failed");
    }
    if (ftruncate(fd, 0) != 0) {
        Rf_error("ftruncate failed");
    }
    char c = map[0];
    (void) c;
    return R_NilValue;
}

/* A hang no R interrupt check can see. */
SEXP zflf_fx_busy(void) {
    volatile uint64_t i = 0;
    for (;;) {
        i++;
    }
    return R_NilValue;
}
