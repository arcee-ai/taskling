"""Model the package manager, privilege boundary, and RPM keyring in a test directory."""
import hashlib
import json
import os
from pathlib import Path
import sys

root = Path(os.environ["HOME"])
assert os.environ["fedora_test"] == "1" and os.geteuid() != 0 and root == Path.cwd()
cmd = Path(sys.argv[0]).name
args = sys.argv[1:]
with (root / "calls").open("a") as log:
    print(cmd, *args, file=log)
p = json.loads((root / "release").read_text())
row, = p.pop("assets")
v = p['version'].replace('-', '~')
query = f"taskling-desktop (none) {v} {p['order']} x86_64 git:{p['source_sha']}"
stage = "/var/tmp/taskling.0123456789"
fingerprint = (root / "fingerprint").read_text().strip().lower()
installed = root / "installed"
trusted = root / "trusted"
if cmd == "sudo":
    cmd = args.pop(0)
    if cmd == "/usr/bin/mktemp":
        assert args == ["-d", "/var/tmp/taskling.XXXXXXXXXX"]
        print(stage)
    elif cmd == "/usr/bin/dd":
        name = Path(args[0]).name
        assert name in ("package.asc", "taskling-desktop.rpm")
        assert args == [f"of={stage}/{name}", "bs=1M", "conv=excl", "status=none"]
        (root / name).write_bytes(sys.stdin.buffer.read())
    elif cmd == "/usr/bin/sha256sum":
        name = Path(args[0]).name
        digest = hashlib.sha256((root / name).read_bytes()).hexdigest()
        print("wrong" if os.getenv("change") == name else digest, "", args[0])
    elif cmd == "/usr/bin/rpmkeys":
        assert args == ["--import", f"{stage}/package.asc"] and not trusted.exists()
        if not os.getenv("ignore_import"):
            trusted.touch()
    elif cmd == "/usr/bin/dnf5":
        assert trusted.exists()
        assert args == ["--setopt=localpkg_gpgcheck=1", "--setopt=assumeyes=0", "--setopt=defaultyes=0",
                        "--setopt=install_weak_deps=0", "install", f"{stage}/taskling-desktop.rpm"]
        assert (root / "taskling-desktop.rpm").read_bytes() == (root / row["name"]).read_bytes()
        if os.getenv("decline"):
            sys.exit(1)
        installed.write_text(query)
        (root / "installed.json").write_text(json.dumps(p, separators=(",", ":"), sort_keys=True) + "\n")
        (root / "ready").write_text(f"1:{p['order']}+{v}\n" if not os.getenv("broken") else "bad")
    elif cmd == "/usr/bin/rm":
        for name in ("package.asc", "taskling-desktop.rpm"):
            (root / name).unlink(missing_ok=True)
    else:
        assert cmd == "/usr/bin/rmdir" and args == ["--", stage]
elif "--dbpath" in args:
    db = Path(args[1])
    assert args[:6] == ["--dbpath", str(db), "--define", "_keyring rpmdb", "--define", "_pkgverify_level all"]
    if args[6] == "--import":
        assert cmd == "rpmkeys" and Path(args[7]).read_bytes() == (root / "cert").read_bytes()
        (db / "key").touch()
    elif args[6] == "--list":
        assert (db / "key").exists()
        print(os.getenv("wrong_key", fingerprint), "Test public key")
    elif args[6] == "--checksig":
        print("digests OK" if os.getenv("unsigned") else "digests signatures OK")
        if os.getenv("bad_sig"):
            sys.exit(1)
    elif args[6:8] == ["-qp", "--obsoletes"]:
        if os.getenv("obsoletes"):
            print("other")
    elif args[6] == "-qp":
        assert cmd == "rpm" and "%{VCS}" in args[8]
        print(os.getenv("header", query))
    else:
        assert args[6:] == ["--initdb"]
elif cmd == "rpmkeys":
    assert args == ["--list"]
    print("0" * 40, "Other public key")
    if trusted.exists():
        print(fingerprint, "Test public key")
else:
    assert cmd == "rpm" and args[:2] == ["-qa", "--qf"] and args[-1] == "taskling-desktop"
    if installed.exists():
        print(installed.read_text())
