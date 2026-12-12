#!/usr/bin/env python3
import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

HELPER_PATH = Path(__file__).resolve().parent.parent / "helpers" / "moon_helper.py"
spec = importlib.util.spec_from_file_location("moon_helper", HELPER_PATH)
assert spec and spec.loader
MH = importlib.util.module_from_spec(spec)
spec.loader.exec_module(MH)


class MoonHelperTest(unittest.TestCase):
    def test_parse_qt_mac_handles_bytearray_and_colon_hex(self) -> None:
        # 0xAA, 0xBB, 0x41 ('A'), 0x0A ('\n'), 0x00 ('\0'), 0xFF
        self.assertEqual(MH.parse_qt_mac(r"@ByteArray(\xaa\xbbA\n\0\xff)"), "AA:BB:41:0A:00:FF")
        self.assertEqual(MH.parse_qt_mac("de:ad:be:ef:01:23"), "DE:AD:BE:EF:01:23")
        self.assertEqual(MH.parse_qt_mac("de-ad-be-ef-01-23"), "DE:AD:BE:EF:01:23")
        self.assertEqual(MH.parse_qt_mac("@ByteArray(\\0\\0\\0\\0\\0\\0)"), "")
        self.assertEqual(MH.parse_qt_mac("invalid"), "")

    def test_build_wol_packet_structure(self) -> None:
        pkt = MH.build_wol_packet("AA:BB:CC:DD:EE:FF")
        self.assertEqual(len(pkt), 102)
        self.assertEqual(pkt[:6], b"\xff" * 6)
        self.assertEqual(pkt[6:12], bytes.fromhex("AABBCCDDEEFF"))
        self.assertEqual(pkt[-6:], bytes.fromhex("AABBCCDDEEFF"))
        with self.assertRaises(ValueError):
            MH.build_wol_packet("not-a-mac")

    def test_parse_moonlight_conf_skips_secrets_and_reads_hosts_and_apps(self) -> None:
        sample = """[General]
bitrate=50000
fps=120
width=2560
height=1440
hdr=true
yuv444=true
key=-----BEGIN PRIVATE KEY-----SECRET_PRIVATE_KEY-----END PRIVATE KEY-----
certificate=-----BEGIN CERTIFICATE-----SECRET_CERT-----END CERTIFICATE-----
uniqueid=secret-uid-123

[hosts]
size=2
1\\hostname=Gaming-Rig
1\\customname=false
1\\uuid=11111111-2222-3333-4444-555555555555
1\\localaddress=192.168.1.42
1\\localport=47989
1\\mac=@ByteArray(\\x12\\x34\\x56\\x78\\x9a\\xbc)
1\\srvcert=-----BEGIN CERTIFICATE-----HOST_SECRET-----END CERTIFICATE-----
1\\apps\\size=3
1\\apps\\1\\id=101
1\\apps\\1\\name=Desktop
1\\apps\\1\\hdr=false
1\\apps\\1\\hidden=false
1\\apps\\2\\id=102
1\\apps\\2\\name="Steam Big Picture"
1\\apps\\2\\hdr=true
1\\apps\\2\\hidden=false
1\\apps\\3\\id=103
1\\apps\\3\\name=Hidden Tool
1\\apps\\3\\hidden=true
2\\hostname=Workstation
2\\uuid=aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee
2\\manualaddress=100.88.12.5
2\\manualport=47989
2\\srvcert=@ByteArray()
"""
        with tempfile.TemporaryDirectory() as td:
            conf = Path(td) / "Moonlight.conf"
            conf.write_text(sample, encoding="utf-8")
            hosts, defaults = MH.parse_moonlight_conf(str(conf))

            # Secrets must never appear anywhere in parsed output
            serialized = json.dumps({"hosts": [MH.sanitize_host_for_output(h) for h in hosts], "defaults": defaults})
            for secret in ("SECRET_PRIVATE_KEY", "SECRET_CERT", "HOST_SECRET", "secret-uid-123", "12:34:56:78:9A:BC"):
                self.assertNotIn(secret, serialized)

            self.assertEqual(defaults["bitrate"], 50000)
            self.assertEqual(defaults["fps"], 120)
            self.assertEqual(defaults["hdr"], True)
            self.assertEqual(len(hosts), 2)

            h1 = hosts[0]
            self.assertEqual(h1["name"], "Gaming-Rig")
            self.assertEqual(h1["networkKind"], "lan")
            self.assertTrue(h1["paired"])
            self.assertTrue(h1["hasMac"])
            self.assertEqual(h1["_mac"], "12:34:56:78:9A:BC")
            self.assertEqual([a["name"] for a in h1["apps"]], ["Desktop", "Steam Big Picture"])

            h2 = hosts[1]
            self.assertEqual(h2["name"], "Workstation")
            self.assertEqual(h2["networkKind"], "vpn")
            self.assertFalse(h2["paired"])
            self.assertFalse(h2["hasMac"])

    def test_parse_moonlight_list_and_avahi_parsable(self) -> None:
        raw_list = (
            "00:00:00 - SDL Info (0): Detected Wayland\n"
            "00:00:00 - Qt Info: Loaded unique ID\n"
            "1. Desktop\n"
            "2. Steam Big Picture\n"
            "3. Cyberpunk 2077\n"
        )
        apps = MH.parse_moonlight_list_output(raw_list)
        self.assertEqual([a["name"] for a in apps], ["Desktop", "Steam Big Picture", "Cyberpunk 2077"])

        avahi_out = (
            "+;wlan0;IPv4;Gaming-Rig;_nvstream._tcp;local\n"
            "=;wlan0;IPv4;Gaming-Rig;_nvstream._tcp;local;gaming.local;192.168.1.42;47989;\"\"\n"
            "=;wlan0;IPv4;New\\032Sunshine;_nvstream._tcp;local;newbox.local;192.168.1.99;47989;\"\"\n"
        )
        disc = MH.parse_avahi_parsable(avahi_out, {"192.168.1.42"}, {"gaming-rig"})
        self.assertEqual(len(disc), 2)
        self.assertTrue(disc[0]["paired"])
        self.assertFalse(disc[1]["paired"])
        self.assertEqual(disc[1]["name"], "New Sunshine")

    def test_rejects_flag_injection_and_unpaired_host_actions(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            conf = Path(td) / "Moonlight.conf"
            conf.write_text("[hosts]\nsize=0\n", encoding="utf-8")
            env = {**os.environ, "MOONLENS_CONF_PATH": str(conf)}
            for cmd in ("wake", "quit", "list-apps", "pair"):
                proc = subprocess.run(
                    [sys.executable, str(HELPER_PATH), cmd, "--help"],
                    capture_output=True,
                    text=True,
                    env=env,
                    timeout=5,
                    check=False,
                )
                out = json.loads(proc.stdout.strip())
                self.assertFalse(out["ok"], f"{cmd} must reject unpaired/flag host")

    def test_build_pair_argv_uses_native_dialog_without_cli_pin(self) -> None:
        argv = MH.build_pair_argv(["/usr/bin/moonlight"], "192.168.1.42")
        self.assertEqual(argv, ["/usr/bin/moonlight", "pair", "192.168.1.42"])
        self.assertNotIn("--pin", argv)

        flatpak_argv = MH.build_pair_argv(["/usr/bin/flatpak", "run", "com.moonlight_stream.Moonlight"], "gaming-rig")
        self.assertEqual(flatpak_argv, ["/usr/bin/flatpak", "run", "com.moonlight_stream.Moonlight", "pair", "gaming-rig"])
        self.assertNotIn("--pin", flatpak_argv)

    def test_disconnect_handles_no_active_stream_safely(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            # Empty fake /proc root => no active stream detected
            active = MH.detect_active_stream(td)
            self.assertFalse(active["streaming"])
            self.assertEqual(active["pid"], 0)


if __name__ == "__main__":
    unittest.main()
