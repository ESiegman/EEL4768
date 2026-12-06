"""Compare Phase 8 to both team references using the extra-credit retire bench."""
import argparse
import filecmp
import re
import subprocess
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CONFIGS = ("graded", "default", "small", "large")


def compile_bench(source, bench, sim, config, latency):
    rtl = sorted(p for p in source.glob("*.v") if not p.name.endswith("_tb.v"))
    subprocess.run([
        "iverilog", "-g2005", "-s", "bench_tb", "-I", ROOT,
        *(["-DLEGACY_CACHE_STORAGE"] if source != ROOT else []),
        f"-DBENCH_CONFIG=`HART_CFG_{config.upper()}", f"-Pbench_tb.LATENCY={latency}",
        '-Pbench_tb.PROGRAM="program.hex"', "-o", sim, bench,
        *rtl, *sorted((source / "cache").glob("*.v")),
    ], check=True, cwd=sim.parent)


def run_case(directory, program, sims):
    directory.mkdir()
    (directory / "program.hex").symlink_to(program)
    counts = []
    for sim in sims:
        run = subprocess.run(["vvp", "-n", sim, f"+trace={sim.name}.trace"], cwd=directory,
                             capture_output=True, text=True)
        result = re.search(r"^MEASURE (\d+) (\d+)$", run.stdout, re.M)
        if run.returncode or not result:
            raise RuntimeError(f"{directory.name} {sim.name}\n{run.stdout}\n{run.stderr}")
        counts.append(tuple(map(int, result.groups())))
    for reference in ("phase7", "before"):
        if not filecmp.cmp(directory / f"{reference}.trace", directory / "after.trace", shallow=False):
            raise RuntimeError(f"{directory.name}: retirement differs from {reference}")
    if counts[1] != counts[2]:
        raise RuntimeError(f"{directory.name}: retired instructions/cycles changed: {counts}")
    (instructions, cycles7), _, (_, cycles8) = counts
    return f"{instructions},{cycles7},{cycles8},{(cycles7 / cycles8 - 1) * 100:.2f}"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--extra-credit", type=Path, default=ROOT.parent / "EEL4768---Extra-Credit")
    parser.add_argument("--jobs", type=int, default=4)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--full", action="store_true")
    mode.add_argument("--speedup", action="store_true")
    args = parser.parse_args()
    extra = args.extra_credit.resolve()
    bench = extra / "tools/bench/bench_tb.v"
    if not bench.is_file():
        parser.error(f"missing {bench}; use the extra-credit checkout at 0ae9575")
    programs = [extra / f"traces/{p}_program.hex" for p in ("no_hazard", "hazard", "random")]
    if not args.speedup:
        programs.extend(sorted((extra / "traces/bench").glob("*.hex")))
        if len(programs) != 14:
            parser.error("expected the 14 extra-credit benchmark programs")
    settings = [(c, l) for c in CONFIGS for l in (1, 4, 10)] if args.full else [("graded", 4)]
    if not args.speedup and not args.full:
        settings.append(("default", 1))
    print("cache,latency,program,retired,phase7_cycles,phase8_cycles,ipc_gain_percent", flush=True)
    for config, latency in settings:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            sims = [root / name for name in ("phase7", "before", "after")]
            for source, sim in zip((extra / "baseline/phase7", extra, ROOT), sims):
                compile_bench(source, bench, sim, config, latency)
            # Each worker has its own program image and retirement traces.
            def compare(program):
                with tempfile.TemporaryDirectory(dir=root, prefix=program.stem) as case:
                    return run_case(Path(case) / program.stem, program, sims)

            with ThreadPoolExecutor(max_workers=args.jobs) as pool:
                for program, row in zip(programs, pool.map(compare, programs)):
                    print(f"{config},{latency},{program.stem},{row}", flush=True)


if __name__ == "__main__":
    main()
