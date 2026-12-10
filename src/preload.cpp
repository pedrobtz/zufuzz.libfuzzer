// The glue of zufuzz_preload, the object preload_path() returns (zufuzz
// design §10, Configuration B): libFuzzer, from the same objects as this
// package's shared object, and this file. Preloaded ahead of a sanitizer
// runtime, its sancov definitions come before the runtime's weak no-ops, so
// a target package's counters reach libFuzzer; the bridge then drives this
// copy (bridge.cpp, "which libFuzzer drives").
//
// LD_PRELOAD reaches every process a run starts (/bin/sh and the tools R's
// launcher script runs), so nothing here, or in what it links, may use R,
// and nothing may define a function a sanitizer intercepts (malloc, free,
// memcmp, strcmp and the like): ASan is preloaded after this object with
// verify_asan_link_order=0, which is safe only while its interceptors stay
// the first definitions. test-preload.R checks both with nm.

#include <cstddef>
#include <cstdint>

#ifndef ZFLF_PRELOAD_INFO
#define ZFLF_PRELOAD_INFO "unknown"
#endif

extern "C" {

int LLVMFuzzerRunDriver(int *argc, char ***argv,
                        int (*UserCb)(const uint8_t *Data, size_t Size));

// What the preload carries: the libFuzzer it was built from. The bridge
// names it when this copy drives.
__attribute__((visibility("default"))) const char *zufuzz_preload_info(void) {
    return "zufuzz.libfuzzer preload, libFuzzer " ZFLF_PRELOAD_INFO;
}

// A reference to the driver, so that an external archive
// (ZUFUZZ_LIBFUZZER_LIB, ZUFUZZ_CLANG) gives up libFuzzer's members to this
// object as it does to the package's: the driver pulls in the rest.
__attribute__((visibility("default"), used)) void *zufuzz_preload_driver =
    reinterpret_cast<void *>(&LLVMFuzzerRunDriver);
}
