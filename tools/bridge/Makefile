# Builds tools/bridge/driver: src/bridge_core.cpp, the bridge's R-free core,
# against the vendored libFuzzer it is checked with (driver.cpp includes
# FuzzerDriver.cpp, for its ParseFlags(), and links the other sources).
# Each source is compiled on its own, as Mull needs; only the core takes
# CORE_CXX, so mutation.yaml instruments it alone.
#
#   make -C tools/bridge driver && tools/bridge/driver
#   make -C tools/bridge driver CORE_CXX="$MULL_CC" CORE_FLAGS=-std=c++17 \
#     CXX=clang++-18 CXXFLAGS="-O1 -g" RUNS=20000     # mutation.yaml
#
# RUNS sets the random cases per check when ZFLF_DRIVER_RUNS is unset.
CXX ?= c++
CXXFLAGS ?= -g -O1 -fno-omit-frame-pointer -fsanitize=address,undefined
CORE_CXX ?= $(CXX)
CORE_FLAGS ?= -std=c++17 $(CXXFLAGS)
LF_FLAGS ?= -std=c++17 -g -O1
LF := ../../src/libfuzzer
LF_SRCS := $(filter-out $(LF)/FuzzerDriver.cpp,$(wildcard $(LF)/Fuzzer*.cpp))
LF_OBJS := $(patsubst $(LF)/%.cpp,lf/%.o,$(LF_SRCS))
ifneq ($(RUNS),)
RUNS_FLAG := -DZFLF_DRIVER_RUNS_DEFAULT=$(RUNS)
endif
OBJS := driver.o bridge_core.o $(LF_OBJS)

driver: $(OBJS)
	$(CXX) $(CXXFLAGS) $(OBJS) -o $@ $(LDFLAGS) -lpthread

# libFuzzer's own sources: never instrumented by a sanitizer, as
# compiler-rt builds them, and never mutated.
lf/%.o: $(LF)/%.cpp
	@mkdir -p lf
	$(CXX) $(LF_FLAGS) -c $< -o $@

driver.o: driver.cpp ../../src/bridge_core.h
	$(CXX) -std=c++17 $(CXXFLAGS) $(RUNS_FLAG) -c driver.cpp -o $@

bridge_core.o: ../../src/bridge_core.cpp ../../src/bridge_core.h
	$(CORE_CXX) $(CORE_FLAGS) -c ../../src/bridge_core.cpp -o $@

clean:
	rm -rf driver driver.dSYM driver.o bridge_core.o lf

.PHONY: clean
