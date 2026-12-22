# Everyday · macOS preview

A native Swift and AppKit writing window. Build locally on macOS 13 or newer with a current Apple Command Line Tools installation. No package downloads, cloud credentials or Python required for the editor.

## First run

Open Terminal in this folder and run

```sh
./build.sh
```

This compiles and ad-hoc signs build/Everyday.app, then opens it. If the executable bit was stripped, use `bash build.sh`. Install missing Apple tools with `xcode-select --install`. To rebuild, quit the previous instance first. You can copy the resulting app to Applications. This is a local development build without notarization.

Start with test notes. Run `./build.sh test` in a logged-in Mac session to compile the app and exercise temporary note storage, external changes, date handling, rename collisions and AppKit styling. It doesn't run cloud sync. Use `./build.sh build` to compile only.

## Writing

The app creates **~/Daily Notes** in your home folder. This keeps the default outside Documents, which some Macs copy to iCloud. Notes are ordinary UTF-8 Markdown. Anyone who can read the files can read their contents. Use FileVault for disk protection and avoid a synced folder if you want the separate encrypted sync option to be the only cloud copy.

The centered title is derived from the file name. Launch opens today's local date (YYYY-MM-DD.md), restores the last recorded cursor position, or creates an empty page. Midnight leaves the active document alone. Additional notes use the local date and time to the second, with a suffix on collisions. Renaming today's note from the app keeps the daily association in local preferences on that Mac. Cursor positions and daily aliases do not sync.

| Shortcut | Action |
|---|---|
| ⌘N | New timestamped note |
| ⌘T | Open today |
| ⌘K | Search the current folder by filename or contents. Try today, yesterday or last Monday. Last always means a strictly earlier day. Date searches include the daily note if renamed on this Mac, plus filenames and text containing the ISO date. Arrows select, Return opens and Esc dismisses. |
| ⌘F | Find in this note |
| ⌘R | Rename |
| ⌘⇧M | Toggle raw Markdown |
| ⌘S | Save now |
| ⌘⇧S | Save as New Note and switch to the copy |
| ⌘⇧O | Choose another folder. Existing notes stay in place. |

Appearance follows macOS. Editing a line reveals its Markdown markers. The lightweight line formatter handles ATX headings, bold, italics, quotes, inline code, link labels, strikethrough and clickable task markers. It preserves plain source. Tables, fenced code blocks, nested constructs and escaped delimiters do not have complete Markdown rendering. Links are styled only.

Autosave waits 320 ms after typing pauses. Switching notes and closing flush pending writes. If an external edit conflicts, choose Save as New Note to keep your draft before reopening the other file. Keep independent backups. Do not run two writers simultaneously. Search scans visible top-level lowercase .md files on demand and shows up to 60 recent matches. Very large folders may be slow.

## Version history

Choose **File → Version History** (⌘⇧H) to compare a saved version with the current text. Red and green mark changed lines for comparisons up to 2,000 combined lines. Longer notes open side by side. Restore keeps a recovery copy of the current note. **File → Resolve Sync Conflict** reviews conflicting copies saved by the companion.

The first edit saves the prior contents. Continued edits checkpoint the prior text at roughly five-minute intervals on save. Explicit saves, switching notes and closing also checkpoint edited text. Versions follow renames made inside Everyday. Local versions live under `~/Library/Application Support/Everyday/History`. They are compressed and readable by your account, even after deleting a note. The app keeps all checkpoints for a day, then hourly through 30 days, daily through 365 days, and monthly after that. Thinning happens on a subsequent checkpoint.

## Benchmarks

The original two bare AppKit prototypes are in NoteBench. Run `./NoteBench/benchmark.sh` or `./NoteBench/benchmark.sh full`. See NoteBench/README.md for cold launches and measurement boundaries. These test baseline components, including an independent SQLite experiment. They do not instrument the finished writing window, Markdown or its file-based search. No editor performance target has been verified.

## Optional S3 sync

The editor never initiates network activity. Sync is an experimental, separately invoked Python companion. See Sync/README.md for setup, risk limits and tests. It sends encrypted per-note revisions and a conditional manifest over hybrid TLS. Run it manually with the app closed. No cloud account is needed to skip this entirely.
