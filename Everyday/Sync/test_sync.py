import json
import zlib
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from cryptography.exceptions import InvalidTag
from sync import sync, scan, S3, seal, unseal, merge_text, validate, ConcurrentWrite, history, digest


class Cloud:
    url = "https://example.invalid/snapshot"
    blob = None
    tag = None
    fail = False

    def __init__(self):
        self.objects = {}
        self.before_put = None
        self.writes = 0

    def request(self, payload=None, etag=None, *, revision=None):
        if revision:
            if payload is None:
                return self.objects.get(revision), None
            if revision in self.objects:
                raise ConcurrentWrite()
            self.objects[revision] = payload
            return
        if payload is None:
            return self.blob, self.tag
        if self.before_put:
            callback, self.before_put = self.before_put, None
            callback()
        if etag != self.tag or self.fail:
            raise ConcurrentWrite("Concurrent write")
        self.blob = payload
        self.writes += 1
        self.tag = str(self.writes)


class SyncTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.a = self.root/"a"
        self.b = self.root/"b"
        self.a.mkdir()
        self.b.mkdir()
        self.cloud = Cloud()
        self.key = bytes(range(32))

    def run_sync(self,folder):
        sync(folder,self.cloud,self.key,self.root/(folder.name+".json"))

    def test_roundtrip(self):
        f = self.a/"hello.md"
        f.write_text("private content")
        self.run_sync(self.a)
        self.assertNotIn(b"private content",self.cloud.blob)
        self.assertNotIn(b"hello.md",self.cloud.blob)
        self.run_sync(self.b)
        self.assertEqual(scan(self.a),scan(self.b))
        (self.b/"hello.md").write_text("revised")
        self.run_sync(self.b)
        self.run_sync(self.a)
        self.assertEqual(f.read_text(),"revised")
        f.write_text("from A")
        (self.b/"hello.md").write_text("from B")
        self.run_sync(self.a)
        self.run_sync(self.b)
        self.run_sync(self.a)
        self.assertEqual(f.read_text(), "from A")
        self.assertEqual((self.b/"hello.md").read_text(), "from B")
        directory = history(self.b, "hello.md", self.root/"History")
        marker = directory/"conflict.json"
        self.assertEqual(json.loads(marker.read_bytes())["remote"], "from A")
        versions = {zlib.decompress(p.read_bytes(), -15) for p in directory.glob("*.deflate")}
        self.assertTrue({b"from A", b"from B"} <= versions)
        marker.rename(directory/"resolved.json")
        self.run_sync(self.b)
        self.run_sync(self.a)
        self.assertEqual(f.read_text(), "from B")

    def test_merge(self):
        self.assertEqual(merge_text("A\nb\nc", "a\nb\nc", "a\nb\nC"), "A\nb\nC")
        self.assertIsNone(merge_text("a\nb", "a", "a\nc"))
        self.assertIsNone(merge_text("one", None, "two"))
        self.assertIsNone(merge_text("", "original", "edit"))
        self.assertEqual(merge_text("☃", "", "☃"), "☃")

    def test_retry_merges_and_skips_unchanged(self):
        (self.a/"one.md").write_text("a\nb\nc\n")
        (self.a/"stable.md").write_text("untouched")
        self.run_sync(self.a)
        self.run_sync(self.b)
        (self.a/"one.md").write_text("A\nb\nc\n")
        (self.b/"one.md").write_text("a\nb\nC\n")
        self.cloud.before_put = lambda: self.run_sync(self.b)
        self.run_sync(self.a)
        self.assertEqual((self.a/"one.md").read_text(), "A\nb\nC\n")
        self.assertEqual(len(self.cloud.objects), 5)
        self.run_sync(self.b)
        self.assertEqual(scan(self.a), scan(self.b))
        self.assertEqual(len(self.cloud.objects), 5)

    def test_legacy(self):
        old = {"a.md": "before"}
        self.cloud.request(seal(self.key, self.cloud.url.encode(), old))
        (self.root/"a.json").write_text(json.dumps({"a.md": digest(b"before")}))
        (self.a/"a.md").write_text("after")
        with self.assertRaisesRegex(RuntimeError, "upgrade"):
            self.run_sync(self.a)
        sync(self.a, self.cloud, self.key, self.root/"a.json", upgrade=True)
        self.run_sync(self.b)
        self.assertEqual(scan(self.b), {"a.md": "after"})
        with self.assertRaises(ValueError):
            unseal(self.key, self.cloud.url.encode(), self.cloud.blob)

    def test_wrong_revision_fails_closed(self):
        (self.a/"x.md").write_text("first")
        (self.a/"y.md").write_text("second")
        self.run_sync(self.a)
        x,y = self.cloud.objects
        self.cloud.objects[x] = self.cloud.objects[y]
        with self.assertRaises(InvalidTag):
            self.run_sync(self.b)
        del self.cloud.objects[x]
        with self.assertRaises(RuntimeError):
            self.run_sync(self.b)
        self.assertFalse((self.root/"b.json").exists())
        self.assertEqual(scan(self.b), {})

    def test_local_change_during_publish(self):
        f = self.a/"a.md"
        f.write_text("one")
        self.cloud.before_put = lambda: f.write_text("two")
        with self.assertRaises(RuntimeError):
            self.run_sync(self.a)
        self.assertEqual(f.read_text(), "two")
        self.assertFalse((self.root/"a.json").exists())


    def test_rename_and_remote_edit(self):
        (self.a/"old.md").write_text("original")
        self.run_sync(self.a)
        self.run_sync(self.b)
        (self.a/"old.md").rename(self.a/"new.md")
        history(self.a,"old.md",self.root/"History").rename(history(self.a,"new.md",self.root/"History"))
        (self.b/"old.md").write_text("other edit")
        self.run_sync(self.b)
        self.run_sync(self.a)
        self.run_sync(self.b)
        self.assertEqual(scan(self.a), {"new.md": "other edit"})
        self.assertEqual(scan(self.a), scan(self.b))
        self.assertEqual(len(self.cloud.objects), 2)

    def test_unresolved_does_not_block_other_notes(self):
        (self.a/"a.md").write_text("one")
        (self.b/"a.md").write_text("two")
        self.run_sync(self.a)
        self.run_sync(self.b)
        marker = history(self.b, "a.md", self.root/"History")/"conflict.json"
        (self.b/"other.md").write_text("safe")
        self.run_sync(self.b)
        self.run_sync(self.a)
        self.assertEqual(scan(self.a), {"a.md":"one", "other.md":"safe"})
        self.assertTrue(marker.exists())
        marker.rename(marker.with_name("resolved.json"))
        (self.a/"a.md").write_text("new remote")
        self.run_sync(self.a)
        self.run_sync(self.b)
        self.assertEqual(json.loads(marker.read_bytes())["remote"], "new remote")
        self.assertEqual((self.b/"a.md").read_text(), "two")

    def test_interrupted_apply(self):
        (self.a/"a.md").write_text("one")
        self.run_sync(self.a)
        with patch("sync.atomic", side_effect=OSError("disk full")):
            with self.assertRaises(OSError):
                self.run_sync(self.b)
        self.assertFalse((self.root/"b.json").exists())
        self.run_sync(self.b)
        self.assertEqual(scan(self.b),scan(self.a))

    def test_tampering(self):
        blob = seal(self.key,b"a",{"notes.md":"Hello"})
        for ctx, data in [(b"wrong",blob),(b"a",blob[:-1]+bytes([blob[-1]^1]))]:
            with self.assertRaises(InvalidTag):
                unseal(self.key,ctx,data)

    def test_names(self):
        for name in ["../foo.md","/foo.md","evil.txt",".hidden.md","a:b.md"]:
            with self.assertRaises(ValueError):
                validate({name:"x"})
        with self.assertRaises(ValueError):
            validate({"a.md":"x","A.md":"y"})

    def test_race(self):
        self.cloud.fail = True
        (self.a/"a.md").write_text("original")
        with self.assertRaises(RuntimeError):
            self.run_sync(self.a)
        self.assertFalse((self.root/"a.json").exists())
        self.assertEqual(scan(self.a),{"a.md":"original"})

    def test_malformed_manifest(self):
        for refs in ({"a.md":"../outside"}, {"a.md": "a"*32 + "/" + "f"*32, "b.md": "a"*32 + "/" + "0"*32}):
            self.cloud.blob = seal(self.key, self.cloud.url.encode(), {"format":2, "notes":refs})
            with self.assertRaises(ValueError):
                self.run_sync(self.a)
            self.assertEqual(scan(self.a), {})

    def test_request(self):
        from botocore.credentials import Credentials
        from botocore.auth import S3SigV4Auth
        c = S3.__new__(S3)
        c.curl = "curl"
        c.url = "https://example.s3.us-west-2.amazonaws.com/daily/v1/snapshot.bin"
        c.signer = S3SigV4Auth(Credentials("test","dummy"),"s3","us-west-2")
        with patch("subprocess.check_output",return_value=b"200") as call:
            c.request(b"opaque",'"abc"')
            args = call.call_args.args[0]
            headers = call.call_args.kwargs["input"]
            self.assertIn("X25519MLKEM768",args)
            self.assertIn(b'If-Match: "abc"',headers)
            self.assertIn(b'Authorization: AWS4-HMAC-SHA256',headers)
            self.assertIn(b'X-Amz-Content-SHA256:',headers)
        ref = "a"*32 + "/" + "b"*32
        with patch("subprocess.check_output", return_value=b"412") as call:
            with self.assertRaises(ConcurrentWrite):
                c.request(b"encrypted", revision=ref)
            self.assertIn("https://example.s3.us-west-2.amazonaws.com/daily/v1/notes/" + ref + ".enc", call.call_args.args[0])
            self.assertIn(b"If-None-Match: *", call.call_args.kwargs["input"])
        with patch("subprocess.check_output", return_value=b"403"):
            with self.assertRaisesRegex(RuntimeError, "403"):
                c.request(b"manifest", '"abc"')
