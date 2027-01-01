import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

from benchmark_tools import tools as resolve_tools
from run import LAYOUTS, WEB, check_case, collect, compare, main, plan, summarize, validate
from results import rows


class ToolTests(unittest.TestCase):
    def test_legacy_package_export_uses_recorded_revision_only(self):
        script = Path(__file__).resolve().parents[1] / "tools/export-legacy-packages.sh"
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            spec = root / "apps/ark/project.yml"
            spec.parent.mkdir(parents=True)
            spec.write_text("url: https://github.com/vezham/vx-apple-pkgs.git\n")
            subprocess.run(["bash", script, root, "HEAD", root], check=True)
            self.assertFalse((root / "vendor").exists())

            def git(cwd, *args):
                return subprocess.check_output(["git", *args], cwd=cwd, text=True).strip()

            git(root, "init", "-q")
            shared = "vendor/vx-apple-pkgs"
            spec.write_text(f"path: ../../{shared}/packages-apple/vx-ui\n")
            cache = root / "packages"
            objects = root / ".git/modules" / shared
            objects.parent.mkdir(parents=True)
            git(root, "init", "-q", "--separate-git-dir", str(objects), str(cache))
            manifest = Path("packages-apple/vx-ui/Package.swift")
            (cache / manifest).parent.mkdir(parents=True)
            for version in ("pinned", "newer"):
                (cache / manifest).write_text(version)
                git(cache, "add", str(manifest))
                git(cache, "-c", "user.name=Test", "-c", "user.email=test@example.org",
                    "commit", "-qm", version, "--no-gpg-sign")
                if version == "pinned":
                    git(root, "update-index", "--add", "--cacheinfo", "160000", git(cache, "rev-parse", "HEAD"), shared)
            subprocess.run(["bash", script, root, git(root, "write-tree"), root], check=True)
            self.assertEqual((root / shared / manifest).read_text(), "pinned")
            self.assertFalse((root / shared / ".git").exists())

    def test_distribution_uses_its_own_lock_and_cache(self):
        from apple_tools import tools, LOCKS
        self.assertEqual(LOCKS["distribution"].name, "distribution.lock.json")
        with tempfile.TemporaryDirectory() as cache, patch.dict(os.environ, VX_TOOLS="/benchmark",
                VX_DISTRIBUTION_TOOLS="", VX_DISTRIBUTION_CACHE=cache):
            with patch("subprocess.run") as download, patch("subprocess.check_output") as execute:
                download.side_effect = lambda cmd, check: Path(cmd[-2]).write_text("changed")
                with self.assertRaisesRegex(ValueError, "Distribution installer checksum"):
                    tools("distribution")
                execute.assert_not_called()

    def test_ci_reuses_the_prepared_directory(self):
        with patch.dict(os.environ, VX_TOOLS="/verified/tools"), patch("subprocess.run") as run:
            self.assertEqual(resolve_tools(), Path("/verified/tools"))
            run.assert_not_called()

    def test_rejects_unverified_installer_before_execution(self):
        def download(command, check):
            Path(command[-2]).write_text("unexpected installer")

        with tempfile.TemporaryDirectory() as cache, patch.dict(os.environ, VX_TOOLS="", VX_BENCHMARK_CACHE=cache):
            with patch("subprocess.run", side_effect=download), patch("subprocess.check_output") as execute:
                with self.assertRaisesRegex(ValueError, "installer checksum"):
                    resolve_tools()
                execute.assert_not_called()
            self.assertEqual(list(Path(cache).iterdir()), [])


class BuildTests(unittest.TestCase):
    def test_ci_measure_arguments_with_and_without_budget_enforcement(self):
        with tempfile.TemporaryDirectory() as tools:
            stub = Path(tools) / "python3"
            stub.write_text('#!/bin/sh\nprintf "%s\\n" "$@"\n')
            stub.chmod(0o700)
            env = dict(PATH=f"{tools}:/usr/bin:/bin", VX_DRIVER="driver", VX_SUITE="offline",
                       VX_VERSION="1.1.1", VX_BASE_APP="Previous Ark.app", VX_PREVIOUS="1.1.0",
                       VX_BASE_SHA="abc", VX_REPORT="test report.json")
            for enforce in ("false", "true"):
                with self.subTest(enforce=enforce):
                    args = subprocess.check_output(
                        ["/bin/bash", Path(__file__).with_name("ci.sh"), "measure"],
                        env=dict(env, VX_ENFORCE_BUDGETS=enforce), text=True
                    ).splitlines()
                    self.assertEqual(args, [
                        "-B", "driver/run.py", "--suite", "offline", "--expected-version", "1.1.1",
                        "--baseline-app", "Previous Ark.app", "--baseline-version", "1.1.0",
                        "--baseline-sha", "abc", "--output", "test report.json",
                    ] + (["--enforce-budgets"] if enforce == "true" else []))

    def test_runtime_is_disabled_only_for_ad_hoc_benchmark_builds(self):
        with tempfile.TemporaryDirectory() as tools:
            stub = Path(tools) / "xcodebuild"
            stub.write_text('#!/bin/sh\nprintf "%s\\n" "$@"\n')
            stub.chmod(0o700)
            for identity in (None, "-", "Developer ID Application: Test"):
                with self.subTest(identity=identity):
                    env = {"PATH": f"{tools}:/usr/bin:/bin"}
                    if identity is not None:
                        env["SIGNING_IDENTITY"] = identity
                    args = subprocess.check_output(
                        ["bash", Path(__file__).with_name("build.sh")], env=env, text=True
                    ).splitlines()
                    self.assertIn("PRODUCT_BUNDLE_IDENTIFIER=app.vezham.ark.layoutbench", args)
                    self.assertIn(f"CODE_SIGN_IDENTITY={identity or '-'}", args)
                    runtime = "NO" if identity in (None, "-") else "YES"
                    self.assertIn(f"ENABLE_HARDENED_RUNTIME={runtime}", args)


class ReportTests(unittest.TestCase):
    def test_matrix(self):
        self.assertEqual([item[1] for item in plan("smoke")], LAYOUTS)
        full = list(plan("full"))
        self.assertEqual(len(full), len(set(case[0] for case in full)))
        for size in (500, 1000):
            self.assertEqual([case[1] for case in full if case[2] == size and not case[4]], LAYOUTS)
        self.assertEqual([case[5] for case in full if case[5]], ["media", *WEB])
        self.assertFalse(any(case[5] in WEB for case in plan("core")))
        self.assertEqual([case[3] for case in plan("browsing")], [10, 50, 100, 200])

    def test_hosted_jobs_cover_full_suite_once(self):
        offline = list(plan("offline"))
        self.assertEqual(offline, [*plan("core"), *plan("browsing")])
        self.assertFalse(any(case[5] in WEB for case in offline))
        self.assertCountEqual([*offline, *plan("web")], plan("full"))

    def test_budget_confirmation(self):
        def execute(ms):
            return dict(summary=dict(switch=summarize([ms])))
        runs = iter([251, 248, 264, 252])
        def measured():
            return execute(next(runs))
        self.assertNotIn("repeated", check_case("100000-left-hover", measured, True))
        self.assertEqual(check_case("100000-left-hover", measured, True)["repeated"], ["switch"])
        self.assertNotIn("confirmation", check_case("200000-left-hover", lambda: execute(400), True))
        self.assertNotIn("confirmation", check_case("200000-left-hover", lambda: execute(401), False))

    def test_statistics(self):
        self.assertEqual(summarize([2, 4, 1, 3]), {"median": 2.5, "n": 4, "maximum": 4})
        self.assertEqual(summarize(list(range(1, 101)))["p95"], 95)
        for values in ([], [-1], [float("nan")], [float("inf")], [True]):
            with self.assertRaises(ValueError):
                summarize(values)

    def test_web_retry_only_before_start(self):
        startup = RuntimeError(f"app exit 1\n[layout] could not start {WEB[1]}")
        run = Mock(side_effect=[startup, {"summary": {}}])
        self.assertTrue(check_case(WEB[1], run, False)["startup_retry"])
        for case, failure in [(WEB[1], RuntimeError("invalid score")), ("tour", startup)]:
            run = Mock(side_effect=failure)
            with self.assertRaises(RuntimeError):
                check_case(case, run, False)
            run.assert_called_once()
        run = Mock(side_effect=startup)
        with self.assertRaises(RuntimeError):
            check_case(WEB[1], run, False)
        self.assertEqual(run.call_count, 2)

    def test_only_retry_missing_sidebar_if_window_was_inactive(self):
        def missing(focus):
            return RuntimeError(f"[layout] pointer target (1, 2) key {focus} active {focus} visible true\n"
                                "[layout] missing sidebar")
        run = Mock(side_effect=[missing("false"), {"summary": {}}])
        self.assertIn("inactive window", check_case("tour", run, False)["startup_retry"])
        run = Mock(side_effect=missing("true"))
        with self.assertRaises(RuntimeError):
            check_case("tour", run, False)
        run.assert_called_once()

    def test_unknown_case_is_fatal_before_launch(self):
        with patch.object(sys, "argv", ["run.py", "--suite", "smoke", "--case", "tour"]), \
                patch("sys.stderr"), self.assertRaises(SystemExit) as error:
            main()
        self.assertEqual(error.exception.code, 2)

    def test_baseline_requires_matching_workload(self):
        def report(score, ms):
            return dict(machine="M2", cycles=3, suite="full", schema=1,
                        cases={"test": dict(summary=dict(score=summarize([score]), switch=summarize([ms])))})
        metrics = {"switch": "lower", "score": "higher"}
        baseline = report(100, 100)
        self.assertEqual(compare(report(90, 110), baseline, metrics, .1), [])
        self.assertEqual(len(compare(report(89, 111), baseline, metrics, .1)), 2)
        for field in ("machine", "cycles", "suite", "schema", "cases", "failures"):
            with self.assertRaises(ValueError):
                compare(dict(baseline, **{field: {1: "different"}}), baseline, metrics, .1)

    def test_missing_sample_is_fatal(self):
        layout = "top-hover"
        data = dict(name=layout, events=["[layout] PASS test"], samples=dict(launch_ms=[1], peak_rss_mib=[2], cpu_s=[3], same=[1]*6))
        with self.assertRaisesRegex(ValueError, "cross"):
            validate(data, layout, 3, False, None, 10)
        data["samples"]["score"] = [0]
        with self.assertRaisesRegex(ValueError, "Invalid web score"):
            validate(data, layout, 3, False, WEB[0], 10)

    def test_motionmark_requires_separate_refresh_rate(self):
        samples = dict(launch_ms=[1], peak_rss_mib=[2], cpu_s=[3], score=[1000.5])
        data = dict(name="left-hover", events=["[layout] PASS MotionMark1.3.2 1000.5"], samples=samples)
        def check():
            validate(data, "left-hover", 3, False, "MotionMark1.3.2", 10)
        with self.assertRaisesRegex(ValueError, "fps"):
            check()
        samples["fps"] = [0]
        with self.assertRaisesRegex(ValueError, "refresh rate"):
            check()
        samples["fps"] = [60]
        check()
        self.assertEqual(data["summary"]["score"]["median"], 1000.5)
        self.assertEqual(data["summary"]["fps"]["median"], 60)

    def test_rejects_installed_app_or_incorrect_version(self):
        import plistlib
        with tempfile.TemporaryDirectory() as root, patch("subprocess.run") as signing:
            info = Path(root) / "Contents/Info.plist"
            info.parent.mkdir()
            for bundle in ("app.vezham.ark", "app.vezham.ark.layoutbench"):
                info.write_bytes(plistlib.dumps({"CFBundleIdentifier": bundle, "CFBundleShortVersionString": "1.0"}))
                with patch.object(sys, "argv", ["run.py", "--app", root, "--expected-version", "2.0"]), \
                        patch("sys.stderr"), self.assertRaises(SystemExit) as error:
                    main()
                self.assertEqual(error.exception.code, 2)
            signing.assert_not_called()

    def test_csv_keeps_app_rss_separate_from_web_score(self):
        metrics = {"score": summarize([10]), "peak_rss_mib": summarize([55])}
        report = dict(cases={WEB[0]: dict(summary=metrics)}, version="1", started="now",
                      machine=dict(cpu="M2", memory=123, os="26"))
        row = next(rows(report))
        self.assertEqual((row["score"], row["peak_app_mib"], row["switch_ms"]), (10, 55, ""))

    def test_launch_failure_and_timeout(self):
        with tempfile.TemporaryDirectory() as directory:
            raw = dict(samples={}, resources=dict(end=dict(peakRSSBytes=1048576, cpuSeconds=1)))
            (Path(directory) / "benchmark.json").write_text(json.dumps(raw))
            def launch(body, timeout=5):
                return collect([sys.executable, "-c", body], os.environ.copy(), directory, "READY", timeout)
            self.assertEqual(launch("print('READY')")["samples"]["peak_rss_mib"], [1])
            for script in ("pass", "print('READY');exit(1)", "print('READY');print('READY')"):
                with self.assertRaises(RuntimeError):
                    launch(script)
            with self.assertRaises(subprocess.TimeoutExpired):
                launch("import time;time.sleep(30)", .2)


class ComparisonTests(unittest.TestCase):
    def test_paired_order_and_confirmation(self):
        from vxbenchmark import paired_measurement
        order = []
        def sample(name, ms, score):
            order.append(name)
            return dict(summary=dict(switch=summarize([ms]), score=summarize([score])))
        values = iter(((111, 88), (109, 87), (112, 86), (111, 89)))
        result = paired_measurement(lambda: sample("old", 100, 100), lambda: sample("new", *next(values)),
                                    {"switch": "lower", "score": "higher"})
        self.assertEqual(order, ["old", "new", "new", "old"] * 2)
        self.assertEqual(result["confirmed"], ["score"])
        self.assertEqual(result["pairs"][0]["loss_percent"], {"switch": 11, "score": 12})

    def test_transient_and_mismatch(self):
        from vxbenchmark import paired_measurement
        def sample(*scores):
            return dict(summary=dict(score=summarize(scores)))
        values = iter([86, 90])
        result = paired_measurement(lambda: sample(100), lambda: sample(next(values)),
                                    {"score": "higher"}, candidate_first=True)
        self.assertEqual(result["confirmed"], [])
        self.assertEqual(len(result["pairs"]), 2)
        with self.assertRaises(ValueError):
            paired_measurement(lambda: sample(100), lambda: sample(100, 100), {"score": "higher"})
        with self.assertRaises(RuntimeError):
            paired_measurement(lambda: sample(100), Mock(side_effect=RuntimeError("failed")), {"score": "higher"})

    def test_paired_cli_gates_regression_and_keeps_both_versions(self):
        import plistlib
        from results import markdown
        with tempfile.TemporaryDirectory() as root, patch("subprocess.run"), patch("run.machine", return_value={"cpu": "M1", "os": "26", "memory": 1}):
            old, new, output = [Path(root) / name for name in ("old", "new", "report.json")]
            for bundle, version in ((old, "1.0.0"), (new, "1.0.1")):
                (bundle / "Contents").mkdir(parents=True)
                (bundle / "Contents/Info.plist").write_bytes(plistlib.dumps(
                    dict(CFBundleIdentifier="app.vezham.ark.layoutbench", CFBundleShortVersionString=version)))
                (bundle / "Contents/InfoLink").symlink_to("Info.plist")
            staged = {}

            def measure(app, *params):
                self.assertEqual(params[-1], 9)
                self.assertNotIn(app, (old.resolve(), new.resolve()))
                link = app / "Contents/InfoLink"
                self.assertTrue(link.is_symlink())
                version = plistlib.loads(link.read_bytes())["CFBundleShortVersionString"]
                self.assertEqual(staged.setdefault(version, app), app)
                return dict(summary=dict(switch=summarize([100 if version == "1.0.0" else 120]), today=summarize([80])))
            argv = ["run", "--suite", "smoke", "--case", "small-left-hover", "--app", str(new),
                    "--baseline-app", str(old), "--baseline-version", "1.0.0", "--output", str(output)]
            with patch.object(sys, "argv", argv), patch("run.run", side_effect=measure), self.assertRaisesRegex(SystemExit, "over tolerance"):
                main()
            report = json.loads(output.read_text())
            self.assertEqual(report["baseline_version"], "1.0.0")
            self.assertEqual(report["version"], "1.0.1")
            self.assertEqual(report["comparisons"]["small-left-hover"]["confirmed"], ["switch"])
            self.assertEqual(staged["1.0.0"].parent.parent, staged["1.0.1"].parent.parent)
            self.assertFalse(staged["1.0.0"].parent.parent.exists())
            self.assertTrue(old.exists() and new.exists())
            markdown(report)


class BaselineTests(unittest.TestCase):
    def test_identity_requires_matching_build(self):
        from apple_baseline import key
        fields = ["a" * 40, "1.0.1", "example.bench", "macosx", "arm64", "abcd", ["Xcode A"]]
        expected = key(*fields)
        for i, value in enumerate(["b" * 40, "1.0.2", "other.bench", "iphonesimulator",
                                   "x86_64", "defg", ["Xcode B"]]):
            changed = fields.copy()
            changed[i] = value
            self.assertNotEqual(key(*changed), expected)
        for i, value in [(0, "HEAD"), (3, "iphoneos"), (5, "")]:
            changed = fields.copy()
            changed[i] = value
            with self.assertRaises(ValueError):
                key(*changed)

    def test_validate_mac_and_simulator_layouts(self):
        import plistlib
        from apple_baseline import verify
        for sdk in ("macosx", "iphonesimulator"):
            with tempfile.TemporaryDirectory() as path, patch("apple_baseline.output") as output, \
                    patch("apple_baseline.subprocess.check_output", return_value="arm64\n") as lipo:
                app = Path(path)
                root = app / "Contents" if sdk == "macosx" else app
                root.mkdir(exist_ok=True)
                info = dict(CFBundleIdentifier="example.bench", CFBundleShortVersionString="1.0.1",
                            DTPlatformName=sdk, CFBundleExecutable="Demo")
                (root / "Info.plist").write_bytes(plistlib.dumps(info))
                output.return_value = "Signature=adhoc"
                verify(app, "1.0.1", "example.bench", sdk, "arm64")
                binary = root / "MacOS/Demo" if sdk == "macosx" else root / "Demo"
                lipo.assert_called_once_with(["xcrun", "lipo", "-archs", str(binary)], text=True)
                with self.assertRaisesRegex(ValueError, "Expected x86_64"):
                    verify(app, "1.0.1", "example.bench", sdk, "x86_64")
                with self.assertRaises(ValueError):
                    verify(app, "1.0.2", "example.bench", sdk, "arm64")
                output.return_value = "Authority=Developer ID"
                with self.assertRaises(ValueError):
                    verify(app, "1.0.1", "example.bench", sdk, "arm64")


class AppleSuiteTests(unittest.TestCase):
    def setUp(self):
        self.config = json.loads(Path(__file__).with_name("benchmark.json").read_text())

    def test_scheduled_manual_and_release_use_the_same_full_plan(self):
        from apple_suite import plan as hosted
        full = hosted(self.config, "full", "1.2.3")
        self.assertEqual(full, hosted(self.config, "full", "1.2.3", scheduled=True, intel=False))
        self.assertEqual(full, hosted(self.config, "full", "1.2.3", expected="1.2.3"))
        self.assertCountEqual([case for job in full["include"] for case in plan(job["suite"])], plan("full"))
        for name in self.config["suites"]:
            job, = hosted(self.config, name, "1.2.3")["include"]
            self.assertEqual(job["cases"], len(list(plan(name))))
        self.assertEqual(hosted(self.config, "smoke", "1.2.3", intel=False)["include"][0]["runner"], "xcode-27")

    def test_reject_partial_releases_bad_versions_and_empty_plans(self):
        from apple_suite import plan as hosted
        for suite, args in [("core", {"expected": "1.2.3"}), ("web", {"scheduled": True}),
                            ("full", {"expected": "1.2.4"}), ("unknown", {})]:
            with self.assertRaises(ValueError):
                hosted(self.config, suite, "1.2.3", **args)
        for names in ([], ["web", "web"]):
            with self.assertRaises(ValueError):
                hosted(dict(self.config, full=names), "full", "1.2.3")

    def test_report_requires_matching_paired_cases_on_both_commits(self):
        from apple_suite import check_report
        spec = dict(suite="ipad", count=1, version="1.0.1", sha="new", baseline="1.0.0", baseline_sha="old")
        report = dict(suite="ipad", version="1.0.1", candidate_sha="new", baseline_version="1.0.0",
                      baseline_sha="old", complete=True, failures={}, regressions=[], cases={"test": {}},
                      comparisons={"test": dict(confirmed=[], pairs=[{"baseline": {}}])})
        check_report(report, **spec)
        for changes in (dict(suite="iphone"), dict(version="1.0.2"), dict(candidate_sha="stale"),
                        dict(baseline_sha="stale"), dict(baseline_version="1.0.1"), dict(complete=False),
                        dict(regressions=["switch"]), dict(failures={"test": "failed"}), dict(cases={}),
                        dict(comparisons={}), dict(comparisons={"test": dict(confirmed=["switch"], pairs=[{}])}),
                        dict(comparisons={"test": dict(confirmed=[], pairs=[])})):
            with self.assertRaises(ValueError):
                check_report(dict(report, **changes), **spec)
