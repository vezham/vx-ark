"""Run only on an already-reserved Ark sandbox, using its execution-only token."""
from contextlib import redirect_stdout
import datetime as dt
import json
import os
from pathlib import Path
from urllib import error

from run import plan
import apple_suite
from apple_suite import check_report
from results import markdown

DRIVER = Path(__file__).resolve().parent
# Keep the Linux runner and the remote process inside the reservation window.
MINUTES = {"qa": 25, "native": 45, "mobile": 60, "full": 270,
           "smoke": 90, "browsing": 90, "core": 120, "offline": 150, "web": 150}


# The app owns the reservation budget and allowed repository. The shared release
# handles transport, retries for reads and report decoding.
def available(env, now):
    return apple_suite.daytona_available(env, now, repository="vezham/vx-ark",
                                         ref="refs/heads/timeline", prefix="ARK", minutes=MINUTES)


def call(path, body=None):
    return apple_suite.daytona_call(os.environ, path, body, prefix="ARK")


def execute(env):
    return apple_suite.daytona_execute(env, call, name="ark-ci", script=(DRIVER / "daytona.sh").read_text(),
                                       minutes=MINUTES, marker="ARK_REPORT")


def validate(reports, env):
    suite = env["VX_SUITE"]
    expected = {"full": {"offline", "web", "mobile"}, "qa": set(), "native": set()}.get(suite, {suite})
    if reports.keys() != expected:
        raise ValueError(f"Expected reports for {expected}, got {list(reports)}")
    for name, report in reports.items():
        cases = {"iOS", "iPadOS"} if name == "mobile" else {case[0] for case in plan(name)}
        if set(report["cases"]) != cases:
            raise ValueError(f"Missing or unexpected cases for {name}")
        check_report(report, suite=name, count=len(cases), version=env["VX_VERSION"],
                     sha=env["GITHUB_SHA"], baseline=env["VX_PREVIOUS"], baseline_sha=env["VX_BASE_SHA"])


def main():
    env = os.environ
    reports = None
    if available(env, dt.datetime.now(dt.timezone.utc)):
        try:
            reports = execute(env)
        except (error.URLError, TimeoutError, ConnectionError) as exc:
            if getattr(exc, "code", None) in (400, 422):
                raise
            print("Daytona transport unavailable:", getattr(exc, "code", type(exc).__name__))
    if reports is None:
        print("Use a GitHub-hosted Mac. No eligible free reservation, busy Mac or unavailable transport.")
        provider = "github"
    else:
        validate(reports, env)
        provider = "daytona"
        for name, report in reports.items():
            output = Path(env["RUNNER_TEMP"]) / ("ark-" + name + ".json")
            output.write_text(json.dumps(report, indent=2, allow_nan=False))
            with open(env["GITHUB_STEP_SUMMARY"], "a") as summary, redirect_stdout(summary):
                markdown(report)
    with open(env["GITHUB_OUTPUT"], "a") as output:
        print("provider=" + provider, file=output)
    with open(env["GITHUB_STEP_SUMMARY"], "a") as summary:
        print(f"Ark · {env['VX_SUITE']} · {provider}", file=summary)


if __name__ == "__main__":
    main()
