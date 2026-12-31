<p align="center">
  <img src="Domo/Assets.xcassets/AppIcon.appiconset/icon_512x512.png" width="96" height="96" alt="Domo app icon" />
</p>

<h1 align="center">Domo</h1>

<p align="center">
  <a href="https://github.com/Genxster1998/D0M0/releases/latest"><img src="https://img.shields.io/github/v/release/Genxster1998/D0M0?style=flat-square&amp;label=release&amp;color=3ddc84" alt="Newest release" /></a>
  <a href="https://github.com/Genxster1998/D0M0/actions/workflows/test.yml"><img src="https://img.shields.io/github/actions/workflow/status/Genxster1998/D0M0/test.yml?branch=main&amp;style=flat-square&amp;label=tests" alt="Tests of the Mac app" /></a>
  <a href="https://github.com/Genxster1998/D0M0/actions/workflows/build.yml"><img src="https://img.shields.io/github/actions/workflow/status/Genxster1998/D0M0/build.yml?branch=android&amp;style=flat-square&amp;label=android" alt="Build of the Android app" /></a>
  <a href="https://github.com/Genxster1998/D0M0/releases"><img src="https://img.shields.io/github/downloads/Genxster1998/D0M0/total?style=flat-square&amp;label=downloads" alt="Downloads" /></a>
  <br />
  <a href="https://github.com/Genxster1998/D0M0#install"><img src="https://img.shields.io/badge/macOS-15%2B-555?style=flat-square&amp;logo=apple&amp;logoColor=white" alt="macOS 15 or later" /></a>
  <a href="https://github.com/Genxster1998/D0M0/releases/latest"><img src="https://img.shields.io/badge/Mac-Apple%20silicon%20%7C%20Intel-555?style=flat-square" alt="Apple silicon and Intel" /></a>
  <a href="https://github.com/Genxster1998/D0M0/tree/android"><img src="https://img.shields.io/badge/Android-7%2B-555?style=flat-square&amp;logo=android&amp;logoColor=white" alt="Android 7 or later" /></a>
  <a href="https://github.com/Genxster1998/D0M0/tree/main"><img src="https://img.shields.io/badge/Swift-5-f05138?style=flat-square&amp;logo=swift&amp;logoColor=white" alt="Written in Swift" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--2.0-blue?style=flat-square" alt="License: GPL-2.0" /></a>
</p>

<p align="center">
  <strong>Your Android phone on your Mac.</strong><br />
  Its screen, its apps in windows of their own, and everything KDE Connect does.
</p>

<p align="center">
  <img src="docs/images/windows.png" alt="Three phone windows side by side: the phone's screen with its side buttons, and two apps" />
</p>

- **Phone windows:** the phone's screen, and any app in a window of its own
- **Notifications, messages and calls,** with replies
- **Files, photos and clipboard,** both ways
- **Scanner:** the phone's camera makes PDFs on the Mac
- **Instant hotspot:** go online with the phone from the Mac
- **Menu bar search** for apps, people and messages

It works over USB, the local network or Tailscale, with no servers or accounts in between. Without a network, everything but the phone's screen goes on over Bluetooth, which is experimental.

## Requirements

- **Mac:** macOS 15 or later, Apple silicon or Intel
- **Phone:** Android 7 or later. Root isn't needed
- **For the phone's screen and apps,** one of these two:
  - [Shizuku](https://shizuku.rikka.app) on the phone. Domo uses it first, and the Mac needs nothing else
  - **adb** on the Mac, which Domo starts only for phones without Shizuku: `brew install android-platform-tools`. Leave it where Homebrew puts it, or in [another place Domo looks](https://github.com/Genxster1998/D0M0/wiki/Requirements#adb)
- **scrcpy** doesn't have to be installed: its server is included

## Install

Everything is in the [newest release](https://github.com/Genxster1998/D0M0/releases/latest):

| | File |
| --- | --- |
| Mac with Apple silicon | `Domo-…-arm64.dmg` |
| Mac with Intel | `Domo-…-x86_64.dmg` |
| Phone | `Domo-for-Android-….apk`, or the regular KDE Connect app with [less in it](https://github.com/Genxster1998/D0M0/wiki/Install#on-the-phone) |

Drag Domo to **Applications** and open it. Apple hasn't checked it, so macOS refuses the first time: choose **Open Anyway** in **System Settings › Privacy & Security**. After that, Domo updates itself.

> [!TIP]
> Use [Tailscale](https://github.com/Genxster1998/D0M0/wiki/Tailscale) on both, even on the same Wi-Fi: it encrypts adb, and the phone keeps its address wherever it is. For the phone, [TailSocks](https://github.com/bropines/tailsocks) is an unofficial client with a better interface.

## Wiki

The **[Wiki](https://github.com/Genxster1998/D0M0/wiki)** has everything else: [setup](https://github.com/Genxster1998/D0M0/wiki/Set-up-the-phone), [features](https://github.com/Genxster1998/D0M0/wiki/Phone-windows), [keyboard shortcuts](https://github.com/Genxster1998/D0M0/wiki/Keyboard-and-mouse), [privacy](https://github.com/Genxster1998/D0M0/wiki/Privacy-and-security), [problems](https://github.com/Genxster1998/D0M0/wiki/Troubleshooting) and [building](https://github.com/Genxster1998/D0M0/wiki/Building).

## Source

| Branch | |
| --- | --- |
| [`main`](https://github.com/Genxster1998/D0M0/tree/main) | The Mac app, in Swift |
| [`android`](https://github.com/Genxster1998/D0M0/tree/android) | Domo for Android, built on KDE Connect |

## License

[GPL-2.0](LICENSE). Domo is built on [Tether](https://github.com/subhashhhhhh/Tether) by Subhash and uses [scrcpy](https://github.com/Genymobile/scrcpy)'s server. See [all credits](https://github.com/Genxster1998/D0M0/wiki/Credits). It's an independent project and not part of KDE.

<sub>The Files artwork was made for Domo. Its phone character is based on the Android robot, created and shared by Google and used under the <a href="https://creativecommons.org/licenses/by/3.0/">Creative Commons Attribution 3.0</a> licence. Its Mac character refers to the Finder icon, a trademark of Apple Inc. Domo is not affiliated with or endorsed by Apple or Google.</sub>
