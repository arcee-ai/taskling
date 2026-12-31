# Taskling

Taskling is a desktop app for working with coding agents on your projects.

<!-- taskling-stable -->

| [**Download for Mac**](https://github.com/arcee-ai/taskling/releases/download/v0.1.0/Taskling-0.1.0-macos-arm64.dmg) | [**Download for Ubuntu**](https://github.com/arcee-ai/taskling/releases/download/v0.1.0/Taskling-0.1.0-ubuntu-amd64.deb) |
| :---: | :---: |
| Apple silicon · macOS 14+ · DMG | Ubuntu 24.04 · x86-64 · DEB |

<!-- /taskling-stable -->
<!-- taskling-beta -->
<!-- /taskling-beta -->

Choose the download that matches your operating system and processor.
On Linux, `uname -m` should show `x86_64` and `/etc/os-release` should identify
Ubuntu 24.04. The Ubuntu package is the only Linux download listed here.

**Coming from Desktop Pilot?** Finish active work and quit Pilot first. Read
[how to bring your history over](SUPPORT.md#bring-your-pilot-history-over)
before opening Taskling.

Taskling shares usage data with Arcee by default, including first launch,
first reply and daily activity counts. These reports exclude your prompts,
replies and code. In Taskling 0.1.1, there’s no first-launch banner. To opt out,
open **Settings → General → Privacy** and turn off **Share anonymous performance data**.
If you’re still on 0.1.0, you can choose **Turn off** on the first-launch notice.
On either version, you can
[disable sharing before launch with `DO_NOT_TRACK=1`](SUPPORT.md#usage-data).

## Install from a browser

**Mac** — On Apple silicon with macOS 14 or later, open the disk image,
drag **Taskling** to **Applications**, eject the image and open the
installed app. The app is signed and notarized. You may see
**Mark Van Aken** as the developer while we transition to company signing.
If asked to replace an app, cancel and [check your existing copy](SUPPORT.md).

**Ubuntu** — Open **Downloads** in Files. Right-click the downloaded `.deb`,
choose **Open With** and select **App Center**. Choose **Install** and authorize
the package installation. Open **Taskling** from **Show Apps**. If App Center
can't open the file, use the terminal command below.

## Install from Terminal

This command installs the full stable desktop app. You don't need a GitHub
account, a checkout or developer tools. [Read the installer](install.sh)
before running it. Run it as yourself, without `sudo`.

```sh
(u=https://raw.githubusercontent.com/arcee-ai/taskling/main/install.sh; script=$(if command -v curl >/dev/null; then curl -qfsS "$u"; else wget --no-config --max-redirect=0 -qO- "$u"; fi) && /bin/sh -c "$script" install.sh)
```

The installer checks the release signature, file size and checksum. On Mac,
open **Taskling** in your home folder’s **Applications** directory. On Ubuntu,
authorize the package installation once, then open **Taskling** from **Show Apps**.

## First launch

Open **Settings → Accounts & keys** to connect a model provider. Choose
**New project** and select the folder you want to work in. Pick a model
and start a chat. Keep credentials in the account settings.

## Updates and help

Taskling checks for updates at launch and periodically. It stays on your
channel and waits for a safe pause or clean exit to finish an update.
Keep working while it downloads. You don't need to run the installer again.

[Get help or recover an installation](SUPPORT.md) ·
[Report a bug or request a feature](https://github.com/arcee-ai/taskling/issues/new/choose) ·
[Report a security issue privately](SECURITY.md)
