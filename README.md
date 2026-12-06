# EEL4768 RISC-V core

An out-of-order RV32IMF processor written in Verilog for EEL4768 (Computer Architecture), synthesized on the SkyWater 130 nm process.

The current design is in `phase-8/`. The other folders hold earlier versions of the same core, kept with their commit history.

## The core

It runs RV32I with the M and F extensions. Each cycle it fetches, decodes, renames and issues one instruction in program order. The instruction then waits in one of three places until its operands are ready:

- a 4-entry integer reservation station in front of the ALU, which also does branches, multiply and divide
- a 4-entry floating-point station that feeds two FPU lanes
- an 8-entry load/store queue, which keeps memory operations in order

Results go out on a single common data bus, oldest first. Instructions commit in order from an 8-entry reorder buffer, and that is the only point where registers, `fcsr` or memory change.

The adder and shifters in the ALU are built from gates. Multiply goes through a two-cycle adder tree. Divide is radix-4 and skips leading zero digits, so it takes between 1 and 17 cycles. The FPU has a fused multiply-add, divide, square root, conversions and a shared rounder, and it supports all five IEEE-754 rounding modes.

The cache is a single parameterized module used for both instructions and data. It can be direct-mapped, set-associative or fully associative, with LRU or pseudo-LRU replacement and optional prefetch. It is write-back, and store misses don't allocate a line; instead, a 64-entry buffer keeps recently stored words so a later load of the same word doesn't go to memory. The storage arrays live outside the core on SRAM ports.

Branches aren't predicted, so fetch waits until a branch resolves. There is no trap handler. An illegal or misaligned instruction retires with a trap flag and writes nothing, and `ebreak` halts.

## Synthesis

The course's Yosys and OpenROAD flow was run with a 1 KB direct-mapped cache, at the typical corner (25 °C, 1.80 V):

| | |
|---|---:|
| Standard cells | 82,854 |
| Cell area | 638,537 µm² |
| Leakage power | 0.21 µW |
| Dynamic power, 50 MHz activity | 21.2 mW |
| IPC on the three test programs | 0.89 |

Area and power don't include the cache SRAM. Gate-level simulation matches the RTL retire trace on all three programs. The flow stops before placement and routing, so the maximum clock frequency hasn't been measured. [phase-8/docs/phase8_synthesis.md](phase-8/docs/phase8_synthesis.md) has the full numbers.

## Testing

Every module has its own testbench. The whole core is checked against frozen copies of earlier versions: 14 programs at four cache configurations and three memory latencies, comparing every field of every retired instruction. The arithmetic units were run against a million random multiply/divide operations and Berkeley TestFloat vectors for FP divide and square root. Formal checks cover the rename table and the bus arbiter, with 32 assertions that hold to depth 16 under bounded model checking.

## Running it

You need Icarus Verilog. The formal checks need `sby` from the OSS CAD Suite, and synthesis needs Docker.

```sh
cd phase-8
make test    # all testbenches, summary in results/local.txt
make fv      # formal checks
make synth   # synthesis, report in synth/output/synthesis_report.log
```

`make test` also runs the course's Verilog rule checker if it's installed (`pip install ./lint`, Python 3.10 to 3.13). To run the full comparison against the earlier version of the core:

```sh
python3 tools/bench/storage.py --extra-credit ../extra-credit --full
```

`make help` lists the other targets.
