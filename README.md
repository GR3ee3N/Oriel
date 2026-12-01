<div align="center">

<img src="apps/oriel/addon/resources/icon.png" alt="Oriel" width="128">
<img src="apps/dormer/addon/resources/icon.png" alt="Dormer" width="128">
<img src="apps/cupola/addon/resources/icon.png" alt="Cupola" width="128">

# Oriel, Dormer & Cupola

**Plex, Jellyfin & Silo clients for CoreELEC 22 on Amlogic devices.**

</div>

| App | Server | Kodi add-on ID |
| --- | --- | --- |
| Oriel | Plex | `script.oriel.oriel` |
| Dormer | Jellyfin 10.10 or later | `script.oriel.dormer` |
| Cupola | Silo | `script.oriel.cupola` |

## Status

> [!WARNING]
> **Experimental software.** CoreELEC or Kodi updates can break it.

No support is provided. These third-party clients have no affiliation with
Plex, Jellyfin or Silo.

## Hardware

Requires an Amlogic device with a Mali GPU running CoreELEC 22
(Kodi 22, 64-bit). Tested on:

- Ugoos AM9 Pro (S905X5M, Mali-G310)
- Ugoos AM6B+ (S922X, Mali-G52)

Other devices and CoreELEC versions have not been tested.

## Installation

1. In Kodi, enable **Settings → System → Add-ons → Unknown sources**.
2. Go to **Settings → File manager → Add source**, enter
   `https://gr3ee3n.github.io/oriel-repository/` and name it **Oriel**.
3. Go to **Add-ons → Install from zip file → Oriel** and select
   `repository.oriel.zip`.
4. Go to **Add-ons → Install from repository → Oriel repository → Video add-ons**,
   select **Oriel**, **Dormer** or **Cupola**, then **Install**. Kodi also
   installs the Oriel display add-on.
5. Open the app from your video add-ons.

## Building from source

On macOS or Linux with Docker running, run these commands from the
repository root.

```sh
tools/engine.sh
tools/build.sh oriel release
```

The build goes to `.cache/out/script.oriel.oriel/`. Pass `dormer` to build
Dormer or `cupola` to build Cupola. Use the same app name when deploying
and restarting.

With the Oriel display add-on installed, replace `YOUR_BOX_ADDRESS` with
your device’s hostname or IP address to try the build.

```sh
BOX=root@YOUR_BOX_ADDRESS tools/deploy.sh oriel
BOX=root@YOUR_BOX_ADDRESS tools/restart.sh oriel
```

Install ShellCheck and run `tools/check.sh` to run the project checks.

See [DEVELOPMENT.md](DEVELOPMENT.md) for the code's layout, releases, logs
and measuring on a device.
