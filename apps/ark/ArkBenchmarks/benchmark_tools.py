"""Resolve the same verified helpers locally, in Daytona and on GitHub."""
from hashlib import sha256
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

INSTALLER = "a683c2f1fe7134a5f1d41288829a1836bc228773"
DIGEST = "c4735c1abe8754b931180f402e39d038c1880610a1e368f2cfa62b1d75b52f39"
LOCK = Path(__file__).with_name("tools.lock.json")


def tools():
    if os.getenv("VX_TOOLS"):
        return Path(os.environ["VX_TOOLS"])
    cache = Path(os.getenv("VX_BENCHMARK_CACHE") or Path.home() / ".cache/vezham/apple-benchmarks")
    cache.mkdir(parents=True, exist_ok=True, mode=0o700)
    installer = cache / f"install-{INSTALLER}.py"
    if not installer.is_file() or sha256(installer.read_bytes()).hexdigest() != DIGEST:
        url = (f"https://raw.githubusercontent.com/vezham/vx-deployer/{INSTALLER}/"
               ".github/actions/apps-apple/setup-benchmark-tools/install.py")
        with TemporaryDirectory(dir=cache) as directory:
            staged = Path(directory) / "install.py"
            subprocess.run(["curl", "-fsSL", "--proto", "=https", "--retry", "3",
                            "--connect-timeout", "15", "--max-time", "90",
                            "--output", str(staged), url], check=True)
            if sha256(staged.read_bytes()).hexdigest() != DIGEST:
                raise ValueError("Benchmark installer checksum mismatch")
            staged.replace(installer)
    return Path(subprocess.check_output(
        [sys.executable, "-I", "-B", str(installer), str(LOCK)], text=True
    ).strip())


if __name__ == "__main__":
    print(tools())
