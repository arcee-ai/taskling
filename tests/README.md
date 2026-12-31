# Installer checks

Run as a regular user. The tests patch only temporary copies of the
installer, direct downloads and native commands to disposable fixtures, and
leave the release switches alone.

- `python3 -B tests/install.py -v` checks the Mac and Ubuntu paths with
  OpenSSL and system Perl. It exercises the README terminal command with
  the shipped switches, checks the stable ZIP and DEB URLs, and simulates
  pausing downloads in a separate copy. Set `SIGNED_EXAMPLES` to a directory
  of release samples to include the optional signature compatibility check.
- `python3 -B tests/arch.py -v` separately checks the disabled Arch path.
  It needs Python 3.14 or later with Zstandard support and GnuPG. It creates
  an isolated certificate with a signing subkey, signs a synthetic package
  and tests both network and local input. The local fixture directory holds
  `update-arch.json`, the matching package and its detached signature.

Arch is not available for installation. The installer checks dependencies
with `pacman -T` and stops if any are missing. A real installation would
hand the verified files to the package's own transaction manager. The
stand-in checks staging and arguments only. It cannot qualify pacman hooks,
desktop integration, automatic upgrades or recovery on a real machine.

## Arch trust changes

Rotate the signing subkey before December 30, 2028 UTC. Check the replacement
certificate and both fingerprints through an independent trusted channel.
Update the public certificate, primary fingerprint and signing fingerprint
together in the installer, package updater and release verifier. Test a
transition on a disposable installation before resuming distribution.

For a suspected compromise, pause distribution and installer access, revoke
the affected key, notify users through a security advisory and replace the
trust anchors through an independently authenticated channel. Do not rely on
a compromised key to approve its replacement. Check rejection of the old
signature and verification of the new one before resuming.

## Fedora checks

Fedora installation is disabled. The [guest walkthrough](FEDORA.md) is for
disposable machines only. The installer pins the Fedora RPM public key but
does not enroll it or offer Fedora downloads while the switch is off.
Verify its full fingerprint independently before rotating the key.

- The RSA-3072 signing key fingerprint is
  `44EFD29D7A93C8F9F878594B8BC21B4E291B391E`.
- Rotate before December 30, 2028 UTC. Update the certificate and fingerprint
  together, check the package and updater pins, and test the transition in
  a disposable guest. See [removal and revocation](FEDORA.md#removal-and-key-revocation)
  for withdrawing trust.

Run `python3 -B tests/fedora.py -v` as a regular user with GnuPG, OpenSSL,
Python 3 and system Perl. It signs test metadata with a temporary RSA key,
generates a separate OpenPGP certificate, and substitutes command doubles for
RPM, sudo and DNF5. It checks routing, package identity, signature failure
handling, consent, staging, retries and incomplete installations. A passing
run doesn't establish that RPM or the desktop works on a Fedora machine.

To prepare a test installer for a disposable guest, use fresh public fixture
files. Run this from the repository root in a scratch checkout.

```sh
python3 -B tests/fixture-fedora.py public.pem package.asc fingerprint guest-install.sh
```

Use the feed's public RSA key in SPKI PEM format, one ASCII-armored RSA-3072
public signing certificate and its uppercase 40-character primary fingerprint.
The helper rejects reuse of either release key. It creates a new file,
substitutes only the disposable feed and RPM keys, and enables Fedora
in that copy. The core switch, Arch key and Arch switch stay unchanged.
The helper never needs private keys. Keep the copy out of distribution.
Transfer it and the matching signed test files to the disposable guest.
