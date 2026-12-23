# Third-party notices — YouTubeCar Brave Adblock POC

## Brave adblock-rust

- Project: https://github.com/brave/adblock-rust
- Version pinned by the JNI wrapper: 0.14.0
- License: Mozilla Public License 2.0 (MPL-2.0)
- The POC's Rust dependency and JNI wrapper sources are retained under `native/brave-adblock-jni/`.
- License text and upstream source are available from the upstream repository.

## Filter lists bundled by the candidate workflow

The APK candidate build downloads the following lists at build time and stores their text in `assets/brave-adblock-filters.txt`:

- EasyList: https://easylist.to/easylist/easylist.txt
- EasyPrivacy: https://easylist.to/easylist/easyprivacy.txt
- Brave Unbreak: https://raw.githubusercontent.com/brave/adblock-lists/master/brave-unbreak.txt

The combined filter asset retains list contents and their upstream attribution comments. Each build records SHA-256 digests for the source lists and combined asset in its artifact.

## Scope

This POC currently applies network-request filtering only. Cosmetic filters, scriptlets, resource replacement/redirect handling, update scheduling and YouTube-specific ad handling remain separate integration stages. The existing YouTubeCar `player-bridge.js` is not modified.
