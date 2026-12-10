#!/bin/sh
# Stage E0's Linux build checks, run by .github/workflows/libfuzzer.yaml on
# Ubuntu and locally from the package root (zufuzz must be installed):
#
#   1. The system GCC compiles the vendored libFuzzer with R's default flags,
#      with no warning, and again with -Wall -pedantic as CRAN's Linux
#      flavours add them; the shared object defines LLVMFuzzerRunDriver and
#      __sanitizer_cov_8bit_counters_init and no main. This gates the pin
#      (zufuzz design §16 item 8).
#   2. ZUFUZZ_CLANG=<clang> links clang's libclang_rt.fuzzer archive instead
#      of the vendored objects: none of them is compiled, the same interface
#      is defined, and nm shows whose objects were linked. The archive's
#      members carry their CMake names as file symbols (FuzzerDriver.cpp.o,
#      where a vendored object says FuzzerDriver.cpp), and compiler-rt
#      builds libFuzzer with hidden visibility, so none of its fuzzer::
#      internals is in the dynamic table, where a vendored build exports
#      hundreds.
#   3. Each build installs the preload object (Stage E3, preload_path())
#      beside it, with the same interface from the same libFuzzer, and the
#      package's object is linked -Bsymbolic (configure).
#
# Each build is installed into a library of its own and its driver called
# once (-help=1), so the archive is shown to work, not only to link.
set -eu

CLANG=${ZUFUZZ_CI_CLANG:-clang}
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

# install_pkg <label> <makevars> [VAR=value ...]: R CMD INSTALL into
# $WORK/<label>; prints the installed shared object's path, nothing else.
install_pkg() {
  label=$1; makevars=$2; shift 2
  mkdir -p "$WORK/$label"
  echo "== install: $label" >&2
  if ! env R_MAKEVARS_USER="$makevars" "$@" \
      R CMD INSTALL --preclean --no-test-load --library="$WORK/$label" . \
      > "$WORK/$label.log" 2>&1; then
    cat "$WORK/$label.log" >&2
    fail "$label: R CMD INSTALL failed"
  fi
  # A compiler warning is a finding: the vendored tree is never patched, so
  # any noise has to be understood and silenced from the build.
  if grep -n 'warning:' "$WORK/$label.log" >&2; then
    fail "$label: the compiler warned (above)"
  fi
  echo "$WORK/$label/zufuzz.libfuzzer/libs/zufuzz.libfuzzer.so"
}

# check_interface <so>: the documented interface defined, no main.
check_interface() {
  nm -D -P --defined-only "$1" > "$WORK/dyn.txt"
  for sym in LLVMFuzzerRunDriver __sanitizer_cov_8bit_counters_init; do
    grep -q "^$sym T " "$WORK/dyn.txt" || fail "$1 does not define $sym"
  done
  if grep -q '^main ' "$WORK/dyn.txt"; then fail "$1 defines main"; fi
  echo "ok: LLVMFuzzerRunDriver and __sanitizer_cov_8bit_counters_init defined, no main"
}

# check_preload <label>: the preload installed by that build defines the
# interface, from the same libFuzzer as the package's object, and needs no
# libR; the package's object is -Bsymbolic (DT_FLAGS SYMBOLIC).
check_preload() {
  pre="$WORK/$1/zufuzz.libfuzzer/preload/zufuzz_preload.so"
  [ -f "$pre" ] || fail "$1: no preload object at $pre"
  check_interface "$pre"
  [ "$(linked_from "$pre")" = "$2" ] || fail "$1: the preload's FuzzerDriver is not the $2 one"
  if objdump -p "$pre" | grep NEEDED | grep -q 'libR\.'; then
    fail "$1: the preload needs libR"
  fi
  objdump -p "$WORK/$1/zufuzz.libfuzzer/libs/zufuzz.libfuzzer.so" |
    grep -Eq 'SYMBOLIC|FLAGS +.*SYMBOLIC' || fail "$1: the package's object is not -Bsymbolic"
  echo "ok: preload object from the $2 libFuzzer, no libR; package object -Bsymbolic"
}

# linked_from <so>: "archive" or "vendored", from FuzzerDriver's file
# symbol (nm -a lists STT_FILE symbols with type a); fails on neither.
linked_from() {
  files=$(nm -a "$1" | awk '$2 == "a" { print $3 }')
  if echo "$files" | grep -qx 'FuzzerDriver.cpp.o'; then echo archive
  elif echo "$files" | grep -qx 'FuzzerDriver.cpp'; then echo vendored
  else fail "$1: no FuzzerDriver file symbol"; fi
}

# exported_internals <so>: libFuzzer's fuzzer:: symbols in the dynamic table.
exported_internals() {
  nm -D -C --defined-only "$1" | grep -c ' fuzzer::' || true
}

# driver <label>: libfuzzer_source() and one -help=1 call, in a fresh R.
driver() {
  R_LIBS="$WORK/$1${R_LIBS:+:$R_LIBS}" Rscript -e '
    src <- zufuzz.libfuzzer:::libfuzzer_source()
    res <- zufuzz.libfuzzer:::driver_help("zflf-ci")
    stopifnot(res$status == 0L,
              any(startsWith(res$output, "zflf-ci [-flag1=val1")))
    cat("ok: libfuzzer_source() is", src, "and -help=1 returned 0\n")
    if (src != Sys.getenv("WANT_SOURCE")) stop("expected ", Sys.getenv("WANT_SOURCE"))
  '
}

echo "== compilers"
echo "R CXX17: $(R CMD config CXX17)"
R CMD config CXX17 | grep -q 'g++' || fail "R's C++17 compiler is not GCC"
g++ --version | head -1
"$CLANG" --version | head -1

# 1. GCC, R's default flags: an empty user Makevars.
: > "$WORK/default.mk"
so=$(install_pkg gcc "$WORK/default.mk")
grep -q 'linking the vendored libFuzzer' "$WORK/gcc.log" || fail "gcc: configure did not pick the vendored tree"
check_interface "$so"
[ "$(linked_from "$so")" = vendored ] || fail "gcc: FuzzerDriver is not the vendored object"
n=$(exported_internals "$so")
[ "$n" -gt 0 ] || fail "gcc: no fuzzer:: symbol exported, unlike a vendored build"
echo "ok: vendored objects (FuzzerDriver.cpp), $n fuzzer:: symbols exported"
check_preload gcc vendored
WANT_SOURCE=vendored driver gcc

# 1b. GCC with the warnings CRAN's Linux flavours turn on.
printf 'CXX17FLAGS += -Wall -pedantic\n' > "$WORK/pedantic.mk"
so=$(install_pkg gcc-pedantic "$WORK/pedantic.mk")
check_interface "$so"

# 2. The override: clang's archive, no vendored object compiled.
so=$(install_pkg clang-archive "$WORK/default.mk" ZUFUZZ_CLANG="$CLANG")
grep 'linking libFuzzer from' "$WORK/clang-archive.log" || fail "clang-archive: configure did not pick the archive"
if grep -q 'libfuzzer/Fuzzer[A-Za-z]*\.cpp' "$WORK/clang-archive.log"; then
  fail "clang-archive: a vendored source was compiled"
fi
check_interface "$so"
[ "$(linked_from "$so")" = archive ] || fail "clang-archive: FuzzerDriver is not the archive's member"
n=$(exported_internals "$so")
[ "$n" = 0 ] || fail "clang-archive: $n fuzzer:: symbols exported, as only a vendored build does"
echo "ok: the archive's objects (FuzzerDriver.cpp.o), no fuzzer:: symbol exported"
check_preload clang-archive archive
WANT_SOURCE=external driver clang-archive
echo "all Linux build checks passed"
