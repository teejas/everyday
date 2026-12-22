# Everyday implementation plan

Start with the [local baseline](docs/benchmarks.md) and [design notes](docs/research.md). The working tree is [Everyday](Everyday/). Keep the writing path independent of network availability.

## 1. Measure the actual editor

Extend the [runner](Everyday/NoteBench/run.py) with an opt-in Everyday trial that uses a temporary folder and isolated preferences. Keep Window and Editor as controls. Record these boundaries in [main.swift](Everyday/Sources/main.swift).

- Launch with an empty day and with an existing note. Start the clock before process creation. Stop when the correct file is loaded, the cursor restored and the window ready for input. Verify the first typed character landed in that file.
- Time edits at the start, middle and end of a Markdown document with formatting on and off. Include undo, paste and a long paragraph. Track save completion separately.
- Compare physical footprint after settling on a blank note, after editing and after closing search. Check for ongoing CPU use and network requests with sync off.

Use the same machine, release settings and sample counts as NoteBench. Retain the raw distributions. If the empty window misses the launch budget, profile startup and focus before changing the text engine.

## 2. Protect the writing workflow

Expand [store tests](Everyday/Tests/Store.swift) and test [document switching](Everyday/Sources/main.swift) with disposable notes. Cover a pending save followed immediately by switching, quitting and renaming. Reopen the folder and compare bytes. Simulate a failed write and an external edit. Both the draft and the outside version must be recoverable.

Check the date boundary across midnight, a renamed daily note and two ⌘N presses in one second. Verify that reopening today restores the correct cursor with emoji and composed characters.

## 3. Match the writing and search designs

Compare the macOS window at default and narrow widths, in both appearances. Verify keyboard-only navigation, visible focus, Return to open and Escape to dismiss. Dismissing search must preserve the active selection.

In [Markdown.swift](Everyday/Sources/Markdown.swift), test marker reveal, task toggles and raw mode against exact source strings. Add cases for escaped delimiters, nested emphasis and fenced code before expanding formatting. Recheck typing latency after each change.

## 4. Decide whether to index

Run [Search.swift](Everyday/Sources/Search.swift) over 10,000 temporary Markdown files. Measure input to visible results and report file enumeration, matching and painting separately. Cover titles, substrings, dates, no matches and rapidly superseded searches.

If the scan misses budget, compare a rebuildable SQLite FTS5 index against the same fixtures. Check substring semantics, punctuation, recency, external edits, rename and deletion. Keep the files authoritative. Account for the additional plaintext copy before persisting an index.

## 5. Validate optional sync separately

Follow the [companion guide](Everyday/Sync/README.md) with two disposable folders. Test concurrent edits, stale writes, interrupted transfers and restoration on a clean device. Use a private test bucket only after selecting an account and confirming scope. Require a successful recovery drill and preservation of conflicting versions before using real notes.

## Implementation record

The preview builds and signs locally. Date navigation in ⌘K now accepts today, yesterday and last followed by an English weekday. It includes the exact renamed daily note when this Mac has a date mapping. Date strings in other titles and bodies still match. The command-line store tests cover these cases, including the Monday-to-Monday boundary and queries with missing files.

To rebuild and check the store without opening a window, run from Everyday/

```sh
bash build.sh build
xcrun swiftc -swift-version 5 Sources/Notes.swift Sources/History.swift Tests/Store.swift -o build/store-tests
build/store-tests
```

Local checkpoints, version comparison, restore and conflict review now build in the native app. The manual companion implements per-note uploads and local three-way merging. See the [sync guide](Everyday/Sync/README.md) for migration and recovery. Mocked two-device tests and loopback TLS checks passed. Interactive review, live S3 and Keychain recovery remain unverified.
