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

// -- comparison forwarding (zufuzz Stage 9) ----------------------------------
//
// zufuzz's comparison sites hand the hook it lets the companion install
// (zufuzz_core.h, zufuzz_set_cmp_hook) a kind, a site id and the operand
// bytes; this turns each into libFuzzer's documented interface, held here
// as pointers so that the driver of the campaign's own libFuzzer copy is the
// one that receives them, and so tools/bridge/driver can pass libFuzzer's
// real hooks or recorders.

// zufuzz's ZUFUZZ_CMP_* kinds.
#define ZFLF_CMP_BYTES 1
#define ZFLF_CMP_MEMMEM 2
#define ZFLF_CMP_INT 3

// The longest comparison libFuzzer keeps: Word::kMaxSize in FuzzerDefs.h.
#define ZFLF_CMP_WORD 64

struct zflf_cmp_hooks {
    void (*memcmp)(void *pc, const void *s1, const void *s2, size_t n,
                   int result);
    void (*memmem)(void *pc, const void *s1, size_t len1, const void *s2,
                   size_t len2, void *result);
    void (*cmp8)(uint64_t a, uint64_t b);
    uintptr_t base; // a site's synthetic pc is base + site
};

// One hint. BYTES: two byte strings compared for equality; unequal ones go
// to memcmp as two words of the longer one's length (at most
// ZFLF_CMP_WORD), the shorter padded with zero bytes, so that the word
// libFuzzer inserts is the whole of the other operand; equal ones, which
// libFuzzer would ignore, are not sent. MEMMEM: a the haystack and b the
// needle. INT: an = bn = 8, one int64_t each. Anything else, or a missing
// hook, sends nothing.
ZFLF_HIDDEN void zflf_forward_cmp(const zflf_cmp_hooks *hooks, int kind,
                                  uint32_t site, const void *a, size_t an,
                                  const void *b, size_t bn);

#endif
