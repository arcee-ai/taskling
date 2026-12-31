"""Build a disposable Fedora guest installer using public fixture material only."""
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile


def build(spki, certificate, fingerprint, target):
    # Normalize public pins before placing them inside shell and Perl heredocs.
    pem = spki.read_bytes()
    if subprocess.check_output(["openssl", "rsa", "-pubin", "-pubout"], input=pem) != pem:
        raise ValueError("expected a single canonical public RSA key")
    pin = fingerprint.read_text().strip()
    if not re.fullmatch("[0-9A-F]{40}", pin):
        raise ValueError("expected an uppercase signing fingerprint")
    cert = certificate.read_bytes()
    if not cert.startswith(b"-----BEGIN PGP PUBLIC KEY BLOCK-----\n") or b"PRIVATE" in cert:
        raise ValueError("expected a public certificate")
    with tempfile.TemporaryDirectory() as home:
        gpg = ["gpg", "--no-options", "--batch", "--no-autostart", "--homedir", home]
        subprocess.run([*gpg, "--import"], input=cert, check=True)
        rows = [s.split(":") for s in subprocess.check_output(
            [*gpg, "--with-colons", "--list-keys"], text=True).splitlines()]
        if ([r[9] for r in rows if r[0] == "fpr"] != [pin] or
                not any(r[0] == "pub" and r[1] not in ("e", "r", "d", "i") and
                        r[2:4] == ["3072", "1"] and "s" in r[11] for r in rows)):
            raise ValueError("expected the disposable RSA signing key only")
        armor = subprocess.check_output([*gpg, "--armor", "--export", pin], text=True).strip()
    script = (Path(__file__).resolve().parents[1] / "install.sh").read_text()
    before, rest = script.split("<<'PEM';\n")
    script = before + "<<'PEM';\n" + pem.decode("ascii") + "PEM\n" + rest.split("\nPEM\n")[1]
    for old, new in [("DOWNLOADS_ENABLED => 0", "DOWNLOADS_ENABLED => 1"),
                     ("FEDORA_ENABLED => 0", "FEDORA_ENABLED => 1"),
                     ("UNCONFIGURED_FEDORA_FINGERPRINT", pin),
                     ("UNCONFIGURED_FEDORA_CERTIFICATE", armor)]:
        if script.count(old) != 1:
            raise ValueError("unexpected installer template")
        script = script.replace(old, new)
    with os.fdopen(os.open(target, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o700), "w") as out:
        out.write(script)


if __name__ == "__main__":
    if len(sys.argv) != 5:
        sys.exit("Usage: fixture-fedora.py public.pem package.asc fingerprint new-installer.sh")
    build(*map(Path, sys.argv[1:]))
