# Everyday design decisions

[Implementation plan](../PLAN.md) · [Local measurements](benchmarks.md)

## The first keystroke

The reference was [blank.note](https://blank.note/). Launch should drop the writer straight into today's page. An empty day starts with a date and a caret. Reopening the same day restores the cursor. A second note gets a timestamp so the writer never has to name a file to start writing. Keep the current page open over midnight.

The first design explored three states, a blank page, inline Markdown and a Spotlight-style switcher. The central question was how to keep navigation discoverable without permanent controls. The preview uses the application menu and keyboard shortcuts. ⌘K brings up recent notes and searches titles and text. ⌘T returns to today. ⌘N creates another note.

## Original ZIP contents

| Area | Preview behavior | Remaining limitation |
|---|---|---|
| Editing | Swift and AppKit, plain NSTextView source with inline attributes, ⌘⇧M for raw text | Complex Markdown, fenced code and tables are incomplete. Links are styled only. |
| Files | UTF-8 Markdown in ~/Daily Notes by default. Save after a 320 ms pause and flush on switch or close. | Local files are readable as plaintext. Cursor positions and renamed daily associations are local preferences. |
| Search | A serial background queue enumerates the chosen folder, checks top-level .md files and displays up to 60 results. | Repeated scans scale with folder size. The benchmark uses an independent SQLite index. |
| Sync | A separate Python command exchanges one encrypted snapshot with S3. The writing app works offline. | No integrated background sync. Live S3 and Keychain behavior remain unverified. |

See the [editor guide](../Everyday/README.md) and [sync guide](../Everyday/Sync/README.md) for shortcuts, recovery and setup.

## Privacy tradeoff

The original discussion considered an encrypted local vault and ordinary Markdown. Ordinary files allow other editors and local backup tools to read the notes. Choosing a cloud-backed folder can therefore upload plaintext independently of Everyday. The optional companion encrypts contents and filenames together before upload. Object size and transfer timing remain visible. Keep independent backups and test recovery with disposable data.

The thread distinguished snapshot encryption (AES-256-GCM) from hybrid key establishment in TLS. References from that discussion include [NIST FIPS 203](https://csrc.nist.gov/pubs/fips/203/final) and the [S3 endpoint announcement](https://aws.amazon.com/about-aws/whats-new/2025/11/s3-post-quantum-tls-key-exchange-endpoints/).

## Architecture decision

Rust was an initial candidate for a compiled client. The chosen experiment was a Swift AppKit window with and without NSTextView. Both missed the warm launch target before loading notes or applying Markdown. Keep the native preview while profiling that common cost. The SQL result only establishes that an already-built index can answer the synthetic queries quickly. Keep direct file search unless a representative folder demonstrates a problem.

## Subsequent implementation

The [current companion](../Everyday/Sync/README.md) uses a conditional encrypted manifest and immutable per-note revisions. Devices merge locally using their last accepted revision as a base. Read [the editor guide](../Everyday/README.md) for offline history and conflict review.
