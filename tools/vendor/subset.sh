# Sourced by tools/vendor/update and tools/vendor/verify: the one statement of
# which upstream files are vendored. Design: zufuzz §13, the zufuzz.libfuzzer
# list.
#
#   subset <compiler-rt source root>
#
# prints, one per line and sorted, the vendored file names (all of them land
# flat in src/libfuzzer/): every Fuzzer*.cpp, Fuzzer*.h and Fuzzer*.def at the
# top of lib/fuzzer/, less the Windows and Fuchsia sources, FuzzerMain.cpp
# (zufuzz drives libFuzzer through LLVMFuzzerRunDriver, and a `main` in an R
# package's shared object is wrong) and FuzzerInterceptors.cpp (the -fsanitize
# =fuzzer interceptors, which only a clang-instrumented binary uses); plus
# compiler-rt's LICENSE.TXT. FuzzerBuiltinsMsvc.h is kept: FuzzerUtil.h
# includes it unconditionally.

SUBSET_EXCLUDE="FuzzerMain.cpp
FuzzerInterceptors.cpp
FuzzerExtFunctionsWindows.cpp
FuzzerExtraCountersWindows.cpp
FuzzerIOWindows.cpp
FuzzerUtilWindows.cpp
FuzzerUtilFuchsia.cpp"

subset() {
  {
    (cd "$1/lib/fuzzer" && ls Fuzzer*.cpp Fuzzer*.h Fuzzer*.def) |
      grep -v -x -F "$SUBSET_EXCLUDE"
    echo LICENSE.TXT
  } | LC_ALL=C sort
}

# Where a vendored name lives in the upstream tree.
upstream_path() {   # root name
  if [ "$2" = LICENSE.TXT ]; then echo "$1/LICENSE.TXT"; else echo "$1/lib/fuzzer/$2"; fi
}

# The release asset for a tag such as llvmorg-18.1.8.
release_url() {
  v=${1#llvmorg-}
  echo "https://github.com/llvm/llvm-project/releases/download/$1/compiler-rt-$v.src.tar.xz"
}

sha256() { shasum -a 256 "$1" | cut -d' ' -f1; }

# Download and unpack a tag's compiler-rt tarball into $2; prints the
# unpacked root. --retry, because verify runs on every pull request; the
# checksums decide.
fetch_release() {   # tag workdir
  v=${1#llvmorg-}
  curl -fsSL --retry 3 --retry-delay 2 --retry-connrefused \
    -o "$2/compiler-rt.src.tar.xz" "$(release_url "$1")"
  tar -xJf "$2/compiler-rt.src.tar.xz" -C "$2" \
    "compiler-rt-$v.src/lib/fuzzer" "compiler-rt-$v.src/LICENSE.TXT"
  echo "$2/compiler-rt-$v.src"
}

# A field of src/libfuzzer/VERSION ("Key: value").
version_field() {   # key
  awk -v k="$1" 'index($0, k ":") == 1 { print $2; exit }' src/libfuzzer/VERSION
}
