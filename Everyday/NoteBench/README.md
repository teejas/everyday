# NoteBench

Two native macOS baselines for a minimal Markdown editor. Window opens an empty 840 × 560 pt NSWindow. Editor adds an NSScrollView and an editable plain NSTextView with undo, wrapping and a system font. Both use the same Swift source, compiled twice with conditional compilation. Neither opens your files, syncs, renders Markdown or saves edits. Demo text disappears on close.

## Run on your Mac

Use an unlocked graphical session on macOS 13+ with recent Apple Command Line Tools (or Xcode) and Python 3.9+ with SQLite FTS5. No third-party dependencies. If the developer tools are missing, run `xcode-select --install` and finish installation first.

Unzip the archive. In Terminal, change into the extracted NoteBench folder and run

```sh
./benchmark.sh
```

If your unzip utility stripped the executable bit, use `bash benchmark.sh`. The first compilation can take a while. Compilation is outside the timing interval. The script builds optimized Swift executables locally in build/. It will repeatedly open and close real windows. Leave the Mac unlocked, keep your hands off the keyboard, use the ABC input source and stay on one desktop. No Accessibility permission or global key injection is used.

The default quick check does five measured launches per variant after warmup, 250 keystrokes and one short idle trial per variant. It checks that the tools work. For the main run use

```sh
./benchmark.sh full
```

Allow several minutes. A full run opens over 200 windows in succession. Each successful run prints a summary and writes a timestamped JSON file under results/ with measurements, machine model, OS build, boot time and tool versions. The data stays local. Share that file for comparison if desired.

| Command after ./benchmark.sh | Workload |
|---|---|
| build | Compile both prototypes only |
| demo Window | Interactive empty window |
| demo Editor | Interactive text view. Close using the red window button |
| warm | 100 launches per variant, alternating order after one discarded warmup each |
| typing | 10,000 synthetic key-downs in a fresh Editor |
| idle | Three fresh launches per variant, 30 s settling time each, then ten samples 500 ms apart |
| search | 1,000 SQLite queries on a temporary 10,000-note corpus |
| full | Warm, typing, idle and search |
| cold Editor | One launch of the prebuilt Editor after a reboot |
| cold Window | One launch of the prebuilt Window after a separate reboot |

## Cold launch procedure

1. Run `./benchmark.sh build` once. Keep those binaries unchanged throughout the experiment.
2. Reboot manually. Wait for login activity to settle for the same duration each time.
3. Before running either prototype, run `./benchmark.sh cold Editor` or `./benchmark.sh cold Window`. This mode skips compilation and warmup. Keep the JSON.
4. Repeat on separate boots, alternating variants. Use kern.boottime in the reports to identify duplicate boots. A cold run is a single observation. The runner cannot verify cache state, reboot your machine or infer a reliable cold p95 from one run.

## What counts toward each number

| Metric | Goal (p95 unless specified) | Timing boundary |
|---|---:|---|
| external_ms | Warm p50 100 ms, p95 150 ms. Cold p95 200 ms. | Python monotonic clock immediately before process creation through receipt of the READY pipe marker. Includes scheduling and pipe overhead. |
| first_key_ms | Diagnostic | Time inside NSWindow.sendEvent for the first key after READY. Every Editor launch trial must insert the expected character. |
| key_ms | 1 ms | Synthetic key-down dispatch through return, including synchronous text editing. One event per main-queue callback, with a 5 ms delay between events. |
| idle_MB | 10 MB | Mach task_vm_info.phys_footprint in decimal MB for the blank foreground prototype. Excludes the Python controller. |
| SQLite.query_ms | 10 ms | Python sqlite3 execute through fetch of up to 20 titles, IDs and excerpts, newest ID first. |

READY means that the window is key and visible, displayIfNeeded has run and a main-queue callback has verified focus. Editor must have the text view as first responder. The first character check happens **after** the marker. The direct executable launch bypasses Finder and Launch Services. There is no confirmation of physical screen presentation, document loading or end-to-end keyboard latency. Use Instruments to investigate presentation and scheduling separately.

init_ms spans Swift entry to applicationDidFinishLaunching. window_ms covers creation through displayIfNeeded. focus_ms covers the remaining wait for focus. swift_to_ready_ms is their internal total. The external and internal measurements overlap. Do not add them. Any difference includes pre-entry work and harness overhead.

Typing repeatedly inserts the letter a into a growing single paragraph. The runner validates length after each event and final contents. It excludes event creation, queueing, deferred layout, compositor work and display refresh. Raw typing samples are nanoseconds. Raw idle samples are bytes. A future Markdown editor should rerun these tests with representative files and inline formatting enabled.

Search uses a seeded, disk-backed FTS5 dataset of roughly 50 MB of text, with exact titles, common words, missing words, groups and prefix matches. It checks all returned IDs. The database is freshly indexed and caches may be warm. This separate SQL baseline excludes UI, debounce, relevance ranking, indexing and editor memory. Temporary files are removed on normal exit.

## Reading the report

Nearest-rank percentiles. PASS means all applicable percentile targets were met. MISS means at least one was exceeded. SMALL flags fewer than 20 samples. INFO has no threshold. Idle observations within each process are correlated. Review the three trials separately before drawing conclusions. No gate is applied to the command exit code for a performance miss. Build errors, failed probes or bad samples do fail the command.

Use the same Mac, display configuration, power mode and OS for comparisons. Close heavy programs and avoid running under a debugger. Compare Window and Editor external_ms and idle_MB first to estimate the incremental cost of the native editor stack.

## Troubleshooting and tests

- If activation times out, run directly from Terminal in an unlocked desktop session. Avoid switching Spaces during the run.
- If a key check fails, use the ABC input source and disable any input remapping for the test.
- If SQLite reports missing FTS5, use a Python 3 build with FTS5 enabled. The AppKit-only commands can run separately.
- Run `python3 -m unittest discover -s tests -v` to check the harness protocol, failure handling, statistics and query correctness. These portable tests use stand-in processes and do not validate AppKit.
- The source was packaged on Linux. Swift syntax was parsed, but compilation and runtime checks require a Mac.
