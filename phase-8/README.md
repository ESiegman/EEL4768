# EEL4768---Phase-8
[![CI](https://github.com/ESiegman/EEL4768---Phase-8/actions/workflows/ci.yml/badge.svg)](https://github.com/ESiegman/EEL4768---Phase-8/actions/workflows/ci.yml)

An out-of-order (Tomasulo-style) RV32I hart with the M and F extensions.
Phase 8 ([documentation/phase_8.pdf](documentation/phase_8.pdf)) synthesizes it
with the course's Yosys/OpenROAD flow on the SkyWater 130 nm library. The
design starts from the extra-credit repo
([EEL4768---Extra-Credit](https://github.com/ESiegman/EEL4768---Extra-Credit))
at commit `1410d4f`: Phase 7 plus its IPC changes. There are two parts:

1. Make the design synthesizable (phase_8.pdf 4.1).
2. Move the cache's storage arrays out of `cache` onto `i_sram_<name>` /
   `o_sram_<name>_{we,waddr,wdata}` ports of `hart` (phase_8.pdf 4.2 to 4.4).

Nothing else changes, so everything in
[documentation/phase_7.pdf](documentation/phase_7.pdf) still applies, and the
LSU interface is described in [docs/lsu_interface.md](docs/lsu_interface.md).
The submission is `synthesis_report.log`, exactly as the script wrote it.

`make test` runs every testbench, the `ece552` rule checker and the formal
check, and writes a summary to `results/local.txt`. Logs go to `build/`.
`make help` lists the other targets.

## Synthesis

`synth/` is the course's `phase_8/` folder: the script, the flow, the three
benchmark programs and their traces, and the course README describing each
step. Keep `synth/source/` unchanged: the report's seal covers it.

`make synth` copies the hart RTL (the non-testbench `.v` files at the root
except `riscv_fv.v`, plus `cache/`) to `build/synth_design/` and runs
`synth/scripts/synth_report.sh` on it, because the flow reads every `.v` file in
the folder it is given. A run takes 10 to 15 minutes and writes
`synth/output/synthesis_report.log`. With less than 4 GB of memory for Docker,
run `PHASE9_JOBS=1 make synth`.

Each run also writes `synth/output/work/tb/sram_decl.vh` and `sram_ports.vh`,
the storage for the new ports; include them in a testbench as
`synth/source/flow/flow_tb.v` does (pass `-I synth/output/work/tb` to iverilog).

## Tools

- **Icarus Verilog** (`iverilog`, `vvp`): required. `brew install icarus-verilog`,
  `apt install iverilog`, or `conda env create -f environment.yaml`.
- **Rule checker** (`ece552`): `pip install ./lint`. Use Python 3.10 to 3.13;
  its `pyslang==9.1.0` dependency has no wheel for 3.14. CI uses 3.12.
- **Formal** (`sby`): the OSS CAD Suite on PATH, as in phase_7.pdf 6.3. CI pins
  the 2026-10-22 release.
- **Docker**: for `make synth` only. The script pulls
  `ghcr.io/fdn1010/comparch-synth:2026.11` (about 200 MB) on its first run;
  Docker needs at least 4 GB of memory (phase_8.pdf 6.1).

A missing rule checker or `sby` shows as SKIP, not FAIL. CI installs all
three, so its run is the full check. CI's `synthesis` job also runs
`make synth` and attaches the report as the `synthesis-output` artifact; it is
non-blocking until the cache storage is on `hart`'s ports.

For the extended arithmetic tests, run `make test` first, then
`vvp -n build/alu_sim +no_dump +m_vectors=1000000`. With a RISC-V-specialized
Berkeley TestFloat build, `python3 tools/bench/testfloat.py /path/to/testfloat_gen`
checks an additional 275,000 divide and square-root vectors.
[TestFloat build instructions](tools/fpu_vectors/README.md)
