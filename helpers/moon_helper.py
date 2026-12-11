#!/usr/bin/env python3
"""
MoonLens read-only Moonlight/Sunshine host inspector, TCP reachability prober,
LAN mDNS discoverer, and Wake-on-LAN sender.

Security & privacy design:
- Strictly READ-ONLY on Moonlight.conf: never modifies Moonlight.conf and
  explicitly skips all credential fields (key, certificate, srvcert, uniqueid).
- Zero elevated privileges, zero internet requests (local LAN / VPN host probes
  and UDP Wake-on-LAN magic packets only).
- Strict validation on host targets, ports, MAC addresses, and app names.
"""

from __future__ import annotations

import concurrent.futures
import ipaddress
import json
import os
import re
import secrets
import shutil
import signal
import socket
import stat
import subprocess
import sys
import threading
import time
from typing import Any

DEFAULT_HTTP_PORT = 47989
DEFAULT_HTTPS_PORT = 47984
FLATPAK_APP_ID = "com.moonlight_stream.Moonlight"
MAX_HOSTS = 32
MAX_APPS_PER_HOST = 120
MAX_DISCOVERED = 24
HOST_TARGET_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$")
UUID_RE = re.compile(r"^[0-9A-Fa-f-]{8,64}$")
MAC_COLON_RE = re.compile(r"^([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}$")
SENSITIVE_KEYS = frozenset({"key", "certificate", "srvcert", "uniqueid"})


def emit(payload: dict[str, Any], code: int = 0) -> None:
    sys.stdout.write(json.dumps(payload, ensure_ascii=False, separators=(",", ":")))
    sys.stdout.write("\n")
    sys.stdout.flush()
    raise SystemExit(code)


def clean_text(raw: Any, max_len: int = 80) -> str:
    s = re.sub(r"[\x00-\x1f\x7f]+", " ", str(raw or "")).strip()
    return s[:max_len]


def find_moonlight_cmd() -> list[str]:
    """Return argv prefix to invoke Moonlight (native binary first, Flatpak fallback)."""
    for name in ("moonlight", "moonlight-qt"):
        found = shutil.which(name)
        if found:
            return [found]
    flatpak = shutil.which("flatpak")
    if flatpak:
        try:
            res = subprocess.run(
                [flatpak, "info", FLATPAK_APP_ID],
                capture_output=True,
                timeout=2.0,
                check=False,
            )
            if res.returncode == 0:
                return [flatpak, "run", FLATPAK_APP_ID]
        except (OSError, subprocess.SubprocessError):
            pass
    return []


def find_moonlight_bin() -> str:
    cmd = find_moonlight_cmd()
    return cmd[0] if cmd else ""


def find_moonlight_conf(override: str = "") -> str:
    if override:
        return override if os.path.isfile(override) else ""
    env_conf = os.environ.get("MOONLENS_CONF_PATH", "").strip()
    if env_conf and os.path.isfile(env_conf):
        return env_conf
    home = os.path.expanduser("~")
    xdg_cfg = os.environ.get("XDG_CONFIG_HOME", "").strip()
    base_cfg = xdg_cfg if (xdg_cfg and os.path.isabs(xdg_cfg)) else os.path.join(home, ".config")
    candidates = [
        os.path.join(base_cfg, "Moonlight Game Streaming Project", "Moonlight.conf"),
        os.path.join(home, ".var", "app", "com.moonlight_stream.Moonlight", "config", "Moonlight Game Streaming Project", "Moonlight.conf"),
    ]
    for path in candidates:
        if os.path.isfile(path):
            return path
    return ""


def unquote_qt_string(raw: str) -> str:
    """Decode a QSettings INI string value (handling outer quotes and backslash escapes)."""
    s = raw.strip()
    if len(s) >= 2 and s[0] == '"' and s[-1] == '"':
        inner = s[1:-1]
        out: list[str] = []
        i = 0
        n = len(inner)
        while i < n:
            ch = inner[i]
            if ch == "\\" and i + 1 < n:
                nxt = inner[i + 1]
                if nxt == "x" and i + 3 < n:
                    hx = inner[i + 2 : i + 4]
                    try:
                        out.append(chr(int(hx, 16)))
                        i += 4
                        continue
                    except ValueError:
                        pass
                esc_map = {"n": "\n", "r": "\r", "t": "\t", "\\": "\\", '"': '"'}
                out.append(esc_map.get(nxt, nxt))
                i += 2
            else:
                out.append(ch)
                i += 1
        return "".join(out)
    return s


def parse_qt_mac(raw: str) -> str:
    """Decode a MAC address from either Qt @ByteArray(...) or colon-hex string."""
    s = raw.strip()
    if not s:
        return ""
    if MAC_COLON_RE.match(s):
        return s.replace("-", ":").upper()
    if s.startswith("@ByteArray(") and s.endswith(")"):
        body = s[len("@ByteArray(") : -1]
        buf = bytearray()
        i = 0
        n = len(body)
        esc_bytes = {
            "0": 0x00, "a": 0x07, "b": 0x08, "t": 0x09,
            "n": 0x0A, "v": 0x0B, "f": 0x0C, "r": 0x0D,
            "\\": 0x5C, '"': 0x22, "'": 0x27,
        }
        while i < n and len(buf) < 16:
            ch = body[i]
            if ch == "\\" and i + 1 < n:
                nxt = body[i + 1]
                if nxt == "x":
                    # Qt emits \xH or \xHH (1 or 2 hex digits)
                    j = i + 2
                    while j < n and j < i + 4 and body[j] in "0123456789abcdefABCDEF":
                        j += 1
                    if j > i + 2:
                        buf.append(int(body[i + 2 : j], 16) & 0xFF)
                        i = j
                        continue
                if nxt in esc_bytes:
                    buf.append(esc_bytes[nxt])
                    i += 2
                    continue
                if nxt in "01234567":
                    j = i + 1
                    while j < n and j < i + 4 and body[j] in "01234567":
                        j += 1
                    buf.append(int(body[i + 1 : j], 8) & 0xFF)
                    i = j
                    continue
                buf.append(ord(nxt) & 0xFF)
                i += 2
            else:
                buf.append(ord(ch) & 0xFF)
                i += 1
        if len(buf) == 6 and any(b != 0 for b in buf):
            return ":".join(f"{b:02X}" for b in buf)
    return ""


def is_valid_host_target(raw: str) -> bool:
    s = str(raw or "").strip()
    if not s or s.startswith("-") or len(s) > 128:
        return False
    return bool(HOST_TARGET_RE.match(s))


def classify_address(addr: str) -> str:
    s = addr.strip()
    if not s:
        return ""
    try:
        ip = ipaddress.ip_address(s)
        if ip.version == 4:
            # 100.64.0.0/10 is CGNAT used by Tailscale
            if ip in ipaddress.ip_network("100.64.0.0/10"):
                return "vpn"
            if ip.is_private or ip.is_link_local:
                return "lan"
            return "wan"
        if ip.is_private or ip.is_link_local:
            return "lan"
        return "wan"
    except ValueError:
        return "lan"


def parse_moonlight_conf(conf_path: str) -> tuple[list[dict[str, Any]], dict[str, Any]]:
    """
    Parse paired hosts and safe display defaults from Moonlight.conf strictly read-only.
    Explicitly ignores all private keys / certificates (key, certificate, srvcert, uniqueid).
    """
    if not conf_path or not os.path.isfile(conf_path):
        return [], {}

    section = ""
    general: dict[str, Any] = {}
    hosts_raw: dict[int, dict[str, Any]] = {}
    apps_raw: dict[int, dict[int, dict[str, Any]]] = {}

    try:
        fd = os.open(conf_path, os.O_RDONLY | os.O_NOFOLLOW)
        with os.fdopen(fd, "r", encoding="utf-8", errors="replace") as f:
            st = os.fstat(f.fileno())
            if not stat.S_ISREG(st.st_mode) or st.st_size > 4 * 1024 * 1024:
                return [], {}
            for line in f:
                s = line.strip()
                if not s or s.startswith("#") or s.startswith(";"):
                    continue
                if s.startswith("[") and s.endswith("]"):
                    section = s[1:-1].strip()
                    continue
                if "=" not in s:
                    continue
                key, val = s.split("=", 1)
                key = key.strip()
                val = val.strip()

                if section == "General":
                    kl = key.lower()
                    if kl in SENSITIVE_KEYS:
                        continue
                    if kl in ("width", "height", "fps", "bitrate"):
                        try:
                            general[kl] = int(val)
                        except ValueError:
                            pass
                    elif kl in ("hdr", "vsync", "framepacing", "yuv444", "hostaudio", "showperfoverlay", "gameopts", "quitappafter"):
                        general[kl] = val.lower() == "true"
                elif section == "hosts":
                    m_app = re.match(r"^(\d+)\\apps\\(\d+)\\([A-Za-z0-9_]+)$", key)
                    if m_app:
                        hi = int(m_app.group(1))
                        ai = int(m_app.group(2))
                        field = m_app.group(3).lower()
                        if hi > MAX_HOSTS or ai > MAX_APPS_PER_HOST:
                            continue
                        apps_raw.setdefault(hi, {}).setdefault(ai, {})[field] = unquote_qt_string(val)
                        continue
                    m_host = re.match(r"^(\d+)\\([A-Za-z0-9_]+)$", key)
                    if m_host:
                        hi = int(m_host.group(1))
                        field = m_host.group(2).lower()
                        if hi > MAX_HOSTS:
                            continue
                        if field == "srvcert":
                            # Presence-only boolean check; never store or expose certificate bytes.
                            hosts_raw.setdefault(hi, {})["_paired"] = bool(val and val != "@ByteArray()")
                            continue
                        if field in SENSITIVE_KEYS:
                            continue
                        hosts_raw.setdefault(hi, {})[field] = val
    except OSError:
        return [], {}

    hosts: list[dict[str, Any]] = []
    for hi in sorted(hosts_raw.keys()):
        h = hosts_raw[hi]
        hostname = clean_text(unquote_qt_string(h.get("hostname", "")), 64)
        # In Moonlight Qt, `customname` is a boolean ("true"/"false") flagging
        # whether `hostname` was user-renamed — the actual name lives in `hostname`.
        custom_raw = clean_text(unquote_qt_string(h.get("customname", "")), 64)
        custom = "" if custom_raw.lower() in ("true", "false") else custom_raw
        uuid = clean_text(unquote_qt_string(h.get("uuid", "")), 64)
        local_addr = clean_text(unquote_qt_string(h.get("localaddress", "")), 64)
        manual_addr = clean_text(unquote_qt_string(h.get("manualaddress", "")), 64)
        remote_addr = clean_text(unquote_qt_string(h.get("remoteaddress", "")), 64)

        def _port(k: str) -> int:
            try:
                p = int(h.get(k, "0") or "0")
                return p if 1 <= p <= 65535 else DEFAULT_HTTP_PORT
            except ValueError:
                return DEFAULT_HTTP_PORT

        local_port = _port("localport")
        manual_port = _port("manualport")
        remote_port = _port("remoteport")
        mac = parse_qt_mac(h.get("mac", ""))

        # Build deduplicated ordered candidate endpoints for probing/connecting
        endpoints: list[tuple[str, int, str]] = []
        seen_ep: set[tuple[str, int]] = set()
        for addr, port, tag in (
            (local_addr, local_port, "local"),
            (manual_addr, manual_port, "manual"),
            (remote_addr, remote_port, "remote"),
        ):
            if addr and is_valid_host_target(addr) and (addr, port) not in seen_ep:
                seen_ep.add((addr, port))
                endpoints.append((addr, port, tag))

        display_name = custom or hostname or (endpoints[0][0] if endpoints else f"Host {hi}")
        if not display_name and not uuid:
            continue

        # Target passed to `moonlight stream <target> <app>` (Moonlight accepts UUID, name, or IP)
        cli_target = ""
        if uuid and UUID_RE.match(uuid):
            cli_target = uuid
        elif endpoints:
            cli_target = endpoints[0][0]
        elif hostname and is_valid_host_target(hostname):
            cli_target = hostname

        cached_apps: list[dict[str, Any]] = []
        for ai in sorted(apps_raw.get(hi, {}).keys()):
            a = apps_raw[hi][ai]
            if str(a.get("hidden", "")).lower() == "true":
                continue
            aname = clean_text(a.get("name", ""), 80)
            if not aname:
                continue
            cached_apps.append({
                "id": clean_text(a.get("id", ""), 24),
                "name": aname,
                "hdr": str(a.get("hdr", "")).lower() == "true",
            })

        primary_addr = endpoints[0][0] if endpoints else ""
        # Hosts written by Moonlight with an empty srvcert (@ByteArray()) are discovered
        # on LAN but not yet paired. Treat missing srvcert field with cached apps as paired.
        if "_paired" in h:
            is_paired = bool(h["_paired"])
        else:
            is_paired = len(cached_apps) > 0
        hosts.append({
            "index": hi,
            "uuid": uuid or f"host-{hi}",
            "name": display_name,
            "hostname": hostname,
            "cliTarget": cli_target,
            "primaryAddress": primary_addr,
            "networkKind": classify_address(primary_addr),
            "port": endpoints[0][1] if endpoints else DEFAULT_HTTP_PORT,
            "endpoints": [{"address": e[0], "port": e[1], "source": e[2]} for e in endpoints],
            "hasMac": bool(mac),
            "macMasked": (mac[:8] + ":••:••:••") if mac else "",
            "paired": is_paired,
            "online": False,
            "latencyMs": -1,
            "apps": cached_apps,
            "_mac": mac,  # stripped before JSON output; used only by cmd_wake
        })

    return hosts, general


def _probe_endpoint(addr: str, port: int, timeout: float = 0.65) -> tuple[bool, int]:
    # Sunshine listens on HTTP port (default 47989) or HTTPS (port - 5 = 47984)
    ports = [port]
    if port == DEFAULT_HTTP_PORT:
        ports.append(DEFAULT_HTTPS_PORT)
    for p in ports:
        t0 = time.monotonic()
        try:
            with socket.create_connection((addr, p), timeout=timeout):
                ms = max(1, int(round((time.monotonic() - t0) * 1000)))
                return True, ms
        except OSError:
            continue
    return False, -1


def probe_hosts(hosts: list[dict[str, Any]]) -> None:
    if not hosts:
        return

    def _check_one(host: dict[str, Any]) -> None:
        for ep in host.get("endpoints", []):
            ok, ms = _probe_endpoint(ep["address"], ep["port"])
            if ok:
                host["online"] = True
                host["latencyMs"] = ms
                host["primaryAddress"] = ep["address"]
                host["networkKind"] = classify_address(ep["address"])
                host["port"] = ep["port"]
                return
        host["online"] = False
        host["latencyMs"] = -1

    with concurrent.futures.ThreadPoolExecutor(max_workers=min(8, len(hosts))) as pool:
        futs = [pool.submit(_check_one, h) for h in hosts]
        for fut in futs:
            try:
                fut.result(timeout=2.5)
            except Exception:
                pass


def detect_active_stream(proc_root: str = "/proc") -> dict[str, Any]:
    """Read-only /proc scan to detect whether a Moonlight stream is actively running."""
    self_pid = os.getpid()
    my_uid = os.getuid()
    try:
        entries = list(os.scandir(proc_root))
    except OSError:
        return {"streaming": False, "guiOpen": False, "pid": 0, "host": "", "app": ""}

    gui_pid = 0
    for ent in entries:
        if not ent.name.isdigit():
            continue
        pid = int(ent.name)
        if pid == self_pid:
            continue
        try:
            if os.stat(ent.path).st_uid != my_uid:
                continue
            with open(os.path.join(ent.path, "cmdline"), "rb") as f:
                raw = f.read(4096)
        except OSError:
            continue
        if not raw:
            continue
        parts = [p.decode("utf-8", errors="replace") for p in raw.split(b"\x00") if p]
        if not parts:
            continue
        exe = os.path.basename(parts[0]).lower()
        if exe not in ("moonlight", "moonlight-qt"):
            continue
        if "stream" in parts[1:]:
            idx = parts.index("stream", 1)
            pos = [tok for tok in parts[idx + 1 :] if not tok.startswith("-")]
            host_tok = clean_text(pos[0], 64) if len(pos) >= 1 else ""
            app_tok = clean_text(pos[1], 80) if len(pos) >= 2 else ""
            return {
                "streaming": True,
                "guiOpen": False,
                "pid": pid,
                "host": host_tok,
                "app": app_tok,
            }
        gui_pid = pid

    return {"streaming": False, "guiOpen": gui_pid > 0, "pid": gui_pid, "host": "", "app": ""}


def detect_active_display() -> dict[str, Any]:
    """Read native resolution & refresh rate of the focused Hyprland monitor."""
    hypr = shutil.which("hyprctl")
    if not hypr:
        return {"available": False, "width": 1920, "height": 1080, "refreshHz": 60, "name": ""}
    try:
        proc = subprocess.run(
            [hypr, "monitors", "-j"],
            capture_output=True,
            text=True,
            timeout=1.5,
            check=False,
        )
        if proc.returncode != 0 or not proc.stdout.strip():
            return {"available": False, "width": 1920, "height": 1080, "refreshHz": 60, "name": ""}
        mons = json.loads(proc.stdout)
        if not isinstance(mons, list) or not mons:
            return {"available": False, "width": 1920, "height": 1080, "refreshHz": 60, "name": ""}
        chosen = next((m for m in mons if isinstance(m, dict) and m.get("focused")), mons[0])
        w = int(chosen.get("width") or 1920)
        h = int(chosen.get("height") or 1080)
        hz = max(30, min(240, int(round(float(chosen.get("refreshRate") or 60)))))
        if w < 320 or h < 240:
            w, h = 1920, 1080
        return {
            "available": True,
            "width": w,
            "height": h,
            "refreshHz": hz,
            "name": clean_text(chosen.get("name", ""), 24),
        }
    except (OSError, ValueError, subprocess.SubprocessError):
        return {"available": False, "width": 1920, "height": 1080, "refreshHz": 60, "name": ""}


def sanitize_host_for_output(host: dict[str, Any]) -> dict[str, Any]:
    return {k: v for k, v in host.items() if not k.startswith("_")}


def build_wol_packet(mac_colon: str) -> bytes:
    if not MAC_COLON_RE.match(mac_colon):
        raise ValueError("Invalid MAC address")
    raw_mac = bytes(int(part, 16) for part in mac_colon.replace("-", ":").split(":"))
    if len(raw_mac) != 6 or not any(raw_mac):
        raise ValueError("Invalid MAC address bytes")
    return (b"\xff" * 6) + (raw_mac * 16)


def send_wol_packet(mac_colon: str, local_ip: str = "") -> None:
    packet = build_wol_packet(mac_colon)
    targets = [("255.255.255.255", 9)]
    if local_ip:
        try:
            ip_obj = ipaddress.ip_address(local_ip)
            if ip_obj.version == 4 and ip_obj.is_private:
                net = ipaddress.ip_network(f"{local_ip}/24", strict=False)
                bcast = str(net.broadcast_address)
                if bcast != "255.255.255.255":
                    targets.append((bcast, 9))
        except ValueError:
            pass

    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        for dest in targets:
            try:
                sock.sendto(packet, dest)
            except OSError:
                continue


def parse_moonlight_list_output(stdout: str) -> list[dict[str, Any]]:
    """Extract clean app names from `moonlight list <host>` output, skipping SDL/Qt logs."""
    apps: list[dict[str, Any]] = []
    seen: set[str] = set()
    for line in stdout.splitlines():
        s = line.strip()
        if not s:
            continue
        # Skip Moonlight SDL/Qt diagnostic prefixes (e.g. "00:00:00 - SDL Info ...")
        if re.match(r"^\d{2}:\d{2}:\d{2}\s*-\s*", s):
            continue
        if s.lower().startswith(("searching for", "failed to", "unable to", "error:", "usage:")):
            continue
        # Strip optional leading index like "1. Desktop"
        s = re.sub(r"^\d+\.\s+", "", s).strip()
        name = clean_text(s, 80)
        if not name or name in seen:
            continue
        seen.add(name)
        apps.append({"id": "", "name": name, "hdr": False})
        if len(apps) >= MAX_APPS_PER_HOST:
            break
    return apps


def resolve_paired_host(hosts: list[dict[str, Any]], token: str) -> dict[str, Any] | None:
    t = str(token or "").strip()
    if not t:
        return None
    for h in hosts:
        if t in (h.get("uuid"), h.get("cliTarget"), h.get("name"), h.get("hostname"), h.get("primaryAddress")):
            return h
        for ep in h.get("endpoints", []):
            if ep.get("address") == t:
                return h
    return None


def cmd_status() -> dict[str, Any]:
    moon_cmd = find_moonlight_cmd()
    conf = find_moonlight_conf()
    hosts, _ = parse_moonlight_conf(conf) if conf else ([], {})
    active = detect_active_stream()
    # Match running stream host target back to friendly paired host name
    if active["streaming"] and active["host"]:
        matched = resolve_paired_host(hosts, active["host"])
        if matched:
            active["hostName"] = matched["name"]
            active["hostUuid"] = matched["uuid"]
        else:
            active["hostName"] = active["host"]
            active["hostUuid"] = ""
    else:
        active["hostName"] = ""
        active["hostUuid"] = ""

    return {
        "ok": True,
        "moonlightInstalled": bool(moon_cmd),
        "moonlightBin": moon_cmd[0] if moon_cmd else "",
        "moonlightCmd": moon_cmd,
        "hostCount": len(hosts),
        "active": active,
    }


def cmd_hosts(do_probe: bool) -> dict[str, Any]:
    moon_cmd = find_moonlight_cmd()
    conf = find_moonlight_conf()
    hosts, defaults = parse_moonlight_conf(conf) if conf else ([], {})
    if do_probe:
        probe_hosts(hosts)
    active = detect_active_stream()
    if active["streaming"] and active["host"]:
        matched = resolve_paired_host(hosts, active["host"])
        active["hostName"] = matched["name"] if matched else active["host"]
        active["hostUuid"] = matched["uuid"] if matched else ""
    else:
        active["hostName"] = ""
        active["hostUuid"] = ""

    return {
        "ok": True,
        "moonlightInstalled": bool(moon_cmd),
        "moonlightBin": moon_cmd[0] if moon_cmd else "",
        "moonlightCmd": moon_cmd,
        "confFound": bool(conf),
        "hosts": [sanitize_host_for_output(h) for h in hosts],
        "moonlightDefaults": defaults,
        "display": detect_active_display(),
        "active": active,
    }


def cmd_list_apps(host_token: str) -> dict[str, Any]:
    moon_cmd = find_moonlight_cmd()
    if not moon_cmd:
        return {"ok": False, "error": "Moonlight is not installed"}
    conf = find_moonlight_conf()
    hosts, _ = parse_moonlight_conf(conf) if conf else ([], {})
    matched = resolve_paired_host(hosts, host_token)
    if not matched:
        return {"ok": False, "error": "Host is not in your paired Moonlight hosts"}
    # Prefer host UUID (`cliTarget`) so Moonlight resolves LAN, Tailscale/VPN, or WAN automatically.
    target = matched.get("cliTarget") or matched.get("primaryAddress") or ""
    if not is_valid_host_target(target):
        return {"ok": False, "error": "Host has no valid address"}

    try:
        proc = subprocess.run(
            moon_cmd + ["list", target],
            capture_output=True,
            text=True,
            timeout=10,
            check=False,
        )
    except (OSError, subprocess.SubprocessError) as exc:
        return {"ok": False, "error": clean_text(str(exc), 180)}

    if proc.returncode != 0:
        err = clean_text(proc.stderr or proc.stdout or "Failed to query host apps", 180)
        return {"ok": False, "error": err}

    apps = parse_moonlight_list_output(proc.stdout)
    return {"ok": True, "hostUuid": matched["uuid"], "apps": apps}


def cmd_wake(host_token: str) -> dict[str, Any]:
    conf = find_moonlight_conf()
    hosts, _ = parse_moonlight_conf(conf) if conf else ([], {})
    matched = resolve_paired_host(hosts, host_token)
    if not matched:
        return {"ok": False, "error": "Host not found in Moonlight configuration"}
    mac = matched.get("_mac", "")
    if not mac:
        return {"ok": False, "error": "No MAC address recorded for this host"}
    local_ip = ""
    for ep in matched.get("endpoints", []):
        if ep.get("source") == "local":
            local_ip = ep.get("address", "")
            break
    try:
        send_wol_packet(mac, local_ip)
    except (OSError, ValueError) as exc:
        return {"ok": False, "error": clean_text(str(exc), 180)}
    return {
        "ok": True,
        "hostUuid": matched["uuid"],
        "message": f"Sent Wake-on-LAN packet to {matched['name']}",
    }


def cmd_quit(host_token: str) -> dict[str, Any]:
    moon_cmd = find_moonlight_cmd()
    if not moon_cmd:
        return {"ok": False, "error": "Moonlight is not installed"}
    conf = find_moonlight_conf()
    hosts, _ = parse_moonlight_conf(conf) if conf else ([], {})
    matched = resolve_paired_host(hosts, host_token)
    if not matched:
        return {"ok": False, "error": "Host not found in paired Moonlight hosts"}
    target = matched.get("cliTarget") or matched.get("primaryAddress") or ""
    if not is_valid_host_target(target):
        return {"ok": False, "error": "Host has no valid address"}

    try:
        proc = subprocess.run(
            moon_cmd + ["quit", target],
            capture_output=True,
            text=True,
            timeout=10,
            check=False,
        )
    except (OSError, subprocess.SubprocessError) as exc:
        return {"ok": False, "error": clean_text(str(exc), 180)}

    if proc.returncode != 0:
        err = clean_text(proc.stderr or proc.stdout or "Could not quit running app on host", 180)
        return {"ok": False, "error": err}

    return {"ok": True, "hostUuid": matched["uuid"], "message": f"Quit running app on {matched['name']}"}


def cmd_disconnect() -> dict[str, Any]:
    """Gracefully disconnect the user's own local Moonlight stream without quitting the host app."""
    active = detect_active_stream()
    pid = int(active.get("pid") or 0)
    if not active.get("streaming") or pid <= 1:
        return {"ok": False, "error": "No active Moonlight stream found"}
    try:
        os.kill(pid, signal.SIGTERM)
    except OSError as exc:
        return {"ok": False, "error": clean_text(str(exc), 180)}
    return {"ok": True, "pid": pid, "message": "Disconnected from stream"}


def parse_avahi_parsable(stdout: str, paired_ips: set[str], paired_names: set[str]) -> list[dict[str, Any]]:
    discovered: list[dict[str, Any]] = []
    seen_ips: set[str] = set()
    seen_names: set[str] = set()
    for line in stdout.splitlines():
        if not line.startswith("="):
            continue
        cols = line.split(";")
        if len(cols) < 9:
            continue
        proto = cols[2].strip()
        if proto not in ("IPv4", "IPv6"):
            continue
        svc_name = clean_text(cols[3].replace("\\032", " "), 64)
        hostname = clean_text(cols[6], 64)
        ip = clean_text(cols[7], 64)
        try:
            port = int(cols[8])
        except ValueError:
            port = DEFAULT_HTTP_PORT
        name_key = (svc_name or hostname).lower()
        if not ip or not is_valid_host_target(ip) or ip in seen_ips:
            continue
        if name_key and name_key in seen_names:
            continue
        seen_ips.add(ip)
        if name_key:
            seen_names.add(name_key)
        is_paired = (ip in paired_ips) or (svc_name.lower() in paired_names) or (hostname.lower() in paired_names)
        discovered.append({
            "name": svc_name or hostname or ip,
            "hostname": hostname,
            "address": ip,
            "port": port if 1 <= port <= 65535 else DEFAULT_HTTP_PORT,
            "paired": is_paired,
        })
        if len(discovered) >= MAX_DISCOVERED:
            break
    return discovered


def cmd_discover() -> dict[str, Any]:
    avahi = shutil.which("avahi-browse")
    if not avahi:
        return {"ok": True, "avahiAvailable": False, "discovered": []}
    conf = find_moonlight_conf()
    hosts, _ = parse_moonlight_conf(conf) if conf else ([], {})
    paired_ips: set[str] = set()
    paired_names: set[str] = set()
    for h in hosts:
        if not h.get("paired"):
            continue
        if h.get("name"):
            paired_names.add(h["name"].lower())
        if h.get("hostname"):
            paired_names.add(h["hostname"].lower())
        for ep in h.get("endpoints", []):
            if ep.get("address"):
                paired_ips.add(ep["address"])

    try:
        proc = subprocess.run(
            [avahi, "-rt", "_nvstream._tcp", "--parsable"],
            capture_output=True,
            text=True,
            timeout=3.0,
            check=False,
        )
        items = parse_avahi_parsable(proc.stdout or "", paired_ips, paired_names)
        return {"ok": True, "avahiAvailable": True, "discovered": items}
    except (OSError, subprocess.SubprocessError) as exc:
        return {"ok": False, "avahiAvailable": True, "discovered": [], "error": clean_text(str(exc), 180)}


def emit_line(payload: dict[str, Any]) -> None:
    sys.stdout.write(json.dumps(payload, ensure_ascii=False, separators=(",", ":")))
    sys.stdout.write("\n")
    sys.stdout.flush()


def _host_matches_target(host: dict[str, Any], target_low: str) -> bool:
    if not target_low:
        return False
    if str(host.get("uuid", "")).lower() == target_low:
        return True
    if str(host.get("name", "")).lower() == target_low:
        return True
    if str(host.get("hostname", "")).lower() == target_low:
        return True
    for ep in host.get("endpoints", []):
        if str(ep.get("address", "")).lower() == target_low:
            return True
    return False


def _stop_child(proc: subprocess.Popen[str]) -> None:
    if proc.poll() is not None:
        return
    try:
        proc.terminate()
        proc.wait(timeout=3.0)
    except (OSError, subprocess.TimeoutExpired):
        try:
            proc.kill()
            proc.wait(timeout=1.0)
        except (OSError, subprocess.TimeoutExpired):
            pass


def cmd_pair(raw_host: str) -> None:
    """
    Pair a Sunshine/Apollo host headlessly using Moonlight's offscreen Qt backend
    so the 4-digit PIN renders directly inside MoonLens without opening a full-screen
    Moonlight window. Watches Moonlight.conf (read-only) for the newly persisted
    paired host and terminates the offscreen Moonlight dialog cleanly once saved.
    """
    target = clean_text(raw_host, 128)
    if not is_valid_host_target(target):
        emit({"event": "done", "ok": False, "error": "Invalid host or IP address"}, 1)

    moon_cmd = find_moonlight_cmd()
    if not moon_cmd:
        emit({"event": "done", "ok": False, "error": "Moonlight is not installed"}, 1)

    conf = find_moonlight_conf()
    initial_hosts, _ = parse_moonlight_conf(conf) if conf else ([], {})
    target_low = target.lower()
    prev_paired_uuids: set[str] = set()
    for h in initial_hosts:
        if h.get("paired"):
            prev_paired_uuids.add(str(h.get("uuid", "")))
            if _host_matches_target(h, target_low):
                emit({"event": "done", "ok": False, "error": f"{h.get('name') or target} is already paired"}, 1)

    # Moonlight CLI only accepts a predefined 4-digit pairing code via `--pin`.
    # This is an ephemeral one-time LAN pairing code (displayed onscreen to enter
    # in Sunshine's Web UI), never a persistent credential.
    pin = f"{secrets.randbelow(10000):04d}"
    emit_line({"event": "pin", "pin": pin, "host": target})

    env = os.environ.copy()
    env["QT_QPA_PLATFORM"] = "offscreen"

    if len(moon_cmd) >= 3 and os.path.basename(moon_cmd[0]) == "flatpak" and moon_cmd[1] == "run":
        pair_argv = [moon_cmd[0], "run", "--env=QT_QPA_PLATFORM=offscreen", moon_cmd[2], "--pin", pin, "pair", target]
    else:
        pair_argv = moon_cmd + ["--pin", pin, "pair", target]

    try:
        proc = subprocess.Popen(
            pair_argv,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            bufsize=1,
            env=env,
        )
    except OSError as exc:
        emit({"event": "done", "ok": False, "error": clean_text(str(exc), 180)}, 1)

    cancelled = threading.Event()
    handshake_started = threading.Event()
    conn_refused = threading.Event()
    fatal_error: list[str] = []

    def _on_signal(_signum: int, _frame: Any) -> None:
        cancelled.set()
        _stop_child(proc)

    signal.signal(signal.SIGTERM, _on_signal)
    signal.signal(signal.SIGINT, _on_signal)

    def _reader() -> None:
        assert proc.stdout is not None
        for raw_line in proc.stdout:
            s = raw_line.strip()
            if not s:
                continue
            low = s.lower()
            if "phrase=getservercert" in low or "pairing with server generation" in low:
                handshake_started.set()
            if "connectionrefusederror" in low:
                conn_refused.set()
            if "incorrect pin" in low or "didn't match" in low:
                fatal_error.append("PIN did not match — please try again")
                break
            if "already pairing" in low or "already in progress" in low:
                fatal_error.append("Another pairing attempt is already in progress on host")
                break
            if "invalid pairingsecret" in low or "invalid challengeresponse" in low:
                fatal_error.append("PIN rejected by host — please try again")
                break
            if "failed pairing at stage" in low or "failed to parse plaincert" in low:
                fatal_error.append("Pairing failed — make sure no stream is running on the host")
                break
            if "already paired" in low:
                fatal_error.append("Host is already paired")
                break

    reader_thread = threading.Thread(target=_reader, daemon=True)
    reader_thread.start()

    start_ts = time.monotonic()
    seek_timeout = 14.0
    total_timeout = 120.0

    try:
        while not cancelled.is_set():
            if fatal_error:
                _stop_child(proc)
                emit({"event": "done", "ok": False, "error": fatal_error[0]}, 1)

            cur_conf = conf or find_moonlight_conf()
            if cur_conf:
                cur_hosts, _ = parse_moonlight_conf(cur_conf)
                for h in cur_hosts:
                    if not h.get("paired"):
                        continue
                    uid = str(h.get("uuid", ""))
                    if uid not in prev_paired_uuids or _host_matches_target(h, target_low):
                        # Brief settle grace so Moonlight's QSettings flush completes cleanly
                        time.sleep(0.45)
                        _stop_child(proc)
                        emit({"event": "done", "ok": True, "host": h.get("name") or target}, 0)

            rc = proc.poll()
            if rc is not None:
                if rc == 0:
                    emit({"event": "done", "ok": True, "host": target}, 0)
                err = fatal_error[0] if fatal_error else "Pairing failed or was cancelled"
                emit({"event": "done", "ok": False, "error": err}, 1)

            elapsed = time.monotonic() - start_ts
            if not handshake_started.is_set() and elapsed >= seek_timeout:
                _stop_child(proc)
                msg = (
                    f"Connection refused by {target} (is Sunshine running?)"
                    if conn_refused.is_set()
                    else f"Could not reach {target} for pairing"
                )
                emit({"event": "done", "ok": False, "error": msg}, 1)

            if elapsed >= total_timeout:
                _stop_child(proc)
                emit({"event": "done", "ok": False, "error": "Pairing timed out"}, 1)

            time.sleep(0.35)
    finally:
        _stop_child(proc)
    raise SystemExit(1)


def main(argv: list[str]) -> None:
    if not argv:
        emit({"ok": False, "error": "Missing command"}, 1)
    cmd = argv[0]
    if cmd == "status":
        emit(cmd_status())
    elif cmd == "hosts":
        emit(cmd_hosts("--probe" in argv[1:]))
    elif cmd == "list-apps":
        if len(argv) < 2:
            emit({"ok": False, "error": "Missing host argument"}, 1)
        emit(cmd_list_apps(argv[1]))
    elif cmd == "wake":
        if len(argv) < 2:
            emit({"ok": False, "error": "Missing host argument"}, 1)
        emit(cmd_wake(argv[1]))
    elif cmd == "quit":
        if len(argv) < 2:
            emit({"ok": False, "error": "Missing host argument"}, 1)
        emit(cmd_quit(argv[1]))
    elif cmd == "disconnect":
        emit(cmd_disconnect())
    elif cmd == "discover":
        emit(cmd_discover())
    elif cmd == "pair":
        if len(argv) < 2:
            emit({"event": "done", "ok": False, "error": "Missing host argument"}, 1)
        cmd_pair(argv[1])
    else:
        emit({"ok": False, "error": f"Unknown command: {clean_text(cmd, 24)}"}, 1)


if __name__ == "__main__":
    main(sys.argv[1:])
