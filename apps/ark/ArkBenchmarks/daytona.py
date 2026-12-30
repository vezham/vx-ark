"""Run only on an already-reserved Ark sandbox, using its execution-only token."""
import base64
from contextlib import redirect_stdout
import datetime as dt
import gzip
import json
import os
from pathlib import Path
import re
import time
from urllib import error, parse, request

from run import plan
from apple_suite import check_report
from results import markdown

DRIVER = Path(__file__).resolve().parent
# Keep the Linux runner and the remote process inside the reservation window.
MINUTES = {"qa": 25, "native": 45, "mobile": 60, "full": 270,
           "smoke": 90, "browsing": 90, "core": 120, "offline": 150, "web": 150}


class NoRedirect(request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def available(env, now):
    endpoint = env.get("ARK_DAYTONA_TOOLBOX", "")
    if not (env.get("GITHUB_REPOSITORY") == "vezham/vx-ark" and
            env.get("GITHUB_REF") == "refs/heads/timeline" and env.get("ARK_DAYTONA_EXEC") and
            re.fullmatch(r"https://proxy\.[a-z0-9.-]+\.daytona\.app/toolbox/sbx_[a-zA-Z0-9_-]+", endpoint)):
        return False
    try:
        end = dt.datetime.fromisoformat(env["ARK_DAYTONA_UNTIL"].replace("Z", "+00:00"))
        return end > now + dt.timedelta(minutes=MINUTES[env["VX_SUITE"]] + 5)
    except (KeyError, TypeError, ValueError):
        return False


def call(path, body=None):
    env = os.environ
    req = request.Request(env["ARK_DAYTONA_TOOLBOX"] + "/processes" + path,
                          headers={"Authorization": "Bearer " + env["ARK_DAYTONA_EXEC"],
                                   "Content-Type": "application/json"},
                          data=json.dumps(body).encode() if body else None)
    # Never replay a POST after losing the response.
    for attempt in range(4):
        try:
            with request.build_opener(NoRedirect()).open(req, timeout=30) as response:
                return json.load(response)
        except (error.URLError, TimeoutError, ConnectionError) as exc:
            if body or attempt == 3 or getattr(exc, "code", 500) in (401, 403, 404):
                raise
            time.sleep(2 ** attempt)


def execute(env):
    # Only these non-secret values may be passed to the guest. It fetches public code.
    keys = ("GITHUB_SHA", "VX_SUITE", "VX_BASE_SHA", "VX_VERSION", "VX_PREVIOUS",
            "VX_COLD", "VX_ENFORCE_BUDGETS")
    job = call("", {"kind": "exec", "name": "ark-ci", "timeoutMs": MINUTES[env["VX_SUITE"]] * 60000,
                    "argv": ["/bin/bash", "-lc", (DRIVER / "daytona.sh").read_text()],
                    "env": {key: env.get(key, "") for key in keys}})
    path = "/" + parse.quote(job["id"], safe="")
    cursor = pending = ""
    reports = {}
    while True:
        page = call(path + "/logs?" + parse.urlencode({"cursor": cursor, "encoding": "text"}))
        if page.get("truncatedHead"):
            raise ValueError("Incomplete execution log")
        for frame in page["frames"] or []:
            pending += frame["data"]
            *lines, pending = pending.split("\n")
            for line in lines:
                if line.startswith("ARK_REPORT "):
                    _, name, payload = line.split(" ", 2)
                    if name in reports:
                        raise ValueError("Duplicate report")
                    reports[name] = json.loads(gzip.decompress(base64.b64decode(payload, validate=True)))
                else:
                    print("Mac | " + line[:400], flush=True)
        if page["eof"]:
            status = call(path)
            if status.get("exitCode") == 75:
                return None
            if status.get("exitCode") != 0:
                raise RuntimeError("Daytona build or tests failed: " + str(status.get("reason")))
            return reports
        cursor = page.get("nextCursor") or cursor
        time.sleep(8)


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
        print("Use GitHub Apple silicon. No eligible free reservation, busy Mac or unavailable transport.")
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
