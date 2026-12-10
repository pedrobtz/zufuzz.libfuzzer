// The canary of tools/ci/analyze.sh: the leak the bridge must never have, a
// native allocation lost when a later one fails (zflf_run_driver() frees
// every one before it raises). Never compiled into the package.

#define R_NO_REMAP
#include <R.h>
#include <Rinternals.h>

#include <cstdint>
#include <cstdlib>

extern "C" SEXP zflf_canary(SEXP n_) {
    size_t n = (size_t) Rf_asInteger(n_);
    uintptr_t *table = (uintptr_t *) calloc(2 * n, sizeof(uintptr_t));
    if (table == nullptr) {
        Rf_error("cannot allocate the table");
    }
    uint8_t *sums = (uint8_t *) calloc(n, 1);
    if (sums == nullptr) {
        return R_NilValue; // `table` leaks here
    }
    table[0] = (uintptr_t) sums;
    free(sums);
    free(table);
    return R_NilValue;
}
