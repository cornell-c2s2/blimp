#=========================================================================
# Rename testbench Makefile (VCS)
#=========================================================================
# Follows the C2S2 test_sv flow (verif_ip/sv_utils/run_vcs.mk): compile a
# test top from modules.f, run it, merge coverage with URG.
#
#   make rename_test [NUM_PREGS=36]          compile one suite
#   make run TEST=<name> SEED=<n> [NUM_PREGS=36] [ARGS="+items=5000"]
#   make test_all                            every test x every suite
#   make coverage_reports                    URG report for each .vdb
#   make clean
#
# Needs VCS on PATH (module load synopsys/synopsys-vcs), or set VCS_HOME.

BLIMP_ROOT := $(shell git rev-parse --show-toplevel)
export BLIMP_ROOT

VCS_HOME ?= /opt/synopsys/vcs/V-2023.12-SP2-1
export VCS_HOME
VCS      ?= $(shell command -v vcs 2>/dev/null || echo $(VCS_HOME)/bin/vcs)
URG      ?= $(shell command -v urg 2>/dev/null || echo $(VCS_HOME)/bin/urg)

MODULES_FILE := $(BLIMP_ROOT)/hw/decode_issue/test/rename/test_sv/modules.f
TEST_DIR     := $(BLIMP_ROOT)/hw/decode_issue/test/rename/test_sv

NUM_PREGS ?= 36
TEST      ?= test_random_reuse
SEED      ?= 1
ARGS      ?=

SUITES := 33 36 64
TESTS  := test_back_to_back_same_dest test_raw_multi_writer test_x0 \
          test_free_list_empty test_flush_recovery test_all_registers \
          test_random_reuse test_random_flush

GEN_WAVES    ?= False
GEN_COVERAGE ?= True

COMPILE_ARGS := -sverilog -full64 -timescale=1ns/1ps \
                +incdir+$(BLIMP_ROOT) +incdir+$(TEST_DIR) \
                -f $(MODULES_FILE) -top rename_test \
                -pvalue+rename_test.NUM_PREGS=$(NUM_PREGS)
ifeq ($(GEN_COVERAGE), True)
  COMPILE_ARGS += -cm line+cond+tgl+fsm+branch+assert
  RUN_COV       = -cm line+cond+tgl+fsm+branch+assert -cm_name $(TEST)_s$(SEED)
endif
ifeq ($(GEN_WAVES), True)
  COMPILE_ARGS += -debug_access+all +vcs+vcdpluson
endif

EXE := simv_rename_test_N$(NUM_PREGS)

.PHONY: rename_test run test_all coverage_reports clean

rename_test: $(EXE)

$(EXE): $(shell find $(TEST_DIR) -name '*.sv' -o -name '*.svh') $(BLIMP_ROOT)/hw/decode_issue/RenameTable.v
	$(VCS) $(COMPILE_ARGS) -o $(EXE) -l compile_N$(NUM_PREGS).log

run: $(EXE)
	./$(EXE) +TEST=$(TEST) +seed=$(SEED) $(ARGS) $(RUN_COV) \
	  -l run_$(TEST)_N$(NUM_PREGS)_s$(SEED).log

# Every test on every suite. Exits non-zero if any test failed.
test_all:
	@fail=0; \
	for n in $(SUITES); do \
	  $(MAKE) --no-print-directory rename_test NUM_PREGS=$$n >/dev/null || exit 1; \
	  for t in $(TESTS); do \
	    $(MAKE) --no-print-directory run NUM_PREGS=$$n TEST=$$t SEED=$(SEED) ARGS="$(ARGS)" >/dev/null; \
	    if grep -q "\[ PASSED \]" run_$${t}_N$${n}_s$(SEED).log; then \
	      echo "PASS  N=$$n  $$t"; \
	    else \
	      echo "FAIL  N=$$n  $$t  (see run_$${t}_N$${n}_s$(SEED).log)"; fail=1; \
	    fi; \
	  done; \
	done; \
	exit $$fail

coverage_reports:
	@for dir in $$(find . -maxdepth 1 -type d -name "*.vdb"); do \
	  rpt=$${dir%.vdb}.rpt; \
	  $(URG) -dir $$dir -format both -report $$rpt; \
	done

clean:
	rm -rf simv* csrc *.daidir *.vdb *.rpt *.log ucli.key *.vpd *.vcd urgReport
