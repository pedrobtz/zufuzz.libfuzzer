// The bridge between R and libFuzzer (zufuzz design §4, §15).
//
// Stage E0 is its foundation: the routine registration, and three internal
// probes that show the build is what it should be. The driver call, the
// callback and the signal handling arrive in Stage E1.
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
#include <unistd.h>

#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstring>

extern "C" {
// libFuzzer as a library: https://llvm.org/docs/LibFuzzer.html
int LLVMFuzzerRunDriver(int *argc, char ***argv,
                        int (*UserCb)(const uint8_t *Data, size_t Size));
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

static const R_CallMethodDef call_methods[] = {
    {"zflf_driver_help", (DL_FUNC) &zflf_driver_help, 2},
    {"zflf_help_flags", (DL_FUNC) &zflf_help_flags, 0},
    {"zflf_region_size", (DL_FUNC) &zflf_region_size, 0},
    {"zflf_global_symbol", (DL_FUNC) &zflf_global_symbol, 1},
    {"zflf_libfuzzer_source", (DL_FUNC) &zflf_libfuzzer_source, 0},
    {nullptr, nullptr, 0}};

attribute_visible void R_init_zufuzz_libfuzzer(DllInfo *dll) {
    R_registerRoutines(dll, nullptr, call_methods, nullptr, nullptr);
    R_useDynamicSymbols(dll, FALSE);
    R_forceSymbols(dll, TRUE);
}

} // extern "C"
