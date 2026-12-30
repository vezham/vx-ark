"""Bootstrap VxBenchmark in reusable jobs that start without submodules."""
from pathlib import Path
import runpy
import subprocess


def run_tool(name):
    root = Path(__file__).resolve().parents[4]
    shared = "vendor/vx-apple-pkgs"
    tool = root / shared / "packages-apple/vx-benchmark/tools" / name
    if not tool.is_file():
        subprocess.run(["git", "submodule", "update", "--init", "--", shared], cwd=root, check=True)
    runpy.run_path(str(tool), run_name="__main__")
