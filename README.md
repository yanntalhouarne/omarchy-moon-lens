# MoonLens

A native **Moonlight & Sunshine** bar launcher for the [Omarchy](https://omarchy.org) desktop shell — connect to paired Sunshine or Apollo PCs in one click, wake sleeping hosts over LAN, switch stream profiles without touching `Moonlight.conf`, and pair new hosts via LAN discovery.

![MoonLens preview](preview.png)

## Highlights

- **Calm by default, clear while streaming** — sits quietly as a crescent moon icon (`󰖔`) in the top bar while idle, then lights up as a glowing accent pill (`● 󰄙 Gaming-Rig`) whenever a Moonlight stream is active.
- **Live Host Cards, Favorites & Resume (`Hosts` tab)** — reads your existing hosts from `Moonlight.conf` strictly read-only, checks reachability and latency (ms) on open, tags LAN vs VPN (`Tailscale`) connections, remembers your last session for 1-click **Resume**, opens each host's Sunshine Web UI (`https://<host>:47990`) in one click, caches and refreshes host apps (`moonlight list`), and pins favorite apps (`★`) to the top.
- **One-Click Wake-on-LAN** — sends a standard UDP magic packet to sleeping hosts that have a saved MAC address and polls automatically until Sunshine comes online.
- **Clean Disconnect & Safe 2-Click Quit App** — **Disconnect** closes your local Moonlight stream window while leaving the host app running; **Quit App** stops the running Sunshine session using an inline 2-click confirmation bar (`Esc` cancels).
- **Stream Profiles & Granular Controls (`Settings` tab)** — instant presets (**LAN Gaming**, **Desktop 4:4:4**, **Travel**, **Custom**) plus Match Display (reads your active Hyprland monitor resolution and refresh rate), FPS (`30–144`), Bitrate (`5–150 Mbps`), Codec (`Auto / AV1 / HEVC / H.264`), Decoder (`Auto / HW / SW`), Display Mode, HDR, YUV 4:4:4, V-Sync, Frame Pacing, Performance Overlay, Audio Channels, System Keys Capture (`Never` by default so Omarchy shortcuts stay active), and Input toggles.
- **Zero Writes to `Moonlight.conf`** — stream settings are saved in Omarchy's plugin settings and passed cleanly via Moonlight's native CLI flags, leaving your `Moonlight.conf` client certificates and keys completely untouched.
- **Built-in Host Pairing (`Pair` tab)** — discovers Sunshine and Apollo hosts on your local network via mDNS (`avahi-browse`), detects unpaired hosts in `Moonlight.conf`, supports manual IP/hostname entry (LAN or Tailscale), displays a click-to-copy 4-digit pairing PIN right inside MoonLens (headless, no fullscreen Moonlight dialog), and includes a 1-click **Webapp** button to open Sunshine's PIN page.
- **Native & Flatpak Moonlight** — detects native `moonlight` / `moonlight-qt` automatically and falls back cleanly to Flatpak (`com.moonlight_stream.Moonlight`) and its Flatpak config path.
- **7 Built-in Languages** — English, Danish, German, Spanish, French, Japanese, and Brazilian Portuguese, following Omarchy's language and theme live.

## Requirements

- [Moonlight](https://moonlight-stream.org/) (native `moonlight` on `PATH` or Flatpak `com.moonlight_stream.Moonlight`)
- Python 3 (standard library only, included on Omarchy)
- Optional: `avahi-browse` for local LAN mDNS host discovery (`Pair` tab)
- Optional: `hyprctl` for automatic **Match Display** monitor resolution detection
- Optional: `wl-copy` for click-to-copy pairing PINs

## Install

```bash
omarchy plugin add https://github.com/yanntalhouarne/omarchy-moon-lens --enable --section right
```

Update or remove anytime:

```bash
omarchy plugin update io.github.yanntalhouarne.moon-lens
omarchy plugin remove io.github.yanntalhouarne.moon-lens
```

## Controls & Shortcuts

| Input | Action |
|---|---|
| **Left-click** bar widget | Open or close MoonLens (`Hosts` tab) |
| **Right-click** bar widget | Jump directly to `Settings` tab |
| **Middle-click** bar widget | Open the full Moonlight GUI |
| `1` / `2` / `3` | Switch between **Hosts**, **Settings**, and **Pair** tabs |
| `R` | Refresh hosts (or scan LAN on the **Pair** tab) |
| `M` | Open the full Moonlight GUI |
| `Esc` | Cancel inline Quit confirmation, or close popup |

## Configuration

All preferences can be edited directly inside the **Settings** tab or via Omarchy's plugin settings:

| Setting | Default | Description |
|---|---|---|
| `activeProfile` | `gaming` | Stream preset: `gaming`, `desktop`, `travel`, or `custom` |
| `resolution` | `match` | `match` (active Hyprland display), `720p`, `1080p`, `1440p`, or `4k` |
| `fps` | `60` | Frame rate (`30`–`144`) |
| `bitrateMbps` | `40` | Video bitrate in Mbps (`5`–`150`) |
| `videoCodec` | `auto` | `auto`, `AV1`, `HEVC`, or `H.264` |
| `videoDecoder` | `auto` | `auto`, `hardware`, or `software` |
| `displayMode` | `borderless` | `borderless`, `fullscreen`, or `windowed` |
| `audioConfig` | `stereo` | `stereo`, `5.1-surround`, or `7.1-surround` |
| `captureSysKeys` | `never` | `never` (keeps Omarchy shortcuts active), `fullscreen`, or `always` |
| `hdr`, `yuv444`, `vsync`, `framePacing`, `perfOverlay` | Preset defaults | Video pipeline flags passed to Moonlight CLI |
| `audioOnHost`, `muteOnFocusLoss`, `absoluteMouse`, `reverseScroll`, `swapGamepadButtons`, `gameOptimization`, `quitAfter`, `keepAwake` | Preset defaults | Audio, input, and session flags passed to Moonlight CLI |
| `favoriteApps` | `""` | Pinned host apps (`hostUuid::appName`) shown at the top of each host |
| `lastHostUuid`, `lastAppName` | `""` | Automatically saved for 1-click **Resume** in the Hosts tab |

## Privacy & Network Behavior

- **Strictly read-only on `Moonlight.conf`** — MoonLens never modifies `Moonlight.conf` (native or Flatpak) and explicitly skips private key, certificate, and unique ID values when reading hosts (server certificate presence is checked as a boolean only to distinguish paired vs unpaired hosts).
- **Local network only while open** — idle background polling reads `/proc` locally with zero network traffic. Opening the popup performs brief TCP reachability probes only to your already-discovered host endpoints (port `47989`). Clicking **Wake** sends a standard local UDP Wake-on-LAN broadcast packet (`255.255.255.255:9`) for the selected paired host. Clicking **Scan LAN** queries local mDNS `_nvstream._tcp` services via `avahi-browse`.
- **Headless PIN pairing & local Disconnect** — clicking **Pair** generates a one-time random 4-digit pairing code and passes it via Moonlight's `--pin` CLI option with `QT_QPA_PLATFORM=offscreen` (the only interface Moonlight CLI provides for a predefined PIN; this code is ephemeral and displayed onscreen by design). Clicking the PIN copies it via `wl-copy` stdin. Clicking **Disconnect** sends `SIGTERM` only to the current user's verified `moonlight` stream process.
- **No external services or telemetry** — MoonLens never contacts third-party servers.

## License

[MIT](LICENSE)
