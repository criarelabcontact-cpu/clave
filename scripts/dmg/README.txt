Clave 0.10.0

Analyzes your music collection (key, BPM, energy and cues), helps you build
sets and mashups on two decks, and separates each track into vocals, melody,
bass and drums. The app is in English, Portuguese and Spanish: choose the
language in Settings.


HOW TO INSTALL

1. Drag Clave to the Applications folder.
2. Open Clave. The first time, macOS warns that it could not verify the app,
   because it is not signed with Apple.
3. Open System Settings > Privacy & Security, scroll to the notice about
   Clave and click "Open Anyway". You only need to do this once.

If you prefer Terminal, this command clears the block:

   xattr -dr com.apple.quarantine /Applications/Clave.app


WHAT YOU NEED

- A Mac with an Apple processor (M1 or newer).
- macOS 14 or newer. The app was built and tested on macOS 27; it was not
  tested on earlier versions.
- For stems: about 3 GB of free memory while a track is being separated.


WHAT THE APP DOES WITH YOUR FILES

- It only reads your music. It writes to a file only when you use "Write",
  and always on a copy that is checked before replacing the original.
- The collection is stored in ~/Library/Application Support/Clave.
- Stems stay in a temporary folder and are gone when the app closes.


THIRD-PARTY LICENSES

- Stem separation: SCNet model, by Weinan Tong and others, MIT license.
  The license text is inside the app, at Contents/Resources/LICENSE-SCNet.
- OGG file reading: stb_vorbis, by Sean Barrett, public domain.

Clave is not affiliated with Mixed In Key, rekordbox, Serato or Traktor.
Those names belong to their owners.
