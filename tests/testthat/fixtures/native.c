/* Native fixtures for the signal tests: each routine ends the process by
 * the signal it is named for, when called on the input "zf". Compiled by
 * the test helper with R CMD SHLIB, never part of the package. */

#include <R.h>
#include <Rinternals.h>

#include <dlfcn.h>
#include <fcntl.h>
#include <signal.h>
#include <stdint.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <unistd.h>

/* The store below is the point, so UBSan, which would report it first
 * (the gcc sanitizer leg), is told not to look. */
#if defined(__has_attribute)
#if __has_attribute(no_sanitize)
#define ZFLF_FX_NO_UBSAN __attribute__((no_sanitize("undefined")))
#endif
#endif
#ifndef ZFLF_FX_NO_UBSAN
#define ZFLF_FX_NO_UBSAN
#endif

/* SIGSEGV: a store through a null pointer. */
ZFLF_FX_NO_UBSAN SEXP zflf_fx_null(void) {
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

/* The signals the bridge resets that have a handler now, in the bridge's
 * order, by the bridge's rule: SA_SIGINFO with a function, or a handler
 * other than SIG_DFL and SIG_IGN. Called in a fresh R, it is the oracle
 * for the bridge's report: R's handlers, and any a sanitizer runtime
 * installed at startup (ASan's and UBSan's SIGSEGV and SIGBUS). */
SEXP zflf_fx_handlers(void) {
    static const int numbers[] = {SIGSEGV, SIGILL, SIGBUS,
                                  SIGINT, SIGUSR1, SIGUSR2};
    static const char *names[] = {"SIGSEGV", "SIGILL", "SIGBUS",
                                  "SIGINT", "SIGUSR1", "SIGUSR2"};
    int n = 0, has[6];
    for (int i = 0; i < 6; i++) {
        struct sigaction old;
        has[i] = 0;
        if (sigaction(numbers[i], NULL, &old) == 0) {
            if (old.sa_flags & SA_SIGINFO) {
                has[i] = old.sa_sigaction != NULL;
            } else {
                has[i] = old.sa_handler != SIG_DFL && old.sa_handler != SIG_IGN;
            }
        }
        n += has[i];
    }
    SEXP out = PROTECT(Rf_allocVector(STRSXP, n));
    for (int i = 0, j = 0; i < 6; i++) {
        if (has[i]) {
            SET_STRING_ELT(out, j++, Rf_mkChar(names[i]));
        }
    }
    UNPROTECT(1);
    return out;
}

/* Whether this process already has a sanitizer runtime: ASan's or UBSan's
 * entry points resolve from the global scope. Gate A preloads ASan into a
 * plain R only; into an R built with a sanitizer (the sanitizer jobs) it
 * would be a second runtime. */
SEXP zflf_fx_sanitized(void) {
    static const char *syms[] = {"__asan_init", "__ubsan_handle_add_overflow",
                                 "__tsan_init", "__msan_init"};
    int found = 0;
    for (int i = 0; i < 4; i++) {
        found = found || dlsym(RTLD_DEFAULT, syms[i]) != NULL;
    }
    return Rf_ScalarLogical(found);
}
