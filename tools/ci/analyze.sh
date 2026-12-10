#!/bin/sh
# The package's own C++ under clang's static analyzer (Stage E4, #12), run
# by .github/workflows/libfuzzer.yaml on Ubuntu and locally from the package
# root. r-actions' analyzers.yml reads C only (GCC's -fanalyzer through
# CFLAGS), and src/ is C++, so this is the analyzers check for bridge.cpp,
# bridge_core.cpp and preload.cpp: clang --analyze with its default
# checkers (malloc leaks, double frees, use after free, null dereferences,
# dead stores and the rest of core, cplusplus, unix and deadcode), every
# finding an error. src/libfuzzer/ is vendored and never patched, so it is
# not analysed.
#
# Then the canary: tools/ci/analyze-canary.cpp leaks a calloc() on the
# error path of a function shaped like zflf_run_driver(), and the same
# command must report it, so a green run is never one that analysed nothing.
set -eu

CLANGXX=${ZUFUZZ_CI_CLANGXX:-clang++}
R_INCLUDE=$(Rscript -e 'cat(R.home("include"))')

analyze() {
  "$CLANGXX" --analyze -std=c++17 -I"$R_INCLUDE" -Isrc \
    -Xclang -analyzer-output=text -Xclang -analyzer-werror "$@" -o /dev/null
}

"$CLANGXX" --version | head -1
for f in src/bridge.cpp src/bridge_core.cpp src/preload.cpp; do
  echo "== $f"
  analyze "$f"
done

echo "== the canary must be reported"
if out=$(analyze tools/ci/analyze-canary.cpp 2>&1); then
  echo "FAIL: the analyzer found nothing in the canary" >&2
  exit 1
fi
echo "$out" | grep -q "Potential leak of memory pointed to by 'table'" || {
  echo "$out" >&2
  echo "FAIL: the canary's leak was not the finding" >&2
  exit 1
}
echo "ok: the canary's leak was reported"
