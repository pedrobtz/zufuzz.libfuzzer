#!/usr/bin/env bash
# Per-OS checks, run by .github/workflows/platforms.yaml (r-actions
# platforms.yml) once per runner as `bash tools/ci/platform.sh <os>`, with
# R_ACTIONS_PROFILE set to quick or full. Gate A's (roadmap, Gate A):
#
#   1. Every E1-E2 fixture's outcome equals plain Linux's
#      (tests/testthat/test-gate-a.R), on macOS with Apple clang, and on
#      Ubuntu both plain and with the compiler's ASan runtime in LD_PRELOAD,
#      which is required there (ZUFLF_GATE_A_PRELOAD).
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

echo "::group::Install the package"
R CMD INSTALL --no-test-load .
echo "::endgroup::"

echo "::group::Gate A: fixture outcomes against plain Linux's ($os)"
if [ "$os" = ubuntu ]; then
  export ZUFLF_GATE_A_PRELOAD=required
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
