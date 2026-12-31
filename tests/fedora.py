"""Exercise the held Fedora route without an RPM database or administrator access."""
import hashlib
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest.mock

import install

HOST = 'ID=fedora\nVERSION_ID="45"\nVARIANT_ID=workstation\n'


class Fedora(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if not os.geteuid():
            raise RuntimeError("Use a regular user")
        install.Bootstrap.setUpClass()
        cls.addClassCleanup(install.Bootstrap.tearDownClass)
        keys = TemporaryDirectory(dir="/tmp")
        cls.addClassCleanup(keys.cleanup)
        cls.addClassCleanup(subprocess.run, ["gpgconf", "--homedir", keys.name, "--kill", "all"])
        gpg = ["gpg", "--no-options", "--homedir", keys.name, "--batch", "--pinentry-mode",
               "loopback", "--passphrase", ""]
        subprocess.check_call([*gpg, "--quick-generate-key", "Test RPM", "rsa3072", "sign", "1d"])
        cls.pin, = [line.split(":")[9] for line in subprocess.check_output(
            [*gpg, "--with-colons", "--list-keys"], text=True).splitlines() if line.startswith("fpr:")]
        cls.cert = subprocess.check_output([*gpg, "--armor", "--export", cls.pin])
        directory = Path(keys.name)
        cls.pub, cls.asc, cls.fp = [directory / n for n in ("public.pem", "package.asc", "fingerprint")]
        cls.pub.write_text(install.Bootstrap.pin + "\n")
        cls.asc.write_bytes(cls.cert)
        cls.fp.write_text(cls.pin + "\n")
        cls.helper = [sys.executable, "-B", install.ROOT / "tests/fixture-fedora.py"]
        installer = directory / "out.sh"
        subprocess.check_call([*cls.helper, cls.pub, cls.asc, cls.fp, installer])
        cls.script = installer.read_text()
        assert "PRIVATE KEY" not in cls.script and "ARCH_ENABLED => 0" in cls.script

    def setUp(self):
        self.case = install.Bootstrap()
        self.addCleanup(self.case.doCleanups)
        self.case.setUp()
        root = self.root = self.case.root
        (root / "os-release").write_text(HOST)
        (root / "cert").write_bytes(self.cert)
        (root / "fingerprint").write_text(self.pin)
        (root / "tty").write_text("trust\n")
        host = self.case.bin / "fedora"
        host.write_text(f"#!{sys.executable}\n" + (install.ROOT / "tests/fedora-host.py").read_text())
        host.chmod(0o700)
        (self.case.bin / "sudo").unlink()
        for name in ("rpm", "rpmkeys", "dnf5", "sudo"):
            (self.case.bin / name).symlink_to(host)
        self.installer = root / "installer"
        self.held = self.installer.read_text()
        with unittest.mock.patch.object(install, "INSTALL", self.script):
            self.case.prepare()
        script = self.installer.read_text()
        script = script.replace('"/usr/bin/$tool"', f'"{self.case.bin}/$tool"')
        for path in ("/usr/lib/taskling-desktop/installed.json", "/var/lib/taskling-desktop/ready",
                     "/dev/tty", "/run/ostree-booted", "/sysroot/ostree", "/ostree"):
            script = script.replace("'" + path + "'", f"'{root}/{Path(path).name}'")
        self.installer.write_text(script)
        self.fixture()

    def fixture(self, version="0.1.0", order=10001001, **changes):
        name = f"Taskling-{version}-fedora-x86_64.rpm"
        data = b"synthetic rpm"
        self.package = self.root / name
        self.package.write_bytes(data)
        row = dict(platform="fedora", arch="x86_64", kind="rpm", name=name,
                   url=f"https://github.com/arcee-ai/taskling/releases/download/v{version}/{name}",
                   size=len(data), sha256=hashlib.sha256(data).hexdigest())
        row.update(changes)
        payload = install.encode(dict(schema=1, source_sha=f"{order:040x}", version=version,
                                      channel="beta" if "-" in version else "stable", order=order, assets=[row]))
        sig = subprocess.check_output(["openssl", "dgst", "-sha256", "-sign", self.case.private],
                                      input=payload)
        envelope = install.encode(dict(payload=install.b64(payload), signature=install.b64(sig)))
        (self.root / "release").write_bytes(payload)
        (self.root / "feed").write_bytes(envelope)
        (self.root / "update-fedora.json").write_bytes(envelope)

    def invoke(self, **kw):
        return self.case.invoke(linux=True, fedora_test="1", **kw)

    def test_installer_pins_and_guest_copy(self):
        source = (install.ROOT / "install.sh").read_text()
        self.assertEqual(source, install.INSTALL)
        for switch in ("DOWNLOADS", "ARCH", "FEDORA"):
            self.assertIn(f"use constant {switch}_ENABLED => 0;", source)
        pin = source.split("my $fedora_fingerprint = '")[1].split("'")[0]
        self.assertEqual(pin, "44EFD29D7A93C8F9F878594B8BC21B4E291B391E")
        cert = source.split("<<'FEDORA_KEY';\n")[1].split("\nFEDORA_KEY\n")[0]
        with TemporaryDirectory() as home:
            listing = subprocess.check_output(
                ["gpg", "--no-options", "--homedir", home, "--batch", "--no-autostart",
                 "--with-colons", "--show-keys"], text=True, input=cert + "\n")
        rows = [line.split(":") for line in listing.splitlines()]
        self.assertEqual([r[9] for r in rows if r[0] == "fpr"], [pin])
        key, = [r for r in rows if r[0] in ("pub", "sub", "sec", "ssb")]
        self.assertEqual((key[0], key[2], key[3]), ("pub", "3072", "1"))
        self.assertNotIn(key[1], ("r", "e", "d", "i"))
        self.assertIn("s", key[11])

        # Compare the complete projection, including the unchanged Arch key.
        feed = source.split("<<'PEM';\n")[1].split("\nPEM\n")[0]
        expected = source.replace(feed, self.case.pin).replace(pin, self.pin)
        expected = expected.replace(cert, self.cert.decode().strip())
        expected = expected.replace("DOWNLOADS_ENABLED => 0", "DOWNLOADS_ENABLED => 1")
        expected = expected.replace("FEDORA_ENABLED => 0", "FEDORA_ENABLED => 1")
        self.assertEqual(self.script, expected)

        original_feed, original_cert, original_pin = [self.root / n for n in ("feed.pem", "rpm.asc", "pin")]
        original_feed.write_text(feed + "\n")
        original_cert.write_text(cert + "\n")
        original_pin.write_text(pin + "\n")
        for args in ((original_feed, self.asc, self.fp), (self.pub, original_cert, original_pin)):
            out = self.root / "unused"
            result = subprocess.run([*self.helper, *args, out], capture_output=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse(out.exists())

    def test_public_inputs_only(self):
        output = self.root / "new"
        for key, pin in [(self.case.private, self.fp), (self.pub, self.root / "wrong")]:
            (self.root / "wrong").write_text("F"*40)
            r = subprocess.run([*self.helper, key, self.asc, pin, output], capture_output=True)
            self.assertNotEqual(r.returncode, 0)
            self.assertFalse(output.exists())

    def test_hold_and_unsupported_hosts(self):
        script = self.installer.read_text()
        for arch in (0, 1):
            self.installer.write_text(self.held.replace("ARCH_ENABLED => 0", f"ARCH_ENABLED => {arch}"))
            self.invoke(ok=False, FEDORA_ENABLED="1")
            self.assertNotIn("updates/", self.case.calls)
        self.installer.write_text(script)
        for value in ("ID=fedora", HOST.replace("workstation", "silverblue"), HOST.replace("45", "44")):
            (self.root / "os-release").write_text(value)
            self.invoke(ok=False)
            self.assertNotIn("updates/", self.case.calls)
        (self.root / "os-release").write_text(HOST)
        self.assertIn("Fedora Workstation 45 x86-64", self.invoke(ok=False, arch="aarch64"))
        self.assertNotIn("updates/", self.case.calls)
        self.assertNotIn("sudo ", self.case.calls)
        self.installer.write_text(script.replace("ARCH_ENABLED => 0", "ARCH_ENABLED => 1"))
        for other in ("ID=arch\n", "ID=ubuntu\nVERSION_ID=24.04\n"):
            (self.root / "os-release").write_text(other)
            self.invoke(ok=False, arch="aarch64")
            self.assertNotIn("updates/", self.case.calls)
        (self.root / "os-release").write_text(HOST)
        (self.root / "ostree-booted").touch()
        self.invoke(ok=False)
        self.assertNotIn("updates/", self.case.calls)

    def test_first_install_then_rerun(self):
        text = self.invoke()
        self.assertIn("system-wide RPM trust", text)
        self.assertIn(self.pin, text)
        self.assertIn("Open Taskling", text)
        calls = self.case.calls
        self.assertIn("updates/fedora/stable.json", calls)
        self.assertLess(calls.index("--checksig"), calls.index("sudo "))
        self.assertLess(calls.index("sudo /usr/bin/rpmkeys --import"), calls.index("sudo /usr/bin/dnf5"))
        self.invoke()
        self.assertNotIn("sudo ", self.case.calls)
        self.assertNotIn("/download/", self.case.calls)
        self.fixture("0.1.1", 10001002)
        self.assertIn("Keeping Taskling", self.invoke())
        self.assertNotIn("sudo ", self.case.calls)
        self.fixture()
        self.invoke(ok=False)
        self.assertNotIn("sudo ", self.case.calls)

    def test_local_beta_already_trusted_both_routes_enabled(self):
        self.installer.write_text(self.installer.read_text().replace("ARCH_ENABLED => 0", "ARCH_ENABLED => 1"))
        self.fixture("0.1.1-beta.1")
        (self.root / "trusted").touch()
        (self.root / "tty").write_text("\n")
        self.assertNotIn("Type trust", self.invoke(beta=True, local=True))
        for call in ("updates/", "/download/", "sudo /usr/bin/rpmkeys"):
            self.assertNotIn(call, self.case.calls)
        self.fixture()
        self.invoke(ok=False)
        self.assertNotIn("sudo ", self.case.calls)

    def test_trust_cancelled(self):
        for answer in ("", "\n", "yes\n"):
            (self.root / "tty").write_text(answer)
            self.assertIn("Cancelled", self.invoke(ok=False))
            self.assertNotIn("sudo ", self.case.calls)
        (self.root / "tty").unlink()
        self.assertIn("interactive terminal", self.invoke(ok=False))
        self.assertNotIn("sudo ", self.case.calls)

    def test_reject_before_privilege(self):
        self.invoke(ok=False, beta=True)
        self.assertNotIn("/download/", self.case.calls)
        for env in (dict(bad_sig="1"), dict(unsigned="1"), dict(obsoletes="1"), dict(wrong_key="B"*40),
                    dict(header="taskling-desktop (none) 0.2.0 10001001 x86_64 git:" + f"{10001001:040x}"),
                    dict(header="taskling-desktop 1 0.1.0 10001001 x86_64 git:" + f"{10001001:040x}"),
                    dict(header="taskling-desktop (none) 0.1.0 10001001 x86_64 git:" + "b"*40)):
            self.invoke(ok=False, **env)
            self.assertNotIn("sudo ", self.case.calls)
        self.package.write_bytes(b"X"*self.package.stat().st_size)
        self.invoke(ok=False, local=True)
        self.assertNotIn("--checksig", self.case.calls)
        self.package.unlink()
        self.assertIn("Cannot open local package", self.invoke(ok=False, local=True))
        self.assertNotIn("sudo ", self.case.calls)
        self.package.symlink_to(self.root / "asset")
        self.invoke(ok=False, local=True)
        self.assertNotIn("sudo ", self.case.calls)
        self.fixture("0.1.1", 10001002, platform="arch")
        self.invoke(ok=False)
        self.assertNotIn("/download/", self.case.calls)

    def test_staging_and_host_key_recheck(self):
        for name in ("taskling-desktop.rpm", "package.asc"):
            self.assertIn("checksum mismatch", self.invoke(ok=False, change=name))
            self.assertNotIn("sudo /usr/bin/rpmkeys", self.case.calls)
            self.assertIn("sudo /usr/bin/rmdir", self.case.calls)
        self.assertIn("not trusted", self.invoke(ok=False, ignore_import="1"))
        self.assertNotIn("sudo /usr/bin/dnf5", self.case.calls)

    def test_declined_plan_and_incomplete_install(self):
        self.invoke(ok=False, decline="1")
        self.assertTrue((self.root / "trusted").exists())
        self.assertFalse((self.root / "installed").exists())
        self.assertIn("needs repair", self.invoke(ok=False, broken="1"))
        self.assertNotIn("sudo /usr/bin/rpmkeys", self.case.calls)
        self.invoke(ok=False)
        self.assertNotIn("sudo ", self.case.calls)


if __name__ == "__main__":
    unittest.main()
