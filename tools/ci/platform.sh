#!/usr/bin/env bash
# Per-OS checks, run by .github/workflows/platforms.yaml (r-actions
# platforms.yml) once per runner as `bash tools/ci/platform.sh <os>`, with
# R_ACTIONS_PROFILE set to quick or full. Gate A's (roadmap, Gate A):
#
#   1. Every E1-E2 fixture's outcome equals plain Linux's
#      (tests/testthat/test-gate-a.R), on macOS with Apple clang, and on
#      Ubuntu both plain and with the compiler's ASan runtime in LD_PRELOAD,
#      which is required there (ZUFLF_GATE_A_PRELOAD).
#   1b. Stage E3's Configuration B (tests/testthat/test-preload.R): on
#      Ubuntu, a clang -fsanitize=address,fuzzer-no-link target under the
#      preload ahead of clang's ASan runtime, required there
#      (ZUFLF_PRELOAD_TEST), with clang and its runtime installed below; on
#      macOS, what DYLD_INSERT_LIBRARIES does, recorded with SIP's state.
#   2. Full profile: tools/gate-a/memory.R, N consecutive escaped errors
#      under -fork=1 -ignore_crashes=1, failing if the parent's memory
#      grows beyond what libFuzzer accounts for. N is 10 000 on Ubuntu, and
#      on macOS 10 000 on a dispatch and 1 000 otherwise (design decision
#      of 2026-12-10, .agents/design.md).
set -euo pipefail
os=$1
profile=${R_ACTIONS_PROFILE:-quick}

case "$os" in
  ubuntu | macos) ;;
  *)
    echo "zufuzz.libfuzzer is OS_type: unix; nothing runs on $os" >&2
    exit 1
    ;;
esac

if [ "$os" = ubuntu ]; then
  echo "::group::Install clang and its ASan runtime (Configuration B)"
  sudo apt-get update
  sudo apt-get install -y clang llvm
  v=$(clang --version | sed -n 's/.*clang version \([0-9]*\).*/\1/p' | head -1)
  sudo apt-get install -y "libclang-rt-$v-dev"
  clang --version | head -1
  echo "::endgroup::"
fi

echo "::group::Install the package"
R CMD INSTALL --no-test-load .
echo "::endgroup::"

echo "::group::Gate A and Configuration B ($os)"
if [ "$os" = ubuntu ]; then
  export ZUFLF_GATE_A_PRELOAD=required
  export ZUFLF_PRELOAD_TEST=required
fi
Rscript tools/ci/gate-a-tests.R
echo "::endgroup::"

if [ "$profile" = full ]; then
  n=10000
  if [ "$os" = macos ] && [ "${GITHUB_EVENT_NAME:-}" != workflow_dispatch ]; then
    n=1000
  fi
  echo "::group::Gate A: memory over $n escaped errors ($os)"
  Rscript tools/gate-a/memory.R "$n" "gate-a-memory-$os.tsv" |
    grep -v -e '^#[0-9]*: cov:' -e 'ERROR: libFuzzer: deadly signal'
  echo "::endgroup::"
fi
