<p align="center">
  <a href="https://wemiller.com/apps/mi-speaks/"><img src="docs/readme/icon.png" width="128" height="128" alt="Mi Speaks app icon"></a>
</p>

<h1 align="center">Mi Speaks</h1>

<p align="center"><b>A voice you will actually want to listen to.</b></p>

<p align="center">
  <a href="https://apps.apple.com/app/id6451395651"><img src="docs/readme/app-store.png" height="44" alt="Get Mi Speaks on the App Store"></a>&nbsp;
  <a href="https://wemiller.com/apps/mi-speaks/"><img src="docs/readme/website.png" height="44" alt="Hear it on the website"></a>
</p>

<p align="center">
  <img src="docs/readme/hero.webp" width="100%" alt="Mi Speaks on three iPhones and an Apple Watch: a book page with the spoken word lit up, the list of Studio Voices, the chapters it found, and the watch reading along">
</p>

Somewhere on your phone are nineteen articles you are definitely going to read one day. Mi Speaks reads them to you today, while you do the washing up.

It works on iPhone, iPad and Apple Watch. Give it an article, a book or a PDF, press play, and follow along or close your eyes.

## What it reads, and how

- **Anything, at any length.** Paste text, share it from another app, open a PDF, or take a photo of a page.
- **Every word lights up.** In a PDF, that happens on the real page, right where the word is printed.
- **It finds the chapters.** If a book has no table of contents, Mi Speaks looks for the headings and makes a list.
- **It keeps going.** Lock the screen or switch apps, and the story carries on.
- **It keeps quiet about you.** The voices run on your device, with no account to make. One exception is yours to choose: connect your own ElevenLabs account (Premium), and the text being read is sent there, only after you allow it.

## Meet the Studio Voices

Twenty-eight of them, American and British. They breathe, they phrase, and they work in airplane mode. You can even blend two into a voice of your own. Five are waiting [on the web page](https://wemiller.com/apps/mi-speaks/), so press play and judge for yourself.

## Free, and Premium

| Free | Premium |
|---|---|
| Any text, any length, no time limit | All twenty-eight Studio Voices |
| Every voice already on your device | Every speed from 0.5x to 2x, plus Turbo |
| Three saved readings, each with its place kept | As many as you like, synced through your own iCloud |
| Word highlighting, PDF pages and chapters | Save a reading as an audio file |

Premium is optional. You can pay monthly, yearly, or once for good, and your family can share it. It's also part of the Miller Suite and Ultimate plans. [Prices are here](https://wemiller.com/apps/mi-speaks/pricing/).

## Get it

[Download Mi Speaks from the App Store](https://apps.apple.com/app/id6451395651). It's free, and you need iOS or iPadOS 26, or watchOS 26, or later.

## Build it yourself

You need a Mac with a current version of Xcode.

```sh
git clone https://github.com/blaineam/Mi-Speaks.git
cd Mi-Speaks
open "Mi Speaks.xcodeproj"
```

Pick a simulator and press Run. For your own iPhone, choose your own team and bundle identifiers under Signing first. Studio Voices need a real device: the simulator plays a stand-in voice instead.

Wondering how a phone turns words into a voice without asking a server? [How Mi Speaks works](docs/HOW-IT-WORKS.md) explains the parts.

## Lend your voice

Bugs, ideas and pull requests are all welcome. [Open an issue](https://github.com/blaineam/Mi-Speaks/issues), or read [how to contribute](CONTRIBUTING.md) first. We keep things friendly here, and the [code of conduct](CODE_OF_CONDUCT.md) says how. For a security problem, please use **Report a vulnerability** on the Security tab.

## License

The code of Mi Speaks is free software under the [GNU AGPL, version 3 or later](LICENSE). Read it, learn from it, change it and share it, as long as you pass the same freedoms on.

The name, icon and artwork stay with Mi Speaks, and [TRADEMARKS.md](TRADEMARKS.md) explains what that means for a fork. Parts made by other people keep [their own licenses](THIRD-PARTY-NOTICES.md).

<p align="center"><sub>Made by <a href="https://wemiller.com">Blaine Miller</a>, along with <a href="https://wemiller.com/apps/">a whole family of apps</a>.</sub></p>
