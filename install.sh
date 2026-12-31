#!/bin/sh
# Run as the person who will use Taskling. Only native Linux package installation needs sudo.
set -eu
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
unset PERL5LIB PERL5OPT PERLLIB
umask 077
if [ ! -x /usr/bin/perl ]; then
    echo "Taskling needs system Perl. Install it during normal system maintenance and retry." >&2
    exit 1
fi
exec /usr/bin/perl - "$@" <<'INSTALLER'
use strict;
use warnings;
use Digest::SHA;
use Fcntl qw(:DEFAULT :flock O_NOFOLLOW);
use File::Temp qw(tempdir tempfile);
use IO::Handle;
use JSON::PP;
use MIME::Base64 qw(decode_base64 encode_base64);

STDOUT->autoflush(1);
use constant DOWNLOADS_ENABLED => 1;
my $pin = <<'PEM';
-----BEGIN PUBLIC KEY-----
MIIBojANBgkqhkiG9w0BAQEFAAOCAY8AMIIBigKCAYEAnN9wPGF9faUdzPIvt8E5
ZZHtv0+GWa5bvD4KGqR2Roth2FBJNkwa56lCGX48wPpMcB1qyuN2nr3tRLebHpEp
rTxN1NnZuZEVvrj9o8gkYJj7SXR2aUccf380LVZfXXGWwMNy4RX74VGu/4iRh7Vs
oIJR31i2q7/GX7FNIPesujqzLv6CbgMPe2wJDZx3NlqML+idwhaf3dRowTK5DH72
czBJB3YD47oz3IMliZkoXs/6N1yBRRSY11GZRLuzmCIqfInMssZwxOsh4o1/BMx1
sWmjrDv8/cqMnjlZtoFcg8b0NQ15nuUzSoHOaWX2Q9H7mw54nUgnJhyKuGSVM8DB
4kXQh5WtuwMEEe8L4ueeSudoNdfVPWuzI1SjCAx5C/0J8bxysCanqmzkeklgSRR1
rrvC3MeotTAF46/vz46DULlRCwQqPtBz0QsjWv3+GlkgsWptZkuRRuSHYpIdfMzK
W2JUXu6dDmOvwGHH7KD24F3JpPtaO2aeFf8iIMU1FVmvAgMBAAE=
-----END PUBLIC KEY-----
PEM
my $json = JSON::PP->new->utf8->canonical;
my $repo = 'arcee-ai/taskling';
my $home = $ENV{HOME} // '';
my $folder = @ARGV >= 2 && $ARGV[-2] eq '--download' ? (splice @ARGV, -2)[1] : undef;
my $companion;
my $channel = !@ARGV ? 'stable' : @ARGV == 1 && $ARGV[0] eq '--beta' ? 'beta'
    : die "Usage: sh install.sh [--beta]\n";
$ENV{LC_ALL} = 'C';
$SIG{INT} = $SIG{TERM} = $SIG{HUP} = sub { die "Installation interrupted. Retry when ready.\n" };

sub run {
    system(@_) == 0 or die "Taskling could not complete $_[0]. Check the error above.\n";
}

sub output {
    open my $fh, '-|', @_ or die "Cannot start $_[0].\n";
    local $/;
    my $text = <$fh> // '';
    close $fh or die "Cannot check $_[0].\n";
    $text =~ s/\n\z//;
    return $text;
}

sub read_file {
    my ($path) = @_;
    sysopen my $fh, $path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK or die "Cannot read $path.\n";
    -f $fh && -s $fh <= 4_194_304 or die "Invalid file at $path.\n";
    local $/;
    return scalar <$fh>;
}

sub write_file {
    my ($path, $content) = @_;
    sysopen my $fh, $path, O_WRONLY | O_CREAT | O_EXCL, 0600 or die "Cannot create $path.\n";
    print {$fh} $content or die "Cannot write $path.\n";
    close $fh or die "Cannot finish writing $path.\n";
}

# Arch is gated separately. Keep both key pins independent of release metadata.
use constant ARCH_ENABLED => 0;
my $arch_primary = 'F3D9B7DA2164D74756F541E6A7A7A8E2BD5C72BE';
my $arch_signer = '7ECCEF94A1284E372FDD90E7A04088209E1CDF07';
my $arch_certificate = <<'CERTIFICATE';
-----BEGIN PGP PUBLIC KEY BLOCK-----

mDMEazWh+RYJKwYBBAHaRw8BAQdAI27mt7BoZkvi0H6UymuFsPNssVJ23P5pcuKZ
6hTl6Vi0JUFyY2VlIEFJIFRhc2tsaW5nIEFyY2ggTGludXggUGFja2FnZXOIrwQT
FgoAVxYhBPPZt9ohZNdHVvVB5qenqOK9XHK+BQJrNaH5GxSAAAAAAAQADm1hbnUy
LDIuNSsxLjEyLDAsMwIbAQULCQgHAgIiAgYVCgkICwIEFgIDAQIeBwIXgAAKCRCn
p6jivVxyvtDiAQC0XWOIlUtG2FJjeMDU5gDMJrm44K1fMZXLmvSpRgowyQD/ULqI
Re7OrT/3B4AD2y9o9rrmXW9WuNaYxArZpq4QbgO4MwRrNaH5FgkrBgEEAdpHDwEB
B0BSi8enSERxZZ+tkrYY7N+jt6lcQhweB1jjW15e5FiDG4kBEQQYFgoAQhYhBPPZ
t9ohZNdHVvVB5qenqOK9XHK+BQJrNaH5GxSAAAAAAAQADm1hbnUyLDIuNSsxLjEy
LDAsMwIbAgUJA8JnAACBCRCnp6jivVxyvnYgBBkWCgAdFiEEfszvlKEoTjcv3ZDn
oECIIJ4c3wcFAms1ofkACgkQoECIIJ4c3weEMwD+IQ7ukXiwVBV69D0/iuk2aP2M
ja5/doo4+MFmiurpfxEBAK40AyHZDb3bhAXOi54oNWL5U3wPQuzu9KbsZCeUPmcJ
Md8BALtDIko8OiEdmP9O4293tAqC+c/N4ZEZKfTHbDenAronAP9G47cVofU1YKfg
mdWmAlR+f1Ota34QaFa5sVXSOVFSBA==
=VKbh
-----END PGP PUBLIC KEY BLOCK-----
CERTIFICATE

sub install_arch {
    my ($tmp, $release, $envelope, $folder) = @_;
    for my $tool (qw(python gpg pacman sudo)) {
        -x "/usr/bin/$tool" or die "Missing $tool. Retry after normal full-system maintenance.\n";
    }
    die "Oversized signature.\n" if $release->{assets}[1]{size} > 65536;
    for my $row (@{$release->{assets}}) {
        next if defined $folder;
        print "Downloading $row->{name}…\n";
        download($row->{url}, "$tmp/$row->{name}", $row->{size});
    }
    # Use the system Python only on this route. Treat local downloads exactly
    # like network inputs. No user-selected path crosses the sudo boundary.
    my @args = ($tmp, $folder // $tmp, $arch_primary, $arch_signer, $arch_certificate, $pin, $envelope);
    run('/usr/bin/python', '-IB', '-c', <<'ARCH', @args);
import base64, hashlib, json, os, re, shutil, stat, subprocess, sys, tarfile, tempfile
from pathlib import Path

work, source, primary, signer, cert, rsa, envelope = sys.argv[1:]
if sys.version_info < (3, 14):
    sys.exit("Python 3.14 or later is required. Retry after normal full-system maintenance.")
release = json.loads(base64.b64decode(json.loads(envelope)["payload"]))
package, signature = release["assets"]
library = "usr/lib/taskling-desktop/"
runtime = ("update.py", "arch_release.py", "contract.py", "package.gpg", "public.pem")


def require(ok, message):
    if not ok:
        sys.exit(message)


def copy_asset(asset, dst):
    fd = os.open(Path(source) / asset["name"], os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    digest = hashlib.sha256()
    with os.fdopen(fd, "rb") as src:
        require(stat.S_ISREG(os.fstat(fd).st_mode), "Expected a regular download.")
        while chunk := src.read(1024 * 1024):
            require(dst.tell() + len(chunk) <= asset["size"], "Oversized download.")
            digest.update(chunk)
            dst.write(chunk)
    require(dst.tell() == asset["size"] and digest.hexdigest() == asset["sha256"],
            "Download size or checksum mismatch.")
    dst.seek(0)


def verify_signature(archive, sig):
    ring = Path(work, "verification.gpg")
    gpg = ["gpg", "--homedir", work, "--no-options", "--batch", "--no-autostart"]
    ring.write_bytes(subprocess.check_output([*gpg, "--dearmor"], input=cert.encode()))
    keys = subprocess.check_output([*gpg, "--with-colons", "--show-keys", ring], text=True, stderr=subprocess.PIPE)
    require([r.split(":")[9] for r in keys.splitlines() if r.startswith("fpr:")] == [primary, signer],
            "Unexpected certificate fingerprints.")
    status = subprocess.check_output([*gpg, "--no-default-keyring", "--keyring", ring,
                                      "--no-auto-key-retrieve", "--status-fd", "1",
                                      "--verify", sig, "-"], stdin=archive, text=True, stderr=subprocess.PIPE)
    records = [line.split()[1:] for line in status.splitlines() if line.startswith("[GNUPG:] ")]
    good = [row for row in records if row[0] == "VALIDSIG"]
    bad = {"BADSIG", "ERRSIG", "EXPKEYSIG", "EXPSIG", "REVKEYSIG", "KEYEXPIRED", "SIGEXPIRED"}
    require(len(good) == 1 and len(good[0]) == 11 and good[0][1] == signer
            and good[0][-1] == primary and good[0][7] == "22"
            and good[0][8] in {"8", "9", "10"} and good[0][9] == "00"
            and not any(row[0] in bad for row in records), "Unexpected package signer.")
    archive.seek(0)
    return ring.read_bytes()


def checked_files(archive, certificate):
    names = {library + name: name for name in (*runtime, "installed.json")}
    names[".PKGINFO"] = ".PKGINFO"
    found = {}
    # Never unpack paths from the tarball, even in unprivileged staging.
    with tarfile.open(fileobj=archive, mode="r|zst") as tar:
        for entry in tar:
            name = names.get(entry.name)
            if name:
                require(name not in found and entry.isreg() and 0 < entry.size <= 1048576,
                        "Invalid or duplicate package component.")
                found[name] = tar.extractfile(entry).read()
    require(len(found) == len(names), "Missing package component.")
    require(found["package.gpg"] == certificate and found["public.pem"] == rsa.encode(),
            "Package trust anchors differ.")
    identity = {key: value for key, value in release.items() if key != "assets"}
    require(found["installed.json"] == json.dumps(identity, sort_keys=True, separators=(",", ":")).encode(),
            "Incorrect package release.")
    fields = {}
    for line in found[".PKGINFO"].decode().splitlines():
        field, sep, value = line.partition(" = ")
        if sep:
            fields.setdefault(field, []).append(value)
    version = release["version"].replace("-beta.", "beta") + "-1"
    require(fields.get("pkgname") == ["taskling-desktop"] and fields.get("pkgver") == [version]
            and fields.get("arch") == ["x86_64"] and not {"conflict", "replaces"} & fields.keys(),
            "Unexpected package identity or relationships.")
    deps = fields.get("depend", [])
    require(deps and all(re.fullmatch(r"[a-zA-Z0-9@._+][a-zA-Z0-9@._+:<>=-]*", d) for d in deps),
            "Invalid package dependencies.")
    check = subprocess.run(["pacman", "-T", "--", *deps], capture_output=True, text=True)
    missing = [d for d in check.stdout.splitlines() if d in deps]
    if missing:
        sys.exit("Missing dependencies: " + ", ".join(missing) +
                 ". Retry after normal full-system maintenance.")
    require(check.returncode == 0 and not check.stdout, "Cannot confirm installed dependencies.")
    return found


# The verified package owns pacman configuration, locking, replay protection
# and recovery. Pass only verified bytes, rehashed in a private root directory.
stage = """
import hashlib, json, os, subprocess, sys, tempfile
from pathlib import Path

os.umask(0o077)
os.environ.clear()
os.environ.update(PATH='/usr/bin', HOME='/root', LC_ALL='C')
with tempfile.TemporaryDirectory(dir='/var/tmp') as temp:
    for name, size, expected in json.loads(sys.argv[1]):
        if not name or Path(name).name != name or name == "..":
            sys.exit('Invalid staging name.')
        digest = hashlib.sha256()
        with Path(temp, name).open('xb') as out:
            while size:
                chunk = sys.stdin.buffer.read(min(size, 1048576))
                if not chunk:
                    sys.exit('Incomplete staged file.')
                digest.update(chunk)
                size -= len(chunk)
                out.write(chunk)
        if digest.hexdigest() != expected:
            sys.exit('Staged file checksum mismatch.')
    os.chdir(temp)
    sys.exit(subprocess.call(['/usr/bin/python', '-IB', 'update.py', '--install', sys.argv[2],
                              '--download', str(Path(temp, 'update-arch.json'))]))
"""


def install(archive, files, sig):
    inputs = {name: files[name] for name in runtime}
    inputs.update({"update-arch.json": envelope.encode(), signature["name"]: sig})
    plan = [(name, len(data), hashlib.sha256(data).hexdigest()) for name, data in inputs.items()]
    plan.append((package["name"], package["size"], package["sha256"]))
    archive.seek(0)
    print("Verified Taskling " + release["version"] + ". Authorize package installation.", flush=True)
    with subprocess.Popen(["sudo", "/usr/bin/python", "-IB", "-c", stage,
                           json.dumps(plan), release["channel"]], stdin=subprocess.PIPE) as child:
        with child.stdin as stream:
            for data in inputs.values():
                stream.write(data)
            shutil.copyfileobj(archive, stream)
        require(child.wait() == 0, "Taskling installation did not complete.")
    print("Open Taskling from your applications menu.")


try:
    with tempfile.TemporaryFile(dir=work) as archive, tempfile.NamedTemporaryFile(dir=work) as sig:
        copy_asset(package, archive)
        copy_asset(signature, sig)
        certificate = verify_signature(archive, sig.name)
        install(archive, checked_files(archive, certificate), sig.read())
except (OSError, subprocess.CalledProcessError, ValueError, tarfile.TarError):
    sys.exit("Could not verify or install the package. Check the files and system dependencies.")
ARCH
}

# A Fedora build requires independent qualification and an approved RPM key.
use constant FEDORA_ENABLED => 0;
my $fedora_fingerprint = '44EFD29D7A93C8F9F878594B8BC21B4E291B391E';
my $fedora_certificate = <<'FEDORA_KEY';
-----BEGIN PGP PUBLIC KEY BLOCK-----

mQGNBGs17qQBDAD09igFVARBD+5Ml1pGkILjkxfsTQOusCDHxiAI+pODNX4DVR3o
Nq1YffDFCiVRuwV3UnLbw4cSe4dNPRxEpcM9JvRB1tqx2vExxCRjBu83BLBaZpQl
D2wSSKqlQRqVZXZsV6xX3TGXcoejNaoK3cEI8XAJpGs7ImD96XpQ9mVuc3z/w+wy
383d+PYvttyj7xRmsw+HnTIfK84ZBul4IeJ9CYOChkS2DX5Ja4HHiZbmH2QngbWr
a0AUsbyRnB0Nfk4M6+dbgtnVgqnp1sJTI9FwcfzMAizPK43dXEONK5d3F8CH2D7G
pNZU/gYEZ7+OuRIq5CuL+v/MEQVKc67FNwMfMYVfqIJLRQdAVqDytaG/Ck4c8aIY
cuxwjdGXrQTPpubVvH6Cjiz9KworaJJMcTDyYLXb39SJOGcixUWy0D/FXXaaw6AY
8w0Y6eLfyFGY/IVgc6xW5cnhXczJ2rfAOHbqTdqLQkN3HRnrSgAjpEzPyBjUBmVg
3rBvF/dKzw5YpQUAEQEAAbQhQXJjZWUgQUkgVGFza2xpbmcgRmVkb3JhIFBhY2th
Z2VziQHzBBMBCABdFiEERO/SnXqTyPn4eFlLi8IbTikbOR4FAms17qQbFIAAAAAA
BAAObWFudTIsMi41KzEuMTIsMCwzAhsDBQkDwmcABQsJCAcCAiICBhUKCQgLAgQW
AgMBAh4HAheAAAoJEIvCG04pGzkeqUIL/A3CZ2Ey+p6bik2njGPBLWmhfLkVwFkf
Im+rk54NnXwlheT3C2EvU7Lhr14GydovKclNrU0HSlzX28HzD975gIkyNR6ipwnk
pcjWYKjibmkSnCfynpFexTamZq97yUJ1QZVtfhNPkGx3ZEUM/vAKF/2+j0d/bkb3
KikjV2wxTNXl58OnhTpUt1Yp2TDi6uGWKgX0O2rWfy3mSYDcJEQAhSG0d+KgALsZ
rZLopEkJ42GvRPFd6knhP1MPZ1kpf9mE8ygP+ecbouOHmC7dVxg5X0ViuIHHCfKR
tK6RjJei+NRr+fQQxWFUxq2VltV7Wp/1v3uXvfNq6amIv7wMuRd0DWlKzpyDbRQf
7t7umdhmQmePrZVCZ/y5kvOBaUPlN3C3Hx9Hits+VWxwwgS8fr+xESO5Z7sMNUzz
Tidfj/6J98EzOka/q16Iu8fhXkPtpjHARhZRLZvh7FxtxKdgYC7AHxai+S03GJsa
Vgb/294aRl5z2XeoAi5nwclWct+C225msw==
=g/IV
-----END PGP PUBLIC KEY BLOCK-----
FEDORA_KEY
my $rpm_query = '%{NAME} %{EPOCH} %{VERSION} %{RELEASE} %{ARCH} %{VCS}\n';

sub fedora_host {
    my ($release, $arch) = @_;
    $arch eq 'x86_64' && $release =~ /^VARIANT_ID=(?:workstation|"workstation")$/m
        && $release =~ /^VERSION_ID=(?:45|"45")$/m
        && !-e '/run/ostree-booted' && !-e '/sysroot/ostree' && !-e '/ostree'
        or die "Use conventional Fedora Workstation 45 x86-64. Atomic desktops are unsupported.\n";
    for my $tool (qw(dnf5 rpm rpmkeys sudo)) {
        -x "/usr/bin/$tool" or die "Fedora installation requires $tool.\n";
    }
    $fedora_fingerprint =~ /\A[A-F0-9]{40}\z/
        && $fedora_certificate =~ /^-----BEGIN PGP PUBLIC KEY BLOCK-----/
        or die "Fedora downloads are not available yet.\n";
    return 'rpm';
}

sub fedora_installed {
    my ($release, $exact) = @_;
    my $installed = output('rpm', '-qa', '--qf', $rpm_query, 'taskling-desktop');
    return 0 unless length $installed;
    $installed =~ /\Ataskling-desktop \(none\) ([0-9.]+(?:~beta\.[0-9]+)?) ([0-9]+) x86_64 git:([a-f0-9]{40})\z/
        or die "Unexpected Taskling RPM. Keep the existing installation and check its origin.\n";
    my ($version, $order, $source) = ($1, $2, $3);
    my $ready = "1:$order+$version";
    $version =~ s/~/-/;
    version_key($version);
    my $identity = {schema => 1, channel => $channel, version => $version, order => 0 + $order, source_sha => $source};
    my $local = read_file('/usr/lib/taskling-desktop/installed.json');
    ($json->encode($identity) . "\n") eq $local && read_file('/var/lib/taskling-desktop/ready') eq "$ready\n"
        or die "Taskling needs repair. Check the package manager before retrying.\n";
    die "Installed RPM differs from this release.\n" if $exact && $version ne $release->{version};
    existing_build($release, $version, $order, $source);
    print "Open Taskling from the applications menu.\n";
    return 1;
}

sub rpm_fingerprints {
    my $keys = output('rpmkeys', @_, '--list');
    return map { /\A([A-Fa-f0-9]{40,64})\b/ ? uc($1) : die "Cannot identify RPM signing key.\n" }
        split /\n/, $keys;
}

sub verify_rpm {
    my ($dir, $file, $key, $release) = @_;
    my @isolated = ('--dbpath', "$dir/db", '--define', '_keyring rpmdb', '--define', '_pkgverify_level all');
    mkdir "$dir/db", 0700 or die "Cannot create temporary RPM database.\n";
    run('rpm', @isolated, '--initdb');
    run('rpmkeys', @isolated, '--import', $key);
    my @trusted = rpm_fingerprints(@isolated);
    @trusted == 1 && $trusted[0] eq $fedora_fingerprint or die "Unexpected Fedora signing key.\n";
    my $status = output('rpmkeys', @isolated, '--checksig', $file);
    $status =~ /\bsignatures OK\z/i or die "RPM signature missing or invalid.\n";
    (my $version = $release->{version}) =~ s/-/~/;
    output('rpm', @isolated, '-qp', '--qf', $rpm_query, $file)
        eq "taskling-desktop (none) $version $release->{order} x86_64 git:$release->{source_sha}"
        or die "RPM does not match this release.\n";
    output('rpm', @isolated, '-qp', '--obsoletes', $file) eq ''
        or die "Refusing an RPM that replaces other packages.\n";
}

sub stage_rpm_input {
    my ($input, $output, $digest) = @_;
    sysopen STDIN, $input, O_RDONLY | O_NOFOLLOW | O_NONBLOCK or die "Cannot reopen Fedora download.\n";
    run('sudo', '/usr/bin/dd', "of=$output", 'bs=1M', 'conv=excl', 'status=none');
    open STDIN, '<', '/dev/tty' or die "Run in an interactive terminal.\n";
    output('sudo', '/usr/bin/sha256sum', $output) eq "$digest  $output"
        or die "Fedora staging checksum mismatch.\n";
}

sub install_fedora {
    my ($file, $release, $asset) = @_;
    my $dir = tempdir('/tmp/taskling-rpm-XXXXXXXX', CLEANUP => 1);
    my $key = "$dir/package.asc";
    write_file($key, $fedora_certificate);
    print "Checking the RPM signature and package identity…\n";
    verify_rpm($dir, $file, $key, $release);
    print "Verified Taskling $release->{version} ($channel, build $release->{order}).\n";
    return if fedora_installed($release);
    open STDIN, '<', '/dev/tty' or die "Run in an interactive terminal to review DNF's plan.\n";
    my $enroll = !grep { $_ eq $fedora_fingerprint } rpm_fingerprints();
    if ($enroll) {
        print "Signing fingerprint: $fedora_fingerprint\n",
              "Adding this key grants system-wide RPM trust, including for packages other than Taskling.\n",
              "The key stays trusted if you cancel DNF or uninstall. Type trust to add it, or Enter to cancel: ";
        my $answer = <STDIN>;
        defined $answer && $answer eq "trust\n" or die "Cancelled without adding the signing key.\n";
    }
    print "Review DNF's plan. Decline unexpected removals or replacements.\n";
    my $stage = output('sudo', '/usr/bin/mktemp', '-d', '/var/tmp/taskling.XXXXXXXXXX');
    $stage =~ m{\A/var/tmp/taskling\.[A-Za-z0-9]{10}\z} or die "Cannot stage RPM.\n";
    my ($rpm, $cert) = ("$stage/taskling-desktop.rpm", "$stage/package.asc");
    eval {
        stage_rpm_input($file, $rpm, $asset->{sha256});
        stage_rpm_input($key, $cert, Digest::SHA::sha256_hex($fedora_certificate)) if $enroll;
        unless (fedora_installed($release)) {
            if ($enroll && !grep { $_ eq $fedora_fingerprint } rpm_fingerprints()) {
                run('sudo', '/usr/bin/rpmkeys', '--import', $cert);
            }
            grep { $_ eq $fedora_fingerprint } rpm_fingerprints() or die "RPM key is not trusted.\n";
            run('sudo', '/usr/bin/dnf5', '--setopt=localpkg_gpgcheck=1', '--setopt=assumeyes=0',
                '--setopt=defaultyes=0', '--setopt=install_weak_deps=0', 'install', $rpm);
            fedora_installed($release, 1) or die "Fedora did not finish installation.\n";
        }
    };
    my $error = $@;
    run('sudo', '/usr/bin/rm', '-f', '--', $rpm, $cert);
    run('sudo', '/usr/bin/rmdir', '--', $stage);
    die $error if $error;
}

sub platform {
    my $os = output('uname', '-s');
    my $arch = output('uname', '-m');
    if ($os eq 'Darwin' && $arch eq 'arm64') {
        my ($major) = output('sw_vers', '-productVersion') =~ /\A([0-9]+)\./;
        return 'zip' if $major && $major >= 14;
    }
    if ($os eq 'Linux' && ($arch eq 'x86_64' || FEDORA_ENABLED)) {
        my $release = read_file('/usr/lib/os-release');
        return fedora_host($release, $arch) if FEDORA_ENABLED && $release =~ /^ID=(?:fedora|"fedora")$/m;
        return 'pkg.tar.zst' if $arch eq 'x86_64' && ARCH_ENABLED && $release =~ /^ID=(?:arch|"arch")$/m;
        return 'deb' if $arch eq 'x86_64' && $release =~ /^ID=(?:ubuntu|"ubuntu")$/m
            && $release =~ /^VERSION_ID=(?:24\.04|"24\.04")$/m
            && output('dpkg', '--print-architecture') eq 'amd64';
    }
    die "Use macOS 14 or later on Apple silicon (native Terminal), or Ubuntu 24.04 x86-64.\n";
}

sub download {
    my ($url, $file, $limit) = @_;
    my @cmd = -x '/usr/bin/curl'
        ? ('curl', '-qfsSL', '--proto', '=https', '--proto-redir', '=https',
           '--connect-timeout', '15', '--max-time', '900', '--max-filesize', $limit, $url)
        : ('wget', '--no-config', '--https-only', '--timeout=30', '--tries=2', '-qO-', $url);
    open my $in, '-|', @cmd or die "Install curl or wget and retry.\n";
    sysopen my $out, $file, O_WRONLY | O_CREAT | O_EXCL, 0600 or die "Cannot stage download.\n";
    my $size = 0;
    while (1) {
        my $n = read($in, my $chunk, 65536);
        defined $n or die "Download interrupted.\n";
        last if !$n;
        $size += $n;
        die "Download exceeds expected size.\n" if $size > $limit;
        print {$out} $chunk or die "Cannot write download. Check free space.\n";
    }
    close $in or die "Download failed. Check your connection and retry.\n";
    close $out or die "Cannot finish download. Check free space.\n";
}

sub unbase64 {
    my ($data) = @_;
    my $bytes = decode_base64($data);
    length($bytes) && encode_base64($bytes, '') eq $data or die "Invalid release encoding.\n";
    return $bytes;
}

sub version_key {
    my ($v) = @_;
    my $n = qr/(0|[1-9][0-9]{0,7})/;
    my $suffix = $channel eq 'beta' ? qr/-beta\.([1-9][0-9]{0,7})/ : qr//;
    my @parts = $v =~ /\A$n\.$n\.$n$suffix\z/;
    @parts && ($parts[0] || $parts[1]) or die "Invalid $channel version.\n";
    return join '', map { sprintf '%08d', $_ } @parts;
}

# Reconstruct every field, including the other platform's assets. The signing
# format uses sorted, compact JSON. Comparing bytes rejects type changes,
# duplicate keys, unexpected fields and noncanonical spellings.
sub validate {
    my ($body) = @_;
    my $p = $json->decode($body);
    my ($v, $order, $sha) = @$p{qw(version order source_sha)};
    version_key($v);
    $order =~ /\A[0-9]{8}\z/ && $order > 10_000_000 && $order <= 99_989_999
        && $sha =~ /\A[0-9a-f]{40}\z/ or die "Invalid release identity.\n";
    my %targets = (zip => ['macos', 'arm64'], dmg => ['macos', 'arm64'], deb => ['ubuntu', 'amd64']);
    if ($companion eq 'arch') {
        %targets = map { $_ => ["arch", "x86_64"] } qw(pkg.tar.zst pkg.tar.zst.sig);
        $p->{assets}[0]{kind} eq "pkg.tar.zst" or die "Unexpected package order.\n";
    }
    %targets = (rpm => ["fedora", "x86_64"]) if $companion eq 'fedora';
    my @rows;
    for my $row (@{$p->{assets}}) {
        my ($kind, $size, $hash) = @$row{qw(kind size sha256)};
        my $target = delete $targets{$kind} or die "Unexpected release asset.\n";
        my ($platform, $arch) = @$target;
        my $name = "Taskling-$v-$platform-$arch.$kind";
        $size =~ /\A[1-9][0-9]{0,9}\z/ && $size < 2**31 && $hash =~ /\A[0-9a-f]{64}\z/
            or die "Invalid release size or checksum.\n";
        push @rows, {platform => $platform, arch => $arch, kind => "$kind", name => $name,
            size => 0 + $size, sha256 => "$hash",
            url => "https://github.com/$repo/releases/download/v$v/$name"};
    }
    my $expected = {schema => 1, channel => $channel, version => "$v", order => 0 + $order,
        source_sha => "$sha", assets => \@rows};
    !%targets && $json->encode($expected) eq $body or die "Unexpected $channel release metadata.\n";
    return $expected;
}

sub authenticate {
    my ($tmp, $envelope) = @_;
    $envelope =~ s/\s+\z//;
    my $signed = $json->decode($envelope);
    my $payload = unbase64($signed->{payload});
    my $signature = unbase64($signed->{signature});
    keys(%$signed) == 2 && $json->encode($signed) eq $envelope or die "Invalid release envelope.\n";
    write_file("$tmp/pin", $pin);
    write_file("$tmp/signature", $signature);
    write_file("$tmp/payload", $payload);
    run('openssl', 'dgst', '-sha256', '-verify', "$tmp/pin", '-signature', "$tmp/signature", "$tmp/payload");
    return validate($payload);
}

sub owned_dir {
    my ($dir) = @_;
    mkdir $dir, 0700 if !-e $dir;
    !-l $dir && -d $dir && -O $dir && -w $dir && !((stat($dir))[2] & 0022)
        or die "Need a writable directory owned by you at $dir.\n";
}

sub remember {
    my ($state, $release) = @_;
    my $file = "$state/" . ($companion ? "$companion-" : "") . "$channel.json";
    my $body = $json->encode($release);
    if (-e $file || -l $file) {
        my $previous = read_file($file);
        my $old = validate($previous);
        return if $body eq $previous;
        $release->{order} > $old->{order} && $release->{source_sha} ne $old->{source_sha}
            && version_key($release->{version}) gt version_key($old->{version})
            or die "Refusing an older or conflicting Taskling release.\n";
    }
    my ($fh, $path) = tempfile(DIR => $state, UNLINK => 1);
    print {$fh} $body or die "Cannot record release.\n";
    $fh->sync && close($fh) && rename($path, $file) or die "Cannot save release history.\n";
}

# Leave maintenance of a verified, earlier installation to its own updater.
sub existing_build {
    my ($release, $version, $order, $source) = @_;
    return if $version eq $release->{version} && $order eq $release->{order}
        && $source eq $release->{source_sha};
    $order =~ /\A[0-9]{8}\z/ && $order > 10_000_000 && $order < $release->{order}
        && $source =~ /\A[0-9a-f]{40}\z/ && $source ne $release->{source_sha}
        && version_key($version) lt version_key($release->{version})
        or die "Conflicting or newer installation. Nothing was replaced.\n";
    print "Keeping Taskling $version. Open it for automatic updates.\n";
}

sub verify_app {
    my ($app, $release, $existing) = @_;
    !-l $app && -d $app && -O $app && -w $app
        or die "Leave the existing app in place and check its ownership.\n";
    my $id = "ai.arcee.taskling.electron.$channel";
    my $requirement = qq(identifier "$id" and anchor apple generic)
        . ' and certificate 1[field.1.2.840.113635.100.6.2.6] exists'
        . ' and certificate leaf[field.1.2.840.113635.100.6.1.13] exists'
        . ' and certificate leaf[subject.OU] = "GX2X7F63TH" and notarized';
    run('codesign', '--verify', '--strict', '--deep', "-R=$requirement", $app);
    run('syspolicy_check', 'distribution', $app);
    run('spctl', '--assess', '--type', 'execute', $app);
    my $resources = "$app/Contents/Resources";
    my $manifest = $json->decode(read_file("$resources/manifest.json"));
    my $engine = $json->decode(read_file("$resources/engine-identity.json"));
    my ($order, $source, $version) = @$release{qw(order source_sha version)};
    if ($existing) {
        ($order, $source, $version) = ($manifest->{order}, $engine->{source_revision}, $engine->{product_version});
    }
    my $identity = {track => $channel, product_version => $version,
        source_revision => $source, build_id => "taskling-$channel-$order-$source"};
    $manifest->{kind} eq 'release-macos' && $manifest->{bundleIdentifier} eq $id && $manifest->{architecture} eq 'arm64'
        && $manifest->{sourceRevision} eq $source && $manifest->{order} == $order
        && $json->encode($engine) eq $json->encode($identity)
        && $json->encode($manifest->{engine_identity}) eq $json->encode($identity)
        && -x "$resources/taskling" or die "App does not match this release.\n";
    existing_build($release, $version, $order, $source) if $existing;
}

sub prepare_mac {
    my ($release) = @_;
    my $dir = "$home/Applications";
    my $system = '/Applications/Taskling.app';
    die "Taskling.app exists in /Applications. Nothing was replaced. Check that copy before continuing.\n"
        if -e $system || -l $system;
    owned_dir($dir);
    my $app = "$dir/Taskling.app";
    if (-e $app || -l $app) {
        verify_app($app, $release, 1);
        register_app($app);
        return;
    }
    return sub {
        my ($file) = @_;
        my $stage = tempdir('.taskling-XXXXXXXX', DIR => $dir, CLEANUP => 1);
        run('ditto', '-x', '-k', $file, $stage);
        my $candidate = "$stage/Taskling.app";
        verify_app($candidate, $release);
        # Foundation refuses an occupied destination, including a directory.
        run('osascript', '-l', 'JavaScript', '-e', <<'MOVE', $candidate, $app);
ObjC.import('Foundation');
function run(paths) {
    if (!$.NSFileManager.defaultManager.moveItemAtPathToPathError(paths[0], paths[1], null))
        throw Error('Could not move Taskling. Check for an existing app.');
}
MOVE
        register_app($app);
    };
}

sub register_app {
    my ($app) = @_;
    run('/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister',
        '-f', $app);
    print "Open Taskling in your home folder’s Applications directory.\n";
}

sub installed_deb {
    my ($release, $exact) = @_;
    my $fields = '${Package} ${db:Status-Abbrev} ${Architecture} ${Version} ${Taskling-Channel} ${Taskling-Source}\n';
    my $list = output('dpkg-query', '-W', "-f=$fields");
    my @rows = grep { /^taskling-desktop / } split /\n/, $list;
    return 0 if !@rows || (@rows == 1 && $rows[0] =~ /^taskling-desktop rc  /);
    @rows == 1 && $rows[0] =~ /\Ataskling-desktop ii  amd64 1:([0-9]+)\+([0-9.]+(?:~beta\.[0-9]+)?) $channel ([a-f0-9]{40})\z/
        or die "Existing package differs or needs repair. See https://github.com/arcee-ai/taskling/blob/main/SUPPORT.md\n";
    my ($order, $version, $source) = ($1, $2, $3);
    $version =~ s/~/-/;
    die "Installed package version differs.\n" if $exact && $version ne $release->{version};
    existing_build($release, $version, $order, $source);
    return 1;
}

sub install_ubuntu {
    my ($file, $release, $asset) = @_;
    (my $v = $release->{version}) =~ s/-/~/;
    my $version = "1:$release->{order}+$v";
    for my $field (['Package', 'taskling-desktop'], ['Architecture', 'amd64'], ['Version', $version],
                      ['Taskling-Channel', $channel], ['Taskling-Source', $release->{source_sha}]) {
        output('dpkg-deb', '--field', $file, $field->[0]) eq $field->[1]
            or die "Unexpected Debian package $field->[0].\n";
    }
    if (!installed_deb($release)) {
        print "Ubuntu needs permission to install Taskling and its dependencies.\n";
        my $dir = output('sudo', '/usr/bin/mktemp', '-d', '/var/tmp/taskling.XXXXXXXXXX');
        $dir =~ m{\A/var/tmp/taskling\.[A-Za-z0-9]{10}\z} or die "Could not stage package.\n";
        my $deb = "$dir/taskling-desktop.deb";
        # APT reads only a root-owned copy. Recheck it after the privilege boundary.
        eval {
            # Open the input as the invoking user, never as root.
            sysopen STDIN, $file, O_RDONLY | O_NOFOLLOW or die "Cannot reopen download.\n";
            run('sudo', '/usr/bin/dd', "of=$deb", 'bs=1M', 'conv=excl', 'status=none');
            open STDIN, '<', '/dev/null' or die "Cannot reset input.\n";
            output('sudo', '/usr/bin/sha256sum', $deb) eq "$asset->{sha256}  $deb"
                or die "Staged package checksum mismatch.\n";
            unless (installed_deb($release)) {
                run('sudo', '/usr/bin/apt-get', 'install', '--no-install-recommends', '--no-remove',
                    '-y', $deb);
            }
            installed_deb($release, 1) or die "Ubuntu did not finish the installation.\n";
        };
        my $error = $@;
        run('sudo', '/usr/bin/rm', '-f', '--', $deb);
        run('sudo', '/usr/bin/rmdir', '--', $dir);
        die $error if $error;
    }
    print "Open Taskling from Show Apps.\n";
}

sub main {
    die "Run the installer as your own user, without sudo.\n" if !$>;
    my $kind = platform();
    $companion = $kind eq 'pkg.tar.zst' ? 'arch' : $kind eq 'rpm' ? 'fedora' : '';
    die "Local package installation unavailable.\n" if defined $folder && !$companion;
    if ($companion eq 'arch') {
        $arch_primary =~ /\A[A-F0-9]{40}\z/ && $arch_signer =~ /\A[A-F0-9]{40}\z/
            && $arch_primary ne $arch_signer && $arch_certificate =~ /^-----BEGIN PGP PUBLIC KEY BLOCK-----/
            or die "Taskling downloads are not available yet.\n";
    }
    die "Taskling downloads are not available yet.\n" unless DOWNLOADS_ENABLED && $pin =~ /^-----BEGIN PUBLIC KEY-----/;
    $home =~ m{\A/} && -d $home && -O $home or die "Check your home folder.\n";
    my $state = "$home/.taskling-installer";
    owned_dir($state);
    sysopen my $lock, "$state/lock", O_WRONLY | O_CREAT | O_NOFOLLOW, 0600
        or die "Cannot open installer lock.\n";
    flock($lock, LOCK_EX | LOCK_NB) or die "Another installation is in progress.\n";
    my $tmp = tempdir('download-XXXXXXXX', DIR => $state, CLEANUP => 1);
    print "Checking the Taskling $channel release…\n";
    my $feed = $companion ? "$companion/$channel" : $channel;
    unless (defined $folder) {
        download("https://raw.githubusercontent.com/$repo/main/updates/$feed.json", "$tmp/feed", 65536);
    }
    my $envelope = read_file(defined $folder ? "$folder/update-$companion.json" : "$tmp/feed");
    length($envelope) <= 65536 or die "Oversized metadata.\n";
    my $release = eval { authenticate($tmp, $envelope) }
        or die "Cannot authenticate this $channel release. Check the connection and retry.\n";
    remember($state, $release);
    return install_arch($tmp, $release, $envelope, $folder) if $companion eq 'arch';
    my ($asset) = grep { $_->{kind} eq $kind } @{$release->{assets}};
    my $install;
    if ($kind eq 'zip') {
        $install = prepare_mac($release) or return;
    } elsif ($kind eq 'rpm') {
        return if fedora_installed($release);
        $install = sub { install_fedora($_[0], $release, $asset) };
    } else {
        if (installed_deb($release)) {
            print "Open Taskling from Show Apps.\n";
            return;
        }
        $install = sub { install_ubuntu($_[0], $release, $asset) };
    }
    my $file = "$tmp/$asset->{name}";
    print "Downloading $asset->{name}…\n";
    if (defined $folder) {
        sysopen my $src, "$folder/$asset->{name}", O_RDONLY | O_NOFOLLOW | O_NONBLOCK
            or die "Cannot open local package.\n";
        -f $src && -s $src == $asset->{size} or die "Wrong local package size.\n";
        sysopen my $dst, $file, O_WRONLY | O_CREAT | O_EXCL, 0600 or die "Cannot stage local package.\n";
        my $left = $asset->{size};
        while ($left) {
            my $count = read($src, my $chunk, 65536);
            $count && $count <= $left && print {$dst} $chunk or die "Local package changed.\n";
            $left -= $count;
        }
        close $dst or die "Cannot finish writing local package.\n";
    } else {
        download($asset->{url}, $file, $asset->{size});
    }
    sysopen my $fh, $file, O_RDONLY | O_NOFOLLOW or die "Cannot read download.\n";
    -f $fh && -s $fh == $asset->{size}
        && Digest::SHA->new(256)->addfile($fh)->hexdigest eq $asset->{sha256}
        or die "Download size or checksum mismatch. Retry from a trusted network.\n";
    print "Verified Taskling $release->{version} ($channel, build $release->{order}).\n" unless $kind eq 'rpm';
    $install->($file);
}

main();
INSTALLER
