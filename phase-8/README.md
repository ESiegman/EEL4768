# EEL4768---Phase-8
[![CI](https://github.com/ESiegman/EEL4768---Phase-8/actions/workflows/ci.yml/badge.svg)](https://github.com/ESiegman/EEL4768---Phase-8/actions/workflows/ci.yml)

An out-of-order (Tomasulo-style) RV32I hart with the M and F extensions.
Phase 8 ([documentation/phase_8.pdf](documentation/phase_8.pdf)) synthesizes it
with the course's Yosys/OpenROAD flow on the SkyWater 130 nm library. The
design starts from the extra-credit repo
([EEL4768---Extra-Credit](https://github.com/ESiegman/EEL4768---Extra-Credit))
at commit `1410d4f`. The RTL also matches the later README-only commit
`0ae9575`. Phase 8 has two parts:

1. Make the design synthesizable (phase_8.pdf 4.1).
2. Move the cache's storage arrays out of `cache` onto `i_sram_<name>` /
   `o_sram_<name>_{we,waddr,wdata}` ports of `hart` (phase_8.pdf 4.2 to 4.4).

Nothing else changes, so everything in
[documentation/phase_7.pdf](documentation/phase_7.pdf) still applies, and the
LSU interface is described in [docs/lsu_interface.md](docs/lsu_interface.md).
The [Webcourses submission ZIP](submission/phase8_submission.zip) contains
only the [sealed synthesis report](submission/synthesis_report.log). The
[synthesis notes](docs/phase8_synthesis.md) explain the storage interface,
cycle comparisons, and area and power measurements.

`make test` runs every testbench, the `ece552` rule checker and the formal
check, and writes a summary to `results/local.txt`. Logs go to `build/`.
`make help` lists the other targets.

## Reproduce

`synth/` is the course's `phase_8/` folder: the script, the flow, the three
benchmark programs and their traces, and the course README describing each
step. Keep the supplied flow and programs unchanged.

```sh
make synth-dir        # export just the design to build/synth_design/
make synth-preflight  # course storage and RTL checks, then host Yosys structural checks
make synth            # run the official course image and write synth/output/synthesis_report.log
```

Both check targets refresh the export. Preflight needs Python, Yosys and
Icarus. The official run needs Docker and may take longer on slower hosts.
Use `PHASE9_JOBS=1 make synth` to serialize the gate simulations when memory
is limited. To package a fresh run for Webcourses, run `make submission`.

Each run also writes `synth/output/work/tb/sram_decl.vh` and `sram_ports.vh`,
the storage for the new ports; include them in a testbench as
`synth/source/flow/flow_tb.v` does (pass `-I synth/output/work/tb` to iverilog).
The team benches use `sram_model.vh` for the same timing at each cache size.

The extended regression uses the workloads and frozen reference designs in
the team's extra-credit checkout. With that repo at `0ae9575` in
`../EEL4768---Extra-Credit`, run `make bench` for two cache/latency
combinations or `make bench-full` for all twelve. Each case compares every
retire field against both the Phase 7 and extra-credit designs and checks
cycle counts against extra credit. `make speedup` prints the three graded
workloads' IPC gains over Phase 7. For a different checkout location use
`python3 tools/bench/storage.py --extra-credit /path/to/checkout --full`.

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
three, so its run is the full check. CI also runs the required `synthesis`
job and attaches the sealed report as the `synthesis-output` artifact.

For the extended arithmetic tests, run `make test` first, then
`vvp -n build/alu_sim +no_dump +m_vectors=1000000`. With a RISC-V-specialized
Berkeley TestFloat build, `python3 tools/bench/testfloat.py /path/to/testfloat_gen`
checks an additional 275,000 divide and square-root vectors.
[TestFloat build instructions](tools/fpu_vectors/README.md)
