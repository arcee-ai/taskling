"""Native command doubles. Never open an app, connect to a server or invoke sudo."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import sys

root = Path(os.environ["HOME"])
if not (root / "installer").is_file() or not (root / "release").is_file():
    raise SystemExit("Use tests/install.py")
cmd = Path(sys.argv[0]).name
args = sys.argv[1:]
if cmd == "sudo":
    cmd = Path(args.pop(0)).name
with (root / "calls").open("a") as log:
    print(cmd, *args, file=log)
if os.environ.get("fail") == cmd:
    sys.exit(2)
p = json.loads((root / "release").read_text())
v, channel, order, source = [p[k] for k in ("version", "channel", "order", "source_sha")]
deb = "taskling-desktop.deb"
dpkg = f"1:{order}+{v.replace('-', '~')}"
linux = os.environ["os"] == "Linux"
if cmd in ("curl", "wget"):
    url = args[-1]
    if url.endswith("/install.sh"):
        assert url == "https://raw.githubusercontent.com/arcee-ai/taskling/main/install.sh"
        sys.stdout.buffer.write((root / "installer").read_bytes())
        if os.environ.get("partial"):
            sys.exit(1)
    elif url.endswith(".json"):
        prefix = "arch/" if os.environ.get("arch_test") else "fedora/" if os.environ.get("fedora_test") else ""
        assert url == f"https://raw.githubusercontent.com/arcee-ai/taskling/main/updates/{prefix}{os.environ['requested']}.json"
        sys.stdout.buffer.write((root / "feed").read_bytes())
    else:
        if os.environ.get("arch_test") or os.environ.get("fedora_test"):
            row = next(a for a in p["assets"] if a["url"] == url)
            sys.stdout.buffer.write((root / row["name"]).read_bytes())
            sys.exit(0)
        kind = "deb" if linux else "zip"
        assert url == next(a["url"] for a in p["assets"] if a["kind"] == kind)
        sys.stdout.buffer.write((root / "asset").read_bytes())
elif cmd == "uname":
    print(os.environ["os"] if args == ["-s"] else os.environ["arch"])
elif cmd == "sw_vers":
    print(os.environ.get("mac", "14.0"))
elif cmd == "pacman":
    assert args == ["-T", "--", "git", "gtk3>=3"]
    if os.environ.get("missing"):
        print("gtk3>=3")
        sys.exit(127)
elif cmd == "python":
    assert os.environ.get("arch_test") and args[:2] == ["-IB", "-c"]
    assert os.geteuid() != 0
    args[2] = args[2].replace("/usr/bin/python", sys.executable)
    if os.environ.get("substitute"):
        import subprocess
        data = sys.stdin.buffer.read()
        sys.exit(subprocess.run([sys.executable, *args], input=data[:-1] + bytes([data[-1] ^ 1])).returncode)
    os.execv(sys.executable, [sys.executable, *args])
elif cmd == "dpkg":
    print("amd64")
elif cmd == "dpkg-query":
    assert "${Taskling-Source}" in args[-1] and "${Taskling-Channel}" in args[-1]
    if (root / "installed").exists():
        print((root / "installed").read_text())
elif cmd == "dpkg-deb":
    fields = {"Architecture": "amd64", "Version": dpkg, "Package": "taskling-desktop",
              "Taskling-Channel": channel, "Taskling-Source": source}
    print(os.environ.get(args[-1], fields[args[-1]]))
elif cmd == "mktemp":
    assert args == ["-d", "/var/tmp/taskling.XXXXXXXXXX"]
    print("/var/tmp/taskling.0123456789")
elif cmd == "dd":
    assert args[0] == f"of=/var/tmp/taskling.0123456789/{deb}"
    (root / deb).write_bytes(sys.stdin.buffer.read())
elif cmd == "sha256sum":
    print(os.environ.get("checksum", hashlib.sha256((root / deb).read_bytes()).hexdigest()), "", args[0])
elif cmd == "apt-get":
    assert args == ["install", "--no-install-recommends", "--no-remove", "-y", f"/var/tmp/taskling.0123456789/{deb}"]
    (root / "installed").write_text(
        f"taskling-desktop ii  amd64 {dpkg} {channel} {os.environ.get('installed_source',source)}")
elif cmd == "rm":
    (root / deb).unlink(missing_ok=True)
elif cmd == "ditto":
    res = Path(args[-1]) / "Taskling.app/Contents/Resources"
    res.mkdir(parents=True)
    (res / "taskling").touch(0o700)
    engine = dict(track=channel, source_revision=source, product_version=v,
                  build_id=f"taskling-{channel}-{order}-{source}")
    (res / "engine-identity.json").write_text(json.dumps(engine))
    manifest = dict(engine_identity=engine, sourceRevision=source, order=order,
                    bundleIdentifier=f"ai.arcee.taskling.electron.{channel}",
                    kind="release-macos", architecture=os.environ.get("bundle_arch", "arm64"))
    (res / "manifest.json").write_text(json.dumps(manifest))
elif cmd == "osascript":
    if sys.platform == "darwin":
        os.execv("/usr/bin/osascript", ["osascript", *args])
    if Path(args[-1]).exists():
        sys.exit(1)
    shutil.move(*args[-2:])
elif cmd not in ("codesign", "syspolicy_check", "spctl", "lsregister", "rmdir"):
    raise AssertionError(cmd)
