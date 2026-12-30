#!/bin/sh
# Run as the person who will use Taskling. Only the Ubuntu package manager needs sudo.
set -eu
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
unset PERL5LIB PERL5OPT PERLLIB
umask 077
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
use constant DOWNLOADS_ENABLED => 0;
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
    sysopen my $fh, $path, O_RDONLY | O_NOFOLLOW or die "Cannot read $path.\n";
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

sub platform {
    my $os = output('uname', '-s');
    my $arch = output('uname', '-m');
    if ($os eq 'Darwin' && $arch eq 'arm64') {
        my ($major) = output('sw_vers', '-productVersion') =~ /\A([0-9]+)\./;
        return 'zip' if $major && $major >= 14;
    }
    if ($os eq 'Linux' && $arch eq 'x86_64') {
        my $release = read_file('/usr/lib/os-release');
        return 'deb' if $release =~ /^ID=(?:ubuntu|"ubuntu")$/m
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
    my $file = "$state/$channel.json";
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
    die "Taskling downloads are not available yet.\n" unless DOWNLOADS_ENABLED && $pin =~ /^-----BEGIN PUBLIC KEY-----/;
    $home =~ m{\A/} && -d $home && -O $home or die "Check your home folder.\n";
    my $state = "$home/.taskling-installer";
    owned_dir($state);
    sysopen my $lock, "$state/lock", O_WRONLY | O_CREAT | O_NOFOLLOW, 0600
        or die "Cannot open installer lock.\n";
    flock($lock, LOCK_EX | LOCK_NB) or die "Another installation is in progress.\n";
    my $tmp = tempdir('download-XXXXXXXX', DIR => $state, CLEANUP => 1);
    print "Checking the Taskling $channel release…\n";
    download("https://raw.githubusercontent.com/$repo/main/updates/$channel.json", "$tmp/feed", 65536);
    my $release = eval { authenticate($tmp, read_file("$tmp/feed")) }
        or die "Cannot authenticate this $channel release. Check the connection and retry.\n";
    remember($state, $release);
    my ($asset) = grep { $_->{kind} eq $kind } @{$release->{assets}};
    my $install;
    if ($kind eq 'zip') {
        $install = prepare_mac($release) or return;
    } else {
        if (installed_deb($release)) {
            print "Open Taskling from Show Apps.\n";
            return;
        }
        $install = sub { install_ubuntu($_[0], $release, $asset) };
    }
    my $file = "$tmp/$asset->{name}";
    print "Downloading $asset->{name}…\n";
    download($asset->{url}, $file, $asset->{size});
    sysopen my $fh, $file, O_RDONLY | O_NOFOLLOW or die "Cannot read download.\n";
    -f $fh && -s $fh == $asset->{size}
        && Digest::SHA->new(256)->addfile($fh)->hexdigest eq $asset->{sha256}
        or die "Download size or checksum mismatch. Retry from a trusted network.\n";
    print "Verified Taskling $release->{version} ($channel, build $release->{order}).\n";
    $install->($file);
}

main();
INSTALLER
