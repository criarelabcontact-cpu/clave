<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="marca/logo/clave-assinatura-vertical.svg">
    <img src="marca/logo/clave-assinatura-vertical-claro.svg" alt="Clave" width="220">
  </picture>
</p>

<p align="center"><b>The right key, at the right time.</b></p>

<p align="center">A free, open-source alternative to Mixed In Key for DJs, on the Mac.</p>

**English** · [Português](README.pt-BR.md) · [Español](README.es.md)

Clave is a free and open-source Mac app for DJs, in the same family as Mixed In Key. It analyzes your music collection (key, BPM, energy and cue points), helps you build sets and mashups on two decks, and separates each track into vocals, melody, bass and drums. It is an independent project, with its own code, and has no connection with Mixed In Key.

![The collection, with the key wheel](docs/imagens/colecao.jpg)

## What it does

- **Analysis:** key (shown as a code from 1A to 12B, as a musical name, or both), BPM, energy from 1 to 10, up to 8 cue points and the chord loop of each track.
- **Key wheel and matches:** shows which tracks in your collection fit the one you loaded, in key and energy.
- **Two decks:** hear two tracks together with the beats matched, change key and tempo, save favorite mashups and build a set track by track.
- **Stems:** each track in a deck is split into vocals, melody, bass and drums, on your Mac, with level controls and WAV export.
- **Tags:** writes key, BPM and energy into your files. Every write is done on a copy, the audio is verified, and only then the file is swapped.
- **Other DJ software:** exports cues, key and playlists to rekordbox through an XML file. Serato and Traktor exports exist but were not checked against the real programs.
- **Languages:** English, Portuguese and Spanish, chosen in Settings.

Formats: MP3, WAV, AIFF, M4A (including Apple Lossless), FLAC and OGG.

## Install

1. Download the `.dmg` from the [Releases](../../releases) page.
2. Drag Clave to the Applications folder and open it.
3. The first time, macOS warns that it could not verify the app, because it is not signed with Apple. Open System Settings > Privacy & Security, scroll to the notice about Clave and click "Open Anyway".

Requirements: a Mac with an Apple processor (M1 or newer) and macOS 14 or newer. The app was built and tested on macOS 27 only.

## Build from source

You need the Xcode Command Line Tools (Swift 6). Xcode itself is not required.

```bash
scripts/build-app.sh
```

The app is created at `build/Clave.app`. For stems, download the model first: see [`modelos/LEIA-ME.md`](modelos/LEIA-ME.md). Without it the app works, with stems turned off.

Run the tests with:

```bash
scripts/test.sh
```

The code, its comments and the tests are written in Portuguese. Every text shown on screen goes through `L("…")`; translations live in `Sources/ClaveLanguage`. To add a language, add a `Strings.xx.swift` file and a case to `AppLanguage`; the tests fail if a text is missing a translation.

## Status

Version 0.10.0. The rekordbox export, the decks and the stems have had limited real-world use so far. Keep backups of your music and of your DJ library.

## License

[MIT](LICENSE). Third-party components are listed in [THIRD-PARTY.md](THIRD-PARTY.md). Clave is not affiliated with Mixed In Key, rekordbox, Serato or Traktor.
