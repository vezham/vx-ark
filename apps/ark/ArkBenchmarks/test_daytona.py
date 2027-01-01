import base64
import datetime as dt
import gzip
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from urllib.error import HTTPError

import daytona
from mobile import samples, simulator_runtime


class ReservationTests(unittest.TestCase):
    def setUp(self):
        self.now = dt.datetime.now(dt.timezone.utc)
        self.env = dict(GITHUB_REPOSITORY="vezham/vx-ark", GITHUB_REF="refs/heads/timeline",
                        ARK_DAYTONA_EXEC="scoped", VX_SUITE="full", GITHUB_SHA="c" * 40,
                        ARK_DAYTONA_TOOLBOX="https://proxy.example.daytona.app/toolbox/sbx_test",
                        ARK_DAYTONA_UNTIL=(self.now + dt.timedelta(hours=6)).isoformat())

    def test_only_trusted_and_unexpired_ark_reservations(self):
        self.assertTrue(daytona.available(self.env, self.now))
        for key, value in dict(GITHUB_REF="refs/pull/1", GITHUB_REPOSITORY="fork/vx-ark",
                               ARK_DAYTONA_EXEC="", ARK_DAYTONA_UNTIL="",
                               ARK_DAYTONA_TOOLBOX="https://proxy.example.daytona.app.evil.org/toolbox/sbx_a").items():
            self.assertFalse(daytona.available(dict(self.env, **{key: value}), self.now))
        self.assertFalse(daytona.available(self.env, self.now + dt.timedelta(hours=2)))

    @patch("daytona.call")
    def test_exec_only_and_fragmented_logs(self, call):
        data = base64.b64encode(gzip.compress(json.dumps({"test": 1}).encode())).decode()
        call.side_effect = [{"id": "test"}, {"frames": [{"data": "ARK_REPORT web " + data[:8]}],
                                             "eof": False, "nextCursor": "c"},
                            {"frames": [{"data": data[8:] + "\n"}], "eof": True},
                            {"exitCode": 0}]
        with patch("daytona.apple_suite.time.sleep"):
            self.assertEqual(daytona.execute(self.env), {"web": {"test": 1}})
        self.assertEqual([item.args[0] for item in call.call_args_list],
                         ["", "/test/logs?cursor=&encoding=text", "/test/logs?cursor=c&encoding=text", "/test"])
        self.assertNotIn("ARK_DAYTONA_EXEC", call.call_args_list[0].args[1]["env"])

    def test_fallback_only_on_infrastructure(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "out"
            with patch.dict("os.environ", self.env, GITHUB_OUTPUT=str(path), GITHUB_STEP_SUMMARY=str(path)):
                with patch("daytona.call", side_effect=HTTPError("", 409, "busy", {}, None)):
                    daytona.main()
                self.assertIn("provider=github", path.read_text())
                with patch("daytona.call", side_effect=[{"id": "run"}, {"frames": [], "eof": True},
                                                        {"exitCode": 1}]):
                    with self.assertRaises(RuntimeError):
                        daytona.main()
                with self.assertRaises(ValueError):
                    daytona.validate({"offline": {}, "web": {}}, self.env)
                with self.assertRaises(ValueError):
                    daytona.validate({"mobile": {"cases": {"iOS": {}}}}, dict(self.env, VX_SUITE="mobile"))

    def test_simulator_runtime_and_measurements(self):
        def runtime(version, available=True):
            return dict(identifier="com.apple.CoreSimulator.SimRuntime.iOS-" + version,
                        version=version, isAvailable=available)
        self.assertEqual(simulator_runtime([runtime("26.5"), runtime("27", False), runtime("26.10")]),
                         runtime("26.10"))
        self.assertEqual(samples("ARK_READY_MS=23.0\nARK_READY_MS=27\nARK_READY_MS=19")["summary"]
                         ["launch_ms"]["median"], 23)
        with self.assertRaises(ValueError):
            samples("ARK_READY_MS=123\n")

    def test_mobile_summary_uses_first_pair_medians(self):
        case = samples("ARK_READY_MS=21\nARK_READY_MS=22\nARK_READY_MS=25")
        old = samples("ARK_READY_MS=24\nARK_READY_MS=23\nARK_READY_MS=21")
        pair = dict(baseline=old, loss_percent={"launch_ms": -4}, over_tolerance=[])
        report = dict(suite="mobile", version="1.2.3", baseline_version="1.2.2", baseline_sha="a" * 40,
                      cases={"iOS": case}, comparisons={"iOS": dict(pairs=[pair], confirmed=[])},
                      machine=dict(cpu="Apple", memory=1, os="26"), started="today", runtime="26.5",
                      configuration="Debug UI test", failures={}, regressions=[], complete=True)
        with patch("sys.stdout", new_callable=io.StringIO) as output:
            daytona.markdown(report)
        self.assertIn("| iOS | 23.0 | 22.0 | Passed |", output.getvalue())
