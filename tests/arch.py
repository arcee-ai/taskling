"""Optional Arch tests. Run with Python 3.14+, GnuPG and OpenSSL as a regular user."""
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
from tempfile import TemporaryDirectory
import unittest

import install

# A stand-in for a package-owned transaction. It cannot run as root.
ADAPTER = b"""
import os, sys, json, pathlib
assert os.geteuid() != 0
assert sys.argv[1] == '--install' and sys.argv[3] == '--download'
assert sys.argv[2] in ('stable', 'beta')
assert pathlib.Path(sys.argv[4]).name == 'update-arch.json'
assert len(list(pathlib.Path('.').iterdir())) == 8
print('fixture install ' + sys.argv[2])
"""


class Arch(unittest.TestCase):
    @classmethod
    def gpg(cls, *args, data=None):
        return subprocess.check_output(["gpg", "--no-options", "--homedir", cls.keys.name,
                                        "--batch", "--pinentry-mode", "loopback",
                                        "--passphrase", "", *args], input=data)

    @classmethod
    def setUpClass(cls):
        if not os.geteuid():
            raise RuntimeError("Use a regular user")
        cls.keys = TemporaryDirectory(dir="/tmp")
        cls.addClassCleanup(cls.keys.cleanup)
        cls.addClassCleanup(subprocess.run, ["gpgconf", "--homedir", cls.keys.name, "--kill", "all"])
        cls.gpg("--quick-generate-key", "Test Packages", "ed25519", "cert", "1d")
        fingerprints = lambda: [line.split(":")[9] for line in
                                cls.gpg("--with-colons", "--list-keys").decode().splitlines()
                                if line.startswith("fpr:")]
        cls.gpg("--quick-add-key", fingerprints()[0], "ed25519", "sign", "1d")
        cls.primary, cls.signer = fingerprints()
        cls.cert = cls.gpg("--armor", "--export", cls.primary).decode().strip()
        cls.keyring = cls.gpg("--export", cls.primary)
        install.Bootstrap.setUpClass()
        cls.addClassCleanup(install.Bootstrap.tearDownClass)

    def setUp(self):
        self.case = install.Bootstrap()
        self.addCleanup(self.case.doCleanups)
        self.case.setUp()
        self.root = self.case.root
        (self.root / "os-release").write_text("ID=arch\n")
        (self.case.bin / "pacman").symlink_to(self.case.bin / "host")
        (self.case.bin / "gpg").symlink_to(shutil.which("gpg"))
        self.installer = self.root / "installer"
        self.held = self.installer.read_text()
        start = self.held.index("-----BEGIN PGP PUBLIC KEY BLOCK-----")
        end = self.held.index("\nCERTIFICATE", start)
        script = self.held[:start] + self.cert + self.held[end:]
        script = script.replace("ARCH_ENABLED => 0", "ARCH_ENABLED => 1")
        script = script.replace("F3D9B7DA2164D74756F541E6A7A7A8E2BD5C72BE", self.primary)
        script = script.replace("7ECCEF94A1284E372FDD90E7A04088209E1CDF07", self.signer)
        script = script.replace('"/usr/bin/$tool"', f'"{self.case.bin}/$tool"')
        (self.case.bin / "python").symlink_to(sys.executable)
        script = script.replace("run('/usr/bin/python'", f"run('{sys.executable}'")
        self.installer.write_text(script)
        self.fixture()

    def fixture(self, **changes):
        version = changes.get("version", "0.1.0")
        beta = "-" in version
        identity = dict(schema=1, source_sha="a"*40, order=10001001, version=version,
                        channel="beta" if beta else "stable")
        native = version.replace("-beta.", "beta") + "-1"
        fields = ("pkgname = taskling-desktop\npkgver = " + native + "\narch = x86_64\n"
                  "depend = git\ndepend = gtk3>=3\n" + changes.get("extra", ""))
        files = {"update.py": ADAPTER, "arch_release.py": b"# test", "contract.py": b"# test",
                 "package.gpg": self.keyring, "public.pem": (self.case.pin + "\n").encode(),
                 "installed.json": install.encode(identity)}
        if "wrong" in changes:
            files[changes["wrong"]] = b"{}"
        output = io.BytesIO()
        with tarfile.open(fileobj=output, mode="w:zst") as tar:
            def add(name, value):
                info = tarfile.TarInfo(name)
                if "link" in changes and name.endswith("update.py"):
                    info.type, info.linkname = tarfile.SYMTYPE, "bad"
                else:
                    info.size = len(value)
                tar.addfile(info, io.BytesIO(value))
            add(".PKGINFO", fields.encode())
            for name, value in files.items():
                add("usr/lib/taskling-desktop/" + name, value)
            if changes.get("duplicate"):
                add("usr/lib/taskling-desktop/update.py", ADAPTER)
        package = output.getvalue()
        signature = self.gpg("--local-user", self.signer + "!", "--output", "-", "--detach-sign",
                             data=b"wrong" if changes.get("bad_sig") else package)
        rows = []
        for kind, blob in [("pkg.tar.zst", package), ("pkg.tar.zst.sig", signature)]:
            name = f"Taskling-{version}-arch-x86_64.{kind}"
            (self.root / name).write_bytes(blob)
            rows.append(dict(platform="arch", arch="x86_64", kind=kind, name=name, size=len(blob),
                             url=f"https://github.com/arcee-ai/taskling/releases/download/v{version}/{name}",
                             sha256=hashlib.sha256(blob).hexdigest()))
        if changes.get("reverse"):
            rows.reverse()
        payload = install.encode(dict(identity, assets=rows))
        sig = subprocess.check_output(["openssl", "dgst", "-sha256", "-sign", self.case.private],
                                      input=payload)
        envelope = install.encode(dict(payload=install.b64(payload), signature=install.b64(sig)))
        (self.root / "release").write_bytes(payload)
        (self.root / "feed").write_bytes(envelope)
        (self.root / "update-arch.json").write_bytes(envelope)

    def invoke(self, **kw):
        return self.case.invoke(linux=True, arch_test="1", **kw)

    def test_hold(self):
        self.installer.write_text(self.held)
        self.invoke(ok=False, ARCH_ENABLED="1")
        self.assertNotIn("updates/", self.case.calls)

    def test_online(self):
        self.assertIn("fixture install stable", self.invoke())
        self.assertIn("updates/arch/stable.json", self.case.calls)
        self.assertIn("pacman -T -- git gtk3>=3", self.case.calls)

    def test_wrong_channel_and_local_link(self):
        self.invoke(beta=True, ok=False)
        self.assertNotIn("/download/", self.case.calls)
        package = next(self.root.glob("*.pkg.tar.zst"))
        target = package.rename(self.root / "other")
        package.symlink_to(target)
        self.invoke(local=True, ok=False)
        self.assertNotIn("pacman", self.case.calls)
        self.assertTrue(target.is_file())

    def test_local_beta(self):
        self.fixture(version="0.1.1-beta.2")
        self.assertIn("fixture install beta", self.invoke(beta=True, local=True))
        self.assertNotIn("updates/", self.case.calls)
        self.assertNotIn("/download/", self.case.calls)

    def test_decline_missing_deps(self):
        self.assertIn("Missing dependencies: gtk3>=3", self.invoke(ok=False, missing="1"))
        self.assertNotIn("python -IB", self.case.calls)

    def test_recheck_staging(self):
        self.assertIn("Staged file checksum mismatch", self.invoke(ok=False, substitute="1"))

    def test_unapproved_digest(self):
        # Keep the real key and signature check, vary only the reported digest ID.
        wrapper = self.case.bin / "gpg"
        wrapper.unlink()
        wrapper.write_text(f"""#!{sys.executable}
import subprocess, sys
result = subprocess.run([{shutil.which('gpg')!r}, *sys.argv[1:]], stdout=subprocess.PIPE)
if '--verify' in sys.argv:
    for line in result.stdout.decode().splitlines():
        if line.startswith('[GNUPG:] VALIDSIG '):
            parts = line.split()
            parts[9] = '999'
            line = ' '.join(parts)
        print(line)
else:
    sys.stdout.buffer.write(result.stdout)
sys.exit(result.returncode)
""")
        wrapper.chmod(0o700)
        self.assertIn("Unexpected package signer", self.invoke(ok=False))
        self.assertNotIn("pacman", self.case.calls)

    def test_pin_mismatch(self):
        script = self.installer.read_text()
        for pin in (self.primary, self.signer):
            self.installer.write_text(script.replace(pin, "A"*40))
            self.assertIn("Unexpected certificate", self.invoke(ok=False))
            self.assertNotIn("pacman", self.case.calls)

    def test_reject_wrong_input(self):
        for change in (dict(extra="conflict = git\n"), dict(extra="pkgname = other\n"),
                       dict(extra="depend = --ignore\n"), dict(bad_sig=True), dict(reverse=True),
                       dict(link=True), dict(duplicate=True), dict(wrong="public.pem"),
                       dict(wrong="installed.json"), dict(wrong="package.gpg")):
            with self.subTest(change=change):
                shutil.rmtree(self.root / ".taskling-installer", ignore_errors=True)
                self.fixture(**change)
                self.invoke(ok=False)
                self.assertNotIn("pacman", self.case.calls)
                self.assertNotIn("python -IB", self.case.calls)


if __name__ == "__main__":
    unittest.main()
