import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
from package_release import APP, ARCHES, ARCHIVE, ARCHIVES, ASSET_NAMES, POOL, STANDALONE, STANDALONES, package

BASH = os.environ.get("BASH_UNDER_TEST") or (shutil.which("bash") if os.name != "nt" else None)


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name)
        self.dist = self.tmp / "dist"
        self.version = package(ROOT, self.dist)

    def test_determinism_multiarch_and_checksums(self):
        second = self.tmp / "second"
        package(ROOT, second)
        self.assertEqual(ARCHES, ("amd64", "arm64", "armv7"))
        expected_summary = []
        for name in ASSET_NAMES:
            for asset in (name, f"{name}.sha256"):
                self.assertEqual((self.dist / asset).read_bytes(), (second / asset).read_bytes())
            checksum = hashlib.sha256((self.dist / name).read_bytes()).hexdigest()
            line = f"{checksum}  {name}\n"
            self.assertEqual((self.dist / f"{name}.sha256").read_bytes(), line.encode())
            expected_summary.append(line)
        self.assertEqual((self.dist / "SHA256SUMS").read_bytes(), "".join(expected_summary).encode())
        self.assertEqual((self.dist / "SHA256SUMS").read_bytes(), (second / "SHA256SUMS").read_bytes())

    def test_archive_contract_all_arches(self):
        for archive_name, standalone_name in zip(ARCHIVES, STANDALONES):
            with tarfile.open(self.dist / archive_name, "r:gz") as archive:
                self.assertEqual(archive.getnames(), ["bin", f"bin/{APP}", f"bin/{POOL}", "VERSION", "LICENSE"])
                self.assertTrue(archive.getmember("bin").isdir())
                for name in (f"bin/{APP}", f"bin/{POOL}", "VERSION", "LICENSE"):
                    member = archive.getmember(name)
                    self.assertTrue(member.isfile())
                    self.assertEqual(member.mode, 0o755 if name.startswith("bin/") else 0o644)
                self.assertEqual(archive.extractfile("VERSION").read(), (ROOT / "VERSION").read_bytes())
                self.assertEqual(archive.extractfile("LICENSE").read(), (ROOT / "LICENSE").read_bytes())
                pool = archive.extractfile(f"bin/{POOL}").read()
                self.assertEqual(pool, (self.dist / standalone_name).read_bytes())
                self.assertEqual(pool, (ROOT / "scripts/vpngate_top20.py").read_bytes())

    def test_version_invariants(self):
        for parent in ("", "scripts"):
            (self.tmp / "sources" / parent).mkdir(exist_ok=True)
        src = self.tmp / "sources"
        for path in ("VERSION", "LICENSE", "scripts/install.sh", "scripts/vpngate_top20.py"):
            shutil.copyfile(ROOT / path, src / path)
        version_file = src / "VERSION"
        version_file.write_bytes(b"0.23.36\n")
        with self.assertRaisesRegex(ValueError, "must not reuse"):
            package(src, self.tmp / "invalid")
        version_file.write_bytes(b"0.0.1\n")
        with self.assertRaisesRegex(ValueError, "do not match"):
            package(src, self.tmp / "invalid")
        self.assertFalse((self.tmp / "invalid").exists())

    def test_packaged_pool_reads_local_state(self):
        state = self.tmp / "state.json"
        state.write_bytes(b'{"config":{"front_protocol":"hy2"}}\n')
        env = {**os.environ, "EGRESS_POOL_DATA_DIR": str(self.tmp)}
        helper = str(self.dist / STANDALONE)
        out = subprocess.check_output([sys.executable, helper, "front-protocol"], env=env, text=True, timeout=10)
        self.assertEqual(out.strip(), "hy2")
        self.assertEqual(state.read_bytes(), b'{"config":{"front_protocol":"hy2"}}\n')

    @unittest.skipUnless(BASH, "set BASH_UNDER_TEST to Git Bash on Windows")
    def test_packaged_main_version(self):
        command = self.tmp / APP
        with tarfile.open(self.dist / ARCHIVE, "r:gz") as archive:
            command.write_bytes(archive.extractfile(f"bin/{APP}").read())
        out = subprocess.check_output([BASH, command.as_posix(), "--version"], text=True, timeout=15)
        self.assertEqual(out.strip(), f"{APP} {self.version}")


if __name__ == "__main__":
    unittest.main()
