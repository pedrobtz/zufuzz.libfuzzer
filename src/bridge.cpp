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
#include <signal.h>
#include <unistd.h>

#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>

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

// Whether the dynamic linker resolves `name` in the global scope, as it
// would for a target package loaded later. TRUE for libFuzzer's symbols
// only if this shared object was loaded with local = FALSE (design §10).
SEXP zflf_global_symbol(SEXP name_) {
    if (!Rf_isString(name_) || XLENGTH(name_) != 1 ||
        STRING_ELT(name_, 0) == NA_STRING) {
        Rf_error("name must be a single string");
    }
    void *p = dlsym(RTLD_DEFAULT, CHAR(STRING_ELT(name_, 0)));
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

// zufuzz's region, through the accessor it registers for other packages,
// registered with libFuzzer as one module. Nothing is registered when no
// site is instrumented: libFuzzer then runs as the unguided baseline and
// says so (design §4, "Unguided baseline").
typedef void (*counters_init_fn)(uint8_t *, uint8_t *);
typedef void (*pcs_init_fn)(const uintptr_t *, const uintptr_t *);

// `name` as this shared object defines it, or `fallback`. A sanitizer
// runtime defines the sancov registration calls too, as weak no-ops
// (sanitizer_coverage_libcdep_new.cpp), and it is loaded before this
// package: linked into R's executable under clang's ASan, libasan under
// GCC's. ELF resolves a call to a default-visibility symbol through the
// global scope, so the plain call registered the counters with the
// sanitizer, which drops them, and libFuzzer saw no module (PR #16's ASan
// leg). dlsym() on this object's own handle searches the object first.
void *zflf_own_symbol(const char *name, void *fallback) {
    Dl_info info;
    if (dladdr(reinterpret_cast<void *>(&zflf_own_symbol), &info) == 0 ||
        info.dli_fname == nullptr) {
        return fallback;
    }
    void *self = dlopen(info.dli_fname, RTLD_LAZY | RTLD_NOLOAD);
    if (self == nullptr) {
        return fallback;
    }
    void *sym = dlsym(self, name);
    dlclose(self);
    return sym != nullptr ? sym : fallback;
}

size_t zflf_register_region(void) {
    typedef void (*accessor_fn)(uint8_t **, uint8_t **);
    accessor_fn accessor =
        (accessor_fn) R_GetCCallable("zufuzz", "zufuzz_counter_region");
    uint8_t *start = nullptr;
    uint8_t *end = nullptr;
    accessor(&start, &end);
    if (start == nullptr || end == nullptr || end <= start) {
        return 0;
    }
    size_t n = (size_t) (end - start);
    // libFuzzer wants a PC table of the same length as the counters (it
    // reports a mismatch as a compiler bug). Each site's "PC" is its
    // counter's address: unique, stable for the campaign, and never
    // executed. Flags 0: no site is marked as a function entry. Never
    // freed, as libFuzzer keeps the pointer until the process exits.
    uintptr_t *pcs = (uintptr_t *) calloc(2 * n, sizeof(uintptr_t));
    if (pcs == nullptr) {
        Rf_error("zufuzz.libfuzzer: cannot allocate the PC table for %.0f sites",
                 (double) n);
    }
    for (size_t i = 0; i < n; i++) {
        pcs[2 * i] = (uintptr_t) (start + i);
    }
    counters_init_fn counters_init = (counters_init_fn) zflf_own_symbol(
        "__sanitizer_cov_8bit_counters_init",
        (void *) &__sanitizer_cov_8bit_counters_init);
    pcs_init_fn pcs_init = (pcs_init_fn) zflf_own_symbol(
        "__sanitizer_cov_pcs_init", (void *) &__sanitizer_cov_pcs_init);
    counters_init(start, end);
    pcs_init(pcs, pcs + 2 * n);
    return n;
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
SEXP zflf_on_error(SEXP cond, void *) {
    zflf_escaped = true;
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

// libFuzzer's user callback (design §4, "In-process"). Returns 0, or does
// not return.
int zflf_callback(const uint8_t *data, size_t size) {
    zflf_input in = {data, size};
    zflf_escaped = false;
    SEXP out = R_UnwindProtect(zflf_guarded_input, &in, zflf_on_unwind,
                               nullptr, zflf_cont);
    if (zflf_escaped) {
        zflf_abort();
    }
    // run_input() returns TRUE once it has reported a finding and written
    // its sidecar: what Atheris does for an uncaught exception.
    if (TYPEOF(out) == LGLSXP && XLENGTH(out) == 1 && LOGICAL(out)[0] == 1) {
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
SEXP zflf_run_driver(SEXP argv_, SEXP run_input_) {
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
    if (zflf_started) {
        Rf_error("the libFuzzer driver has already run in this process");
    }

    // Copied out of R: libFuzzer keeps pointers into argv for the life of
    // the process, its string flags among them.
    int argc = (int) XLENGTH(argv_);
    char **argv = (char **) calloc((size_t) argc + 1, sizeof(char *));
    if (argv == nullptr) {
        Rf_error("cannot allocate argv");
    }
    for (int i = 0; i < argc; i++) {
        argv[i] = strdup(Rf_translateChar(STRING_ELT(argv_, i)));
        if (argv[i] == nullptr) {
            Rf_error("cannot allocate argv");
        }
    }

    // Protected until preserved: R_PreserveObject() itself allocates.
    zflf_cont = PROTECT(R_MakeUnwindCont());
    R_PreserveObject(zflf_cont);
    zflf_call = PROTECT(Rf_lang2(run_input_, R_NilValue));
    R_PreserveObject(zflf_call);
    UNPROTECT(2);

    zflf_register_region();
    zflf_reset_signals();
    zflf_report_signals();
    zflf_started = true;

    fflush(nullptr);
    int rc = LLVMFuzzerRunDriver(&argc, &argv, zflf_callback);
    fflush(nullptr);
    return Rf_ScalarInteger(rc);
}

static const R_CallMethodDef call_methods[] = {
    {"zflf_driver_help", (DL_FUNC) &zflf_driver_help, 2},
    {"zflf_help_flags", (DL_FUNC) &zflf_help_flags, 0},
    {"zflf_region_size", (DL_FUNC) &zflf_region_size, 0},
    {"zflf_global_symbol", (DL_FUNC) &zflf_global_symbol, 1},
    {"zflf_libfuzzer_source", (DL_FUNC) &zflf_libfuzzer_source, 0},
    {"zflf_run_driver", (DL_FUNC) &zflf_run_driver, 2},
    {nullptr, nullptr, 0}};

attribute_visible void R_init_zufuzz_libfuzzer(DllInfo *dll) {
    R_registerRoutines(dll, nullptr, call_methods, nullptr, nullptr);
    R_useDynamicSymbols(dll, FALSE);
    R_forceSymbols(dll, TRUE);
}

} // extern "C"
