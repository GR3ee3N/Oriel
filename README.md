<div align="center">

<img src="apps/oriel/addon/resources/icon.png" alt="Oriel" width="128">
<img src="apps/dormer/addon/resources/icon.png" alt="Dormer" width="128">
<img src="apps/cupola/addon/resources/icon.png" alt="Cupola" width="128">
<img src="apps/lancet/addon/resources/icon.png" alt="Lancet" width="128">
<img src="apps/lucarne/addon/resources/icon.png" alt="Lucarne" width="128">

# Oriel

**Media server clients for CoreELEC 22 on Amlogic devices.**

</div>

| App | Server | Kodi add-on ID |
| --- | --- | --- |
| Oriel | Plex | `script.oriel.oriel` |
| Dormer | Jellyfin 10.10 or later | `script.oriel.dormer` |
| Cupola | Silo | `script.oriel.cupola` |
| Lancet | Emby 4.10 or later | `script.oriel.lancet` |
| Lucarne | Tofa | `script.oriel.lucarne` |

> [!WARNING]
> The apps are experimental & come without support. CoreELEC or Kodi updates
> can break them.

They're third-party clients, not affiliated with the makers of these servers.

## Hardware

An Amlogic device with a Mali GPU running CoreELEC 22 (Kodi 22, 64-bit).
Tested on:

- Ugoos AM9 Pro (S905X5M, Mali-G310)
- Ugoos AM6B+ (S922X, Mali-G52)

## Installation

1. In Kodi, enable **Settings → System → Add-ons → Unknown sources**.
2. Go to **Settings → File manager → Add source**, enter
   `https://gr3ee3n.github.io/oriel-repository/` and name it **Oriel**.
3. Go to **Add-ons → Install from zip file → Oriel** and select
   `repository.oriel.zip`.
4. Go to **Add-ons → Install from repository → Oriel repository → Video add-ons**,
   pick an app and select **Install**. Kodi also installs the Oriel display
   add-on.

The app is then in your video add-ons.

## Building from source

On macOS or Linux with Docker running:

```sh
tools/engine.sh
tools/build.sh oriel release
```

The build goes to `.cache/out/script.oriel.oriel/`. For another app, replace
`oriel` with its folder name in `apps/`.

To try the build on a device that has the Oriel display add-on, replace
`YOUR_BOX_ADDRESS` with its hostname or IP address:

```sh
BOX=root@YOUR_BOX_ADDRESS tools/deploy.sh oriel
BOX=root@YOUR_BOX_ADDRESS tools/restart.sh oriel
```

[DEVELOPMENT.md](DEVELOPMENT.md) covers the code's layout, checks, releases,
logs & benchmarks.
