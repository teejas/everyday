"""NoteBench. Standard library only. Run through benchmark.sh on macOS."""
import argparse
import datetime
import json
import math
import os
from pathlib import Path
import platform
import random
import select
import sqlite3
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parent
BOTH = ("Window", "Editor")
CLOCK = time.monotonic_ns


def summary(values, budget, p50_budget=None):
    v = sorted(values)
    def p(q):
        return v[math.ceil(len(v) * q / 100) - 1]
    status = "INFO" if budget is None else ("PASS" if p(95) <= budget else "MISS")
    if p50_budget is not None and p(50) > p50_budget:
        status = "MISS"
    if budget is not None and len(v) < 20:
        status = "SMALL"
    return dict(n=len(v), p50=p(50), p95=p(95), p99=p(99), maximum=v[-1],
                budget=budget, p50_budget=p50_budget, status=status)


def probe(binary, mode, count=0):
    argv = [str(binary), mode, str(count)]
    start = CLOCK()
    with subprocess.Popen(argv, stdout=subprocess.PIPE, bufsize=0) as proc:
        try:
            if not select.select([proc.stdout], [], [], 15)[0]:
                raise RuntimeError("No ready marker within 15 seconds")
            message = os.read(proc.stdout.fileno(), 4096)
            received = CLOCK()
            tail, _ = proc.communicate(timeout=max(15, count + 15 if mode == "idle" else count * .1 + 15))
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()
    lines = (message + tail).decode().splitlines()
    if proc.returncode or not lines or not lines[0].startswith("READY "):
        raise RuntimeError(f"{binary.name} exited {proc.returncode} without a valid result")
    init, shown, ready = map(int, lines[0].split()[1:])
    if not 0 <= init <= shown <= ready:
        raise RuntimeError("Invalid startup timestamps")
    row = dict(external_ms=(received-start)/1e6, init_ms=init/1e6,
               window_ms=(shown-init)/1e6, focus_ms=(ready-shown)/1e6,
               swift_to_ready_ms=ready/1e6)
    if mode == "launch" and binary.name == "Editor":
        if len(lines) != 2 or not lines[1].startswith("PROBE "):
            raise RuntimeError("No first-character verification")
        row["first_key_ms"] = int(lines[1].split()[1])/1e6
    if mode in ("typing", "idle"):
        if len(lines) != 2 or not lines[1].startswith("SAMPLES "):
            raise RuntimeError("Missing samples")
        samples = list(map(int, lines[1].split()[1:]))
        if len(samples) != (10 if mode == "idle" else count) or min(samples) < 0:
            raise RuntimeError("Incorrect sample count or value")
        row["samples"] = samples
    return row


def search(queries, docs=10000):
    # Disk-backed FTS5. Every result has a deterministic expected row id.
    with tempfile.TemporaryDirectory() as directory:
        db = sqlite3.connect(str(Path(directory) / "notes.db"))
        try:
            db.execute("CREATE VIRTUAL TABLE notes USING fts5(title, body)")
            rng = random.Random(22)
            words = ["token%d" % i for i in range(1024)]
            def fixtures():
                for i in range(1, docs+1):
                    body = "common group%d " % (i % 100) + " ".join(rng.choices(words, k=560))
                    yield (i, "note%d" % i, body)
            db.executemany("INSERT INTO notes(rowid,title,body) VALUES(?,?,?)", fixtures())
            db.commit()
            sql = ("SELECT rowid,title,substr(body,1,80) FROM notes WHERE notes MATCH ? "
                   "ORDER BY rowid DESC LIMIT 20")
            cases = [
                ("common", "common", list(range(docs, docs-20, -1))),
                ("prefix", "gro*", list(range(docs, docs-20, -1))),
                ("missing", "zebra", []),
                ("group", "group0", list(range(docs, max(0, docs-2000), -100))),
            ]
            rows = []
            for i in range(queries):
                key = rng.randint(1, docs)
                kind, term, expected = (cases + [("title", "note%d" % key, [key])])[i % 5]
                start = CLOCK()
                results = db.execute(sql, (term,)).fetchall()
                duration = (CLOCK()-start)/1e6
                if [r[0] for r in results] != expected:
                    raise RuntimeError("Wrong search results for " + term)
                rows.append(dict(kind=kind, query=term, ms=duration))
            return rows
        finally:
            db.close()


def main():
    parser = argparse.ArgumentParser(description="AppKit baseline benchmarks. Default: quick.")
    parser.add_argument("mode", nargs="?", default="quick",
                        choices=["quick","full","warm","cold","typing","idle","search","demo"])
    parser.add_argument("variant", nargs="?", choices=BOTH, help="Required for cold, optional for demo")
    args = parser.parse_args()
    mode = args.mode
    if mode == "cold" and not args.variant:
        parser.error("Choose Window or Editor. Only run one cold launch per reboot.")
    if args.variant and mode not in ("cold","demo"):
        parser.error("Only cold and demo take a variant")
    if mode != "search" and sys.platform != "darwin":
        parser.error("AppKit requires macOS")
    def binary(name):
        return ROOT / "build" / name
    if mode == "demo":
        return subprocess.call([str(binary(args.variant or "Editor")), "demo"])
    if mode == "cold" and not binary(args.variant).is_file():
        parser.error("Run ./benchmark.sh build before rebooting")
    quick = mode == "quick"
    stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%S%fZ")
    raw, metrics = {}, {}
    def record(name, values, target=None, p50_budget=None):
        metrics[name] = summary(values, target, p50_budget)
    def launches(names, runs, cold=False):
        if not cold:
            for name in names:
                probe(binary(name), "launch")
        for index in range(runs):
            for name in (names if index % 2 == 0 else names[::-1]):
                row = probe(binary(name), "launch")
                raw.setdefault(name+"_launch", []).append(row)
                time.sleep(.1)
            if (index+1) % 10 == 0:
                print("Completed %d/%d launch rounds" % (index+1, runs), flush=True)
        for name in names:
            items = raw[name+"_launch"]
            for field in items[0]:
                budget = (200 if cold else 150) if field == "external_ms" else None
                median = 100 if field == "external_ms" and not cold else None
                record(name+"."+field, [item[field] for item in items], budget, median)
    if mode == "cold":
        launches([args.variant], 1, True)
    if mode in ("quick","full","warm"):
        print("Keep the desktop unlocked. Please do not type or switch apps.", flush=True)
        launches(BOTH, 5 if quick else 100)
    if mode in ("quick","full","typing"):
        print("Typing into a disposable text view...", flush=True)
        row = raw["typing"] = probe(binary("Editor"), "typing", 250 if quick else 10000)
        record("Editor.key_ms", [v/1e6 for v in row["samples"]], 1)
    if mode in ("quick","full","idle"):
        for name in BOTH:
            trials = []
            raw[name+"_idle"] = trials
            print("Measuring idle footprint:", name, flush=True)
            for _ in range(1 if quick else 3):
                trials.append(probe(binary(name), "idle", 2 if quick else 30))
            record(name+".idle_MB", [b/1e6 for trial in trials for b in trial["samples"]], 10)
    if mode in ("full","search"):
        print("Building temporary 10,000-note FTS5 index...", flush=True)
        rows = raw["search"] = search(1000)
        record("SQLite.query_ms", [r["ms"] for r in rows], 10)
        for kind in sorted({r["kind"] for r in rows}):
            record("SQLite."+kind+"_ms", [r["ms"] for r in rows if r["kind"] == kind], 10)

    compiler = ROOT / "build/compiler.txt"
    meta = dict(mode=mode, variant=args.variant, utc=stamp, os=platform.platform(),
                architecture=platform.machine(), python=platform.python_version(),
                sqlite=sqlite3.sqlite_version,
                swift=compiler.read_text().strip() if compiler.exists() else None)
    if sys.platform == "darwin":
        for key in ("hw.model","hw.memsize","kern.osversion","kern.boottime"):
            meta[key] = subprocess.getoutput("sysctl -n " + key)
    output = ROOT / "results" / (stamp+"-"+mode+".json")
    output.parent.mkdir(exist_ok=True)
    output.write_text(json.dumps(dict(metadata=meta, metrics=metrics, raw=raw), indent=2)+"\n")
    print("\n%-27s %6s %9s %9s %9s %9s %11s %6s" %
          ("metric","n","p50","p95","p99","max","p50/p95 max","status"))
    for name, s in metrics.items():
        print("%-27s %6d %9.3f %9.3f %9.3f %9.3f %11s %6s" %
              (name,s["n"],s["p50"],s["p95"],s["p99"],s["maximum"],f"{s['p50_budget'] or '-'}/{s['budget'] or '-'}",s["status"]))
    print("\nSMALL = fewer than 20 observations. INFO = diagnostic only.")
    print("Launch, typing and SQL are proxies. See README.md for timing boundaries.")
    print("Saved", output)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (RuntimeError, OSError, subprocess.TimeoutExpired, sqlite3.Error) as error:
        sys.exit("Benchmark failed: " + str(error))
