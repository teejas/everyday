# Everyday

Everyday is a native macOS journal built with Swift and AppKit. It opens today's Markdown file with the cursor where you left it. If you haven't written yet, you get a blank page.

## Run locally

Use macOS 13 or later with current Apple Command Line Tools. From the repository root, run

```sh
bash Everyday/build.sh
```

This builds, signs and opens `Everyday/build/Everyday.app`. For a build without launching, run `bash Everyday/build.sh build`. The editor works offline without Python, an account or a cloud service.

## Write and find notes

| Shortcut | Action |
| --- | --- |
| ⌘N | Start a timestamped note |
| ⌘T | Return to today |
| ⌘K | Search titles and text, or enter `yesterday` or `last Monday` |
| ⌘⇧M | Toggle raw Markdown |
| ⌘⇧H | Compare and restore saved versions |
| ⌘⇧O | Choose a notes folder |

The editor autosaves plain UTF-8 Markdown in `~/Daily Notes` unless you choose another folder. Keep notes outside the repository. Changing folders leaves existing files in place.

## Privacy and recovery

Local files, compressed history and conflict drafts are readable by your account. Keep independent backups. The optional [S3 companion](Everyday/Sync/README.md) encrypts revisions and filenames before upload. Run it manually with Everyday closed. Each Mac merges independent edits locally and flags overlapping changes for review.

This is a development preview. Inline Markdown support is partial. Try disposable notes before relying on sync or recovery. Live S3 and Keychain recovery remain unverified.

## Development

Run `bash Everyday/build.sh test` in a logged-in macOS session for the store, history and AppKit smoke checks. The [benchmark harness](Everyday/NoteBench/README.md) measures separate prototypes and opens real windows.

[Editor guide](Everyday/README.md) · [Implementation plan](PLAN.md) · [Design decisions](docs/research.md) · [Benchmark results](docs/benchmarks.md)
