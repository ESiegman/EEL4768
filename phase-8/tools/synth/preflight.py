"""Run the course storage and RTL checks plus the structural part of synthesis."""
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "synth/source/flow"))
import run_flow as flow


def main():
    design = ROOT / "build/synth_design"
    files = flow.collect_design(design)
    # Keep the log and retire traces available for debugging, even on failure.
    work = Path(tempfile.mkdtemp(dir=ROOT / "build", prefix="preflight-"))
    print(f"Preflight logs: {work}", flush=True)
    arrays = flow.check_step(files, design, work)
    for name, array in arrays.items():
        print(f"{name}: {array['entries']} x {array['width']} bits", flush=True)
    flow.rtl_step(files, work)
    params = " ".join(f"-chparam {k} {v}" for k, v in flow.HART_PARAMS.items())
    script = work / "check.ys"
    script.write_text("".join(f'read_verilog -defer "{f}"\n' for f in files)
                      + f"hierarchy -check -top hart {params}\n"
                      + "proc\nflatten\ncheck -assert\nselect -assert-none t:$dlatch\n")
    subprocess.run(["yosys", "-Q", "-q", "-l", work / "structural.log", script], check=True)
    print("Structural check passed, no latches.")


if __name__ == "__main__":
    try:
        main()
    except flow.FlowError as error:
        sys.exit(str(error))
