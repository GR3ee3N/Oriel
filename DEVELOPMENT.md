# Developing Oriel

Oriel is a set of Kodi add-ons for CoreELEC, each a client for one media server. The [README](README.md) lists them. They share an interface written in Dart & drawn by Flutter; `vfs.oriel.display`, the one add-on they depend on, shows it inside Kodi.

An add-on's Python side starts the Flutter embedder, plays media through Kodi's player & passes on remote keys. The app talks to it over the Unix socket `/run/oriel-app/app.sock`, one JSON object per line; `addon/link.py` describes the messages. Kodi reads media through a local proxy that adds the server's headers, so tokens stay out of Kodi's URLs & logs.

Each app saves its account & preferences in `store.json` in its add-on data folder, as an integer `schemaVersion` & a `settings` object.

## Layout

One Dart workspace, resolved by `flutter pub get` at the top:

- `packages/oriel_kodi`: the link to the add-on, Kodi's player & display state, and the saved settings.
- `packages/oriel_media`: the media model (items, rows, queues, markers), the `Account` & `Provider` interfaces a backend implements, and helpers that work for any server.
- `packages/oriel_ui`: the screens, focus navigation, player controls & playback logic.
- `backends/<name>`: one server's sign-in, discovery, libraries & playback reports.
- `apps/<name>`: an app's entry point, add-on manifest & artwork.
- `embedder/`: the Rust program that loads Flutter's engine & renders into GBM buffers for the display add-on.
- `addon/`: the add-on's Python code. `app.py` runs the add-on, `link.py` is the app's socket, `embedder.py` starts the embedder, `display.py` talks to the display add-on, `proxy.py` passes media to Kodi & `fonts.py` downloads the extra fonts.

A backend keeps its server's endpoints, field names, error codes & sign-in to itself, and describes the server to the interface with a `ServerKind`. It imports neither another backend nor `oriel_ui`. Code in `packages/` & `addon/` names no server. `tests/test_boundaries.py` checks both rules.

## Build

Needs Docker on macOS or Linux, arm64 or x86_64:

```sh
tools/engine.sh
tools/build.sh oriel release
```

The first argument is a folder in `apps/`; the output lands in `.cache/out/script.oriel.<app>/`. `tools/container.sh` runs the build container as the calling user & cross-compiles for arm64 on x86_64.

`tools/engine.sh` downloads the engines the build links & needs running once per Flutter version. `profile` & `release` builds use the AOT engines from flutter-pi's CI, `debug` uses Google's JIT engine. When a new engine changes `flutter_embedder.h`, the build stops until `tools/bindgen.sh` regenerates `embedder/src/flutter/bindings.rs`.

The apps share the `version` in the workspace's `pubspec.yaml`. `DISPLAY_VERSION` in `tools/build.sh` is the oldest display add-on they run on, and the release whose protocol crate the embedder builds against.

### Extra fonts

With `FONTS_URL` set to the folder the font ZIP will be downloaded from, the build also writes the extra fonts to `.cache/fonts/` & lets the add-on offer them. Without it, Settings hides the row. An app unpacks them into `fonts/` in its add-on data folder.

`tools/fonts.py` takes them from Debian's Noto packages: colour emoji, Japanese for all CJK text cut into slices of 512 characters, and the other scripts whole, each in Regular & Bold. The app loads a font the first time it lays out a character that needs it. Flutter's engine reads neither WOFF2 nor SVG colour emoji, & takes weights from separate files, so the ZIP holds static OpenType fonts & CBDT emoji.

## Check

Run this before committing:

```sh
tools/check.sh
```

It runs ShellCheck, the Python & Flutter tests, rustfmt, Clippy & Flutter's analyzer. ShellCheck has to be installed on your machine (`brew install shellcheck` on macOS, the `shellcheck` package on Linux); the rest runs in the container or on Python 3. Playback, remote keys & the display need testing on a box.

## Release

Every release holds all the apps, whichever changed. Bump the version in a commit of its own, then run this from a fresh clone of `git@github.com:GR3ee3N/Oriel.git`:

```sh
tools/release.sh
```

It checks & builds a copy of the committed tree, then packages a ZIP per add-on, the font ZIP, `addons.xml` for Kodi's repository add-on, the artwork it lists & SHA-256 checksums in `.cache/release/files`. Then it tags the commit & drafts a GitHub release whose notes list the commits since the last one. Kodi sees the release once you publish the draft. `tools/release.sh --dry-run` stops after packaging.

## Run on a box

```sh
BOX=root@YOUR_BOX_ADDRESS tools/deploy.sh oriel
BOX=root@YOUR_BOX_ADDRESS tools/restart.sh oriel
```

`deploy.sh` copies & enables the add-on, and installs the tools in `tools/box/` to `/storage/oriel-app/tools/`. One of them, `kodirpc.py`, calls Kodi's JSON-RPC: `python3 /storage/oriel-app/tools/kodirpc.py Input.Down` presses a remote key. A running app keeps its old build until `restart.sh` closes & reopens it.

### Try a build & drive the app

`tools/box.sh` opens an app on the box, presses remote keys, reads its log & takes screenshots. It needs the add-on installed once with `deploy.sh`, and a profile it may use:

```sh
export BOX=root@YOUR_BOX_ADDRESS PROFILE="YOUR_PROFILE"
tools/box.sh try oriel + keys down select + shot details
tools/box.sh wait playing + seek end-20 + log
tools/box.sh done
```

`try` mounts the build in `.cache/out/` over the installed add-on; `start` opens the installed one. Both turn on `ORIEL_DEV_LOG` & close the app if it's signed in as anyone but `YOUR_PROFILE`. `done` closes the app & removes the mounts. A restart of the box removes them too, and so do 30 minutes without a command while nothing is playing.

Steps joined by `+` run over one SSH connection, and the first one that fails ends the run. Each key waits for the app to handle it, then prints the label that has the focus. `tools/box.sh help` lists the steps. Screenshots land in `.cache/box/`.

For anything the steps don't cover, `tools/box.sh run FILE` runs a Python file on the box with the driver as `box`: `box.press("down")` returns the focused label, `box.kodi.call(METHOD, PARAMS)` calls Kodi's JSON-RPC & `box.log` follows the app's log.

### Logs

Each app logs to `app.log` in its add-on data folder, `/storage/.kodi/userdata/addon_data/script.oriel.<app>/`, & rotates it to `app.old.log` on start & at 2 MiB. Lines start with `addon:` (commands, playback, proxy), `oriel-app:` (embedder) or `dart:` (app). Tokens, passwords & PINs are redacted.

An `env.json` file in the same folder sets variables on the next start:

- `{"ORIEL_DEBUG_LOG": "1"}` logs failed or slow HTTP requests, server discovery & Kodi track state, the same as **Debug logging** in Settings.
- `{"ORIEL_DEV_LOG": "1"}` logs every HTTP & proxy request, key names & timings, focus labels (outside password & PIN entry), overlay transitions & embedder buffers.
- `{"ORIEL_STATS": "5"}` logs frame & memory stats every 5 seconds.

`embedder/src/main.rs` lists the embedder's variables.

### Rendering

The embedder renders with Impeller at 1920×1080. GL fills its buffers from the bottom row up & Impeller can't flip them, so the app flips its root itself. Impeller leaves the edges of shapes jagged at one sample per pixel, so the buffers take 4; `{"ORIEL_MSAA": "1"}` in `env.json` turns that off & saves GPU time.

The embedder prepares the next frame while Kodi draws the current one. While browsing, it waits for Kodi to confirm a draw before submitting the next buffer.

## Measure

```sh
BOX=root@YOUR_BOX_ADDRESS tools/bench.sh --profile "YOUR_PROFILE"
BOX=root@YOUR_BOX_ADDRESS tools/bench.sh --profile "YOUR_PROFILE" --scenario /storage/oriel-app/tools/bench/scroll.json --repeat 3 --warmup 0
```

The box must sit idle at Kodi's Home, with Oriel signing in automatically as the Plex profile `YOUR_PROFILE`. The first command runs the scenario in `tools/box/bench/bench.json`. The second scrolls Home through 36 vertical & 36 horizontal key presses, 150 ms apart.

`tools/bench.sh compare BASE NEW` compares two reports & exits 3 when NEW is worse. Frame timing comes from the embedder's `ORIEL_FRAME_LOG` & key delivery from `ORIEL_DEV_LOG`, which a run turns on. The `app_*` measures cover the embedder process.

## License

The apps are licensed under the GNU General Public License, version 3 or later (`LICENSE`). Each add-on carries it as `LICENSE.txt`, and the licenses of what it bundles in `THIRD-PARTY-NOTICES.txt`: the Inter fonts, the Flutter engine, Dart & the pub packages. `LICENSES/` holds those of the embedder's Rust crates. The font ZIP carries the Noto fonts' licenses in its own `LICENSE.txt`.
