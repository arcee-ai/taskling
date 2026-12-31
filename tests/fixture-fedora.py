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
    # The installer contains two OpenPGP certificates. Bind replacements to
    # their named fields so the Arch certificate and switch stay untouched.
    for marker, replacement in [("PEM", pem.decode("ascii").strip()), ("FEDORA_KEY", armor)]:
        start, end = f"<<'{marker}';\n", f"\n{marker}\n"
        before, rest = script.split(start)
        original, after = rest.split(end)
        if original == replacement:
            raise ValueError("use disposable public keys")
        script = before + start + replacement + end + after
    field = "my $fedora_fingerprint = '"
    before, rest = script.split(field)
    original, after = rest.split("';\n", 1)
    if not re.fullmatch("[0-9A-F]{40}", original) or original == pin:
        raise ValueError("expected a distinct disposable signing key")
    script = before + field + pin + "';\n" + after
    if (script.count("use constant DOWNLOADS_ENABLED => 1;") != 1 or
            script.count("use constant FEDORA_ENABLED => 0;") != 1):
        raise ValueError("unexpected installer template")
    script = script.replace("use constant FEDORA_ENABLED => 0;", "use constant FEDORA_ENABLED => 1;")
    with os.fdopen(os.open(target, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o700), "w") as out:
        out.write(script)


if __name__ == "__main__":
    if len(sys.argv) != 5:
        sys.exit("Usage: fixture-fedora.py public.pem package.asc fingerprint new-installer.sh")
    build(*map(Path, sys.argv[1:]))
