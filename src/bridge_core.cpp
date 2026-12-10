// The bridge's R-free core (bridge_core.h). Nothing here calls R or
// libFuzzer; tools/bridge/driver tests every function against libFuzzer's
// own parser and output format, and mutation.yaml mutates this file.

#include "bridge_core.h"

#include <unistd.h>

#include <cerrno>
#include <cstdio>
#include <cstdlib>
#include <cstring>

bool zflf_accumulate(const uint8_t *region, uint8_t *sums, size_t n) {
    bool changed = false;
    for (size_t i = 0; i < n; i++) {
        uint8_t hit = region[i];
        if (hit == 0 || sums[i] == 255) {
            continue;
        }
        unsigned sum = (unsigned) sums[i] + hit;
        sums[i] = (uint8_t) (sum > 255 ? 255 : sum);
        changed = true;
    }
    return changed;
}

void zflf_loaded_line(const char *text, size_t *modules, size_t *counters) {
    *modules = 0;
    *counters = 0;
    // libFuzzer pads "modules" with spaces to line up with its "PC tables"
    // line (FuzzerTracePC.cpp); a space in sscanf's format takes any number.
    for (const char *p = strstr(text, "INFO: Loaded "); p != nullptr;
         p = strstr(p + 1, "INFO: Loaded ")) {
        size_t n = 0, m = 0;
        if (sscanf(p, "INFO: Loaded %zu modules (%zu inline 8-bit counters)",
                   &n, &m) == 2) {
            *modules = n;
            *counters = m;
            return;
        }
    }
}

namespace {

// The value of an int flag, as libFuzzer's MyStol() reads it and
// ParseOneFlag() stores it: an optional '-', then decimal digits up to the
// first other character, cast to int. Wrapping arithmetic, where MyStol's
// signed overflow is undefined; the two agree up to 18 digits.
int zflf_int_value(const char *s) {
    unsigned long v = 0;
    bool negative = false;
    if (*s == '-') {
        negative = true;
        s++;
    }
    for (; *s >= '0' && *s <= '9'; s++) {
        v = v * 10 + (unsigned long) (*s - '0');
    }
    if (negative) {
        v = 0 - v;
    }
    return (int) (unsigned) v;
}

// The value of an unsigned flag (jobs, workers), as std::stoul() reads it
// and ParseOneFlag() stores it: strtoul(), cast to unsigned. Where stoul
// throws (no digits, out of range), libFuzzer terminates, so any value
// does.
unsigned zflf_unsigned_value(const char *s) {
    return (unsigned) strtoul(s, nullptr, 10);
}

// The value after "-name=" in `arg`, or nullptr: FlagValue().
const char *zflf_flag_value(const char *arg, const char *name) {
    size_t len = strlen(name);
    if (arg[0] == '-' && strncmp(arg + 1, name, len) == 0 &&
        arg[1 + len] == '=') {
        return arg + 2 + len;
    }
    return nullptr;
}

struct zflf_parsed {
    int help = 0, close_fd_mask = 0, fork = 0, merge = 0, set_cover_merge = 0,
        minimize_crash = 0, minimize_crash_internal_step = 0,
        cleanse_crash = 0, ignore_remaining_args = 0;
    unsigned jobs = 0, workers = 0;
    bool collect_data_flow = false, data_flow_trace = false;
    bool any_input = false, all_files = true;
};

struct zflf_int_flag {
    const char *name;
    int zflf_parsed::*field;
};

const zflf_int_flag zflf_int_flags[] = {
    {"help", &zflf_parsed::help},
    {"close_fd_mask", &zflf_parsed::close_fd_mask},
    {"fork", &zflf_parsed::fork},
    {"merge", &zflf_parsed::merge},
    {"set_cover_merge", &zflf_parsed::set_cover_merge},
    {"minimize_crash", &zflf_parsed::minimize_crash},
    {"minimize_crash_internal_step",
     &zflf_parsed::minimize_crash_internal_step},
    {"cleanse_crash", &zflf_parsed::cleanse_crash},
    {"ignore_remaining_args", &zflf_parsed::ignore_remaining_args}};

// ParseFlags(): every argument from argv[1] that starts with '-' is a flag
// (one starting "--" is ignored, an unknown one warned about), the last
// value of a flag wins, the rest are inputs, and the first flag parsed
// while -ignore_remaining_args is non-zero ends the parsing.
zflf_parsed zflf_parse(int argc, char **argv, bool (*is_file)(const char *)) {
    zflf_parsed f;
    for (int i = 1; i < argc; i++) {
        const char *a = argv[i];
        if (a[0] != '-') {
            f.any_input = true;
            if (!is_file(a)) {
                f.all_files = false;
            }
            continue;
        }
        if (a[1] != '-') {
            const char *v = nullptr;
            for (const auto &flag : zflf_int_flags) {
                if ((v = zflf_flag_value(a, flag.name)) != nullptr) {
                    f.*flag.field = zflf_int_value(v);
                    break;
                }
            }
            if (v == nullptr) {
                if ((v = zflf_flag_value(a, "jobs")) != nullptr) {
                    f.jobs = zflf_unsigned_value(v);
                } else if ((v = zflf_flag_value(a, "workers")) != nullptr) {
                    f.workers = zflf_unsigned_value(v);
                } else if (zflf_flag_value(a, "collect_data_flow") != nullptr) {
                    f.collect_data_flow = true;
                } else if (zflf_flag_value(a, "data_flow_trace") != nullptr) {
                    f.data_flow_trace = true;
                }
            }
        }
        if (f.ignore_remaining_args != 0) {
            break;
        }
    }
    return f;
}

} // namespace

bool zflf_runs_inputs(int argc, char **argv, unsigned cores,
                      bool (*is_file)(const char *path)) {
    zflf_parsed f = zflf_parse(argc, argv, is_file);
    // FuzzerDriver(), in its order: -help returns at once, and a
    // -close_fd_mask with bit 2 gives libFuzzer its own copy of fd 2.
    if (f.help != 0 || (f.close_fd_mask & 2) != 0) {
        return false;
    }
    // -jobs runs its jobs in processes of their own, unless no worker is
    // left: -workers, or half the cores when it is 0.
    unsigned workers = f.workers;
    if (f.jobs > 0 && workers == 0) {
        workers = cores / 2 < f.jobs ? cores / 2 : f.jobs;
    }
    if (workers > 0 && f.jobs > 0) {
        return false;
    }
    // CollectDataFlow() runs the data-flow binary, not the callback.
    if (f.collect_data_flow && f.data_flow_trace && f.fork == 0 &&
        f.merge == 0 && f.set_cover_merge == 0) {
        return false;
    }
    if (f.minimize_crash != 0) {
        return false;
    }
    if (f.minimize_crash_internal_step != 0) {
        return true;
    }
    if (f.cleanse_crash != 0) {
        return false;
    }
    // Inputs that are all files run here, one by one, before -fork and
    // -merge are looked at.
    if (f.any_input && f.all_files) {
        return true;
    }
    return f.fork == 0 && f.merge == 0 && f.set_cover_merge == 0;
}

void zflf_tee_copy(int in, int out, char *keep, size_t cap, size_t *used) {
    char buf[4096];
    *used = 0;
    for (;;) {
        ssize_t got = read(in, buf, sizeof buf);
        if (got < 0 && errno == EINTR) {
            continue;
        }
        if (got <= 0) {
            break;
        }
        for (ssize_t off = 0; off < got;) {
            ssize_t put = write(out, buf + off, (size_t) (got - off));
            if (put < 0 && errno == EINTR) {
                continue;
            }
            if (put <= 0) {
                break;
            }
            off += put;
        }
        size_t room = cap - 1 - *used;
        size_t take = (size_t) got < room ? (size_t) got : room;
        memcpy(keep + *used, buf, take);
        *used += take;
    }
    keep[*used] = '\0';
}

void zflf_forward_cmp(const zflf_cmp_hooks *hooks, int kind, uint32_t site,
                      const void *a, size_t an, const void *b, size_t bn) {
    if (hooks == nullptr) {
        return;
    }
    void *pc = reinterpret_cast<void *>(hooks->base + site);
    switch (kind) {
    case ZFLF_CMP_BYTES: {
        if (hooks->memcmp == nullptr) {
            return;
        }
        if (an == bn && (an == 0 || memcmp(a, b, an) == 0)) {
            return;
        }
        size_t n = an > bn ? an : bn;
        if (n > ZFLF_CMP_WORD) {
            n = ZFLF_CMP_WORD;
        }
        uint8_t wa[ZFLF_CMP_WORD] = {0};
        uint8_t wb[ZFLF_CMP_WORD] = {0};
        size_t ka = an < n ? an : n;
        size_t kb = bn < n ? bn : n;
        if (ka > 0) {
            memcpy(wa, a, ka);
        }
        if (kb > 0) {
            memcpy(wb, b, kb);
        }
        // Unequal, so not 0, even where the words agree (a difference past
        // the 64th byte, or trailing zero bytes against padding).
        int result = memcmp(wa, wb, n);
        if (result == 0) {
            result = an < bn ? -1 : 1;
        }
        hooks->memcmp(pc, wa, wb, n, result);
        return;
    }
    case ZFLF_CMP_MEMMEM:
        if (hooks->memmem != nullptr && bn > 0) {
            hooks->memmem(pc, a, an, b, bn, nullptr);
        }
        return;
    case ZFLF_CMP_INT: {
        if (hooks->cmp8 == nullptr || an != 8 || bn != 8) {
            return;
        }
        int64_t x = 0, y = 0;
        memcpy(&x, a, 8);
        memcpy(&y, b, 8);
        hooks->cmp8((uint64_t) x, (uint64_t) y);
        return;
    }
    default:
        return;
    }
}
