# hub-bar

Your Linux server in the Mac menu bar. CPU, GPU, memory, disks, network and containers at a glance, in a native SwiftUI app.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/desktop-dark.png">
  <img src="docs/desktop-light.png" alt="The menu bar item with its panel open, and the floating window">
</picture>

## what you get

- live numbers in the menu bar, you pick which ones
- a panel with 20 minutes of history for GPU, VRAM, CPU, memory, disk activity and network
- a floating window that stays on top of every app and full screen space, in any size
- a notification when the server goes offline, a container or service breaks, or a disk is almost full

The floating window follows its size: two columns when it is wide, only the numbers when it is small.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/wide-dark.png">
  <img src="docs/wide-light.png" width="560" alt="The floating window, wide">
</picture>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/small-dark.png">
  <img src="docs/small-light.png" width="180" alt="The floating window, small">
</picture>

The pictures show the real app with made-up data from `tests/demo.py`.

## 1. on the server

One Python file, no packages. Linux with Python 3.8 or newer.

```
curl -O https://raw.githubusercontent.com/DogukanUrker/hub-bar/main/server/hub-bar.py
python3 hub-bar.py --install
```

This runs it in the background as a systemd user unit. Leave out `--install` to just try it.

With [Tailscale](https://tailscale.com) that is all: it listens on localhost and the Tailscale address. Without Tailscale, open it to your home network:

```
python3 hub-bar.py --install --host 0.0.0.0
```

**There is no password.** Anyone who can reach the port can read the status page (names of containers, disks and failed services included). It is read only, but don't open it to the internet.

| flag | what it does |
| --- | --- |
| `--name` | the name in the app, default is the host name |
| `--host`, `--port` | where it listens, port `1131` by default |
| `--disk /mnt/media=Media` | show only the disks you name, can be repeated |
| `--allow-host` | a public domain name you use for this machine, for example behind a reverse proxy |

## 2. on the mac

macOS 15 or newer. The app is built on your Mac, which needs Apple's command line tools (`xcode-select --install`), not Xcode.

```
git clone https://github.com/DogukanUrker/hub-bar
cd hub-bar
./app/install.sh my-server
```

`my-server` is the address of your server: a name, an IP, or `name:port`. You can change it later in Settings.

To update, run `git pull` and `./app/install.sh` again. To remove it, delete `Hub.app` from Applications. On the server: `systemctl --user disable --now hub-bar`.

## what works today

- NVIDIA GPUs through `nvidia-smi`. The first GPU is shown.
- AMD GPUs through the kernel's sensor files. I don't own one, so this is only tested with fake files. Tell me if it works.
- Docker containers, if your user may run `docker ps`
- not yet: ZFS pools, Intel GPUs, more than one server

Parts your server doesn't have are hidden.

## your own server

The app only reads `http://<address>/status.json`, so anything that serves this shape works. The full list of fields is in [`Status.swift`](app/Sources/Status.swift). Fields with a `?` are optional, and some are never sent by `hub-bar.py`: `jobs`, `runs` and `finished` add a list of long running jobs with progress bars and "job finished" notifications.

To work on the app without a server, run `python3 tests/demo.py` and use the address `127.0.0.1`.

## license

Apache 2.0
