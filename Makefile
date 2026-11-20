SCHEME ?= scheme
CAP ?=
OBJ ?= build/obj
LIBDIRS := src::$(OBJ)/src:tests/lib::$(OBJ)/tests/lib
RUN := $(SCHEME) --libdirs $(LIBDIRS) --program
BUILD_TIMEOUT ?= 600
TEST_TIMEOUT ?= 600
BENCH_TIMEOUT ?= 1800
TESTS := $(sort $(wildcard tests/*-test.sps))

.PHONY: build test test-asan bench clean $(TESTS:%=run/%)

# Phony so that Chez, which tracks what each object was built against,
# decides what is stale.
build:
	$(CAP) timeout $(BUILD_TIMEOUT) $(SCHEME) -q --script build.ss $(OBJ)

# One process per test file, so a crash or leaked global state stays inside
# its file.
test: $(TESTS:%=run/%)

$(TESTS:%=run/%): run/%: build
	@$(CAP) timeout $(TEST_TIMEOUT) $(RUN) ./$(OBJ)/$(*:.sps=.so)

# The tests again with AddressSanitizer's allocator and its checked memcpy,
# which the library copies PCRE2's offsets with: a copy past PCRE2's buffer, a
# free of the wrong pointer or a double free of a code stops the run. Chez
# frees its heap only at exit, so leaks are not reported.
ASAN_PRELOAD = $(shell cc -print-file-name=libasan.so)

test-asan: build
	@for test in $(TESTS:.sps=.so); do \
	  LD_PRELOAD="$(ASAN_PRELOAD)" ASAN_OPTIONS=detect_leaks=0:halt_on_error=1 \
	    $(CAP) timeout $(TEST_TIMEOUT) $(RUN) ./$(OBJ)/$$test || exit 1; \
	done

bench: build
	$(CAP) timeout $(BENCH_TIMEOUT) $(RUN) ./$(OBJ)/bench/bench.so

clean:
	rm -rf build
