"""Optional, explicit, two-way encrypted note sync for a dedicated Everyday directory."""
import argparse
import base64
import fcntl
import getpass
import hashlib
import json
import os
from pathlib import Path
import re
import secrets
import subprocess
import tempfile
import time
import unicodedata
import uuid
import zlib

from botocore.auth import S3SigV4Auth
from botocore.awsrequest import AWSRequest
import botocore.session
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

OBJECT = "daily/v1/snapshot.bin"
LIMIT = 128 * 1024 * 1024


def digest(data):
    return hashlib.sha256(data).hexdigest()


def encode(data):
    return json.dumps(data, ensure_ascii=False, sort_keys=True).encode()


def seal(key, context, notes):
    nonce = secrets.token_bytes(12)
    return nonce + AESGCM(key).encrypt(nonce, encode(notes), context)


def decrypt(key, context, data):
    return json.loads(AESGCM(key).decrypt(data[:12], data[12:], context))


def unseal(key, context, data):
    notes = decrypt(key, context, data)
    validate(notes)
    return notes


def validate(notes):
    if not isinstance(notes, dict):
        raise ValueError("Invalid snapshot")
    seen = set()
    for name, body in notes.items():
        normalized = unicodedata.normalize("NFC", name).casefold()
        if (not name.endswith(".md") or name.startswith(".") or "/" in name or ":" in name
                or any(ord(c) < 32 for c in name) or len(name.encode()) > 255
                or not isinstance(body, str) or normalized in seen):
            raise ValueError("Unsafe or colliding Markdown filenames")
        seen.add(normalized)


def scan(root):
    result = {}
    for f in root.iterdir():
        if f.name.startswith(".") or f.suffix != ".md":
            continue
        if f.is_symlink() or not f.is_file():
            raise ValueError("Non-regular Markdown file in notes folder")
        result[f.name] = f.read_bytes().decode("utf-8")
    validate(result)
    return result


class ConcurrentWrite(RuntimeError):
    pass


def merge_text(local, base, remote):
    if local == remote or remote == base:
        return local
    if local == base:
        return remote
    if base is None or any("\0" in text for text in (local, base, remote)):
        return None
    with tempfile.TemporaryDirectory() as folder:
        paths = []
        for name, text in zip(("local", "base", "remote"), (local, base, remote)):
            path = Path(folder) / name
            path.write_bytes(text.encode())
            paths.append(path)
        result = subprocess.run(["/usr/bin/diff3", "-m", *paths], stdout=subprocess.PIPE)
        if result.returncode == 1:
            return None
        result.check_returncode()
        return result.stdout.decode()


def atomic(path, data, *, create=False):
    temp = tempfile.NamedTemporaryFile(dir=path.parent, delete=False)
    try:
        with temp:
            temp.write(data)
            temp.flush()
            os.fsync(temp.fileno())
        if create:
            os.link(temp.name, path)
        else:
            os.replace(temp.name, path)
    finally:
        Path(temp.name).unlink(missing_ok=True)


class S3:
    def __init__(self, bucket, region, profile, curl):
        if not re.fullmatch("[a-z0-9][a-z0-9-]{1,61}[a-z0-9]", bucket) or not re.fullmatch("[a-z0-9-]+", region):
            raise ValueError("Use a DNS-compatible bucket without dots and an AWS region")
        self.url = f"https://{bucket}.s3.{region}.amazonaws.com/{OBJECT}"
        self.region = region
        self.curl = curl
        version = subprocess.check_output([curl,"-V"], text=True).splitlines()[0]
        if not re.search(r"OpenSSL/3\.([5-9]|[1-9][0-9]+)\.", version):
            raise ValueError("Use a curl build linked to OpenSSL 3.5+ (3.x)")
        creds = botocore.session.Session(profile=profile).get_credentials()
        if creds is None:
            raise ValueError("No AWS credentials")
        self.signer = S3SigV4Auth(creds.get_frozen_credentials(), "s3", region)

    def request(self, payload=None, etag=None, *, revision=None):
        url = revision_url(self, revision) if revision else self.url
        method = "GET" if payload is None else "PUT"
        headers = {}
        if payload is not None:
            headers["If-Match" if etag else "If-None-Match"] = etag or "*"
        req = AWSRequest(method=method, url=url, data=payload, headers=headers)
        self.signer.add_auth(req)
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            args = [self.curl,"-q","--silent","--show-error","--proto","=https","--noproxy","*",
                    "--tlsv1.3","--tls-max","1.3","--curves","X25519MLKEM768","--max-time","90",
                    "--max-filesize",str(LIMIT),"--header","@-","--dump-header",str(root/"headers"),
                    "--output",str(root/"body"),"--write-out","%{http_code}","--url",url]
            if payload is not None:
                (root/"upload").write_bytes(payload)
                args += ["--upload-file",str(root/"upload")]
            signed = "".join(f"{k}: {v}\n" for k,v in req.headers.items())
            code = subprocess.check_output(args, input=signed.encode()).decode()
            if code == "404" and method == "GET":
                return None, None
            if code in ("409", "412") and method == "PUT":
                raise ConcurrentWrite("S3 changed during upload. Retry sync.")
            if code != "200":
                raise RuntimeError(f"S3 {method} returned {code}. Check permissions or retry after a concurrent update.")
            if method == "GET":
                match = re.search(r'(?im)^etag:\s*("[a-f0-9-]+")\s*$', (root/"headers").read_text())
                if not match:
                    raise ValueError("Missing ETag")
                return (root/"body").read_bytes(), match.group(1)
            return None, None


def revision_url(cloud, ref):
    if not isinstance(ref, str) or not re.fullmatch(r"[0-9a-f]{32}/[0-9a-f]{32}", ref):
        raise ValueError("Invalid note revision")
    return cloud.url.rsplit("/", 1)[0] + "/notes/" + ref + ".enc"


def manifest(cloud, snapshot):
    if not isinstance(snapshot, dict) or snapshot.get("format") != 2:
        validate(snapshot)
        return None
    refs = snapshot["notes"]
    validate(refs)
    ids = set()
    for ref in refs.values():
        revision_url(cloud, ref)
        note_id = ref.split("/")[0]
        if note_id in ids:
            raise ValueError("Duplicate note ID")
        ids.add(note_id)
    return refs


def fetch(cloud, key, ref):
    url = revision_url(cloud, ref)
    blob, _ = cloud.request(revision=ref)
    if blob is None:
        raise RuntimeError("Missing encrypted note revision")
    text = decrypt(key, url.encode(), blob)["body"]
    if not isinstance(text, str):
        raise ValueError("Invalid note content")
    return text


def publish(cloud, key, ref, text, parent):
    url = revision_url(cloud, ref).encode()
    data = seal(key, url, {"body": text, "parent": parent})
    if len(data) > LIMIT:
        raise ValueError("Encrypted object exceeds 128 MiB")
    cloud.request(data, revision=ref)


def history(root, name, support):
    path = unicodedata.normalize("NFC", str(root.resolve() / name))
    directory = support / digest(path.encode())
    if directory.is_symlink():
        raise ValueError("Unsafe history directory")
    return directory


def checkpoint(directory, text):
    directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    path = directory / f"{time.time_ns() // 1000000}-{uuid.uuid4()}.deflate"
    atomic(path, zlib.compress(text.encode(), wbits=-15))


def sync(root, cloud, key, state, *, upgrade=False, support=None):
    support = support or state.parent / "History"
    context = cloud.url.encode()
    local = scan(root)
    prior = state.read_bytes() if state.exists() else None
    old = json.loads(prior) if prior else {}
    if old.get("format") == 2:
        accepted = old["notes"]
        validate({name: item["hash"] for name, item in accepted.items()})
        for item in accepted.values():
            if item.get("ref"):
                revision_url(cloud, item["ref"])
    else:
        validate(old)
        accepted = {name: {"hash": value} for name, value in old.items()}

    for attempt in range(3):
        blob, tag = cloud.request()
        if blob is None and prior is not None:
            raise RuntimeError("Remote snapshot disappeared. Check the bucket before continuing.")
        snapshot = decrypt(key, context, blob) if blob is not None else {"format": 2, "notes": {}}
        refs = manifest(cloud, snapshot)
        legacy = refs is None
        if legacy and not upgrade:
            raise RuntimeError("Back up both copies, upgrade all clients and rerun with --upgrade.")
        if legacy:
            refs = {}
        if scan(root) != local:
            raise RuntimeError("Local notes changed. Retry sync.")
        try:
            plan = reconcile(root, cloud, key, local, accepted, refs, snapshot if legacy else {}, support)
            updated = plan[0]
            if updated != refs or legacy or blob is None:
                result = {"format": 2, "notes": updated}
                manifest(cloud, result)
                payload = seal(key, context, result)
                if len(payload) > LIMIT:
                    raise ValueError("Manifest exceeds 128 MiB")
                if scan(root) != local:
                    raise RuntimeError("Local notes changed. Retry sync.")
                cloud.request(payload, tag)
            break
        except ConcurrentWrite:
            if attempt == 2:
                raise

    fd = os.open(root, os.O_RDONLY)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if scan(root) != local or (state.read_bytes() if state.exists() else None) != prior:
            raise RuntimeError("Folder or sync state changed. Retry sync.")
        return apply(root, support, state, local, *plan)
    finally:
        os.close(fd)


def align_names(root, support, local, accepted, refs):
    # In-app renames move the history directory, including the synced note ID.
    remote_names = {ref.split("/")[0]: name for name, ref in refs.items()}
    local_names = {}
    for name in local:
        marker = history(root, name, support) / "id"
        if marker.exists():
            note_id = marker.read_text()
            if note_id in local_names:
                raise ValueError("Two local files have the same note ID")
            local_names[note_id] = name
    renames = {}
    for old, item in list(accepted.items()):
        if not item.get("ref"):
            continue
        note_id = item["ref"].split("/")[0]
        remote = remote_names.get(note_id)
        if not remote:
            raise RuntimeError("A tracked note is missing from the remote manifest.")
        here = local_names.get(note_id, old)
        if here == remote == old:
            continue
        if old not in (here, remote) and here != remote:
            raise RuntimeError("Both devices renamed the same note. Choose the same name on both.")
        target = remote if here == old else here
        if (target in accepted or (target != remote and target in refs)
                or (target != here and target in local) or (here != old and old in local)):
            raise RuntimeError("Rename collision. Resolve the note names before syncing.")
        if here != target and here in local:
            renames[target] = here
            local[target] = local.pop(here)
        refs[target] = refs.pop(remote)
        accepted[target] = accepted.pop(old)
    return renames


def reconcile(root, cloud, key, local, accepted, refs, legacy, support):
    local, accepted, refs = dict(local), dict(accepted), dict(refs)
    renames = align_names(root, support, local, accepted, refs)
    updated = dict(refs)
    next_state = dict(accepted)
    writes, conflicts = {}, {}
    validate({**local, **refs, **legacy})
    for name in sorted(local.keys() | refs.keys() | legacy.keys()):
        ref = refs.get(name)
        previous = accepted.get(name, {})
        base_ref = previous.get("ref")
        body = local.get(name)
        directory = history(root, renames.get(name, name), support)
        resolved = directory / "resolved.json"
        pending = directory / "conflict.json"
        if ref and ref == base_ref and body is not None and previous["hash"] == digest(body.encode()):
            continue
        remote = fetch(cloud, key, ref) if ref else legacy.get(name)
        if body is None:
            merged = remote
        elif remote is None or body == remote:
            merged = body
        elif resolved.exists():
            merged = body if json.loads(resolved.read_bytes()).get("ref") == ref and ref else None
        elif pending.exists():
            merged = None
        elif previous.get("hash") == digest(body.encode()):
            merged = remote
        elif previous.get("hash") == digest(remote.encode()):
            merged = body
        else:
            base = fetch(cloud, key, base_ref) if base_ref else None
            merged = merge_text(body, base, remote)
        if not ref or (merged is not None and merged != remote):
            note_id = ref.split("/")[0] if ref else uuid.uuid4().hex
            parent = ref
            ref = note_id + "/" + uuid.uuid4().hex
            publish(cloud, key, ref, remote if merged is None else merged, parent)
            updated[name] = ref
        if merged is None:
            conflicts[name] = {"remote": remote, "ref": ref}
            continue
        next_state[name] = {"hash": digest(merged.encode()), "ref": ref}
        if body != merged:
            writes[name] = merged
    return updated, next_state, writes, conflicts, renames


def apply(root, support, state, local, refs, next_state, writes, conflicts, renames):
    for new, old in renames.items():
        source = history(root, old, support)
        target = history(root, new, support)
        if target.exists() or (root/new).exists() or (root/old).is_symlink():
            raise RuntimeError("Local rename collision")
        os.link(root/old, root/new, follow_symlinks=False)
        try:
            if source.exists():
                source.rename(target)
        except OSError:
            (root/new).unlink()
            raise
        (root/old).unlink()
        local[new] = local.pop(old)
    for name, record in conflicts.items():
        directory = history(root, name, support)
        marker = directory / "conflict.json"
        if not marker.exists() or marker.read_bytes() != encode(record):
            checkpoint(directory, record["remote"])
            checkpoint(directory, local[name])
        atomic(directory / "conflict.json", encode(record))
        (directory / "resolved.json").unlink(missing_ok=True)
    for name, text in writes.items():
        file = root / name
        if name in local:
            checkpoint(history(root, name, support), local[name])
            if file.is_symlink() or file.read_bytes() != local[name].encode():
                raise RuntimeError("Local edits detected")
            atomic(file, text.encode())
        else:
            atomic(file, text.encode(), create=True)
    for name in refs.keys() - conflicts.keys():
        directory = history(root, name, support)
        directory.mkdir(mode=0o700, parents=True, exist_ok=True)
        identity = directory / "id"
        note_id = refs[name].split("/")[0]
        if not identity.exists() or identity.read_text() != note_id:
            atomic(identity, note_id.encode())
        for marker in ("conflict.json", "resolved.json"):
            (directory / marker).unlink(missing_ok=True)
    atomic(state, encode({"format": 2, "notes": next_state}))
    print(f"Synced {len(refs) - len(conflicts)} notes. Unresolved conflicts: {len(conflicts)}")
    return conflicts


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--upgrade", action="store_true", help="Replace the legacy snapshot with a per-note manifest")
    parser.add_argument("--folder", type=Path, required=True)
    parser.add_argument("--bucket", required=True)
    parser.add_argument("--region", required=True)
    parser.add_argument("--profile", default="default")
    parser.add_argument("--curl", required=True)
    args = parser.parse_args()
    root = args.folder.expanduser().resolve(strict=True)
    if not root.is_dir() or root == Path.home() or root == Path("/"):
        parser.error("Choose a dedicated notes folder")
    os.umask(0o077)
    answer = input(f"Sync every top-level visible .md file in {root} with s3://{args.bucket}/{OBJECT}? Type sync: ")
    if answer != "sync":
        return
    from keyring.backends.macOS import Keyring
    store = Keyring()
    cloud = S3(args.bucket, args.region, args.profile, args.curl)
    account = digest(cloud.url.encode())
    secret = store.get_password("DailySnapshot",account)
    if not secret:
        blob, _ = cloud.request()
        if blob is None:
            secret = base64.b64encode(secrets.token_bytes(32)).decode()
            print("Save this recovery key privately before continuing. Clear terminal scrollback afterward.")
            print(secret)
            if getpass.getpass("Repeat recovery key: ").strip() != secret:
                raise ValueError("Keys did not match")
        else:
            secret = getpass.getpass("Recovery key: ").strip()
            manifest(cloud, decrypt(base64.b64decode(secret, validate=True), cloud.url.encode(), blob))
        store.set_password("DailySnapshot",account,secret)
    key = base64.b64decode(secret, validate=True)
    if len(key) != 32:
        raise ValueError("Expected a 256-bit key")
    support = Path.home()/"Library/Application Support/Daily/Sync"
    support.mkdir(mode=0o700, parents=True, exist_ok=True)
    conflicts = sync(root, cloud, key, support / (account + digest(str(root).encode()) + ".json"), upgrade=args.upgrade,
         support=Path.home()/"Library/Application Support/Everyday/History")
    for name in conflicts:
        print(f"Open {name!r} and choose File > Resolve Sync Conflict, then sync again.")


if __name__ == "__main__":
    main()
