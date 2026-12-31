# Installer checks

Run as a regular user. The tests patch only temporary copies of the
installer, direct downloads and native commands to disposable fixtures, and
leave the release switches alone.

- `python3 -B tests/install.py -v` checks the Mac and Ubuntu paths with
  OpenSSL and system Perl. Set `SIGNED_EXAMPLES` to a directory of release
  samples to include the optional signature compatibility check.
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
