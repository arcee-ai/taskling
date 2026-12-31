# Fedora Workstation guest walkthrough

**Fedora downloads are disabled.** Use only a disposable guest and the
[fixture installer](README.md#fedora-checks). Enrolling the fixture key
affects every user on the guest. Never enroll it on a personal computer.

| System | Processor | Test files |
| --- | --- | --- |
| Fedora Workstation 45 with DNF5 | x86-64 | Taskling RPM and `update-fedora.json` |

Check `uname -m` for `x86_64` and `/usr/lib/os-release` for Fedora 45 with
`VARIANT_ID=workstation`. Atomic and other ostree-based desktops are excluded.
Use a regular account with sudo access, a terminal, OpenSSL, rpm, rpmkeys
and system Perl with Digest::SHA, JSON::PP, MIME::Base64, File::Temp,
IO::Handle and Fcntl. DNF5 needs access to approved repositories or cached
dependencies, including Python 3 and its libdnf5 bindings.

## Test installation

1. For a browser download, save the signed metadata and matching RPM in
   `Downloads`. Keep their original names. Opening the RPM directly skips
   the installer's release and signer checks.
2. In the directory containing the reviewed guest installer, run
   `sh guest-install.sh --download "$HOME/Downloads"`. Stable is the default.
   For a separate beta guest, put `--beta` before `--download` and use
   matching beta files. A network test with a prepared test feed uses
   `sh guest-install.sh` in a guest configured to reach that feed.
3. Compare the entire signing fingerprint with the one supplied separately
   by the fixture builder. Granting **system-wide RPM trust** allows other
   packages signed by that key to be trusted too. Press Enter to cancel.
   Type `trust` only if you intend to enroll this exact key. An already
   trusted key needs no import.
4. Authorize installation with sudo. Review DNF's dependency plan and
   decline unexpected packages, removals or replacements. Cancelling at
   this step leaves an enrolled key in place.
5. Open **Taskling** from the applications menu. For an application build,
   follow the [first launch steps](../README.md#first-launch) using only
   disposable data. A package stub can't demonstrate graphical launch.

## Updates and recovery

Run the installer again with identical files. It should keep the existing
installation without prompting. A newer same-channel build belongs to the
installed updater. Check an enrolled build at launch and after a clean exit.
Verify that active work survives, the channel stays the same, and updates
need no further authorization or trust imports.

For a checksum, signature or identity error, stop and obtain matching files
from the trusted source. Keep any working installation. For a dependency
error, inspect the DNF plan and repository availability before retrying.
For an interrupted transaction, inspect `rpm -V taskling-desktop` and
`systemctl status taskling-update.timer` on an enrolled build. Do not
bypass signature checks or manually edit installation records.

## Removal and key revocation

Quit the app, run `sudo dnf5 remove taskling-desktop` and review the removal
plan. The RPM key remains trusted. Check `rpmkeys --list` and confirm no
other package needs that key. To withdraw trust in this guest, run
`sudo rpmkeys --delete FULL_FINGERPRINT` with the exact fingerprint you
approved. Check the list again. Leave unrelated keys in place.

If a key is compromised, stop distribution and installation, revoke the
affected key and notify users. Remove trust in that exact key and obtain
replacement pins through an independently authenticated channel. Verify
rejection of the old signature before resuming tests.
