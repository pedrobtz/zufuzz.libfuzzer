// The bridge's R-free core (src/bridge_core.cpp) against libFuzzer itself,
// outside R (Stage E4, #14):
//
//   sums         zflf_accumulate() against a model of run-once's counters,
//                each sum saturating at 255, on regions and sums biased
//                towards 0, 1, 254 and 255;
//   loaded line  zflf_loaded_line() over what the vendored libFuzzer's own
//                TracePC::PrintModuleInfo() prints for 1 to 12 registered
//                modules, and over that line amid other text;
//   runs inputs  zflf_runs_inputs() against libFuzzer's own ParseFlags()
//                (FuzzerDriver.cpp, included below) on random argv, then
//                FuzzerDriver()'s order of decisions read off the flags it
//                parsed;
//   tee copy     zflf_tee_copy() over files of 0 to 200,000 bytes, against
//                the bytes themselves, at the 64 KiB it keeps and either side
//                of it, and with a write end that fails; then with read()
//                and write() scripted (#27): a bad input descriptor, EINTR
//                on either side, writes that return 0 and short writes;
//   compare      zflf_forward_cmp() (zufuzz Stage 9) into libFuzzer's own
//                comparison hooks, read back from the tables its mutator
//                draws from (TORCW, TORC8, MMT), and into recorders for
//                what libFuzzer keeps no trace of: equal operands, the
//                64-byte word, the pc and the refusals.
//
//   make -C tools/bridge driver && tools/bridge/driver
//
// ZFLF_DRIVER_RUNS sets the random cases per check (default 200,000, or the
// RUNS the Makefile was given) and
// ZFLF_DRIVER_SEED the seed. It exits 0 when every check holds, and 1 at
// the first difference, which it prints. It is also the test mutation.yaml
// runs against each mutant of src/bridge_core.cpp.

#include "../../src/libfuzzer/FuzzerDriver.cpp"

#include "../../src/bridge_core.h"

#include <dlfcn.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include <cerrno>
#include <cinttypes>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

// The registration calls a module makes, which libFuzzer defines
// (FuzzerTracePC.cpp), as bridge.cpp declares them.
extern "C" {
void __sanitizer_cov_8bit_counters_init(uint8_t *start, uint8_t *stop);
void __sanitizer_cov_pcs_init(const uintptr_t *pcs_beg,
                              const uintptr_t *pcs_end);
void __sanitizer_weak_hook_memcmp(void *caller_pc, const void *s1,
                                  const void *s2, size_t n, int result);
void __sanitizer_weak_hook_memmem(void *called_pc, const void *s1,
                                  size_t len1, const void *s2, size_t len2,
                                  void *result);
void __sanitizer_cov_trace_cmp8(uint64_t Arg1, uint64_t Arg2);
}

// -- scripted read() and write() (#27) ----------------------------------------
//
// The driver defines read() and write() itself, so the calls bridge_core.o
// makes land here. On the one descriptor a script names, each call takes
// the script's next step, then `then` once the steps run out; on any other
// descriptor, and with no script, the call is the C library's. A step that
// passes the call on leaves errno as the C library leaves it, so an EINTR
// stays in errno through the successful calls after it, as it does in a
// real process. `limit` caps the bytes passed on, so a copy that repeats
// itself ends instead of filling the disk.

namespace {

enum class step { pass, eintr, zero, shorter };

struct fault {
    step what;
    size_t n;
};

struct script {
    bool on = false;
    int fd = -1;
    std::vector<fault> steps;
    size_t next = 0;
    fault then{step::pass, 0};
    size_t limit = (size_t) -1;
    size_t passed = 0;
    size_t calls = 0;
};

script read_script, write_script;

// The C library's read() or write(), found past the driver's own.
template <typename F> F libc_fn(const char *name) {
    int saved = errno;
    F fn = (F) dlsym(RTLD_NEXT, name);
    errno = saved;
    if (fn == nullptr) {
        abort();
    }
    return fn;
}

// One call on descriptor `fd` for `n` bytes, `libc(m)` making the real call
// for m bytes.
template <typename Call> ssize_t scripted(script &s, int fd, size_t n, Call libc) {
    if (!s.on || fd != s.fd) {
        return libc(n);
    }
    s.calls++;
    fault f = s.next < s.steps.size() ? s.steps[s.next++] : s.then;
    switch (f.what) {
    case step::eintr:
        errno = EINTR;
        return -1;
    case step::zero:
        return 0;
    case step::shorter:
        n = n < f.n ? n : f.n;
        break;
    case step::pass:
        break;
    }
    if (s.passed >= s.limit) {
        errno = EFBIG;
        return -1;
    }
    n = n < s.limit - s.passed ? n : s.limit - s.passed;
    ssize_t got = libc(n);
    if (got > 0) {
        s.passed += (size_t) got;
    }
    return got;
}

} // namespace

extern "C" ssize_t read(int fd, void *buf, size_t n) {
    using fn = ssize_t (*)(int, void *, size_t);
    static const fn libc = libc_fn<fn>("read");
    return scripted(read_script, fd, n,
                    [&](size_t m) { return libc(fd, buf, m); });
}

extern "C" ssize_t write(int fd, const void *buf, size_t n) {
    using fn = ssize_t (*)(int, const void *, size_t);
    static const fn libc = libc_fn<fn>("write");
    return scripted(write_script, fd, n,
                    [&](size_t m) { return libc(fd, buf, m); });
}

namespace {

uint64_t rng_state = 0x9e3779b97f4a7c15ULL;

uint64_t next() { // splitmix64
    uint64_t z = (rng_state += 0x9e3779b97f4a7c15ULL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
    return z ^ (z >> 31);
}

uint32_t below(uint32_t n) { return (uint32_t) (next() % n); }

[[noreturn]] void fail(const std::string &what) {
    fprintf(stdout, "FAIL: %s\n", what.c_str());
    fflush(stdout);
    exit(1);
}

// -- sums -------------------------------------------------------------------

uint8_t biased() {
    static const uint8_t edges[] = {0, 1, 2, 127, 128, 253, 254, 255};
    return below(2) == 0 ? edges[below(8)] : (uint8_t) next();
}

void check_sums(long runs) {
    for (long r = 0; r < runs; r++) {
        size_t n = below(4) == 0 ? 0 : below(40);
        std::vector<uint8_t> region(n), sums(n), before;
        for (size_t i = 0; i < n; i++) {
            region[i] = below(3) == 0 ? 0 : biased();
            sums[i] = biased();
        }
        before = sums;
        std::vector<uint8_t> copy = region;
        bool changed = zflf_accumulate(region.data(), sums.data(), n);
        bool model_changed = false;
        for (size_t i = 0; i < n; i++) {
            unsigned want = (unsigned) before[i] + region[i];
            if (want > 255) {
                want = 255;
            }
            if (sums[i] != want) {
                fail("sums: " + std::to_string(before[i]) + " + " +
                     std::to_string(region[i]) + " gave " +
                     std::to_string(sums[i]) + ", want " +
                     std::to_string(want));
            }
            model_changed = model_changed || want != before[i];
        }
        if (changed != model_changed) {
            fail("sums: changed is " + std::to_string(changed) + ", want " +
                 std::to_string(model_changed));
        }
        if (region != copy) {
            fail("sums: the region was written");
        }
    }
}

// -- the Loaded line ----------------------------------------------------------

// What `f` prints to fd 2, through libFuzzer's Printf().
template <typename F> std::string capture_stderr(F f) {
    char path[] = "/tmp/zflf-driver-XXXXXX";
    int fd = mkstemp(path);
    if (fd < 0) {
        fail("capture: mkstemp");
    }
    unlink(path);
    fflush(stderr);
    int saved = dup(STDERR_FILENO);
    dup2(fd, STDERR_FILENO);
    f();
    fflush(stderr);
    dup2(saved, STDERR_FILENO);
    close(saved);
    std::string out;
    lseek(fd, 0, SEEK_SET);
    char buf[4096];
    ssize_t got;
    while ((got = read(fd, buf, sizeof buf)) > 0) {
        out.append(buf, (size_t) got);
    }
    close(fd);
    return out;
}

void expect_loaded(const std::string &text, size_t modules, size_t counters,
                   const char *where) {
    size_t n = 99, m = 99;
    zflf_loaded_line(text.c_str(), &n, &m);
    if (n != modules || m != counters) {
        fail(std::string("loaded line (") + where + "): got " +
             std::to_string(n) + " modules, " + std::to_string(m) +
             " counters, want " + std::to_string(modules) + ", " +
             std::to_string(counters) + ", in:\n" + text);
    }
}

// libFuzzer keeps registered modules for the life of the process, so they
// live here too.
uint8_t counters_store[12][9000];
uintptr_t pcs_store[12][2 * 9000];

void check_loaded_line(void) {
    expect_loaded("", 0, 0, "empty");
    expect_loaded("INFO: Seed: 1\nINFO: Loaded 1 PC tables (3 PCs): \n", 0, 0,
                  "only the PC tables line");
    expect_loaded("INFO: Loaded 2 modules   (", 0, 0, "truncated");
    size_t total = 0;
    for (size_t k = 0; k < 12; k++) {
        // Sizes either side of a page, where libFuzzer splits a module into
        // regions, and small ones.
        static const size_t sizes[] = {1, 7, 4095, 4096, 4097, 8999};
        size_t size = sizes[below(6)];
        uint8_t *c = counters_store[k];
        for (size_t i = 0; i < size; i++) {
            pcs_store[k][2 * i] = (uintptr_t) (c + i);
        }
        __sanitizer_cov_8bit_counters_init(c, c + size);
        __sanitizer_cov_pcs_init(pcs_store[k], pcs_store[k] + 2 * size);
        total += size;
        std::string text =
            capture_stderr([] { fuzzer::TPC.PrintModuleInfo(); });
        if (text.find("INFO: Loaded ") == std::string::npos) {
            fail("libFuzzer printed no Loaded line:\n" + text);
        }
        expect_loaded(text, k + 1, total, "PrintModuleInfo");
        expect_loaded("INFO: Seed: 42\nINFO: Loaded 1 PC tables (0 PCs)\n" +
                          text + "INFO: Loaded 7 modules (7 inline)\n",
                      k + 1, total, "amid other lines");
    }
}

// -- runs inputs --------------------------------------------------------------

// Paths that start with "f" are files; anything else is a directory.
bool stub_is_file(const char *path) { return path[0] == 'f'; }

const char *const flag_names[] = {
    "help",           "close_fd_mask",
    "fork",           "merge",
    "set_cover_merge", "minimize_crash",
    "minimize_crash_internal_step", "cleanse_crash",
    "ignore_remaining_args", "jobs",
    "workers",        "collect_data_flow",
    "data_flow_trace", "fork_corpus_groups",
    "merge_control_file", "runs",
    "no_such_flag",   "for",
    "workers_x"};

const char *const values[] = {
    "0",  "1",   "2",  "3",  "-1", "7", "1x", "+1", " 1", "-0", "007",
    "6",  "4294967296",  "2147483648", "4294967298", "-2147483649",
    "x",  ""};

std::string random_arg(void) {
    switch (below(10)) {
    case 0:
        return below(2) == 0 ? (below(2) == 0 ? "file" : "file2") : "dir";
    case 1:
        return below(4) == 0 ? "-" : "--fork=1";
    default:
        return std::string("-") + flag_names[below(19)] + "=" +
               values[below(18)];
    }
}

// FuzzerDriver()'s decisions, in its order, from the flags libFuzzer's own
// ParseFlags() set (FuzzerDriver.cpp, LLVM 18.1.8): -help returns (line
// 661); -close_fd_mask & 2 duplicates and closes fd 2 (666); -jobs with its
// workers runs other processes (671-678); -collect_data_flow runs the
// data-flow binary (802); -minimize_crash and -cleanse_crash re-execute,
// -minimize_crash_internal_step runs one input (844-851); inputs that are
// all files run here (853), before -fork and -merge (876-879).
bool reference(unsigned cores) {
    using fuzzer::Flags;
    if (Flags.help || (Flags.close_fd_mask & 2)) {
        return false;
    }
    unsigned workers = Flags.workers;
    if (Flags.jobs > 0 && workers == 0) {
        workers = std::min(cores / 2, Flags.jobs);
    }
    if (workers > 0 && Flags.jobs > 0) {
        return false;
    }
    if (Flags.collect_data_flow && Flags.data_flow_trace && !Flags.fork &&
        !(Flags.merge || Flags.set_cover_merge)) {
        return false;
    }
    if (Flags.minimize_crash) {
        return false;
    }
    if (Flags.minimize_crash_internal_step) {
        return true;
    }
    if (Flags.cleanse_crash) {
        return false;
    }
    bool all_files = !fuzzer::Inputs->empty();
    for (const auto &p : *fuzzer::Inputs) {
        all_files = all_files && stub_is_file(p.c_str());
    }
    if (all_files) {
        return true;
    }
    return !Flags.fork && !(Flags.merge || Flags.set_cover_merge);
}

// One argv through both: libFuzzer's answer, or -1 when its ParseFlags()
// would terminate the process.
int reference_for(const std::vector<std::string> &args, unsigned cores,
                  int devnull) {
    fflush(stderr);
    int saved = dup(STDERR_FILENO);
    dup2(devnull, STDERR_FILENO); // ParseFlags() warns on fd 2
    int want = -1;
    try {
        fuzzer::ParseFlags(args, fuzzer::EF);
        want = reference(cores);
    } catch (const std::exception &) {
        // std::stoul() refused -jobs= or -workers=: libFuzzer terminates,
        // so no answer is wrong.
    }
    dup2(saved, STDERR_FILENO);
    close(saved);
    delete fuzzer::Inputs;
    fuzzer::Inputs = nullptr;
    return want;
}

bool core_for(const std::vector<std::string> &args, unsigned cores) {
    std::vector<char *> argv;
    for (auto &a : args) {
        argv.push_back(const_cast<char *>(a.c_str()));
    }
    argv.push_back(nullptr);
    return zflf_runs_inputs((int) args.size(), argv.data(), cores,
                            stub_is_file);
}

std::string show(const std::vector<std::string> &args, unsigned cores) {
    std::string line = std::to_string(cores) + " cores, argv";
    for (auto &a : args) {
        line += " '" + a + "'";
    }
    return line;
}

// The cases of #23, each a way the E3 check misjudged a process, with the
// answer read off FuzzerDriver(); libFuzzer's own parse must agree.
struct named_case {
    std::vector<std::string> args;
    unsigned cores;
    bool runs;
};

const named_case named_cases[] = {
    {{"prog", "dir"}, 8, true},
    {{"prog", "-fork=1", "dir"}, 8, false},
    {{"prog", "-jobs=2", "dir"}, 8, false},
    // #23: -workers alone is no multi-process run.
    {{"prog", "-workers=2", "dir"}, 8, true},
    // #23: -jobs with half the cores 0 and no -workers runs here.
    {{"prog", "-jobs=2", "dir"}, 1, true},
    // #23: files run one by one before -fork and -merge are looked at.
    {{"prog", "-fork=1", "file"}, 8, true},
    {{"prog", "-merge=1", "file", "file2"}, 8, true},
    {{"prog", "-merge=1", "file", "dir"}, 8, false},
    // ... but not before -minimize_crash and -cleanse_crash.
    {{"prog", "-minimize_crash=1", "file"}, 8, false},
    {{"prog", "-cleanse_crash=1", "file"}, 8, false},
    {{"prog", "-minimize_crash_internal_step=1", "file"}, 8, true},
    // #23: non-zero, not positive.
    {{"prog", "-merge=-1", "dir"}, 8, false},
    {{"prog", "-jobs=-1", "dir"}, 8, false},
    // #23: MyStol's value, cast to int.
    {{"prog", "-fork=4294967296", "dir"}, 8, true},
    {{"prog", "-fork=+1", "dir"}, 8, true},
    {{"prog", "-fork= 1", "dir"}, 8, true},
    {{"prog", "-fork=1x", "dir"}, 8, false},
    // #23: nothing after the flag that sets -ignore_remaining_args.
    {{"prog", "-ignore_remaining_args=1", "-fork=1", "dir"}, 8, true},
    {{"prog", "-fork=1", "-ignore_remaining_args=1", "dir"}, 8, false},
    // #23: the data-flow collection runs a binary, not inputs.
    {{"prog", "-collect_data_flow=x", "-data_flow_trace=y", "dir"}, 8, false},
    {{"prog", "-collect_data_flow=x", "dir"}, 8, true},
    // A "--" flag is ignored; the last value wins.
    {{"prog", "--fork=1", "dir"}, 8, true},
    {{"prog", "-fork=1", "-fork=0", "dir"}, 8, true},
    {{"prog", "-close_fd_mask=2", "dir"}, 8, false},
    {{"prog", "-close_fd_mask=1", "dir"}, 8, true},
    {{"prog", "-help=1"}, 8, false},
};

void check_runs_inputs(long runs) {
    fuzzer::EF = new fuzzer::ExternalFunctions;
    int devnull = open("/dev/null", O_WRONLY);
    for (const auto &c : named_cases) {
        int want = reference_for(c.args, c.cores, devnull);
        if (want != (int) c.runs) {
            fail("named case: libFuzzer says " + std::to_string(want) +
                 ", the table " + std::to_string(c.runs) + " for " +
                 show(c.args, c.cores));
        }
        if (core_for(c.args, c.cores) != c.runs) {
            fail("runs inputs (#23): want " + std::to_string(c.runs) +
                 " for " + show(c.args, c.cores));
        }
    }
    long compared = 0;
    for (long r = 0; r < runs; r++) {
        std::vector<std::string> args = {"prog"};
        size_t n = below(7);
        for (size_t i = 0; i < n; i++) {
            args.push_back(random_arg());
        }
        unsigned cores = 1 + below(8);
        int want = reference_for(args, cores, devnull);
        if (want < 0) {
            continue;
        }
        bool got = core_for(args, cores);
        if ((int) got != want) {
            fail("runs inputs: got " + std::to_string(got) + ", want " +
                 std::to_string(want) + " for " + show(args, cores));
        }
        compared++;
    }
    close(devnull);
    if (compared < runs / 2) {
        fail("runs inputs: only " + std::to_string(compared) + " of " +
             std::to_string(runs) + " cases compared");
    }
}

// -- tee copy -------------------------------------------------------------

std::string temp_file(const std::string &bytes) {
    char path[] = "/tmp/zflf-driver-XXXXXX";
    int fd = mkstemp(path);
    if (fd < 0 || write(fd, bytes.data(), bytes.size()) !=
                      (ssize_t) bytes.size()) {
        fail("tee: cannot write a temporary file");
    }
    close(fd);
    return path;
}

void check_tee_one(size_t n, size_t cap, bool broken_out) {
    std::string bytes(n, '\0');
    for (auto &c : bytes) {
        c = (char) (1 + below(255)); // no NUL, so the text ends at `used`
    }
    std::string in_path = temp_file(bytes);
    std::string out_path = temp_file("");
    int in = open(in_path.c_str(), O_RDONLY);
    int out = broken_out ? -1 : open(out_path.c_str(), O_WRONLY | O_TRUNC);
    std::vector<char> keep(cap + 1, 'Z');
    size_t used = 12345;
    zflf_tee_copy(in, out, keep.data(), cap, &used);
    close(in);
    if (out >= 0) {
        close(out);
    }
    std::string written;
    {
        int fd = open(out_path.c_str(), O_RDONLY);
        char buf[4096];
        ssize_t got;
        while ((got = read(fd, buf, sizeof buf)) > 0) {
            written.append(buf, (size_t) got);
        }
        close(fd);
    }
    unlink(in_path.c_str());
    unlink(out_path.c_str());
    std::string what = "tee (" + std::to_string(n) + " bytes, cap " +
                       std::to_string(cap) +
                       (broken_out ? ", broken out" : "") + ")";
    if (!broken_out && written != bytes) {
        fail(what + ": copied " + std::to_string(written.size()) +
             " bytes, not the input");
    }
    size_t want = n < cap - 1 ? n : cap - 1;
    if (used != want) {
        fail(what + ": kept " + std::to_string(used) + ", want " +
             std::to_string(want));
    }
    if (memcmp(keep.data(), bytes.data(), want) != 0) {
        fail(what + ": kept bytes differ from the input's first");
    }
    if (keep[want] != '\0') {
        fail(what + ": kept text not terminated at " + std::to_string(want));
    }
    if (keep[cap] != 'Z') {
        fail(what + ": wrote past the buffer");
    }
}

// -- tee copy under scripted faults (#27) ----------------------------------

extern "C" void tee_hung(int) {
    static const char text[] = "FAIL: tee: a scripted copy did not return\n";
    (void) !write(1, text, sizeof text - 1);
    _exit(1);
}

std::string file_bytes(const std::string &path) {
    std::string bytes;
    int fd = open(path.c_str(), O_RDONLY);
    char buf[4096];
    ssize_t got;
    while ((got = read(fd, buf, sizeof buf)) > 0) {
        bytes.append(buf, (size_t) got);
    }
    close(fd);
    return bytes;
}

// One copy of `n` bytes from a file to a file, kept up to 64 KiB, with
// the reads and writes scripted. `want_out` is what the output file must
// hold; the kept text is always the input's first bytes.
void check_tee_scripted(const std::string &what, size_t n,
                        std::vector<fault> reads, fault reads_then,
                        std::vector<fault> writes, fault writes_then,
                        bool out_empty) {
    std::string bytes(n, '\0');
    for (auto &c : bytes) {
        c = (char) (1 + below(255));
    }
    std::string in_path = temp_file(bytes);
    std::string out_path = temp_file("");
    int in = open(in_path.c_str(), O_RDONLY);
    int out = open(out_path.c_str(), O_WRONLY | O_TRUNC);
    const size_t cap = 65536;
    std::vector<char> keep(cap + 1, 'Z');
    size_t used = 12345;

    read_script = script();
    read_script.fd = in;
    read_script.steps = std::move(reads);
    read_script.then = reads_then;
    write_script = script();
    write_script.fd = out;
    write_script.steps = std::move(writes);
    write_script.then = writes_then;
    write_script.limit = 4 * n + 4096; // a copy that repeats itself ends
    read_script.on = write_script.on = true;
    alarm(10);
    zflf_tee_copy(in, out, keep.data(), cap, &used);
    alarm(0);
    read_script.on = write_script.on = false;
    size_t read_steps = read_script.next;
    size_t write_steps = write_script.next;

    close(in);
    close(out);
    std::string written = file_bytes(out_path);
    unlink(in_path.c_str());
    unlink(out_path.c_str());
    std::string where = "tee, " + what;
    if (read_steps < read_script.steps.size() ||
        write_steps < write_script.steps.size()) {
        fail(where + ": the copy stopped before its scripted faults ran out");
    }
    if (written != (out_empty ? std::string() : bytes)) {
        fail(where + ": wrote " + std::to_string(written.size()) +
             " bytes, want " + std::to_string(out_empty ? 0 : n));
    }
    size_t want = n < cap - 1 ? n : cap - 1;
    if (used != want || memcmp(keep.data(), bytes.data(), want) != 0 ||
        keep[want] != '\0') {
        fail(where + ": kept " + std::to_string(used) + " bytes, want the " +
             std::to_string(want) + " first");
    }
}

void check_tee_faults(void) {
    signal(SIGALRM, tee_hung);
    const fault pass{step::pass, 0};
    const fault eintr{step::eintr, 0};
    const fault zero{step::zero, 0};

    // A read error other than EINTR ends the copy: a bad descriptor.
    {
        std::string out_path = temp_file("");
        int out = open(out_path.c_str(), O_WRONLY | O_TRUNC);
        char keep[16];
        memset(keep, 'Z', sizeof keep);
        size_t used = 12345;
        alarm(10);
        zflf_tee_copy(-1, out, keep, sizeof keep, &used);
        alarm(0);
        close(out);
        std::string written = file_bytes(out_path);
        unlink(out_path.c_str());
        if (used != 0 || keep[0] != '\0' || !written.empty()) {
            fail("tee, bad input descriptor: kept " + std::to_string(used) +
                 " and wrote " + std::to_string(written.size()) +
                 " bytes, want none");
        }
    }

    // An interrupted read is retried, and the errno it leaves behind is
    // no error for the successful reads after it, nor for the end of the
    // input: 10,000 bytes are reads of 4096, 4096 and 1808, then the end.
    check_tee_scripted("EINTR on reads", 10000,
                       {eintr, pass, eintr, eintr, pass, pass, eintr}, pass,
                       {}, pass, false);
    {
        std::vector<fault> alternate;
        for (int i = 0; i < 19; i++) { // 18 reads of data, then the end
            alternate.push_back(eintr);
            alternate.push_back(pass);
        }
        check_tee_scripted("EINTR before each read", 70000, alternate, pass,
                           {}, pass, false);
    }

    // An interrupted write is retried, and its errno is no error for the
    // successful writes after it.
    check_tee_scripted("EINTR on writes", 10000, {}, pass,
                       {eintr, pass, eintr, eintr, pass, pass}, pass, false);

    // A write that makes no progress gives up that chunk, so the copy ends
    // however long the write end stays stuck, an earlier EINTR or not.
    check_tee_scripted("writes return 0 after an EINTR", 10000, {}, pass,
                       {eintr}, zero, true);

    // A short write is continued from where it stopped, for the rest of
    // the chunk only.
    check_tee_scripted("short writes", 10000, {}, pass,
                       {{step::shorter, 1000}, pass, {step::shorter, 1},
                        {step::shorter, 4000}, pass, {step::shorter, 2047}},
                       pass, false);
    check_tee_scripted("short writes after an EINTR", 10000, {eintr}, pass,
                       {eintr, {step::shorter, 100}, eintr, pass}, pass,
                       false);
}

void check_tee(void) {
    static const size_t sizes[] = {0,     1,     4095,  4096,  4097,  65534,
                                   65535, 65536, 65537, 70000, 200000};
    for (size_t n : sizes) {
        check_tee_one(n, 65536, false);
        check_tee_one(n, 65536, true);
    }
    static const size_t caps[] = {1, 2, 3, 4096, 4097};
    for (size_t cap : caps) {
        for (size_t n : {(size_t) 0, cap - 1, cap, cap + 1, (size_t) 9000}) {
            check_tee_one(n, cap, false);
        }
    }
    check_tee_faults();
}

} // namespace

#ifndef ZFLF_DRIVER_RUNS_DEFAULT
#define ZFLF_DRIVER_RUNS_DEFAULT 200000
#endif

// -- compare (zufuzz Stage 9) --------------------------------------------------

struct recorded_cmp {
    int calls = 0;
    void *pc = nullptr;
    std::vector<uint8_t> a, b;
    size_t n = 0;
    int result = 0;
    uint64_t x = 0, y = 0;
};
recorded_cmp rec_cmp;

void rec_memcmp(void *pc, const void *s1, const void *s2, size_t n,
                int result) {
    rec_cmp.calls++;
    rec_cmp.pc = pc;
    rec_cmp.a.assign((const uint8_t *) s1, (const uint8_t *) s1 + n);
    rec_cmp.b.assign((const uint8_t *) s2, (const uint8_t *) s2 + n);
    rec_cmp.n = n;
    rec_cmp.result = result;
}

void rec_memmem(void *pc, const void *s1, size_t len1, const void *s2,
                size_t len2, void *) {
    rec_cmp.calls++;
    rec_cmp.pc = pc;
    rec_cmp.a.assign((const uint8_t *) s1, (const uint8_t *) s1 + len1);
    rec_cmp.b.assign((const uint8_t *) s2, (const uint8_t *) s2 + len2);
}

void rec_cmp8(uint64_t x, uint64_t y) {
    rec_cmp.calls++;
    rec_cmp.x = x;
    rec_cmp.y = y;
}

std::vector<uint8_t> bytes_of(const std::string &s) {
    return std::vector<uint8_t>(s.begin(), s.end());
}

// libFuzzer's word of `v`, zero-padded to `n`.
fuzzer::Word word_of(std::vector<uint8_t> v, size_t n) {
    v.resize(n, 0);
    return fuzzer::Word(v.data(), n);
}

bool torcw_has(const fuzzer::Word &a, const fuzzer::Word &b) {
    for (size_t i = 0; i < fuzzer::TPC.TORCW.kSize; i++) {
        auto p = fuzzer::TPC.TORCW.Get(i);
        if (p.A == a && p.B == b) {
            return true;
        }
    }
    return false;
}

bool mmt_has(const fuzzer::Word &w) {
    for (size_t i = 0; i < fuzzer::TPC.MMT.kSize; i++) {
        if (fuzzer::TPC.MMT.MemMemWords[i] == w) {
            return true;
        }
    }
    return false;
}

// libFuzzer's hooks act only inside the user callback, so the flag is on
// only around a forwarding call: under ASan, every memcmp() the driver
// makes itself (vector and Word comparisons) is intercepted and reaches
// the same hook, and would overwrite the slots being checked.
void forward_live(const zflf_cmp_hooks *hooks, int kind, uint32_t site,
                  const void *a, size_t an, const void *b, size_t bn) {
    fuzzer::RunningUserCallback = true;
    zflf_forward_cmp(hooks, kind, site, a, an, b, bn);
    fuzzer::RunningUserCallback = false;
}

void check_compare(long runs) {
    zflf_cmp_hooks real = {&__sanitizer_weak_hook_memcmp,
                           &__sanitizer_weak_hook_memmem,
                           &__sanitizer_cov_trace_cmp8, 0x10000};
    zflf_cmp_hooks rec = {&rec_memcmp, &rec_memmem, &rec_cmp8, 0x20000};

    // Unequal strings of random lengths and bytes: libFuzzer keeps the
    // pair as two words of the longer length (at most 64), the shorter
    // padded with zeros, and the recorder sees the same, at base + site.
    for (long r = 0; r < runs; r++) {
        size_t an = below(3) == 0 ? below(4) : below(100);
        size_t bn = below(3) == 0 ? an : below(100);
        std::vector<uint8_t> a(an), b(bn);
        for (auto &c : a) c = (uint8_t) (below(4) == 0 ? 0 : next());
        for (auto &c : b) c = (uint8_t) (below(4) == 0 ? 0 : next());
        if (below(4) == 0) {
            b = a;
            bn = an;
        }
        uint32_t site = below(1u << 20);
        bool equal = a == b;
        size_t n = std::min(std::max(an, bn), (size_t) ZFLF_CMP_WORD);
        rec_cmp = recorded_cmp();
        zflf_forward_cmp(&rec, ZFLF_CMP_BYTES, site, a.data(), an, b.data(),
                         bn);
        if (equal) {
            if (rec_cmp.calls != 0) {
                fail("compare: equal operands were forwarded");
            }
            continue;
        }
        std::vector<uint8_t> wa = a, wb = b;
        wa.resize(n, 0);
        wb.resize(n, 0);
        if (rec_cmp.calls != 1 || rec_cmp.n != n || rec_cmp.a != wa ||
            rec_cmp.b != wb || rec_cmp.result == 0 ||
            rec_cmp.pc != (void *) (uintptr_t) (0x20000 + site)) {
            fail("compare: bytes of " + std::to_string(an) + " and " +
                 std::to_string(bn) + " not forwarded as two " +
                 std::to_string(n) + "-byte words at base + site");
        }
        // libFuzzer ignores a memcmp of one byte.
        if (n > 1 && wa != wb) {
            forward_live(&real, ZFLF_CMP_BYTES, site, a.data(), an, b.data(),
                         bn);
            if (!torcw_has(word_of(a, n), word_of(b, n))) {
                fail("compare: libFuzzer's TORCW does not hold the pair");
            }
        }
    }

    // The case the padding is for: a shorter input against the magic
    // value; the word libFuzzer can insert is the whole of it.
    forward_live(&real, ZFLF_CMP_BYTES, 7, "abc", 3, "zufuzz-secret", 13);
    if (!torcw_has(word_of(bytes_of("abc"), 13),
                   word_of(bytes_of("zufuzz-secret"), 13))) {
        fail("compare: \"zufuzz-secret\" is not in libFuzzer's TORCW");
    }
    // Trailing zeros against padding: the words agree, the operands do
    // not, so the result must not be 0 (libFuzzer drops a 0).
    rec_cmp = recorded_cmp();
    zflf_forward_cmp(&rec, ZFLF_CMP_BYTES, 0, "ab\0", 3, "ab", 2);
    if (rec_cmp.calls != 1 || rec_cmp.result == 0) {
        fail("compare: a difference only in length was dropped");
    }

    // The word size straddled: 63 and 64 bytes go whole, 65 is cut to 64.
    for (size_t len = 63; len <= 65; len++) {
        std::vector<uint8_t> big(len, 'z');
        rec_cmp = recorded_cmp();
        zflf_forward_cmp(&rec, ZFLF_CMP_BYTES, 0, "a", 1, big.data(), len);
        size_t want = len < 64 ? len : 64;
        big.resize(want);
        if (rec_cmp.calls != 1 || rec_cmp.n != want || rec_cmp.b != big) {
            fail("compare: a " + std::to_string(len) +
                 "-byte operand was not sent as " + std::to_string(want));
        }
    }

    // memmem: the needle reaches libFuzzer's MMT, whole.
    forward_live(&real, ZFLF_CMP_MEMMEM, 3, "hay", 3, "zufuzz-needle", 13);
    if (!mmt_has(fuzzer::Word((const uint8_t *) "zufuzz-needle", 13))) {
        fail("compare: the needle is not in libFuzzer's MMT");
    }
    rec_cmp = recorded_cmp();
    zflf_forward_cmp(&rec, ZFLF_CMP_MEMMEM, 3, "hay", 3, "", 0);
    if (rec_cmp.calls != 0) {
        fail("compare: an empty needle was forwarded");
    }
    zflf_forward_cmp(&rec, ZFLF_CMP_MEMMEM, 5, "hay", 3, "ne", 2);
    if (rec_cmp.calls != 1 || rec_cmp.a != bytes_of("hay") ||
        rec_cmp.b != bytes_of("ne") ||
        rec_cmp.pc != (void *) (uintptr_t) (0x20000 + 5)) {
        fail("compare: memmem's haystack, needle or pc changed");
    }

    // Integers: the pair reaches TORC8 at its xor, signed values intact.
    for (long r = 0; r < runs; r++) {
        int64_t x = (int64_t) next(), y = (int64_t) next();
        if (below(4) == 0) {
            x = (int64_t) below(1000) - 500;
        }
        forward_live(&real, ZFLF_CMP_INT, 0, &x, 8, &y, 8);
        auto p = fuzzer::TPC.TORC8.Get((uint64_t) x ^ (uint64_t) y);
        if (p.A != (uint64_t) x || p.B != (uint64_t) y) {
            fail("compare: TORC8 does not hold the integer pair");
        }
    }

    // Refusals: a wrong size, an unknown kind, a missing hook, no hooks.
    int64_t x = 1, y = 2;
    rec_cmp = recorded_cmp();
    zflf_forward_cmp(&rec, ZFLF_CMP_INT, 0, &x, 4, &y, 8);
    zflf_forward_cmp(&rec, 0, 0, "a", 1, "b", 1);
    zflf_forward_cmp(&rec, 4, 0, "a", 1, "b", 1);
    if (rec_cmp.calls != 0) {
        fail("compare: a malformed hint was forwarded");
    }
    zflf_cmp_hooks none = {nullptr, nullptr, nullptr, 0};
    zflf_forward_cmp(&none, ZFLF_CMP_BYTES, 0, "a", 1, "b", 1);
    zflf_forward_cmp(&none, ZFLF_CMP_MEMMEM, 0, "a", 1, "b", 1);
    zflf_forward_cmp(&none, ZFLF_CMP_INT, 0, &x, 8, &y, 8);
    zflf_forward_cmp(nullptr, ZFLF_CMP_BYTES, 0, "a", 1, "b", 1);
}

int main(void) {
    long runs = ZFLF_DRIVER_RUNS_DEFAULT;
    if (const char *e = getenv("ZFLF_DRIVER_RUNS")) {
        runs = atol(e);
    }
    if (const char *e = getenv("ZFLF_DRIVER_SEED")) {
        rng_state = strtoull(e, nullptr, 10);
    }
    signal(SIGPIPE, SIG_IGN);
    check_sums(runs);
    puts("ok: sums");
    check_loaded_line();
    puts("ok: loaded line");
    check_runs_inputs(runs);
    puts("ok: runs inputs");
    check_tee();
    puts("ok: tee copy");
    check_compare(runs);
    puts("ok: compare");
    return 0;
}
