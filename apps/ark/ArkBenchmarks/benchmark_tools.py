"""Local and Daytona entry point for the shared Apple benchmark driver."""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from apple_tools import tools as resolve


def tools():
    return resolve("benchmark")


if __name__ == "__main__":
    print(tools())
