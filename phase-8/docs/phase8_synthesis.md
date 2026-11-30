# Phase 8 synthesis

The starting hart in the team repository at `7a7a3b6` has the same RTL as
extra-credit commit `0ae9575`. It includes the faster integer and FP units,
committed-store forwarding, and load lookahead. The course flow, testbench,
and program files in `synth/` match the Phase 8 distribution at course
commit `928aaf4`.

## Graded measurements

The course image mapped the hart to **82,854 SkyWater 130 nm cells** with
**638,537 µm²** total cell area and **0.210 µW** leakage at the 25 °C,
1.80 V typical corner. Yosys reported zero structural problems and zero
latches. The gate-level retire traces and cycle counts matched RTL on all
three programs. The original and updated RTL also printed identical retire
lines, including load data. [Sealed course report](../submission/synthesis_report.log)

| Program | Instructions | Cycles | IPC | Dynamic power at 50 MHz |
|---|---:|---:|---:|---:|
| program_1 | 7,110 | 7,868 | 0.9037 | 21.487 mW |
| program_2 | 6,964 | 8,000 | 0.8705 | 20.889 mW |
| program_3 | 5,431 | 6,005 | 0.9044 | 21.338 mW |
| Overall | 19,505 | 21,873 | 0.8917 | 21.238 mW |

Overall IPC uses total instructions divided by total cycles. Overall power
is the arithmetic mean of the three activity-based power estimates. The
flow stops before placement and routing. Its 50 MHz clock sets the activity
period for power analysis. The achievable clock frequency, including the
delay through the multiplier and multi-bit-per-cycle divider, remains
unmeasured.

## Register file and cache

Before optimization, Yosys found 32 undriven bits in the integer register
file. The read mux could select every word in `regs[0:31]`, but the write
logic implemented only x1 through x31. The read array now has a constant
zero at index 0 and one clocked register at each remaining index. The
separate floating-point file still implements writable f0.

The course checker also identified six memory declarations in the cache,
including the LRU ages in a branch that is inactive in the graded
direct-mapped configuration. The cache now reads externally stored entries
through wires. Three banks connect through the LSU to the hart. A bank named
`n` reads every entry from `i_sram_n`, with entry zero in the least
significant bits. Its `o_sram_n_we`, `o_sram_n_waddr`, and
`o_sram_n_wdata` outputs describe one write.

| Bank | Entry layout, most significant field first | Entries and address | Graded dimensions |
|---|---|---|---|
| `line` | Valid, dirty, tag, then the block's data bits | Set followed by way in the address. Each set reserves the next power of two way slots. A one-way cache uses only the set, and a one-set cache uses only the way. | 8 × 1,048 bits |
| `repl` | LRU age per way, or PLRU direction bits for one padded binary tree | One entry per set. Direct-mapped configurations disable writes and use a one-bit entry. | 8 × 1 bit |
| `store` | Valid, 24-bit address tag, 32-bit store word | 64 entries indexed by address bits [7:2] XOR [13:8] | 64 × 57 bits |

The line bank keeps data and metadata together because every fill and store
hit writes both. A fill takes priority, installs a clean line, and can write
the old dirty victim back to main memory in that cycle. The CPU accepts a
store hit only when there is no fill. It merges the selected bytes and sets
dirty. Those paths can therefore share a single write port and a single
per-way read of the selected set. Replacement state needs a separate port
because a load hit touches the way without modifying its data. The
forwarding buffer can update on a write-through store miss even when the
line bank is idle.

Both the course model and the team testbenches sample writes 1 ns after the
falling edge and apply them at the next rising edge. Reset clears the
external entries, invalidating old lines and forwarded words together.
The controller keeps its request FIFO and outstanding-response state.

## Storage cost

The following host Yosys 0.68+post counts use hierarchical
`synth -top hart -noabc` at the course parameters on both designs. Module
rows count local primitive cells. The total expands all instances, including
two reservation stations. The course report uses flattened, library-mapped
cells and gives the physical area estimate.

| Module | Cells before | Cells after | Flip-flops before | Flip-flops after |
|---|---:|---:|---:|---:|
| Entire hart hierarchy | 119,932 | 113,635 | 20,734 | 8,702 |
| cache | 40,676 | 34,309 | 12,148 | 116 |
| rf | 12,904 | 12,974 | 2,016 | 2,016 |
| alu | 11,540 | 11,540 | 370 | 370 |
| lsu | 8,951 | 8,951 | 1,189 | 1,189 |
| hart, local logic | 8,673 | 8,673 | 2,029 | 2,029 |
| fpu_fma | 7,151 | 7,151 | 0 | 0 |
| reservation_station, per instance | 2,980 | 2,980 | 716 | 716 |
| fpu | 2,003 | 2,003 | 0 | 0 |
| rat | 1,870 | 1,870 | 252 | 252 |
| fpu_divsqrt | 1,844 | 1,844 | 117 | 117 |
| fpu_cvt | 1,269 | 1,269 | 0 | 0 |
| rs | 993 | 993 | 304 | 304 |
| fpu_round | 540 | 540 | 0 | 0 |
| fp_exec | 457 | 457 | 374 | 374 |
| cdb_arb | 439 | 439 | 0 | 0 |
| decoder | 347 | 347 | 0 | 0 |
| imm | 234 | 234 | 0 | 0 |
| fcsr | 197 | 197 | 8 | 8 |
| fp_rs | 39 | 39 | 4 | 4 |

The move removes 12,032 flip-flops, accounted for by 8,384 line
bits and 3,648 forwarding-buffer bits. Direct mapping requires no
replacement state. A real SRAM uses dedicated memory bit cells and shared
peripheral circuits. In this model, the read multiplexers, tag comparisons,
byte merge, and control still contribute to the synthesized area and power.
The external memory itself is excluded from both estimates.

## Effect of cache capacity

An RTL run of the original extra-credit hart held the programs, 128-byte
blocks, direct mapping, disabled prefetch, and three-cycle main memory
constant. The table counts actual line read requests at the memory port.
The 1 KB cache holds eight lines. More lines compete for the same slot,
which increases refetches and leaves loads waiting for memory.

| Program | 16 KB reads | 1 KB reads | 16 KB cycles | 1 KB cycles before and after the storage move |
|---|---:|---:|---:|---:|
| program_1 | 42 | 600 | 7,265 | 7,868 |
| program_2 | 37 | 500 | 7,276 | 8,000 |
| program_3 | 39 | 516 | 5,557 | 6,005 |

## Fault injection

A four-way 1 KB LRU instance ran the cache harness with 16-byte lines,
four-cycle memory, and 200 randomized stress accesses after the directed
tests. Each mutation was applied separately to a scratch copy.

| Change | Failing checks |
|---|---:|
| Unmodified design | 0 of 1,157 |
| Clear dirty on a store hit | 72 |
| Delay line write data by one clock | 283 |
| Invert the way bits in the line write address | 233 |

## Regression coverage

The 14 extra-credit workloads ran at four cache settings and memory
latencies of 1, 4, and 10 cycles. All 168 cases matched every retirement
field from the frozen Phase 7 and extra-credit designs. Each case also
matched the extra-credit cycle count. The standalone cache harness passed
59,373 checks across 20 configurations, including fully associative and
three-way caches. The formal checks for the RAT and common data bus
arbiter passed to depth 16.

The team testbench stores the flat SRAM bus as a packed vector. Updating
one entry this way avoids rebuilding a wide bus from individual wires in
Icarus. A comparison against the unpacked storage model matched the entire
memory after each of 10,000 rising edges, including resets, unknown write
enables, and write inputs that changed after the sampling point.
