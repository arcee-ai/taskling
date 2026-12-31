"""Run with python3 tests/install.py. All inputs and native commands are disposable."""
import base64
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

ROOT = Path(__file__).resolve().parents[1]
INSTALL = (ROOT / "install.sh").read_text()
COMMAND = (ROOT / "README.md").read_text().split("```sh\n")[1].splitlines()[0]
EXAMPLES = Path(os.environ["SIGNED_EXAMPLES"]) if "SIGNED_EXAMPLES" in os.environ else None


def encode(data):
    return json.dumps(data, sort_keys=True, separators=(",", ":")).encode()


def b64(data):
    return base64.b64encode(data).decode()


class Bootstrap(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.keys = TemporaryDirectory()
        cls.private = Path(cls.keys.name) / "key"
        subprocess.run(["openssl", "genrsa", "-out", cls.private, "2048"], check=True,
                       stderr=subprocess.DEVNULL)
        cls.pin = subprocess.check_output(["openssl", "rsa", "-in", cls.private, "-pubout"],
                                          stderr=subprocess.DEVNULL).decode().strip()

    @classmethod
    def tearDownClass(cls):
        cls.keys.cleanup()

    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.bin = self.root / "bin"
        self.bin.mkdir()
        host = self.bin / "host"
        host.write_text(f"#!{sys.executable}\n" + (ROOT / "tests/host.py").read_text())
        host.chmod(0o700)
        for name in ("curl wget uname sw_vers dpkg dpkg-deb dpkg-query sudo ditto codesign "
                     "syspolicy_check spctl osascript lsregister").split():
            (self.bin / name).symlink_to(host)
        (self.root / "os-release").write_text('ID=ubuntu\nVERSION_ID="24.04"\n')
        self.prepare()
        self.release()

    def prepare(self, pin=None, *, enabled=True):
        # Patch only a temporary copy. Shipped installs have no test mode or pin override.
        prefix, rest = INSTALL.split("<<'PEM';\n")
        source = prefix + "<<'PEM';\n" + (pin or self.pin) + "\nPEM\n" + rest.split("\nPEM\n")[1]
        if not enabled:
            source = source.replace("use constant DOWNLOADS_ENABLED => 1;", "use constant DOWNLOADS_ENABLED => 0;")
        source = source.replace("PATH=/usr/bin:/bin:/usr/sbin:/sbin", f"PATH={self.bin}:/usr/bin:/bin")
        source = source.replace("/usr/lib/os-release", str(self.root / "os-release"))
        source = source.replace("'/Applications/Taskling.app'", f"'{self.root}/system/Taskling.app'")
        source = source.replace("/System/Library/Frameworks/CoreServices.framework/Frameworks/"
                                "LaunchServices.framework/Support/lsregister", "lsregister")
        source = source.replace("/usr/bin/curl", str(self.bin / "curl"))
        (self.root / "installer").write_text(source)

    def release(self, version="0.1.0", order=10001001, mutate=None):
        channel = "beta" if "-" in version else "stable"
        data = b"fake package"
        rows = []
        for os_name, arch, kind in [("macos", "arm64", "dmg"), ("macos", "arm64", "zip"),
                                    ("ubuntu", "amd64", "deb")]:
            name = f"Taskling-{version}-{os_name}-{arch}.{kind}"
            rows.append(dict(platform=os_name, arch=arch, kind=kind, name=name,
                             url=f"https://github.com/arcee-ai/taskling/releases/download/v{version}/{name}",
                             size=len(data), sha256=hashlib.sha256(data).hexdigest()))
        obj = dict(schema=1, order=order, source_sha=f"{order:040x}", assets=rows,
                   channel=channel, version=version)
        if mutate:
            mutate(obj)
        payload = encode(obj)
        sig = subprocess.check_output(["openssl", "dgst", "-sha256", "-sign", self.private],
                                      input=payload)
        (self.root / "release").write_bytes(payload)
        (self.root / "asset").write_bytes(data)
        (self.root / "feed").write_bytes(encode(dict(payload=b64(payload), signature=b64(sig))))

    def invoke(self, linux=False, beta=False, ok=True, local=False, **env):
        log = self.root / "calls"
        log.write_text("")
        variables = dict(HOME=str(self.root), PATH=str(self.bin), os="Linux" if linux else "Darwin",
                         arch="x86_64" if linux else "arm64", requested="beta" if beta else "stable")
        command = COMMAND.replace("install.sh)", "install.sh --beta)") if beta else COMMAND
        if local:
            command = command[:-1] + ' --download "$HOME")'
        proc = subprocess.run(["/bin/sh", "-c", command], cwd=self.root, text=True,
                              env={**variables, **env}, capture_output=True, timeout=30)
        self.calls = log.read_text()
        self.assertEqual(proc.returncode == 0, ok, proc.stdout + proc.stderr + self.calls)
        self.assertFalse(list((self.root / ".taskling-installer").glob("download-*")))
        self.assertFalse(list((self.root / "Applications").glob(".taskling-*")))
        return proc.stdout + proc.stderr

    def test_release_pin_and_rollout_hold(self):
        pin = INSTALL.split("<<'PEM';\n")[1].split("\nPEM\n")[0] + "\n"
        der = subprocess.check_output(["openssl", "pkey", "-pubin", "-outform", "DER"],
                                      input=pin.encode("ascii"))
        self.assertEqual(hashlib.sha256(der).hexdigest(),
                         "5389042f34da7186c6e2ed3bfbff3fd1a0017da738046e5bef02bdc7aaf2d81d")
        self.prepare(pin.rstrip(), enabled=False)
        for linux in (False, True):
            for beta in (False, True):
                self.assertIn("not available", self.invoke(linux=linux, beta=beta, ok=False,
                                                           DOWNLOADS_ENABLED="1"))
                self.assertNotIn("updates/", self.calls)
                self.assertFalse((self.root / ".taskling-installer").exists())
        # Use the shipped switch and release key, with a valid test signature.
        self.prepare(pin.rstrip())
        self.assertIn("Cannot authenticate", self.invoke(ok=False))
        self.assertIn("updates/stable.json", self.calls)
        self.assertNotIn("/download/", self.calls)

    def test_stable_launch_command(self):
        self.assertIn("use constant DOWNLOADS_ENABLED => 1;", INSTALL)
        for name in ("ARCH", "FEDORA"):
            self.assertIn(f"use constant {name}_ENABLED => 0;", INSTALL)
        for linux, target in ((False, "macos-arm64.zip"), (True, "ubuntu-amd64.deb")):
            with self.subTest(target=target):
                output = self.invoke(linux=linux, ARCH_ENABLED="1", FEDORA_ENABLED="1")
                self.assertIn("Verified Taskling 0.1.0 (stable, build 10001001)", output)
                self.assertIn("https://raw.githubusercontent.com/arcee-ai/taskling/main/updates/stable.json",
                              self.calls)
                self.assertIn("https://github.com/arcee-ai/taskling/releases/download/v0.1.0/"
                              "Taskling-0.1.0-" + target, self.calls)
                self.assertNotIn("updates/beta", self.calls)
                self.assertNotIn("updates/arch", self.calls)
                self.assertNotIn("updates/fedora", self.calls)

    def test_missing_pin_and_lock(self):
        self.prepare("UNCONFIGURED")
        self.assertIn("not available", self.invoke(ok=False))
        self.assertNotIn("updates/", self.calls)
        self.prepare()
        (self.root / ".taskling-installer").symlink_to(self.bin)
        self.invoke(ok=False)
        self.assertNotIn("updates/", self.calls)

    def test_mac(self):
        self.assertIn("Verified Taskling 0.1.0", self.invoke())
        for cmd in ("codesign", "syspolicy_check", "spctl", "lsregister"):
            self.assertIn(cmd, self.calls)
        self.invoke()
        self.assertNotIn("ditto", self.calls)
        self.assertNotIn("mktemp", self.calls)

    def test_ubuntu_beta_wget(self):
        (self.bin / "curl").unlink()
        self.release("0.1.1-beta.1")
        self.invoke(linux=True, beta=True)
        self.assertIn("apt-get", self.calls)
        self.invoke(linux=True, beta=True)
        self.assertNotIn("apt-get", self.calls)
        self.release()
        self.invoke(linux=True, ok=False)
        self.assertNotIn("mktemp", self.calls)

    def test_unsupported(self):
        for env in (dict(arch="x86_64"), dict(mac="13.6"), dict(linux=True, arch="arm64")):
            self.invoke(ok=False, **env)
            self.assertNotIn("updates/", self.calls)
        (self.root / "os-release").write_text("ID=arch\n")
        self.invoke(linux=True, ok=False)
        self.assertNotIn("updates/", self.calls)

    def test_bad_feed(self):
        self.invoke(beta=True, ok=False)
        self.assertNotIn("/download/", self.calls)
        for mutate in (lambda p: p.update(schema="1"), lambda p: p.update(source_sha="bad"),
                       lambda p: p["assets"][0].update(url="https://example.com/"),
                       lambda p: p["assets"][1].update(arch="amd64"),
                       lambda p: p["assets"].pop(), lambda p: p.update(version="01.2.3")):
            self.release(mutate=mutate)
            self.invoke(ok=False)
            self.assertNotIn("/download/", self.calls)
        self.release()
        self.prepare(self.pin.replace("PUBLIC KEY", "INVALID"))
        self.invoke(ok=False)
        self.assertNotIn("/download/", self.calls)
        self.prepare()
        feed = self.root / "feed"
        signed = json.loads(feed.read_bytes())
        signed["signature"] = signed["signature"][4:]
        feed.write_bytes(encode(signed))
        self.invoke(ok=False)
        self.assertNotIn("/download/", self.calls)

    def test_interrupted_or_corrupt(self):
        self.invoke(ok=False, partial="1")
        self.assertNotIn("uname", self.calls)
        for data in (b"fake", b"evil package", b"x" * 13):
            (self.root / "asset").write_bytes(data)
            self.invoke(ok=False)
            self.assertNotIn("ditto", self.calls)
        self.release()
        for cmd in ("codesign", "syspolicy_check", "spctl", "osascript"):
            self.invoke(ok=False, fail=cmd)
        self.invoke(ok=False, bundle_arch="intel")
        self.assertFalse((self.root / "Applications/Taskling.app").exists())
        self.invoke()

    def test_existing(self):
        app = self.root / "Applications/Taskling.app"
        app.mkdir(parents=True)
        (app / "other").write_text("untouched")
        self.invoke(ok=False)
        self.assertEqual((app / "other").read_text(), "untouched")
        self.assertNotIn("ditto", self.calls)
        (self.root / "system").mkdir()
        (self.root / "system/Taskling.app").symlink_to(app)
        self.invoke(ok=False)
        self.assertNotIn("codesign", self.calls)

    def test_package_guards(self):
        for field in ("Version", "Architecture", "Package", "Taskling-Channel", "Taskling-Source"):
            self.invoke(linux=True, ok=False, **{field: "wrong"})
            self.assertNotIn("mktemp", self.calls)
        for field in ("Taskling-Channel", "Taskling-Source"):
            self.invoke(linux=True, ok=False, **{field: ""})
            self.assertNotIn("mktemp", self.calls)
        self.invoke(linux=True, ok=False, checksum="wrong")
        self.assertNotIn("apt-get", self.calls)
        self.invoke(linux=True, ok=False, fail="apt-get")
        self.assertFalse((self.root / "taskling-desktop.deb").exists())
        self.invoke(linux=True)

    def test_installed_identity(self):
        self.invoke(linux=True, ok=False, installed_source="a" * 40)
        self.assertIn("apt-get", self.calls)
        status = self.root / "installed"
        conflict = status.read_text()
        for record in [conflict, conflict.replace("stable", "beta"),
                       conflict.replace("ii  ", "iU  "), conflict.removesuffix("a" * 40)]:
            status.write_text(record)
            self.invoke(linux=True, ok=False)
            self.assertNotIn("/download/", self.calls)
            self.assertNotIn("mktemp", self.calls)
        status.write_text(conflict.replace("ii  ", "rc  "))
        self.invoke(linux=True)
        self.assertIn("apt-get", self.calls)

    def test_older_installations_keep_their_update_owner(self):
        self.invoke()
        self.invoke(linux=True)
        self.release("0.1.1", 10001002)
        for linux in (False, True):
            self.assertIn("Open it for automatic updates", self.invoke(linux=linux))
            self.assertNotIn("/download/", self.calls)
            self.assertNotIn("mktemp", self.calls)

    def test_replay(self):
        self.release("0.1.2", 10001003)
        self.invoke(ok=False, fail="ditto")
        for v, order in [("0.1.1", 10001002), ("0.1.3", 10001003), ("0.1.1", 10001004)]:
            self.release(v, order)
            self.assertIn("older or conflicting", self.invoke(ok=False))
            self.assertNotIn("/download/", self.calls)
        self.release("0.1.3", 10001004)
        self.invoke()

    def test_signed_examples(self):
        if not EXAMPLES:
            self.skipTest("Set SIGNED_EXAMPLES to check release samples")
        self.prepare((EXAMPLES / "public.pem").read_text().strip())
        for channel in ("stable", "beta"):
            for step in ("a", "b"):
                feed = (EXAMPLES / f"{channel}-{step}.json").read_bytes()
                payload = base64.b64decode(json.loads(feed)["payload"])
                (self.root / "release").write_bytes(payload)
                (self.root / "feed").write_bytes(feed)
                for linux in (False, True):
                    kind = "deb" if linux else "zip"
                    row = next(a for a in json.loads(payload)["assets"] if a["kind"] == kind)
                    (self.root / "asset").write_bytes((EXAMPLES / row["name"]).read_bytes())
                    self.invoke(linux=linux, beta=channel == "beta", ok=False,
                                fail="dpkg-deb" if linux else "ditto")
                    self.assertIn("dpkg-deb" if linux else "ditto", self.calls)


if __name__ == "__main__":
    unittest.main()
