"""Plan trusted Apple benchmark jobs and check paired reports before release."""
import argparse
import json
import os
from pathlib import Path
import re


def plan(config, suite, version, expected="", *, scheduled=False, intel=True):
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version) or (expected and version != expected):
        raise ValueError("Candidate version does not match the requested release")
    if (expected or scheduled) and suite != "full":
        raise ValueError("Scheduled and versioned runs require the full suite")
    names = config["full"] if suite == "full" else [suite]
    if not isinstance(names, list) or not names or len(set(names)) != len(names):
        raise ValueError("Expected a nonempty list of distinct benchmark suites")
    jobs = []
    for name in names:
        if not re.fullmatch(r"[a-z][a-z0-9-]*", name) or name not in config["suites"]:
            raise ValueError(f"Unknown benchmark suite {name}")
        job = config["suites"][name]
        runner = job["runner"]
        if suite != "full" and not intel:
            runner = job.get("alternate", runner)
        if not re.fullmatch(r"(?:macos|xcode)-[0-9]+(?:-intel)?", runner):
            raise ValueError("Expected a standard hosted Apple runner")
        count = job["cases"]
        timeout = job.get("minutes", 120)
        if type(count) is not int or count < 1 or type(timeout) is not int or not 1 <= timeout <= 360:
            raise ValueError("Invalid case count or timeout")
        jobs.append(dict(suite=name, runner=runner, cases=count, minutes=timeout))
    return {"include": jobs}


def check_report(report, *, suite, count, version, sha, baseline, baseline_sha):
    required = dict(suite=suite, version=version, candidate_sha=sha,
                    baseline_version=baseline, baseline_sha=baseline_sha)
    for field, value in required.items():
        if not value or report.get(field) != value:
            raise ValueError(f"Benchmark report mismatch for {field}")
    if report["complete"] is not True or report["failures"] != {} or report["regressions"] != []:
        raise ValueError("Incomplete or failed benchmark report")
    cases, comparisons = report["cases"], report["comparisons"]
    if count < 1 or len(cases) != count or cases.keys() != comparisons.keys():
        raise ValueError("Missing cases or baseline comparisons")
    for name, comparison in comparisons.items():
        if comparison["confirmed"] != [] or not comparison["pairs"]:
            raise ValueError(f"Missing or regressed comparison for {name}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("operation", choices=["plan", "check"])
    env = os.environ
    if parser.parse_args().operation == "check":
        check_report(json.loads(Path(env["VX_REPORT"]).read_text()), suite=env["VX_SUITE"],
                     count=int(env["VX_CASES"]), version=env["VX_VERSION"], sha=env["GITHUB_SHA"],
                     baseline=env["VX_PREVIOUS"], baseline_sha=env["VX_BASE_SHA"])
        return
    config = json.loads((Path(env["VX_DRIVER"]) / "benchmark.json").read_text())
    settings = Path(config["version_file"]).read_text()
    versions = re.findall(r"(?m)^[ \t]*MARKETING_VERSION[ \t]*=[ \t]*([\d.]+)[ \t]*$", settings)
    if len(versions) != 1:
        raise ValueError("Expected one MARKETING_VERSION in the generated xcconfig")
    matrix = plan(config, env["VX_SUITE"], versions[0], env["VX_EXPECTED"],
                  scheduled=env["GITHUB_EVENT_NAME"] == "schedule", intel=env["VX_INTEL"] == "true")
    print(json.dumps(matrix))
    with open(env["GITHUB_OUTPUT"], "a") as output:
        print("matrix=" + json.dumps(matrix), file=output)
        print("version=" + versions[0], file=output)


if __name__ == "__main__":
    main()
