# Local benchmark record

Run from the repository root on an unlocked Mac with Apple command line tools, Swift 6 and Python 3.9+ with SQLite FTS5. Leave the desktop idle during the full run.

```sh
(cd Everyday/NoteBench && python3 -m unittest discover -s tests)
bash Everyday/NoteBench/benchmark.sh full
bash Everyday/build.sh test
```

Both ZIPs contained the same harness sources. Use the bundled [NoteBench](../Everyday/NoteBench/README.md) for subsequent changes. The standalone extraction preserves the original. The local build uses Swift 6 language mode for the prototypes to allow main-actor startup. Everyday runs its synchronous AppKit smoke check on the main actor.

The launch timer starts before process creation and ends when the controller receives a key, visible window's ready signal. It excludes opening a document and presenting a frame to the display. The first-character probe runs afterward. Typing times synchronous dispatch into a growing paragraph. Memory is the foreground process footprint in decimal MB. The SQL timer includes fetching up to 20 results from a prebuilt index. It excludes indexing and display.

Warm launch targets are 100 ms at p50 and 150 ms at p95. Cold launch targets 200 ms at p95. It requires separate boots with the same prebuilt binaries. No cold observations were collected.

## Prototype results

Apple silicon, macOS 27.2, Swift 6.4.2. These are separate phase runs using the full workloads. The typing process filtered local clicks and physical key-downs while dispatching synthetic events directly to its own window.

| Measurement | Samples | p50 | p95 | p99 | p95 goal |
|---|---:|---:|---:|---:|---:|
| Empty window launch | 100 | 147.796 ms | 192.174 ms | 207.798 ms | 150 ms |
| Editor launch | 100 | 174.988 ms | 217.172 ms | 226.291 ms | 150 ms |
| First character after ready | 100 | 5.460 ms | 5.735 ms | 5.929 ms | Diagnostic |
| Repeated typing | 10,000 | 1.425 ms | 2.724 ms | 3.666 ms | 1 ms |
| SQLite FTS5 | 1,000 | 0.068 ms | 0.805 ms | 1.145 ms | 10 ms |

The empty window already exceeds the entire warm budget. Median time from Swift entry to application launch callback alone was 77.7 ms. Profile that interval and compare reopening an existing process with starting a fresh one. Report those two operations separately.

Typing p95 was 0.764 ms for the first thousand characters and 3.848 ms for the third thousand. Compare a growing single paragraph with the same text split into lines before attributing this to document length.

Idle measurement ended without a complete sample set. There is no result for the 10 MB target. The full runs produced no final report. Local phase reports in Everyday/NoteBench/results/ are ignored by Git.

The preview itself has no end-to-end timing results yet.
