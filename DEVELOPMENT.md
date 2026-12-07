# Developing Oriel

Oriel's apps, written in Dart & drawn by Flutter, running inside Kodi on CoreELEC through `vfs.oriel.display`. Each is its own add-on: Oriel for Plex as `script.oriel.oriel`, Dormer for Jellyfin as `script.oriel.dormer` and Cupola for Silo as `script.oriel.cupola`.

The add-on needs nothing but `vfs.oriel.display`. Its Python side starts the Flutter embedder, plays media through Kodi's player & passes remote keys on. The app talks to it over the Unix socket `/run/oriel-app/app.sock`, one JSON object per line each way: the add-on sends its state, the playback position as it moves, remote keys & command replies, and the app sends commands. `addon/link.py` describes the messages. Each app keeps `store.json` in its add-on data folder. The file holds an integer `schemaVersion` and a `settings` object containing the account and preferences. Kodi reads media through a local proxy that adds the server's headers, so tokens stay out of Kodi's URLs & logs.

## Layout

One Dart workspace, resolved together by `flutter pub get` at the top:

- `packages/oriel_kodi`: the link to the add-on, Kodi's player & display state, and the saved settings.
- `packages/oriel_media`: the server-neutral model (items, rows, queues, markers) & the `Provider` interface a backend implements.
- `packages/oriel_ui`: the screens, focus navigation, player controls & playback logic.
- `backends/plex`: Plex sign-in, servers, libraries & playback reports.
- `backends/jellyfin` & `backends/silo`: the same for Jellyfin & Silo, with the server found on the network or typed in. Each searches the network itself: Jellyfin by UDP broadcast, Silo by multicast DNS.
- `apps/oriel`, `apps/dormer` & `apps/cupola`: each app's entry point & its add-on manifest & artwork.
- `embedder/`: the Rust program that loads Flutter's engine & renders into GBM buffers for the display add-on. It takes the display add-on's wire format from the protocol crate published with the display add-on release that `DISPLAY_VERSION` in `tools/build.sh` names.
- `addon/`: the add-on's Python code. `app.py` runs the add-on: its state & commands, playback, keys, and when the app shows. `link.py` is the app's socket, `embedder.py` starts the embedder, `display.py` talks to the display add-on, `proxy.py` passes media to Kodi & `fonts.py` downloads the extra fonts.

## Build

Docker on macOS or Linux, on an arm64 or x86_64 machine:

```sh
tools/engine.sh
tools/build.sh oriel release   # or dormer, cupola
```

The output lands in `.cache/out/script.oriel.oriel/`. `tools/container.sh` builds the container for the machine's CPU & runs it as the calling user; on x86_64 it cross-compiles for the box's arm64. The build container compiles the embedder with the Rust version `embedder/rust-toolchain.toml` pins, & keeps the toolchain in `.cache/rustup/`. `tools/engine.sh` downloads the engines the build links, matching the container's Flutter version, and needs running once per Flutter version: `profile` & `release` use the AOT engines & their `gen_snapshot` from flutter-pi's CI in `.cache/engine/<mode>/`, and `debug` uses Google's JIT engine in `.cache/engine/`. The embedder's bindings to the engine, `embedder/src/flutter/bindings.rs`, come from that engine's `flutter_embedder.h`; when a new engine changes the header, the build stops until `tools/bindgen.sh` regenerates them.

With `FONTS_URL` set to the folder the font ZIP will be downloaded from, the build also writes the extra fonts to `.cache/fonts/` & lets the add-on offer them. Without it, the add-on has no `fonts.json` & Settings hides the row. `tools/fonts.py` takes them from Debian's Noto packages in the build container: colour emoji, Japanese for all CJK text cut into slices of 512 characters, and the other scripts whole, each in Regular & Bold. The app loads a font the first time it lays out text with a character that needs that font. Flutter's engine reads neither WOFF2 nor SVG colour emoji, & takes a font's weight from separate files rather than a variable font's axis, so the ZIP holds static OpenType fonts & CBDT emoji.

Run the checks before committing:

```sh
tools/check.sh
```

It runs ShellCheck over `tools/`, the Python tests in `tests/` (the font download & packaging), rustfmt & Clippy over the embedder and Flutter's analyzer over the Dart code. It needs ShellCheck (`brew install shellcheck` on macOS, the `shellcheck` package on Linux). Playback, remote keys & the display need testing on a box.

The three add-ons share one version, the `version` in the workspace's `pubspec.yaml`. `DISPLAY_VERSION` in `tools/build.sh` is the oldest display add-on the apps run on.

## Release

Every release holds Oriel, Dormer & Cupola at that version, whichever apps changed. Bump it in a commit of its own, then run, from a fresh clone of `git@github.com:GR3ee3N/Oriel.git`:

```sh
tools/release.sh
```

It downloads the engines into a copy of the committed tree, runs `tools/check.sh`, builds the three apps with the extra fonts, and packages them in `.cache/release/files`: a ZIP per add-on, the font ZIP, `addons.xml` for Kodi's repository add-on, the artwork it lists & SHA-256 checksums. `tools/package.py` checks each ZIP's files, its version & display add-on version, and that `fonts.json` points into the same release. Then it tags the commit & drafts the GitHub release, its notes listing the commits since the last release; publishing it on GitHub releases it. `tools/release.sh --dry-run` stops after packaging.

## Run on a box

```sh
BOX=root@YOUR_BOX_ADDRESS tools/deploy.sh oriel
BOX=root@YOUR_BOX_ADDRESS tools/restart.sh oriel
```

`deploy.sh` copies the add-on with rsync & enables it, and installs the box tools in `tools/box/` to `/storage/oriel-app/tools/`: `kodirpc.py` calls Kodi's JSON-RPC, such as `python3 /storage/oriel-app/tools/kodirpc.py Input.Down` for a remote key; `restart.sh` exits a running copy through its socket, waits for it to close & opens the add-on again. A running copy keeps its old build until it restarts.

The log is `/storage/.kodi/userdata/addon_data/script.oriel.oriel/app.log`, rotated to `app.old.log` on start & at 2 MiB (Dormer & Cupola write `app.log` in their own add-on data folders). It combines `addon:` lines (commands, playback, proxy), `oriel-app:` lines (embedder), & `dart:` lines (app) with monotonic timestamps & token, password, and PIN redaction.

The extra fonts unpack into `fonts/` in that folder. An `env.json` file there passes variables to the add-on & embedder on the next start; `embedder/src/main.rs` lists them. The Settings **Debug logging** toggle (or `{"ORIEL_DEBUG_LOG": "1"}` in `env.json`) adds failed or slow HTTP requests, server discovery probes, & Kodi track state. For active debugging, benchmarks, & box testing, `{"ORIEL_DEV_LOG": "1"}` adds every HTTP & proxy request, key delivery timings, key names, focus labels (outside password & PIN entry), overlay transitions, & embedder buffer details; `{"ORIEL_STATS": "5"}` adds frame & memory stats every 5 seconds (off by default).

The embedder renders with Impeller at 1920×1080. GL fills its buffers from the bottom row up & Impeller can't flip them, so the app flips its root itself. Impeller leaves the edges of shapes jagged on a framebuffer with one sample per pixel, so the buffers take 4 samples, at some GPU time; `{"ORIEL_MSAA": "1"}` in `env.json` turns that off.

## Measure

```sh
BOX=root@YOUR_BOX_ADDRESS tools/bench.sh --profile "YOUR_PROFILE"
BOX=root@YOUR_BOX_ADDRESS tools/bench.sh --profile "YOUR_PROFILE" --scenario /storage/oriel-app/tools/bench/scroll.json --repeat 3 --warmup 0
```

`tools/bench.sh` copies the box tools to the box and runs `tools/box/bench/bench.py` with the scenario in `bench.json` beside it. `tools/bench.sh compare BASE NEW` compares two reports & exits 3 when NEW is worse; it reads reports from the WebKit builds too. Use the Plex profile name shown in the app for `YOUR_PROFILE`. The box must sit idle at Kodi's Home with the app signing in automatically as that profile. Frame timing comes from the embedder's `ORIEL_FRAME_LOG`, key delivery from the add-on's `ORIEL_DEV_LOG=1` trace, which a run turns on. The `app_*` measures cover the embedder process.

The second command keeps Home moving through 36 vertical & 36 horizontal key presses, 150 ms apart. It moves down three rows & back six times, then right six tiles & back three times. The embedder prepares the next frame while Kodi draws the current one. During browsing it waits for Kodi’s draw confirmation before submitting the next buffer.

## License

Oriel, Dormer & Cupola are licensed under the GNU General Public License, version 3 or later (`LICENSE`). Each add-on carries that license as `LICENSE.txt` and, in `THIRD-PARTY-NOTICES.txt`, the licenses of what it bundles: the Inter fonts under the SIL Open Font License (`packages/oriel_ui/fonts/LICENSE.txt`), then the Flutter engine, Dart and the pub packages, from the notices Flutter collects at build time. The optional font package carries the Noto fonts' licenses in its own `LICENSE.txt`.
