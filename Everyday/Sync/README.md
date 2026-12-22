# Optional encrypted note sync

Use a disposable folder and a private test bucket first. Quit Everyday and any other editor before syncing. Back up both sides. No AWS requests were made during development. Live AWS integration and the macOS Keychain path are unverified.

## Setup on macOS

Use Python 3.11+, Homebrew curl with OpenSSL 3.5 or newer in the 3.x series and an existing AWS profile. Run from the project root.

```sh
brew install curl openssl@3
python3 -m venv .venv
.venv/bin/python -m pip install -r Sync/requirements.txt
.venv/bin/python -m unittest discover -s Sync -v
CURL_BIN="$(brew --prefix curl)/bin/curl" OPENSSL_BIN="$(brew --prefix openssl@3)/bin/openssl" ./Tests/tls.sh
```

The TLS test connects only to ephemeral loopback servers. Verify both tests pass on the Mac. The S3 transfer requires TLS 1.3 and the X25519MLKEM768 group. The tests check a successful hybrid handshake and rejection of a classical-only server. AWS credential-provider traffic, such as a separate SSO login, is outside this transport check.

Use a private, versioned general-purpose S3 bucket in a standard AWS commercial region. Use a bucket name without dots. Limit access to GetObject and PutObject on `daily/v1/snapshot.bin` and `daily/v1/notes/*`, plus ListBucket for the initial missing-object check (otherwise S3 may return 403). The bucket and region identify a single collection. Never point unrelated folders at it. Replace the example values before running.

```sh
.venv/bin/python Sync/sync.py --folder "$HOME/Daily Notes" \
  --bucket YOUR-BUCKET --region us-west-2 --profile YOUR-PROFILE \
  --curl "$(brew --prefix curl)/bin/curl"
```

Confirm the scope interactively. First use generates a random recovery key. Copy it privately into a password manager and clear terminal scrollback. The helper uses the macOS Keychain for subsequent runs. Restore the same key on a second Mac. Losing the key and all Keychain copies makes the encrypted snapshot unrecoverable. The local originals remain readable.

## First upgrade from the original snapshot

Back up the notes and the old encrypted object, enable bucket versioning and upgrade every device. The helper refuses to convert an existing single-object snapshot until you append `--upgrade` to the command above. Conversion changes the object at the same URL to an encrypted manifest. Older clients cannot read this format. Stop all writers before rolling back and restore the matching local state and notes from backup.

## How the merge works

Each sync downloads the encrypted manifest. It maps filenames to opaque note IDs and immutable revisions in `daily/v1/notes/<id>/<revision>.enc`. Each revision contains the full text and the preceding remote reference. AES-256-GCM binds each encrypted object to its own URL. Changing the bucket or region requires re-encryption. S3 can observe object counts, sizes, timings and which note IDs change.

Each device remembers the hash and revision it last accepted for each note. If both sides changed, it fetches that exact base and runs macOS `/usr/bin/diff3` on temporary local copies. Independent line edits combine. Conflicting output is discarded, so merge markers never enter your Markdown. A first sync with different contents and no common base also requires review.

When the terminal reports a conflict, open the named note and choose **File → Resolve Sync Conflict**. You can edit the local draft on the right, choose either side, or concatenate both. Cancel leaves the note pending. Quit the editor and sync again. The choice applies only to the exact remote revision reviewed. Another edit on the remote side requires another review. Other notes continue syncing during content conflicts.

Revisions are uploaded first using create-only writes. The manifest is published only if the ETag still matches, with up to three attempts including the first. An interrupted upload can leave unreferenced revisions. Keep all revision objects, including older ones needed by offline devices. No garbage collection runs. Each encrypted object has a 128 MiB limit.

## Operational limits

- This is manual sync for one dedicated folder and one bucket. Only visible, top-level lowercase `.md` files participate. Quit the editor first. The local lock covers application of changes, and unrelated editors can ignore it. A failed run can leave a partial local update. Check both sides and rerun before editing.
- Deletion does not propagate. Missing files return. In-app renames after a successful sync move the note ID and history. External renames can restore the old filename. Conflicting renames stop the run until names agree. Daily associations and cursor positions remain local.
- Local state in `~/Library/Application Support/Daily/Sync` includes plaintext names, hashes and revision IDs. Local notes, history and conflict drafts are readable by your account. Back up the originals and protect the disk. A malicious storage provider can replay an older valid manifest.
- Neither live AWS nor Keychain recovery has been tested. Use disposable data until you have restored the collection on a second device.
