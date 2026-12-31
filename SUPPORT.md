# Help with Taskling

## Bring your Pilot history over

Finish chats, stop active tasks and terminals, then quit Desktop Pilot. Keep
the original app and its data. On first launch, stable can offer a one-time
import if you used the default Pilot profile and haven't used stable before.
Choose the import to copy your history. Declining skips the copy and saves
that choice.

Stable and beta have separate histories. Pilot used the beta profile. Changes
you make in stable won't appear in beta. If stable already has data or you
chose a custom location, Taskling won't merge the two histories. If the
import stops, keep both profiles intact. Check free space, quit both apps and
start stable again. Avoid moving databases by hand or opening newer data
with an older app.

## Choose a channel

The main downloads and the terminal command install stable. When the
download page offers an optional beta, use its separate download links to
try a prerelease. For a fresh terminal installation, add `--beta` just before
the last `)` in the command, so it ends with `install.sh --beta)`. A beta
installation receives beta updates. The installer leaves an existing app
on its current channel.

## Usage data

Sharing with Arcee is on by default. Taskling reports first launch, first
reply, active days and daily counts of sessions started and turns completed,
cancelled or failed. Reports include a random profile ID, event ID and time,
app version, channel, operating system, processor and how you used Taskling
(for example, the desktop window or a browser). Usage reports exclude prompts,
replies, code, file paths and account details.

To opt out, open **Settings → General → Privacy**.

- **Taskling 0.1.1** — Turn off **Share anonymous performance data**.
  There’s no first-launch banner.
- **Taskling 0.1.0** — Turn off **Share usage data with Arcee**. You can also
  choose **Turn off** on the first-launch notice.

Turning off sharing stops collection and clears unsent events. An upload
already in progress can finish.

To opt out before first launch, set `DO_NOT_TRACK=1` in the app's environment.
This overrides the switch while set. Fully quit Taskling before relaunching.

- **Mac** — With the default zsh shell, add `export DO_NOT_TRACK=1` to
  `~/.zprofile`. Taskling reads your login shell's preference even when
  you open the app from Finder or the Dock.
- **Ubuntu** — Run `DO_NOT_TRACK=1 /usr/bin/taskling-desktop` for one launch.
  For launches from Show Apps, add `export DO_NOT_TRACK=1` to `~/.profile`,
  then sign out and back in.

## Install or update safely

The terminal installer uses an embedded public key to verify each release
before it downloads the app. If it says “Taskling downloads are not available
yet,” installation is paused. Check back on the [download page](README.md)
later. You don't need to change your security settings.

- **A download stopped or verification failed.** Check your connection, clock
  and free space. Retry from the [download page](README.md). Don't bypass
  macOS security checks or install a package with a mismatched checksum.
- **You already have Taskling.** Open your installed copy so it can update.
  The command won't replace a different app or switch channels. On Mac, check
  both Applications folders. Keep one working copy and avoid running from
  the disk image. Use the same account that installed the app.
- **Ubuntu can't install the download.** Confirm you have Ubuntu 24.04 on
  x86-64. Check your internet connection so Ubuntu can resolve dependencies.
  If a package is unavailable, complete your usual system maintenance before
  retrying. Don't force installation or disable the browser sandbox.
- **Ubuntu reports a busy package manager.** Wait for other installs to
  finish. If Ubuntu reports an interrupted installation, follow its package
  repair instructions before trying again. Don't delete lock files. Only one
  channel of the desktop package can be installed at a time.
- **An update hasn't appeared.** Reconnect to the internet and allow time
  for another check. Active tasks or terminals may delay installation. Save
  your work before quitting. Never force quit to get an update.

## Ask for help

[Search existing issues](https://github.com/arcee-ai/taskling/issues) or
[open a report](https://github.com/arcee-ai/taskling/issues/new/choose).
Include your OS version, processor, channel and build. The terminal installer
prints the version and build after verification. For browser installs include
the original filename if the build is unknown.

Issues are public. Use a minimal example with invented names. Remove account
details, private code, prompts, file paths, tokens and keys. Don't upload raw
logs, profiles, databases or unredacted screenshots. For possible security
problems, use [private reporting](SECURITY.md).
