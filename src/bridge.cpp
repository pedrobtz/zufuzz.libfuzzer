// The bridge between R and libFuzzer (zufuzz design §4, §15).
//
// Stage E0 laid the foundation: the routine registration, and internal
// probes that show the build is what it should be. Stage E1 adds the
// campaign: zflf_run_driver() registers zufuzz's counter region, resets R's
// signal handlers and calls LLVMFuzzerRunDriver(); zflf_callback() runs the
// R side of each input under unwind protection and aborts on a finding.
//
// Only libFuzzer's documented interface is used, declared here rather than
// taken from its headers: LLVMFuzzerRunDriver and the sancov registration
// calls. That is what keeps an external libFuzzer archive
// (ZUFUZZ_LIBFUZZER_LIB, ZUFUZZ_CLANG) a link-time swap. src/libfuzzer/ is
// never patched; any workaround goes here.

#define R_NO_REMAP
#include <R.h>
#include <Rinternals.h>
#include <R_ext/Rdynload.h>
#include <R_ext/Visibility.h>

#include <dlfcn.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <unistd.h>

#if defined(__APPLE__)
// <mach-o/dyld.h>'s declaration: the header itself redefines R's TRUE and
// FALSE.
extern "C" int _NSGetExecutablePath(char *buf, uint32_t *bufsize);
#endif

#include <cerrno>
#include <climits>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <thread>

#include <sys/stat.h>

#include "bridge_core.h"

extern "C" {
// libFuzzer as a library: https://llvm.org/docs/LibFuzzer.html
int LLVMFuzzerRunDriver(int *argc, char ***argv,
                        int (*UserCb)(const uint8_t *Data, size_t Size));
// SanitizerCoverage's registration calls, which libFuzzer defines
// (FuzzerTracePC.cpp): a module's inline 8-bit counters, and the table of
// (PC, flags) pairs beside them, one pair per counter.
void __sanitizer_cov_8bit_counters_init(uint8_t *start, uint8_t *stop);
void __sanitizer_cov_pcs_init(const uintptr_t *pcs_beg,
                              const uintptr_t *pcs_end);
// The comparison hooks libFuzzer defines (FuzzerTracePC.cpp), the
// interface zufuzz's comparison sites are forwarded to (zufuzz Stage 9).
void __sanitizer_weak_hook_memcmp(void *caller_pc, const void *s1,
                                  const void *s2, size_t n, int result);
void __sanitizer_weak_hook_memmem(void *called_pc, const void *s1,
                                  size_t len1, const void *s2, size_t len2,
                                  void *result);
void __sanitizer_cov_trace_cmp8(uint64_t Arg1, uint64_t Arg2);
}

namespace {

// Never called: -help=1 returns before libFuzzer runs an input.
int zflf_no_input(const uint8_t *, size_t) { return 0; }

// The flag names libFuzzer's -help lists, from the vendored FuzzerFlags.def
// itself, expanded with the descriptions FuzzerDriver.cpp gives them:
// PrintHelp() skips a flag whose description starts with "internal flag"
// and lists the rest, deprecated ones included. It is the oracle
// test-build.R compares the driver's help with.
#define FUZZER_FLAG_INT(Name, Default, Description) {#Name, Description},
#define FUZZER_FLAG_UNSIGNED(Name, Default, Description) {#Name, Description},
#define FUZZER_FLAG_STRING(Name, Description) {#Name, Description},
#define FUZZER_DEPRECATED_FLAG(Name) {#Name, "Deprecated; don't use"},
struct zflf_flag {
    const char *name;
    const char *description;
};
const zflf_flag zflf_flags[] = {
#include "libfuzzer/FuzzerFlags.def"
};
#undef FUZZER_FLAG_INT
#undef FUZZER_FLAG_UNSIGNED
#undef FUZZER_FLAG_STRING
#undef FUZZER_DEPRECATED_FLAG

} // namespace

extern "C" {

// Calls LLVMFuzzerRunDriver(argv0, -help=1) with stderr sent to `path`, and
// returns its result. -help is the one flag that returns from the driver
// without running anything (FuzzerDriver.cpp), so this reaches the linked
// libFuzzer and parses argv without starting a campaign.
SEXP zflf_driver_help(SEXP argv0_, SEXP path_) {
    if (!Rf_isString(argv0_) || XLENGTH(argv0_) != 1 ||
        STRING_ELT(argv0_, 0) == NA_STRING || !Rf_isString(path_) ||
        XLENGTH(path_) != 1 || STRING_ELT(path_, 0) == NA_STRING) {
        Rf_error("argv0 and path must be single strings");
    }
    const char *path = R_ExpandFileName(Rf_translateChar(STRING_ELT(path_, 0)));
    int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (fd < 0) {
        Rf_error("cannot open '%s' for libFuzzer's output", path);
    }
    // libFuzzer copies argv into its own strings, but takes char **.
    static char help[] = "-help=1";
    char *argv0 = const_cast<char *>(Rf_translateChar(STRING_ELT(argv0_, 0)));
    char *argv[] = {argv0, help, nullptr};
    char **argvp = argv;
    int argc = 2;

    fflush(nullptr);
    int saved = dup(STDERR_FILENO);
    if (saved < 0) {
        close(fd);
        Rf_error("cannot duplicate stderr");
    }
    dup2(fd, STDERR_FILENO);
    close(fd);
    int rc = LLVMFuzzerRunDriver(&argc, &argvp, zflf_no_input);
    fflush(nullptr);
    dup2(saved, STDERR_FILENO);
    close(saved);
    return Rf_ScalarInteger(rc);
}

// The flags of the vendored FuzzerFlags.def that -help lists.
SEXP zflf_help_flags(void) {
    const size_t n = sizeof(zflf_flags) / sizeof(zflf_flags[0]);
    size_t k = 0;
    for (size_t i = 0; i < n; i++) {
        if (strstr(zflf_flags[i].description, "internal flag") !=
            zflf_flags[i].description) {
            k++;
        }
    }
    SEXP out = PROTECT(Rf_allocVector(STRSXP, (R_xlen_t) k));
    k = 0;
    for (size_t i = 0; i < n; i++) {
        if (strstr(zflf_flags[i].description, "internal flag") !=
            zflf_flags[i].description) {
            SET_STRING_ELT(out, (R_xlen_t) k++, Rf_mkChar(zflf_flags[i].name));
        }
    }
    UNPROTECT(1);
    return out;
}

// The counter region as zufuzz reports it through R_GetCCallable(), the
// documented route between packages' C code: the number of counters between
// start and end, 0 when there is no region. Stage E1 registers the same
// (start, end) with __sanitizer_cov_8bit_counters_init.
SEXP zflf_region_size(void) {
    typedef void (*accessor_fn)(uint8_t **, uint8_t **);
    accessor_fn accessor =
        (accessor_fn) R_GetCCallable("zufuzz", "zufuzz_counter_region");
    uint8_t *start = nullptr;
    uint8_t *end = nullptr;
    accessor(&start, &end);
    if (start == nullptr || end == nullptr) {
        return Rf_ScalarReal(0);
    }
    return Rf_ScalarReal((double) (end - start));
}

} // extern "C"

// `name` as the global scope resolves it: the executable, the preloaded
// objects, their dependencies, then everything loaded with RTLD_GLOBAL, in
// that order, which is what a package loaded later (RTLD_LOCAL) binds
// through first. Through the main program's handle, not RTLD_DEFAULT:
// glibc resolves RTLD_DEFAULT in the caller's own scope, and this object is
// linked -Bsymbolic (configure), which puts the object itself first, so
// RTLD_DEFAULT here would always answer with this package's own copy.
void *zflf_global_lookup(const char *name) {
    void *main_program = dlopen(nullptr, RTLD_LAZY);
    if (main_program == nullptr) {
        return nullptr;
    }
    void *p = dlsym(main_program, name);
    dlclose(main_program);
    return p;
}

extern "C" {

// Whether the dynamic linker resolves `name` in the global scope, as it
// would for a target package loaded later. TRUE for libFuzzer's symbols
// only if this shared object was loaded with local = FALSE (design §10).
SEXP zflf_global_symbol(SEXP name_) {
    if (!Rf_isString(name_) || XLENGTH(name_) != 1 ||
        STRING_ELT(name_, 0) == NA_STRING) {
        Rf_error("name must be a single string");
    }
    void *p = zflf_global_lookup(CHAR(STRING_ELT(name_, 0)));
    return Rf_ScalarLogical(p != nullptr);
}

// "vendored", or "external" under ZUFUZZ_LIBFUZZER_LIB / ZUFUZZ_CLANG.
SEXP zflf_libfuzzer_source(void) {
#ifdef ZUFUZZ_LIBFUZZER_EXTERNAL
    return Rf_mkString("external");
#else
    return Rf_mkString("vendored");
#endif
}

// -- the campaign (Stage E1) ------------------------------------------------

} // extern "C"

namespace {

// The R side of one input: a call `run_input(<raw>)`, preserved for the
// life of the process (the driver never returns), and the continuation
// R_UnwindProtect() needs.
SEXP zflf_call = nullptr;
SEXP zflf_cont = nullptr;
bool zflf_started = false;

// What the bridge did to the signals before the driver, kept so that it
// can be reported: R's handlers would otherwise keep libFuzzer from
// installing its own (design §4, "Signals").
struct zflf_signal {
    int number;
    const char *name;
    bool replaced;
};
zflf_signal zflf_signals[] = {
    {SIGSEGV, "SIGSEGV", false}, {SIGILL, "SIGILL", false},
    {SIGBUS, "SIGBUS", false},   {SIGINT, "SIGINT", false},
    {SIGUSR1, "SIGUSR1", false}, {SIGUSR2, "SIGUSR2", false}};

// Each of the six to SIG_DFL, noting which had a handler. libFuzzer's
// SetSigaction() installs its own only over SIG_DFL or SIG_IGN (and chains
// an SA_SIGINFO SIGSEGV handler), so without this R's handlers keep SIGILL,
// SIGBUS, SIGINT, SIGUSR1 and SIGUSR2: a crash would end in R's "caught
// segfault" with no artifact, and Ctrl-C would only set R's interrupt flag.
void zflf_reset_signals(void) {
    for (auto &s : zflf_signals) {
        struct sigaction old;
        memset(&old, 0, sizeof old);
        if (sigaction(s.number, nullptr, &old) != 0) {
            continue;
        }
        if (old.sa_flags & SA_SIGINFO) {
            s.replaced = old.sa_sigaction != nullptr;
        } else {
            s.replaced = old.sa_handler != SIG_DFL && old.sa_handler != SIG_IGN;
        }
        struct sigaction dfl;
        memset(&dfl, 0, sizeof dfl);
        dfl.sa_handler = SIG_DFL;
        sigemptyset(&dfl.sa_mask);
        sigaction(s.number, &dfl, nullptr);
    }
}

// One line on stderr, before libFuzzer's own: which signals were reset and
// which of them had a handler, R's or anyone's.
void zflf_report_signals(void) {
    REprintf("INFO: zufuzz: reset to SIG_DFL:");
    for (const auto &s : zflf_signals) {
        REprintf(" %s", s.name);
    }
    REprintf("; had a handler:");
    bool any = false;
    for (const auto &s : zflf_signals) {
        if (s.replaced) {
            REprintf(" %s", s.name);
            any = true;
        }
    }
    REprintf("%s\n", any ? "" : " none");
}

// -- which libFuzzer drives (Stage E3) ---------------------------------------
//
// The libFuzzer that runs the campaign is the one the global scope resolves
// LLVMFuzzerRunDriver to: this package's own, or the preload
// (preload_path(), zufuzz design §10, Configuration B) when one is ahead of
// it. A target loaded later binds its sancov calls through that same scope,
// so its counters go to that copy, and R's region must go there too. The
// driver and both registration calls are taken from that object's own
// handle: a sanitizer runtime loaded before it defines the registration
// calls as weak no-ops (sanitizer_coverage_libcdep_new.cpp), and ELF
// resolves a plain call to the first definition, so the counters went to
// the sanitizer and libFuzzer saw no module (PR #16's ASan leg). dlsym() on
// a handle searches that object first. On Linux this object is linked
// -Bsymbolic (configure), so its own copy of libFuzzer keeps its globals to
// itself while a preloaded copy drives: interposed, the two copies built
// and destroyed one set of globals twice (a double free at exit, E3).
typedef int (*run_driver_fn)(int *, char ***,
                             int (*)(const uint8_t *, size_t));
typedef void (*counters_init_fn)(uint8_t *, uint8_t *);
typedef void (*pcs_init_fn)(const uintptr_t *, const uintptr_t *);

struct zflf_engine {
    run_driver_fn run;
    counters_init_fn counters_init;
    pcs_init_fn pcs_init;
    const char *path; // the object that defines them, or nullptr
    bool own;         // this package's copy
    // The comparison hooks of the same copy: hints must reach the tables
    // of the libFuzzer that runs the campaign.
    zflf_cmp_hooks cmp;
};

// The object `addr` lies in, by its base address, and its path.
bool zflf_object_of(const void *addr, const void **base, const char **path) {
    Dl_info info;
    if (addr == nullptr || dladdr(addr, &info) == 0) {
        return false;
    }
    *base = info.dli_fbase;
    *path = info.dli_fname;
    return true;
}

zflf_engine zflf_resolve_engine(void) {
    zflf_engine e = {&LLVMFuzzerRunDriver,
                     &__sanitizer_cov_8bit_counters_init,
                     &__sanitizer_cov_pcs_init,
                     nullptr,
                     true,
                     {&__sanitizer_weak_hook_memcmp,
                      &__sanitizer_weak_hook_memmem,
                      &__sanitizer_cov_trace_cmp8, 0}};
    const void *own_base = nullptr;
    const char *own_path = nullptr;
    if (!zflf_object_of(reinterpret_cast<void *>(&zflf_resolve_engine),
                        &own_base, &own_path)) {
        return e;
    }
    e.path = own_path;
    const void *base = own_base;
    const char *path = own_path;
    void *global = zflf_global_lookup("LLVMFuzzerRunDriver");
    if (global != nullptr && zflf_object_of(global, &base, &path) &&
        base != own_base) {
        e.own = false;
        e.path = path;
    }
    void *handle = dlopen(e.path, RTLD_LAZY | RTLD_NOLOAD);
    if (handle == nullptr) {
        e.own = true;
        e.path = own_path;
        handle = dlopen(own_path, RTLD_LAZY | RTLD_NOLOAD);
        if (handle == nullptr) {
            return e;
        }
    }
    void *run = dlsym(handle, "LLVMFuzzerRunDriver");
    void *counters = dlsym(handle, "__sanitizer_cov_8bit_counters_init");
    void *pcs = dlsym(handle, "__sanitizer_cov_pcs_init");
    void *memcmp_hook = dlsym(handle, "__sanitizer_weak_hook_memcmp");
    void *memmem_hook = dlsym(handle, "__sanitizer_weak_hook_memmem");
    void *cmp8 = dlsym(handle, "__sanitizer_cov_trace_cmp8");
    if (run != nullptr && counters != nullptr && pcs != nullptr) {
        e.run = (run_driver_fn) run;
        e.counters_init = (counters_init_fn) counters;
        e.pcs_init = (pcs_init_fn) pcs;
        // A copy without them (an external archive built without the
        // hooks) gets no hints rather than another copy's.
        e.cmp.memcmp = (decltype(e.cmp.memcmp)) memcmp_hook;
        e.cmp.memmem = (decltype(e.cmp.memmem)) memmem_hook;
        e.cmp.cmp8 = (decltype(e.cmp.cmp8)) cmp8;
    } else {
        e.own = true;
        e.path = own_path;
    }
    // Neither object is unloaded while the process runs: one is this
    // package, the other was preloaded.
    dlclose(handle);
    return e;
}

zflf_engine zflf_engine_used = {nullptr, nullptr, nullptr, nullptr, true,
                                 {nullptr, nullptr, nullptr, 0}};

// zufuzz's hook (zufuzz_core.h): each hint from a comparison site, to the
// driving libFuzzer's comparison hooks, a site's pc being the region's
// base plus its id (zufuzz design §5).
void zflf_cmp_hook(int kind, uint32_t site, const void *a, size_t an,
                   const void *b, size_t bn) {
    zflf_forward_cmp(&zflf_engine_used.cmp, kind, site, a, an, b, bn);
}

typedef void (*zflf_cmp_hook_fn)(int, uint32_t, const void *, size_t,
                                 const void *, size_t);
typedef void (*zflf_set_cmp_hook_fn)(zflf_cmp_hook_fn);

// The registered region, kept for the coverage sums (Stage E2).
uint8_t *zflf_region = nullptr;
size_t zflf_region_n = 0;

// zufuzz's region, through the accessor it registers for other packages:
// its number of counters, 0 when no site is instrumented.
size_t zflf_region_of(uint8_t **start, uint8_t **end) {
    typedef void (*accessor_fn)(uint8_t **, uint8_t **);
    accessor_fn accessor =
        (accessor_fn) R_GetCCallable("zufuzz", "zufuzz_counter_region");
    *start = nullptr;
    *end = nullptr;
    accessor(start, end);
    if (*start == nullptr || *end == nullptr || *end <= *start) {
        return 0;
    }
    return (size_t) (*end - *start);
}

// The region, registered with the driving libFuzzer as one module, with
// `pcs`, its PC table of 2 * n entries. Nothing is registered when no site
// is instrumented: libFuzzer then runs as the unguided baseline and says so
// (design §4, "Unguided baseline"). libFuzzer wants a PC table of the same
// length as the counters (it reports a mismatch as a compiler bug). Each
// site's "PC" is its counter's address: unique, stable for the campaign,
// and never executed. Flags 0: no site is marked as a function entry.
void zflf_register_region(uint8_t *start, size_t n, uintptr_t *pcs) {
    zflf_region = start;
    zflf_region_n = n;
    if (n == 0) {
        return;
    }
    for (size_t i = 0; i < n; i++) {
        pcs[2 * i] = (uintptr_t) (start + i);
        pcs[2 * i + 1] = 0;
    }
    zflf_engine_used.counters_init(start, start + n);
    zflf_engine_used.pcs_init(pcs, pcs + 2 * n);
}

// -- the callback -------------------------------------------------------

struct zflf_input {
    const uint8_t *data;
    size_t size;
};

// Set by zflf_on_error(): an R error escaped run_input() itself, as from
// before_each or a failure in zufuzz's own reporting.
bool zflf_escaped = false;

SEXP zflf_eval_input(void *p) {
    zflf_input *in = (zflf_input *) p;
    SEXP raw = PROTECT(Rf_allocVector(RAWSXP, (R_xlen_t) in->size));
    if (in->size > 0) {
        memcpy(RAW(raw), in->data, in->size);
    }
    SETCADR(zflf_call, raw);
    SEXP out = Rf_eval(zflf_call, R_GlobalEnv);
    SETCADR(zflf_call, R_NilValue);
    UNPROTECT(1);
    return out;
}

// The diagnostic is written here, while the condition is still reachable
// from R's handler stack, and in full: nothing is copied or cut. Only
// fields read without evaluating anything, so the handler cannot itself
// raise an error.
const char *zflf_condition_message(SEXP cond) {
    const char *message = "(no message)";
    if (TYPEOF(cond) == VECSXP) {
        SEXP names = Rf_getAttrib(cond, R_NamesSymbol);
        for (R_xlen_t i = 0; TYPEOF(names) == STRSXP && i < XLENGTH(cond) &&
                             i < XLENGTH(names);
             i++) {
            if (strcmp(CHAR(STRING_ELT(names, i)), "message") == 0) {
                SEXP msg = VECTOR_ELT(cond, i);
                if (TYPEOF(msg) == STRSXP && XLENGTH(msg) > 0 &&
                    STRING_ELT(msg, 0) != NA_STRING) {
                    message = CHAR(STRING_ELT(msg, 0));
                }
                break;
            }
        }
    }
    return message;
}

SEXP zflf_on_error(SEXP cond, void *) {
    zflf_escaped = true;
    const char *message = zflf_condition_message(cond);
    REprintf("==zufuzz== Uncaught R error\n  message:     %s\n"
             "  (raised outside the target, by fuzz()'s own code or "
             "before_each)\n",
             message);
    return R_NilValue;
}

// R_tryCatchError() around the call: an error is caught by a handler, so
// it never reaches R's top level, where a non-interactive R would exit()
// with "Execution halted".
SEXP zflf_guarded_input(void *p) {
    return R_tryCatchError(zflf_eval_input, p, zflf_on_error, nullptr);
}

// Any other jump out of R -- an interrupt, a restart -- reaches here
// through R_UnwindProtect() before it can cross libFuzzer's C++ frames.
// It cannot be resumed without crossing them, so it is a finding: say so
// and abort, and libFuzzer writes the input as crash-<sha1>.
[[noreturn]] void zflf_abort(void) {
    fflush(nullptr);
    abort();
}

void zflf_on_unwind(void *, Rboolean jump) {
    if (jump) {
        REprintf("==zufuzz== R unwound out of the fuzz target (an interrupt "
                 "or a restart); aborting so the input is kept\n");
        zflf_abort();
    }
}

// -- coverage_out (Stage E2) ---------------------------------------------
//
// zufuzz's design §6: with coverage_out, zufuzz hands over coverage(hits),
// its run-once writer for the counts passed. libFuzzer zeroes the region
// before every input (TracePC::ResetMaps), so the campaign's counts are
// summed here, saturating at 255 as run-once's counters do, and the report
// is rewritten whenever the sums change. Not from an atexit handler:
// libFuzzer ends a timeout, a native crash, an OOM and an interrupt with
// _Exit(), and a finding is our own abort(), so none would run it. The
// report is therefore current for every input that completed, on every
// exit path, and an input that saturates nothing new costs no write.

SEXP zflf_coverage_call = nullptr; // coverage(<integer>), or nullptr
uint8_t *zflf_sums = nullptr;

SEXP zflf_eval_coverage(void *) {
    SEXP hits = PROTECT(Rf_allocVector(INTSXP, (R_xlen_t) zflf_region_n));
    int *h = INTEGER(hits);
    for (size_t i = 0; i < zflf_region_n; i++) {
        h[i] = zflf_sums[i];
    }
    SETCADR(zflf_coverage_call, hits);
    Rf_eval(zflf_coverage_call, R_GlobalEnv);
    SETCADR(zflf_coverage_call, R_NilValue);
    UNPROTECT(1);
    return R_NilValue;
}

// A report that cannot be written is said once per failure and is not a
// finding: the campaign goes on, and the next change tries again.
SEXP zflf_on_coverage_error(SEXP cond, void *) {
    REprintf("==zufuzz== cannot write coverage_out: %s\n",
             zflf_condition_message(cond));
    return R_NilValue;
}

SEXP zflf_guarded_coverage(void *p) {
    return R_tryCatchError(zflf_eval_coverage, p, zflf_on_coverage_error,
                           nullptr);
}

void zflf_write_coverage(void) {
    if (zflf_coverage_call == nullptr) {
        return;
    }
    SETCADR(zflf_coverage_call, R_NilValue);
    R_UnwindProtect(zflf_guarded_coverage, nullptr, zflf_on_unwind, nullptr,
                    zflf_cont);
}

void zflf_update_coverage(void) {
    if (zflf_coverage_call != nullptr &&
        zflf_accumulate(zflf_region, zflf_sums, zflf_region_n)) {
        zflf_write_coverage();
    }
}

// -- the startup check (Stage E3) -------------------------------------------
//
// zufuzz design §10, "Verification": libFuzzer prints `INFO: Loaded N
// modules (M inline 8-bit counters)` from its Fuzzer constructor, inside the
// driver and before the first input, and native coverage is present only
// if M exceeds R's own sites. Only the process can read its own line, and
// only libFuzzer's documented interface is used, so the bridge reads what
// libFuzzer writes: while the check is on, fd 2 is a pipe whose reader
// thread copies every byte to the real stderr at once and keeps the first
// 64 KiB. At the first input (the main thread, in the callback) fd 2 is put
// back and the reader joined, so nothing is reordered, and the line is
// judged. The reader never calls R.
//
// The check is on only when a sanitized configuration is in use: a
// sanitizer runtime is in the process, or a libFuzzer other than this
// package's drives (a preload). Off in a process that runs no input
// itself, as libFuzzer's driver decides from the same arguments
// (zflf_runs_inputs(), bridge_core.cpp): a -fork, -jobs, -merge,
// -set_cover_merge, -minimize_crash or -cleanse_crash parent (each
// re-executed child checks itself), and under a -close_fd_mask with bit 2,
// where libFuzzer keeps its own copy of fd 2.
// A driver that exits before any input is judged from an atexit handler; a
// libFuzzer _Exit() before the first input (only its "PC tables" size
// error) can lose what the reader had not yet copied.

struct zflf_tee_state {
    bool active = false;
    int saved = -1;
    int read_end = -1;
    pthread_t reader;
    char text[65536];
    size_t used = 0;
};
zflf_tee_state zflf_tee;
bool zflf_check_pending = false;

void *zflf_tee_reader(void *) {
    zflf_tee_copy(zflf_tee.read_end, zflf_tee.saved, zflf_tee.text,
                  sizeof zflf_tee.text, &zflf_tee.used);
    return nullptr;
}

bool zflf_tee_start(void) {
    int fds[2];
    fflush(stderr);
    if (pipe(fds) != 0) {
        return false;
    }
    zflf_tee.saved = dup(STDERR_FILENO);
    if (zflf_tee.saved < 0 || dup2(fds[1], STDERR_FILENO) < 0) {
        if (zflf_tee.saved >= 0) {
            close(zflf_tee.saved);
        }
        close(fds[0]);
        close(fds[1]);
        return false;
    }
    close(fds[1]);
    zflf_tee.read_end = fds[0];
    zflf_tee.used = 0;
    if (pthread_create(&zflf_tee.reader, nullptr, zflf_tee_reader, nullptr) !=
        0) {
        dup2(zflf_tee.saved, STDERR_FILENO);
        close(zflf_tee.saved);
        close(zflf_tee.read_end);
        return false;
    }
    zflf_tee.active = true;
    return true;
}

// Puts fd 2 back; the pipe's last writer closes with it, so the reader
// copies what is left and ends.
void zflf_tee_stop(void) {
    if (!zflf_tee.active) {
        return;
    }
    zflf_tee.active = false;
    fflush(stderr);
    dup2(zflf_tee.saved, STDERR_FILENO);
    pthread_join(zflf_tee.reader, nullptr);
    close(zflf_tee.read_end);
    close(zflf_tee.saved);
}

// Whether `path` is the running program, R's executable.
bool zflf_is_executable(const char *path) {
    char exe[PATH_MAX];
    char obj[PATH_MAX];
    if (path == nullptr || realpath(path, obj) == nullptr) {
        return false;
    }
#if defined(__APPLE__)
    char raw[PATH_MAX];
    uint32_t size = sizeof raw;
    if (_NSGetExecutablePath(raw, &size) != 0 || realpath(raw, exe) == nullptr) {
        return false;
    }
#else
    if (realpath("/proc/self/exe", exe) == nullptr) {
        return false;
    }
#endif
    return strcmp(exe, obj) == 0;
}

// Why no native counter reached the driving libFuzzer: where the global
// scope, which a target loaded later binds through, puts the registration
// call.
void zflf_explain_no_counters(void) {
    void *init = zflf_global_lookup("__sanitizer_cov_8bit_counters_init");
    const void *base = nullptr;
    const char *path = nullptr;
    const void *driver_base = nullptr;
    const char *driver_path = nullptr;
    bool known = zflf_object_of(init, &base, &path);
    if (known &&
        zflf_object_of(reinterpret_cast<void *>(zflf_engine_used.run),
                       &driver_base, &driver_path) &&
        base == driver_base) {
        fprintf(stderr,
                "WARNING: zufuzz: no native counters appeared: no target "
                "built with -fsanitize=fuzzer-no-link was loaded before "
                "fuzz() (zufuzz design §10)\n");
        return;
    }
    bool from_exe = known && zflf_is_executable(path);
    if (from_exe) {
        fprintf(stderr,
                "WARNING: zufuzz: no native counters appeared: R's executable "
                "%s defines the sancov callbacks (a sanitizer runtime linked "
                "into R), ahead of any preload, so a target's counters cannot "
                "reach libFuzzer in this R (zufuzz design §10)\n",
                path != nullptr ? path : "");
    } else {
        fprintf(stderr,
                "WARNING: zufuzz: no native counters appeared: a target's "
                "sancov callbacks resolve to %s, ahead of libFuzzer; preload "
                "zufuzz.libfuzzer::preload_path() ahead of the sanitizer "
                "runtime (LD_PRELOAD=<preload>:<runtime>, "
                "ASAN_OPTIONS=verify_asan_link_order=0) (zufuzz design §10)\n",
                known && path != nullptr ? path : "(nowhere)");
    }
}

// The check itself, once: what libFuzzer reported against R's own sites.
void zflf_check_counters(void) {
    if (!zflf_check_pending) {
        return;
    }
    zflf_check_pending = false;
    zflf_tee_stop();
    size_t modules = 0, counters = 0;
    zflf_loaded_line(zflf_tee.text, &modules, &counters);
    size_t r_modules = zflf_region_n > 0 ? 1 : 0;
    size_t native = counters > zflf_region_n ? counters - zflf_region_n : 0;
    size_t native_modules = modules > r_modules ? modules - r_modules : 0;
    fprintf(stderr,
            "INFO: zufuzz: native counters: %zu in %zu modules (R sites: "
            "%zu)\n",
            native, native_modules, zflf_region_n);
    if (native == 0) {
        zflf_explain_no_counters();
    }
    fflush(stderr);
}

void zflf_check_at_exit(void) { zflf_check_counters(); }

// A sanitizer runtime in the process, by symbols every ASan and UBSan
// runtime defines.
bool zflf_sanitizer_present(void) {
    return zflf_global_lookup("__asan_init") != nullptr ||
           zflf_global_lookup("__sanitizer_set_death_callback") != nullptr;
}

// libFuzzer's IsFile(): a regular file.
bool zflf_is_file(const char *path) {
    struct stat st;
    return stat(path, &st) == 0 && S_ISREG(st.st_mode);
}

// libFuzzer's NumberOfCpuCores().
unsigned zflf_cores(void) {
    unsigned n = std::thread::hardware_concurrency();
    return n > 0 ? n : 1;
}

// libFuzzer's user callback (design §4, "In-process"). Returns 0, or does
// not return.
int zflf_callback(const uint8_t *data, size_t size) {
    zflf_check_counters();
    zflf_input in = {data, size};
    zflf_escaped = false;
    SEXP out = R_UnwindProtect(zflf_guarded_input, &in, zflf_on_unwind,
                               nullptr, zflf_cont);
    // run_input() returns TRUE once it has reported a finding and written
    // its sidecar: what Atheris does for an uncaught exception. A gated
    // error (ZUFUZZ_EXPECT_FINGERPRINT set, another fingerprint) is FALSE,
    // so the callback returns as for a normal input.
    bool finding = zflf_escaped || (TYPEOF(out) == LGLSXP &&
                                    XLENGTH(out) == 1 && LOGICAL(out)[0] == 1);
    // The input's own coverage counts, finding or not, as under run-once.
    zflf_update_coverage();
    if (finding) {
        zflf_abort();
    }
    return 0;
}

} // namespace

extern "C" {

// The campaign: argv (argv[0] first) and the R function run once per input.
// Registers the region, resets the signals, and calls the driver, which
// exits the process; it returns only for a flag like -help=1, and then its
// result is returned.
SEXP zflf_run_driver(SEXP argv_, SEXP run_input_, SEXP coverage_) {
    if (!Rf_isString(argv_) || XLENGTH(argv_) < 1) {
        Rf_error("argv must be a character vector with argv[0] first");
    }
    for (R_xlen_t i = 0; i < XLENGTH(argv_); i++) {
        if (STRING_ELT(argv_, i) == NA_STRING) {
            Rf_error("argv must not contain NA");
        }
    }
    if (!Rf_isFunction(run_input_)) {
        Rf_error("run_input must be a function");
    }
    if (coverage_ != R_NilValue && !Rf_isFunction(coverage_)) {
        Rf_error("coverage must be a function or NULL");
    }
    if (zflf_started) {
        Rf_error("the libFuzzer driver has already run in this process");
    }

    // Everything that can raise an R error comes first, then the native
    // allocations, and only then is anything registered with libFuzzer: a
    // failed allocation (alloc-failure.yaml) frees what was taken and
    // raises, leaving no half-registered region, and a second call can
    // start over.
    int argc = (int) XLENGTH(argv_);
    const char **text = (const char **) R_alloc((size_t) argc, sizeof(char *));
    for (int i = 0; i < argc; i++) {
        text[i] = Rf_translateChar(STRING_ELT(argv_, i));
    }
    uint8_t *start = nullptr;
    uint8_t *end = nullptr;
    size_t n = zflf_region_of(&start, &end);
    // zufuzz's half of comparison forwarding; R_GetCCallable() raises an R
    // error if this zufuzz predates it, so it is asked for here.
    zflf_set_cmp_hook_fn set_cmp_hook = (zflf_set_cmp_hook_fn) R_GetCCallable(
        "zufuzz", "zufuzz_set_cmp_hook");

    // Preserved for the life of the process; replaced, not added to, by a
    // call after a failed one. Protected until preserved: R_PreserveObject()
    // itself allocates.
    if (zflf_cont == nullptr) {
        SEXP cont = PROTECT(R_MakeUnwindCont());
        R_PreserveObject(cont);
        UNPROTECT(1);
        zflf_cont = cont;
    }
    SEXP call = PROTECT(Rf_lang2(run_input_, R_NilValue));
    R_PreserveObject(call);
    UNPROTECT(1);
    if (zflf_call != nullptr) {
        R_ReleaseObject(zflf_call);
    }
    zflf_call = call;
    if (zflf_coverage_call != nullptr) {
        R_ReleaseObject(zflf_coverage_call);
        zflf_coverage_call = nullptr;
    }
    SEXP coverage_call = R_NilValue;
    if (coverage_ != R_NilValue) {
        coverage_call = PROTECT(Rf_lang2(coverage_, R_NilValue));
        R_PreserveObject(coverage_call);
        UNPROTECT(1);
    }

    // Copied out of R: libFuzzer keeps pointers into argv for the life of
    // the process, its string flags among them. The PC table and the
    // coverage sums are never freed either, as the driver does not return.
    char **argv = (char **) calloc((size_t) argc + 1, sizeof(char *));
    bool ok = argv != nullptr;
    for (int i = 0; ok && i < argc; i++) {
        argv[i] = strdup(text[i]);
        ok = argv[i] != nullptr;
    }
    uintptr_t *pcs = nullptr;
    if (ok && n > 0) {
        pcs = (uintptr_t *) calloc(2 * n, sizeof(uintptr_t));
        ok = pcs != nullptr;
    }
    uint8_t *sums = nullptr;
    if (ok && coverage_ != R_NilValue) {
        sums = (uint8_t *) calloc(n > 0 ? n : 1, 1);
        ok = sums != nullptr;
    }
    if (!ok) {
        for (int i = 0; argv != nullptr && i < argc; i++) {
            free(argv[i]);
        }
        free(argv);
        free(pcs);
        if (coverage_call != R_NilValue) {
            R_ReleaseObject(coverage_call);
        }
        Rf_error("zufuzz.libfuzzer: cannot allocate the driver's arguments, "
                 "PC table or coverage sums (%.0f sites)",
                 (double) n);
    }

    zflf_engine_used = zflf_resolve_engine();
    zflf_engine_used.cmp.base = (uintptr_t) start;
    zflf_register_region(start, n, pcs);
    set_cmp_hook(zflf_cmp_hook);
    if (sums != nullptr) {
        zflf_sums = sums;
        zflf_coverage_call = coverage_call;
        // The report before any input, as run-once writes over no inputs:
        // a campaign that times out on its first input still leaves one.
        zflf_write_coverage();
    }
    zflf_reset_signals();
    zflf_report_signals();
    if (!zflf_engine_used.own) {
        typedef const char *(*info_fn)(void);
        info_fn info = (info_fn) zflf_global_lookup("zufuzz_preload_info");
        REprintf("INFO: zufuzz: libFuzzer from the preload %s (%s)\n",
                 zflf_engine_used.path,
                 info != nullptr ? info() : "not zufuzz.libfuzzer's preload");
    }
    zflf_started = true;

    bool requested = !zflf_engine_used.own || zflf_sanitizer_present();
    if (requested && zflf_runs_inputs(argc, argv, zflf_cores(), zflf_is_file)) {
        fflush(nullptr);
        if (zflf_tee_start()) {
            zflf_check_pending = true;
            atexit(zflf_check_at_exit);
        }
    }

    fflush(nullptr);
    int rc = zflf_engine_used.run(&argc, &argv, zflf_callback);
    zflf_check_counters();
    fflush(nullptr);
    return Rf_ScalarInteger(rc);
}

static const R_CallMethodDef call_methods[] = {
    {"zflf_driver_help", (DL_FUNC) &zflf_driver_help, 2},
    {"zflf_help_flags", (DL_FUNC) &zflf_help_flags, 0},
    {"zflf_region_size", (DL_FUNC) &zflf_region_size, 0},
    {"zflf_global_symbol", (DL_FUNC) &zflf_global_symbol, 1},
    {"zflf_libfuzzer_source", (DL_FUNC) &zflf_libfuzzer_source, 0},
    {"zflf_run_driver", (DL_FUNC) &zflf_run_driver, 3},
    {nullptr, nullptr, 0}};

attribute_visible void R_init_zufuzz_libfuzzer(DllInfo *dll) {
    R_registerRoutines(dll, nullptr, call_methods, nullptr, nullptr);
    R_useDynamicSymbols(dll, FALSE);
    R_forceSymbols(dll, TRUE);
}

} // extern "C"
