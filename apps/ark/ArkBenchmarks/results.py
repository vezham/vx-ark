"""Make the GitHub summary or a compact CSV from the same run reports."""
import argparse
import csv
import json
import sys
from pathlib import Path


def rows(report):
    for name, case in sorted(report["cases"].items()):
        summary = case["summary"]

        def value(key):
            return summary.get(key, {}).get("median", "")

        yield dict(version=report["version"], started_utc=report["started"], cpu=report["machine"]["cpu"],
                   memory_bytes=report["machine"]["memory"], macos=report["machine"]["os"],
                   case=name, switches=summary.get("switch", {}).get("n", ""), switch_ms=value("switch"),
                   slowest_switch_ms=summary.get("switch", {}).get("maximum", ""),
                   same_ms=value("same"), cross_ms=value("cross"), tab_ms=value("today"),
                   pin_open_ms=value("pin-open"), pin_close_ms=value("pin-close"),
                   split_ms=value("split"), split_close_ms=value("split-close"),
                   launch_ms=value("launch_ms"), peak_app_mib=value("peak_rss_mib"),
                   cpu_seconds=value("cpu_s"), live_pages=value("live_pages"), visit_ms=value("visit"), tour_ms=value("tour"),
                   fullscreen_ms=value("fullscreen"), fullscreen_exit_ms=value("fullscreen_exit"),
                   pip_ms=value("pip"), pip_exit_ms=value("pip_exit"), score=value("score"), fps=value("fps"))


def markdown(report):
    print(f'### Ark {report["version"]} · {report["suite"]} · {report["machine"]["cpu"]}')
    print()
    mobile = report["suite"] == "mobile"
    if mobile:
        print(f'{report["configuration"]} · Simulator {report["runtime"]} · 10 tabs · 3 measured launches per build')
        print()
        print("| Platform | Previous (ms) | Current (ms) | Status |")
        print("| --- | ---: | ---: | --- |")
    else:
        print("| Case | Space (ms) | After visits (ms) | Tab (ms) | Peak app MiB | Web score | Status |")
        print("| --- | ---: | ---: | ---: | ---: | ---: | --- |")
    for row in rows(report):
        case = report["cases"][row["case"]]
        status = "Over budget" if case.get("over_budget_ms") else "Passed"
        if case.get("startup_retry"):
            status = "Passed after startup retry"
        if report.get("comparisons", {}).get(row["case"], {}).get("confirmed"):
            status = "Regression"
        if row["case"] in report["failures"]:
            status = "Failed"
        if mobile:
            first = report["comparisons"][row["case"]]["pairs"][0]
            before = first["baseline"]["summary"]["launch_ms"]["median"]
            print(f'| {row["case"]} | {before} | {row["launch_ms"]} | {status} |')
        else:
            print(f'| {row["case"]} | {row["switch_ms"]} | {row["tour_ms"]} | {row["tab_ms"]} | {row["peak_app_mib"]} | {row["score"]} | {status} |')
    print()
    # Standalone, offline report rendering still works without downloading tools.
    suite = sys.modules.get("apple_suite")
    if hasattr(suite, "print_comparison"):
        return suite.print_comparison(report)
    if "comparisons" in report:
        print(f'Baseline {report["baseline_version"]} ({report["baseline_sha"]}) on this VM. Positive deltas mean slower or higher memory use.')
        print()
        print("| Case | First pair over tolerance | Pairs | Confirmed |")
        print("| --- | --- | ---: | --- |")
        for name, comparison in sorted(report["comparisons"].items()):
            pairs = comparison["pairs"]
            first = pairs[0]
            flagged = ", ".join(f"{metric} {first['loss_percent'][metric]}%" for metric in first["over_tolerance"])
            confirmed = ", ".join(comparison["confirmed"])
            print(f"| {name} | {flagged or '—'} | {len(pairs)} | {confirmed or '—'} |")
        print()
    if not report["complete"]:
        print("Incomplete run. See the job log and JSON artifact.")
    for case in report["failures"]:
        print(f"- Failed {case}")
    for regression in report.get("regressions", []):
        print(f"- Regression in {regression}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reports", nargs="+", type=Path)
    parser.add_argument("--csv", action="store_true")
    args = parser.parse_args()
    reports = [json.loads(path.read_text()) for path in args.reports]
    if args.csv:
        if any(not report["complete"] or report["failures"] or report.get("regressions") for report in reports):
            parser.error("Only complete reports can be exported")
        data = [row for report in reports for row in rows(report)]
        writer = csv.DictWriter(sys.stdout, fieldnames=data[0].keys(), lineterminator="\n")
        writer.writeheader()
        writer.writerows(data)
    else:
        for report in reports:
            markdown(report)


if __name__ == "__main__":
    main()
