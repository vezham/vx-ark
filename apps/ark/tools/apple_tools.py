"""Resolve the same verified helpers locally, in Daytona and on GitHub."""
from hashlib import sha256
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

INSTALLER = "82c34dce64291710dc81b776dbfbae71a510ef64"
DIGEST = "919938dcbd8e8a72d8841fb4bddd9c954def0c09552404db4f7fa51c4f7599db"
APP = Path(__file__).resolve().parents[1]
LOCKS = {
    "benchmark": APP / "ArkBenchmarks/tools.lock.json",
    "distribution": APP / "tools/distribution.lock.json",
}


def tools(kind):
    lock = LOCKS[kind]
    override = "VX_TOOLS" if kind == "benchmark" else "VX_DISTRIBUTION_TOOLS"
    if os.getenv(override):
        return Path(os.environ[override])
    cache = Path(os.getenv(f"VX_{kind.upper()}_CACHE") or Path.home() / f".cache/vezham/apple-{kind}s")
    cache.mkdir(parents=True, exist_ok=True, mode=0o700)
    installer = cache / f"install-{INSTALLER}.py"
    if installer.is_symlink() or not installer.is_file() or sha256(installer.read_bytes()).hexdigest() != DIGEST:
        url = (f"https://raw.githubusercontent.com/vezham/vx-deployer/{INSTALLER}/"
               ".github/actions/apps-apple/setup-benchmark-tools/install.py")
        with TemporaryDirectory(dir=cache) as directory:
            staged = Path(directory) / "install.py"
            subprocess.run(["curl", "-fsSL", "--proto", "=https", "--retry", "3",
                            "--connect-timeout", "15", "--max-time", "90",
                            "--output", str(staged), url], check=True)
            if sha256(staged.read_bytes()).hexdigest() != DIGEST:
                raise ValueError(f"{kind.capitalize()} installer checksum mismatch")
            staged.replace(installer)
    return Path(subprocess.check_output(
        [sys.executable, "-I", "-B", str(installer), str(lock), kind], text=True
    ).strip())


if __name__ == "__main__":
    print(tools(sys.argv[1]))
