.PHONY: help test ci schematics fv synth-dir synth-preflight synth submission bench bench-full speedup clean

SYNTH_DESIGN := build/synth_design
SYNTH_RTL := $(filter-out %_tb.v riscv_fv.v,$(wildcard *.v)) $(wildcard cache/*.v)

help:
	@echo "make test        run your testbenches (writes results/local.txt)"
	@echo "make ci          same thing, under the name CI uses (results/ci.txt)"
	@echo "make schematics  synthesize alu/imm/rf/decoder/cache/fpu/rat/cdb_arb/hart with yosys and"
	@echo "                 render gate-level SVGs with netlistsvg (build/schematics/)"
	@echo "make fv          formal check: fv/riscv/run.sh on riscv_fv.v, cdb_arb.v, rat.v"
	@echo "                 (needs the OSS CAD Suite on PATH, phase_7.pdf 6.3)"
	@echo "make synth-dir   export the hart RTL to $(SYNTH_DESIGN)/"
	@echo "make bench       compare all retire fields and cycles with the extra-credit RTL"
	@echo "make bench-full  repeat across four cache configurations and three latencies"
	@echo "make speedup     report IPC gains on the three original graded workloads"
	@echo "make synth-preflight  check storage, traces and synthesizability locally"
	@echo "make synth       copy the hart RTL to $(SYNTH_DESIGN)/ and run the course"
	@echo "                 synthesis flow on it (needs Docker, phase_8.pdf 6); writes"
	@echo "                 synth/output/synthesis_report.log, the phase 8 submission"
	@echo "make submission  package the latest course report for Webcourses in submission/"
	@echo "make clean       remove results/ and build/"
	@echo
	@echo "Details:      ./run_test.sh <name> [submission_dir]"
	@echo "Write your own <check>_tb.v for alu, imm, rf_bypass, rf_no_bypass,"
	@echo "decoder, cache, cache_forward, plru, fpu, fpu_round, rs, fp_rs, fcsr, rat, cdb_arb,"
	@echo "fpu_divsqrt, lsu, hart_fp_commit, hart_no_hazard,"
	@echo "hart_hazard, hart_ooo_witness and hart_cpi -- see README.md and"
	@echo "example/opmux_tb.v."
	@echo "Run pip install ./lint once so make test also runs the ece552 rule"
	@echo "checker."

test:
	@./run_test.sh local

ci:
	@./run_test.sh ci

schematics:
	@./gen_schematics.sh

# The flow reads every .v file under the folder it is given, so it gets a
# copy of the hart RTL only, without testbenches, tools/ or riscv_fv.v.
synth-dir:
	@rm -rf $(SYNTH_DESIGN) && mkdir -p $(SYNTH_DESIGN)/cache
	@cp $(filter-out cache/%,$(SYNTH_RTL)) $(SYNTH_DESIGN)/
	@cp $(filter cache/%,$(SYNTH_RTL)) $(SYNTH_DESIGN)/cache/

synth-preflight: synth-dir
	@python3 -B tools/synth/preflight.py

synth: synth-dir
	@./synth/scripts/synth_report.sh $(SYNTH_DESIGN)

submission: synth/output/synthesis_report.log
	@mkdir -p submission
	@cp $< submission/synthesis_report.log
	@cd submission && python3 -m zipfile -c phase8_submission.zip synthesis_report.log

synth/output/synthesis_report.log: $(SYNTH_RTL) synth/scripts/synth_report.sh $(wildcard synth/source/flow/*.* synth/source/programs/*)
	@$(MAKE) synth

bench:
	@python3 tools/bench/storage.py

bench-full:
	@python3 tools/bench/storage.py --full

speedup:
	@python3 tools/bench/storage.py --speedup

fv:
	@./fv/riscv/run.sh .

clean:
	rm -rf results build
