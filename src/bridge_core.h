// The bridge's R-free core (Stage E4): the parts of bridge.cpp that use
// neither R nor libFuzzer, so that tools/bridge/driver can test them outside
// R and r-actions' mutation.yml can mutate them (design, 2026-12-10). Never
// include R's headers here, or anything from src/libfuzzer/.
//
// Hidden: the package's object is loaded with local = FALSE, so every
// default-visibility symbol would be in the global scope.

#ifndef ZFLF_BRIDGE_CORE_H
#define ZFLF_BRIDGE_CORE_H

#include <cstddef>
#include <cstdint>

#define ZFLF_HIDDEN __attribute__((visibility("hidden")))

// Adds one input's counters into the campaign's sums, each saturating at
// 255 as run-once's counters do; true if any sum changed.
ZFLF_HIDDEN bool zflf_accumulate(const uint8_t *region, uint8_t *sums,
                                 size_t n);

// N and M from libFuzzer's "INFO: Loaded N modules (M inline 8-bit
// counters)" line in `text`; 0 and 0 when it holds none.
ZFLF_HIDDEN void zflf_loaded_line(const char *text, size_t *modules,
                                  size_t *counters);

// Whether the process libFuzzer's driver runs with these arguments (argv[0]
// first) runs inputs itself, with fd 2 its own: what FuzzerDriver() does
// with them, flags parsed as ParseFlags() parses them. `cores` is
// NumberOfCpuCores(); `is_file` says whether a path is a regular file, as
// libFuzzer's IsFile().
ZFLF_HIDDEN bool zflf_runs_inputs(int argc, char **argv, unsigned cores,
                                  bool (*is_file)(const char *path));

// Copies everything read from `in` to `out` until end of file or a read
// error, retrying EINTR, and keeps the first `cap - 1` bytes in `keep`,
// NUL-terminated, with their count in `*used` (`cap` at least 1). A failed
// write drops the rest of that read's bytes from `out`, never from `keep`,
// and the next read is written again.
ZFLF_HIDDEN void zflf_tee_copy(int in, int out, char *keep, size_t cap,
                               size_t *used);

#endif
