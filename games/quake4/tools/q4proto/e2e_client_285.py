#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later

from __future__ import annotations

import argparse
from collections import deque
from collections.abc import Callable, Iterator
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from functools import partial
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
import platform
import random
import re
import select
import shutil
import socket
import socketserver
import struct
import subprocess
import sys
import tempfile
import threading
import time
import traceback
import zipfile
from pathlib import Path
from typing import Any, Optional

REPO_ROOT = Path(__file__).resolve().parents[2]
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from tools.q4proto.mock_server_285 import (
    MockServer285,
    RETAIL_CLIENT_DATA_CHECKSUM,
    build_info_response,
)
from tools.q4proto.q4proto_proxy import (
    BitWriter,
    CONNECTIONLESS_ID,
    MAX_CLIENTS,
    PROTOCOL_285,
    Q4ProtoUDPProxy,
    build_challenge_response,
    build_connect_response,
    build_oob,
    decode_oob,
    parse_ndmo85,
    pk4_checksum,
    summarize_q4pcap,
    to_i32,
)

PROTOCOL_243 = (2 << 16) | 43
PROTOCOL_241 = (2 << 16) | 41
TICK_SENSITIVE_SLOTS = 2
SHARED_CPU_TIMEOUT_SCALE = 3


class ClientSlots:
    def __init__(self, total: int) -> None:
        self.total = total
        self._free = total
        self._waiting: deque[object] = deque()
        self._changed = threading.Condition()

    @contextmanager
    def hold(self, slots: int) -> Iterator[None]:
        slots = min(slots, self.total)
        if slots == 0:
            yield
            return
        ticket = object()
        with self._changed:
            self._waiting.append(ticket)
            self._changed.wait_for(lambda: self._waiting[0] is ticket and self._free >= slots)
            self._waiting.popleft()
            self._free -= slots
            self._changed.notify_all()
        try:
            yield
        finally:
            with self._changed:
                self._free += slots
                self._changed.notify_all()


CLIENT_SLOTS = ClientSlots(os.cpu_count() or 1)


def run_concurrently(tasks: list[Callable[[], None]]) -> None:
    with ThreadPoolExecutor(max_workers=len(tasks)) as pool:
        futures = [pool.submit(task) for task in tasks]
    errors = [error for error in (future.exception() for future in futures) if error is not None]
    for error in errors[1:]:
        traceback.print_exception(type(error), error, error.__traceback__)
    if errors:
        raise errors[0]


def md5_block_checksum(data: bytes) -> int:
    w0, w1, w2, w3 = struct.unpack("<4I", hashlib.md5(data).digest())
    return to_i32(w0 ^ w1 ^ w2 ^ w3)


def compute_retail_decl_checksum(ordered_decl_bodies: list[bytes]) -> int:
    buf = bytearray()
    for idx, body in enumerate(ordered_decl_bodies):
        buf.extend(struct.pack("<ii", idx, md5_block_checksum(body)))
    return md5_block_checksum(bytes(buf))


def write_pk4(path: Path, entries: dict[str, bytes]) -> int:
    path.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(path, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        for name, data in entries.items():
            zf.writestr(name, data)
    return pk4_checksum(path)


def probe_retail_decl_checksum(
    client_bin: Path, build_dir: Path, deps_dir: Path, base_dir: Path, tmp: Path, tag: str, fs_game: str = ""
) -> tuple[int, int]:
    save_dir = tmp / f"probe-{tag}"
    write_cfg(save_dir, f"probe_{tag}.cfg", ["openq4_retailDeclChecksum", "quit"])
    extra_cvars = {"net_master0": "127.0.0.1:1", "net_retailMaster": "", "ui_retained": "0"}
    if fs_game:
        extra_cvars["net_clientRetail285"] = "1"
        extra_cvars["fs_game"] = fs_game
    cmd = build_client_cmd(
        client_bin,
        base_dir,
        save_dir,
        f"probe_{tag}.cfg",
        extra_cvars,
    )
    rc, log = run_client_until(
        cmd, build_dir, make_client_env(deps_dir), tmp / f"probe-{tag}.log", lambda _t: False, timeout_secs=20.0, expect_self_exit=True
    )
    assert rc == 0, f"probe {tag} exited {rc}:\n{log[-2000:]}"
    m = re.search(r"retailDeclChecksum:\s*0x([0-9a-fA-F]{8})\s*\((\d+)\s+decls\)", log)
    assert m is not None, f"missing retailDeclChecksum line in probe {tag}:\n{log[-2000:]}"
    return to_i32(int(m.group(1), 16)), int(m.group(2))


def build_servers_reply(endpoints: list[tuple[str, int]]) -> bytes:
    body = bytearray()
    for host, port in endpoints:
        body.extend(socket.inet_aton(host))
        body.extend(struct.pack("<H", port))
    return build_oob("servers", bytes(body))


def build_generic_info_response(
    challenge: int,
    protocol: int,
    server_info: dict[str, str],
    os_mask: int = 7,
) -> bytes:
    w = BitWriter()
    w.write_short(CONNECTIONLESS_ID)
    w.write_string("infoResponse")
    w.write_long(challenge)
    w.write_long(protocol)
    w.write_delta_dict(server_info)
    w.write_byte(MAX_CLIENTS)
    w.write_long(os_mask)
    return w.to_bytes()


class MockMasterServer:
    def __init__(
        self,
        servers_by_protocol: dict[int, list[tuple[str, int]]],
        auth_guid: Optional[str] = None,
    ) -> None:
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.bind(("127.0.0.1", 0))
        self.address = self.sock.getsockname()
        self.servers_by_protocol = servers_by_protocol
        self.auth_guid = auth_guid
        self.events: list[dict[str, Any]] = []
        self._stop = False
        self._thread = threading.Thread(target=self._serve, daemon=True)
        self._thread.start()

    def _serve(self) -> None:
        while not self._stop:
            ready, _, _ = select.select([self.sock], [], [], 0.05)
            if not ready:
                continue
            data, addr = self.sock.recvfrom(65536)
            try:
                rec = decode_oob(data, sanitize=False)
            except Exception:
                continue
            self.events.append(rec)
            cmd = rec["command"].lower()
            if cmd == "getservers":
                proto = rec["protocol_raw"]
                entries = self.servers_by_protocol.get(proto, [])
                if entries:
                    self.sock.sendto(build_servers_reply(entries), addr)
            elif cmd == "gameauth" and self.auth_guid is not None:
                w = BitWriter()
                w.write_short(CONNECTIONLESS_ID)
                w.write_string("authKey")
                w.write_byte(1)
                w.write_string(self.auth_guid)
                self.sock.sendto(w.to_bytes(), addr)

    def close(self) -> None:
        self._stop = True
        self._thread.join(timeout=2.0)
        self.sock.close()


def openq4_packet_tag(key: int, sequence_word: int) -> int:
    h = ((key & 0xFFFFFFFF) * 0x9E3779B1) & 0xFFFFFFFF
    h ^= ((sequence_word & 0xFFFFFFFF) + 0x7F4A7C15 + ((h << 6) & 0xFFFFFFFF) + (h >> 2)) & 0xFFFFFFFF
    h = (h * 0x85EBCA6B) & 0xFFFFFFFF
    h ^= h >> 13
    h = (h * 0xC2B2AE35) & 0xFFFFFFFF
    h ^= h >> 16
    return h & 0xFFFF


class MockGenericServer:
    def __init__(self, protocol: int, si_name: str, fs_game: str = "baseoq4", accept_connect: bool = False) -> None:
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.bind(("127.0.0.1", 0))
        self.address = self.sock.getsockname()
        self.protocol = protocol
        self.fs_game = fs_game
        self.accept_connect = accept_connect
        self.challenge = 0x2430001
        self.server_id = 0x243
        self.server_info = {
            "si_name": si_name,
            "si_version": f"openQ4 mock {protocol >> 16}.{protocol & 0xFFFF}",
            "si_map": "mp/q4dm1",
            "si_gameType": "DM",
            "si_pure": "0",
            "si_maxPlayers": "8",
            "fs_game": fs_game,
        }
        self.events: list[dict[str, Any]] = []
        self.channel_packets: list[bytes] = []
        self._stop = False
        self._thread = threading.Thread(target=self._serve, daemon=True)
        self._thread.start()

    def _serve(self) -> None:
        while not self._stop:
            ready, _, _ = select.select([self.sock], [], [], 0.05)
            if not ready:
                continue
            data, addr = self.sock.recvfrom(65536)
            if len(data) >= 2 and struct.unpack_from("<h", data, 0)[0] != CONNECTIONLESS_ID:
                self.channel_packets.append(data)
                continue
            try:
                rec = decode_oob(data, sanitize=False)
            except Exception:
                continue
            self.events.append(rec)
            cmd = rec["command"].lower()
            if cmd == "getinfo":
                ch = int(rec.get("challenge", "0x0"), 16)
                self.sock.sendto(build_generic_info_response(ch, self.protocol, self.server_info), addr)
            elif cmd == "challenge":
                self.sock.sendto(build_challenge_response(self.challenge, self.server_id, "", self.fs_game), addr)
            elif cmd == "connect" and self.accept_connect:
                self.sock.sendto(build_connect_response(0, -1, 0, 0, self.server_info), addr)

    def close(self) -> None:
        self._stop = True
        self._thread.join(timeout=2.0)
        self.sock.close()


def resolve_q4m_paths(q4m_work: Path) -> tuple[Path, Path, Path, Path]:
    sys_name = platform.system()
    if sys_name == "Darwin":
        plat = "darwin-arm64"
        arch = "arm64"
    else:
        plat = "linux-x86_64"
        arch = "x64"
    build_dir = q4m_work / "build" / plat
    deps_dir = q4m_work / "deps" / plat
    fixture_dir = q4m_work / "fixture"
    client_bin = build_dir / f"openQ4-client_{arch}"
    if not client_bin.is_file():
        raise FileNotFoundError(f"missing built client binary: {client_bin}")
    if not (fixture_dir / "q4base" / "zz_q4mfixture.pk4").is_file():
        raise FileNotFoundError(f"missing fixture in {fixture_dir}; run scripts/q4-metal.zsh fixture")
    return client_bin, build_dir, deps_dir, fixture_dir


def make_client_env(deps_dir: Path) -> dict[str, str]:
    env = dict(os.environ)
    env["SDL_VIDEODRIVER"] = "dummy"
    env["SDL_AUDIODRIVER"] = "dummy"
    env["CI"] = "1"
    if platform.system() == "Darwin":
        env["Q4M_OFFSCREEN"] = "1"
    else:
        ld = env.get("LD_LIBRARY_PATH", "")
        lib_dir = str(deps_dir / "lib")
        env["LD_LIBRARY_PATH"] = f"{lib_dir}:{ld}" if ld else lib_dir
    return env


def build_client_cmd(
    client_bin: Path,
    fixture_dir: Path,
    save_dir: Path,
    cfg_name: str,
    extra_cvars: dict[str, str],
) -> list[str]:
    cvars = {
        "fs_basepath": str(fixture_dir),
        "fs_savepath": str(save_dir),
        "fs_validateOfficialPaks": "0",
        "g_allowAssetlessStartup": "1",
        "in_tty": "0",
        "r_renderApi": "metal",
        "com_skipIntroVideos": "1",
        "com_skipLogoVideos": "1",
        "s_noSound": "1",
        "developer": "1",
        "net_enableIPv4": "1",
        "net_enableIPv6": "0",
        "net_ip": "127.0.0.1",
        "net_serverListUrl": "",
        "net_master1": "",
        "net_master2": "",
        "net_master3": "",
        "net_master4": "",
        "net_masterCustom": "",
    }
    cvars.update(extra_cvars)
    cmd = [str(client_bin)]
    for k, v in cvars.items():
        cmd.extend(["+set", k, v])
    cmd.extend(["+exec", cfg_name])
    return cmd


def write_cfg(save_dir: Path, cfg_name: str, lines: list[str], subdirs: tuple[str, ...] = ("baseoq4", "q4base")) -> None:
    content = "\n".join(lines) + "\n"
    for subdir in subdirs:
        d = save_dir / subdir
        d.mkdir(parents=True, exist_ok=True)
        (d / cfg_name).write_text(content, encoding="utf-8")


def read_console(save_dir: Path) -> str:
    return "\n".join(p.read_text(encoding="utf-8", errors="replace") for p in save_dir.rglob("qconsole.log"))


def run_client_until(
    cmd: list[str],
    cwd: Path,
    env: dict[str, str],
    log_path: Path,
    predicate: Any,
    timeout_secs: float = 25.0,
    expect_self_exit: bool = False,
    slots: int = 1,
) -> tuple[Optional[int], str]:
    timeout_secs *= SHARED_CPU_TIMEOUT_SCALE
    err_path = log_path.with_suffix(".err")
    runtime_dir = log_path.with_suffix(".run")
    runtime_dir.mkdir(mode=0o700, exist_ok=True)
    env = {**env, "XDG_RUNTIME_DIR": str(runtime_dir)}

    def read_combined() -> str:
        out_text = log_path.read_text(encoding="utf-8", errors="replace") if log_path.exists() else ""
        err_text = err_path.read_text(encoding="utf-8", errors="replace") if err_path.exists() else ""
        return f"{out_text}\n{err_text}" if err_text else out_text

    with CLIENT_SLOTS.hold(slots), log_path.open("w", encoding="utf-8") as log_out, err_path.open("w", encoding="utf-8") as err_out:
        proc = subprocess.Popen(cmd, cwd=cwd, env=env, stdout=log_out, stderr=err_out)
        deadline = time.monotonic() + timeout_secs
        matched = False
        try:
            if expect_self_exit:
                try:
                    proc.wait(timeout=timeout_secs)
                except subprocess.TimeoutExpired:
                    proc.terminate()
                    try:
                        proc.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        proc.kill()
                        proc.wait(timeout=5)
                return proc.returncode, read_combined()
            while time.monotonic() < deadline:
                text = read_combined()
                if predicate(text):
                    matched = True
                    break
                if proc.poll() is not None:
                    break
                time.sleep(0.02)
            if proc.poll() is not None and not matched:
                text = read_combined()
                if predicate(text):
                    return proc.returncode, text
                raise AssertionError(
                    f"client exited early with code {proc.returncode} before condition matched:\n{text[-2000:]}"
                )
            rc = proc.poll()
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait(timeout=5)
            text = read_combined()
            if not matched and not predicate(text):
                raise AssertionError(f"timed out waiting for client condition:\n{text[-2000:]}")
            return rc, text
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait(timeout=5)


def start_mock_285_thread(server: MockServer285) -> threading.Thread:
    t = threading.Thread(target=server.serve, daemon=True)
    t.start()
    return t


def start_proxy_thread(proxy: Q4ProtoUDPProxy) -> threading.Thread:
    t = threading.Thread(target=proxy.serve, daemon=True)
    t.start()
    return t


def read_q4pcap(path: Path) -> list[dict[str, Any]]:
    records: list[dict[str, Any]] = []
    for line in path.read_text(encoding="utf-8").splitlines():
        if line.strip():
            records.append(json.loads(line))
    return records


def scenario_1_server_browser(
    client_bin: Path, build_dir: Path, deps_dir: Path, fixture_dir: Path, tmp: Path
) -> None:
    srv_q4mp = MockServer285(
        fs_game="q4mp",
        pure=True,
        os_mask=7,
        info_players=[{"slot": 0, "ping": 24, "rate": 25000, "name": "MarineZero", "clan": ""}],
        si_name="Mock Q4MP 1.4.2",
        gamename="Q4MP 1.4.2",
    )
    srv_q4max = MockServer285(
        fs_game="q4max",
        pure=True,
        os_mask=7,
        info_players=[
            {"slot": 5, "ping": 0, "rate": 50000, "name": "Uber Pro", "clan": "[BOT]"},
            {"slot": 6, "ping": 0, "rate": 50000, "name": "Anderson", "clan": "[BOT]"},
        ],
        si_name="Mock Q4Max Duel",
        gamename="Q4MAX 0.82",
        si_fps=240,
    )
    srv_bados = MockServer285(fs_game="q4mp", pure=True, os_mask=4, si_name="Mock LinuxOnly 285", gamename="Q4MP 1.4.2")
    t1 = start_mock_285_thread(srv_q4mp)
    t2 = start_mock_285_thread(srv_q4max)
    t3 = start_mock_285_thread(srv_bados)
    srv_243 = MockGenericServer(PROTOCOL_243, "Mock OpenQ4 2.43")
    srv_242 = MockGenericServer((2 << 16) + 42, "Mock OpenQ4 0.15")
    srv_241 = MockGenericServer(PROTOCOL_241, "Mock Old 2.41")

    master0 = MockMasterServer({
        PROTOCOL_243: [srv_243.address, srv_241.address],
        PROTOCOL_285: [srv_q4mp.address],
    })
    custom_master = MockMasterServer({
        (2 << 16) + 42: [srv_242.address],
        PROTOCOL_243: [srv_243.address],
    })
    retail_master = MockMasterServer({
        PROTOCOL_285: [srv_q4max.address, srv_bados.address],
    })

    try:
        save_dir = tmp / "s1-save"
        write_cfg(save_dir, "e2e_scan.cfg", ["NETScan", "waitMsec 2000", "listServers", "quit"])
        cmd = build_client_cmd(
            client_bin,
            fixture_dir,
            save_dir,
            "e2e_scan.cfg",
            {
                "net_master0": f"127.0.0.1:{master0.address[1]}",
                "net_masterCustom": f"127.0.0.1:{custom_master.address[1]}",
                "net_retailMaster": f"127.0.0.1:{retail_master.address[1]}",
            },
        )
        rc, log = run_client_until(
            cmd, build_dir, make_client_env(deps_dir), tmp / "s1.log", lambda _t: False, timeout_secs=25.0, expect_self_exit=True
        )
        assert rc == 0, f"S1 client exited {rc}:\n{log[-2000:]}"

        m0_getservers = [e for e in master0.events if e["command"].lower() == "getservers"]
        m0_protos = {e["protocol"] for e in m0_getservers}
        assert {"2.43", "2.42", "2.85"}.issubset(m0_protos), f"master0 expected 2.43, 2.42 & 2.85 getServers, got {m0_protos}"
        m0_285 = [e for e in m0_getservers if e["protocol"] == "2.85"]
        assert all(e["fs_game"] == "" for e in m0_285), f"2.85 getServers must send empty fs_game: {m0_285}"

        cm_getservers = [e for e in custom_master.events if e["command"].lower() == "getservers"]
        cm_protos = {e["protocol"] for e in cm_getservers}
        assert {"2.43", "2.42", "2.85"}.issubset(cm_protos), f"net_masterCustom expected 2.43, 2.42 & 2.85 getServers, got {cm_protos}"

        rm_getservers = [e for e in retail_master.events if e["command"].lower() == "getservers"]
        rm_protos = {e["protocol"] for e in rm_getservers}
        assert rm_protos == {"2.85"}, f"net_retailMaster expected only 2.85 getServers, got {rm_protos}"
        assert all(e["fs_game"] == "" for e in rm_getservers), f"retailMaster must send empty fs_game: {rm_getservers}"

        assert log.count("[openQ4] Mock OpenQ4 2.43") == 1, f"expected deduplicated 2.43 server in listServers:\n{log[-2000:]}"
        assert "[openQ4 0.15] Mock OpenQ4 0.15" in log, f"missing 2.42 server in listServers:\n{log[-2000:]}"
        assert "[1.4.2] Mock Q4MP 1.4.2" in log, f"missing 2.85 q4mp server in listServers:\n{log[-2000:]}"
        assert "[Q4Max] Mock Q4Max Duel" in log, f"missing 2.85 q4max server in listServers:\n{log[-2000:]}"
        assert "[BOT] Uber Pro" in log and "[BOT] Anderson" in log, f"expected retail [BOT] clan+name in infoResponse:\n{log[-2000:]}"
        assert "0x5d544f42" not in log, f"OSMask corrupted by [BOT] clan tag:\n{log[-2000:]}"
        assert "Mock Old 2.41" not in log or "ignored - protocol 2.41" in log, f"2.41 server not ignored:\n{log[-2000:]}"
        assert "[1.4.2] Mock LinuxOnly 285" not in log, f"OSMask=4 server should have been ignored:\n{log[-2000:]}"
        assert "lacks Windows OS support (OSMask 0x4)" in log, f"expected OSMask rejection log:\n{log[-2000:]}"
        print("[e2e_client_285] PASS scenario 1: 3-protocol master query (2.43 + 2.42 + 2.85), net_masterCustom, dedup, retail clan+OSMask & 1, Q4 trailer, [openQ4]/[openQ4 0.15]/[1.4.2]/[Q4Max] tags")
    finally:
        master0.close()
        custom_master.close()
        retail_master.close()
        srv_243.close()
        srv_242.close()
        srv_241.close()
        for s, t in ((srv_q4mp, t1), (srv_q4max, t2), (srv_bados, t3)):
            s.stop()
            t.join(timeout=2.0)
            s.close()


def scenario_2_pure_authwait_reload(
    client_bin: Path, build_dir: Path, deps_dir: Path, _fixture_dir: Path, tmp: Path
) -> None:
    base_dir = tmp / "s2-retail"
    write_pk4(base_dir / "baseoq4" / "zz_llab_decls.pk4", _llab_decl_entries())
    guide_s13 = b"inlineGuide s13_inline_stage(Tex)\n{\n\t{\n\t\tmap Tex\n\t}\n }\n"
    mat_beta_src = b"{\n\tinlineGuide s13_inline_stage(_white)\n}"
    mat_beta_retail_body = b"{\n\t{\n\t\tmap _white\n\t}\n\n}"
    mat_gamma_body = b"{\n\t{\n\t\tmap _default\n\t}\n}"
    mat_shadow_body = b"{\n\t{\n\t\tmap _black\n\t}\n}"
    ent_alpha_body = b'{\n\t"spawnclass" "idEntity"\n}'

    c01 = write_pk4(
        base_dir / "q4base" / "pak001.pk4",
        {
            "def/s13_alpha.def": b"entityDef s13_alpha_ent\n" + ent_alpha_body + b"\n",
        },
    )
    c21 = write_pk4(
        base_dir / "q4base" / "pak021.pk4",
        {
            "guides/s13.guide": guide_s13,
            "materials/s13_beta.mtr": b"material s13/beta_mat\n" + mat_beta_src + b"\n",
        },
    )
    c22 = write_pk4(
        base_dir / "q4base" / "pak022.pk4",
        {
            "materials/s13_gamma.mtr": (
                b"material s13/gamma_mat\n"
                + mat_gamma_body
                + b"\n\nmaterial gfx/guis/hud/reticles/railgun_scope_glow_left\n"
                + mat_shadow_body
                + b"\n"
            ),
        },
    )
    c23 = write_pk4(
        base_dir / "q4base" / "pak023.pk4",
        {
            "scripts/s13_extra_143.txt": b"steam 1.4.3 unrequested pak023\n",
        },
    )
    c25 = write_pk4(
        base_dir / "q4base" / "pak025.pk4",
        {
            "materials/s13_gamma.mtr": (
                b"material s13/gamma_mat\n{\n\t{\n\t\tmap _black\n\t}\n}\n"
            ),
        },
    )
    gp_win = write_pk4(
        base_dir / "q4mp" / "game000.pk4",
        {
            "binary.conf": b"0\n",
            "gamex86.dll": b"SYNTHETIC_WIN32_Q4MP_GAME_PAYLOAD_S13",
        },
    )
    write_pk4(
        base_dir / "q4mp" / "game100.pk4",
        {
            "binary.conf": b"2\n",
            "gamex86.so": b"SYNTHETIC_LINUX_Q4MP_GAME_PAYLOAD_S13",
        },
    )

    expected_decl_checksum = compute_retail_decl_checksum(
        [mat_beta_retail_body, mat_gamma_body, mat_shadow_body, ent_alpha_body]
    )
    assert expected_decl_checksum != RETAIL_CLIENT_DATA_CHECKSUM

    pure_paks = [
        (c22, "q4base/pak022.pk4"),
        (c21, "q4base/pak021.pk4"),
        (c01, "q4base/pak001.pk4"),
    ]
    srv = MockServer285(
        fs_game="q4mp",
        pure=True,
        auth_delay_ms=1200,
        si_fps=90,
        si_map="mp/liquid_lab",
        expected_decl_checksum=expected_decl_checksum,
        pure_paks=pure_paks,
        game_paks_by_os={0: [gp_win]},
        fragment_test_pad=2600,
        send_client_tags=True,
        send_resend_userinfo=True,
        synced_cvars={"si_fps": "90", "pm_speed": "195"},
    )
    srv_t = start_mock_285_thread(srv)
    cap_path = tmp / "s2.q4pcap"
    proxy = Q4ProtoUDPProxy("127.0.0.1", 0, "127.0.0.1", srv.address[1], capture_path=cap_path, sanitize=True)
    prx_t = start_proxy_thread(proxy)
    master0 = MockMasterServer({})

    try:
        save_dir = tmp / "s2-save"
        rng = random.Random(285)
        alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
        frag_cfg_lines = [
            f'setu q4p_frag_{i} "{"".join(rng.choice(alphabet) for _ in range(420))}"'
            for i in range(4)
        ]
        frag_cfg_lines.append(f"connect 127.0.0.1:{proxy.listen_addr[1]}")
        write_cfg(save_dir, "e2e_s2.cfg", frag_cfg_lines)
        cmd = build_client_cmd(
            client_bin,
            base_dir,
            save_dir,
            "e2e_s2.cfg",
            {
                "net_master0": f"127.0.0.1:{master0.address[1]}",
                "net_retailMaster": "",
            },
        )
        _rc, log = run_client_until(
            cmd,
            build_dir,
            make_client_env(deps_dir),
            tmp / "s2.log",
            lambda _t: any(
                s.received_clientinfos >= 2 and s.received_usercmds >= 3
                for s in srv.sessions.values()
            ),
            timeout_secs=60.0,
        )
        time.sleep(0.2)
    finally:
        proxy.stop()
        prx_t.join(timeout=2.0)
        proxy.close()
        srv.stop()
        srv_t.join(timeout=2.0)
        srv.close()
        master0.close()

    assert "entering retail285 mode" in log, f"did not enter retail285 mode:\n{log[-2000:]}"
    assert "Reloading engine in retail285 mode" in log, f"did not reload into q4mp:\n{log[-2000:]}"
    assert "requested authorization; waiting while retrying connect" in log, f"missing authrequired wait log:\n{log[-2000:]}"
    assert "received retail 2.85 pureServer" in log and "(3 paks, 1 game paks)" in log, f"missing pureServer parse:\n{log[-2000:]}"
    assert "requires pure restart" in log, f"expected PURE_RESTART to drop unrequested pak023/pak025:\n{log[-2000:]}"
    assert "sent retail 2.85 pureClient" in log, f"missing pureClient log:\n{log[-2000:]}"
    assert "received retail 2.85 connect response" in log, f"did not reach connectResponse after pureClient:\n{log[-2000:]}"
    assert "entered retail 2.85 game" in log, f"did not reach ENTERGAME:\n{log[-2000:]}"
    assert "applied retail 2.85 SYNCEDCVARS" in log, f"did not apply SYNCEDCVARS:\n{log[-2000:]}"
    assert "received retail 2.85 CLIENT_TAGS" in log, f"did not handle CLIENT_TAGS:\n{log[-2000:]}"
    assert "received retail 2.85 RESEND_USERINFO" in log, f"did not handle RESEND_USERINFO:\n{log[-2000:]}"
    assert "received first retail 2.85 snapshot" in log, f"did not decode first retail snapshot:\n{log[-2000:]}"

    summary = summarize_q4pcap(cap_path)
    assert summary["errors"] == 0, f"proxy decode errors in scenario 2: {summary}"
    for rel_key in (
        "s2c:CLIENTINFO",
        "s2c:SYNCEDCVARS",
        "s2c:ENTERGAME",
        "s2c:CLIENT_TAGS",
        "s2c:APPLYSNAPSHOT",
        "s2c:GAME",
        "s2c:RESEND_USERINFO",
        "c2s:CLIENTINFO",
    ):
        assert summary["reliables"].get(rel_key, 0) >= 1, f"missing reliable {rel_key}: {summary}"
    assert summary["reliables"].get("c2s:CLIENTINFO", 0) >= 2, f"expected ENTERGAME + RESEND_USERINFO CLIENTINFO: {summary}"
    for unrel_key in ("s2c:PING", "s2c:SNAPSHOT", "c2s:PINGRESPONSE", "c2s:USERCMD"):
        assert summary["unreliables"].get(unrel_key, 0) >= 1, f"missing unreliable {unrel_key}: {summary}"

    recs = read_q4pcap(cap_path)
    s2c_frags = [r for r in recs if r.get("kind") == "channel" and r.get("direction") == "s2c" and r.get("status") == "decoded" and r.get("fragmented")]
    c2s_frags = [r for r in recs if r.get("kind") == "channel" and r.get("direction") == "c2s" and r.get("status") == "decoded" and r.get("fragmented")]
    assert len(s2c_frags) >= 1, f"expected fragmented S->C 1300-byte channel message: {summary}"
    assert len(c2s_frags) >= 1, f"expected fragmented C->S 1300-byte channel message: {summary}"
    ucmd_recs = [
        r for r in recs
        if r.get("kind") == "channel" and r.get("direction") == "c2s" and r.get("status") == "decoded"
        and r.get("unreliable", {}).get("name") == "USERCMD"
    ]
    assert len(ucmd_recs) >= 3, f"expected >=3 decoded C->S USERCMD packets, got {len(ucmd_recs)}"
    for ur in ucmd_recs:
        unrel = ur["unreliable"]
        assert unrel.get("usercmd_decode_ok") is True, ur
        assert len(unrel.get("usercmds", [])) == unrel.get("num_usercmds") >= 1, ur

    challenges = [r for r in recs if r.get("direction") == "c2s" and r.get("command", "").lower() == "challenge"]
    assert len(challenges) >= 3, f"expected >=3 challenges (initial, q4mp reload, pure restart), got {len(challenges)}"
    for ch in challenges:
        assert ch["retail_5byte"] is True and ch["is_dedicated"] == 0 and ch["trailing_bytes"] == 0, f"bad retail challenge: {ch}"

    chal_resps = [r for r in recs if r.get("direction") == "s2c" and r.get("command", "").lower() == "challengeresponse"]
    assert len(chal_resps) >= 3 and all(cr["fs_game"] == "q4mp" and cr["trailing_bytes"] == 0 for cr in chal_resps), chal_resps

    connects = [r for r in recs if r.get("direction") == "c2s" and r.get("command", "").lower() == "connect"]
    assert len(connects) >= 2, f"expected >=2 connect attempts across auth/pure flow, got {len(connects)}"
    for cn in connects:
        assert cn["protocol"] == "2.85", cn
        assert cn["os"] == 0, cn
        assert cn["pb_flag"] == 0, cn
        assert cn["trailing_bytes"] == 0, f"retail connect must not include openQ4 capability tag: {cn}"
    assert connects[-1]["client_data_checksum"] == expected_decl_checksum, (
        f"post-pure-restart connect checksum mismatch: got {connects[-1]['client_data_checksum']} expected {expected_decl_checksum}"
    )

    authreqs = [r for r in recs if r.get("direction") == "s2c" and r.get("command", "").lower() == "authrequired"]
    wait_prints = [
        r for r in recs
        if r.get("direction") == "s2c" and r.get("command", "").lower() == "print" and r.get("text") == "#str_107204"
    ]
    pures = [r for r in recs if r.get("direction") == "s2c" and r.get("command", "").lower() == "pureserver"]
    pure_clients = [r for r in recs if r.get("direction") == "c2s" and r.get("command", "").lower() == "pureclient"]
    con_resps = [r for r in recs if r.get("direction") == "s2c" and r.get("command", "").lower() == "connectresponse"]
    assert len(authreqs) >= 1 and len(wait_prints) >= 1, f"expected authrequired + #str_107204 wait state: {authreqs} {wait_prints}"
    assert len(pures) >= 2 and pures[0]["format"] == "retail_285", pures
    assert len(pure_clients) >= 1, f"expected pureClient reply:\n{log[-2000:]}"

    baseoq4_cksums = {
        pk4_checksum(p) for p in (build_dir / "baseoq4").glob("*.pk4") if p.is_file()
    }
    sent_paks = [to_i32(p["checksum"]) for p in pure_clients[-1]["paks"]]
    assert sent_paks == [c22, c21, c01], f"pureClient pak order/list mismatch: got {sent_paks}, expected {[c22, c21, c01]}"
    assert c23 not in sent_paks and c25 not in sent_paks, f"unrequested 1.4.3 paks leaked into pureClient: {sent_paks}"
    assert not (set(sent_paks) & baseoq4_cksums), f"baseoq4 pack leaked into pureClient: {sent_paks}"
    assert to_i32(pure_clients[-1]["game_pak"]) == gp_win, (
        f"pureClient OS-0 game pak mismatch: got {pure_clients[-1]['game_pak']} expected {gp_win}"
    )
    assert len(con_resps) >= 1 and con_resps[0]["client_num"] == 0, con_resps
    print(
        f"[e2e_client_285] PASS scenario 2: si_pure 1 + bidirectional 1300B fragmented channel + "
        f"ENTERGAME + CLIENT_TAGS + RESEND_USERINFO + {len(ucmd_recs)} decoded USERCMDs (0 proxy errors)"
    )


def scenario_3_unpure_connect_and_gameauth(
    client_bin: Path, build_dir: Path, deps_dir: Path, fixture_dir: Path, tmp: Path
) -> None:
    fake_key_formatted = "ABCD-EFGH-IJKL-MNOP"
    fake_key_clean = "ABCDEFGHIJKLMNOP"
    fake_guid = "MOCKGUID123"

    live_base = _build_live_llab_base(fixture_dir, tmp, "s3-live-base")
    fixture_decl_checksum, fixture_decl_count = probe_retail_decl_checksum(
        client_bin, build_dir, deps_dir, live_base, tmp, "s3-fixture"
    )
    assert fixture_decl_count > 0, "fixture should expose synthetic q4base decls"
    assert fixture_decl_checksum != RETAIL_CLIENT_DATA_CHECKSUM, "placeholder retail checksum must not be hardcoded"

    srv = MockServer285(
        fs_game="q4mp",
        pure=False,
        auth_delay_ms=400,
        si_fps=90,
        si_map="mp/liquid_lab",
        expected_decl_checksum=fixture_decl_checksum,
    )
    srv_t = start_mock_285_thread(srv)
    cap_path = tmp / "s3.q4pcap"
    proxy = Q4ProtoUDPProxy("127.0.0.1", 0, "127.0.0.1", srv.address[1], capture_path=cap_path, sanitize=True)
    prx_t = start_proxy_thread(proxy)
    master0 = MockMasterServer({}, auth_guid=fake_guid)

    try:
        save_dir = tmp / "s3-save"
        write_cfg(save_dir, "e2e_s3.cfg", [f"connect 127.0.0.1:{proxy.listen_addr[1]}"])
        (save_dir / "q4base" / "q4key").write_text(f"{fake_key_formatted}\n// synthetic test key\n", encoding="utf-8")
        cmd = build_client_cmd(
            client_bin,
            live_base,
            save_dir,
            "e2e_s3.cfg",
            {
                "net_master0": f"127.0.0.1:{master0.address[1]}",
                "net_retailMaster": "",
                "net_LANServer": "0",
            },
        )
        _rc, log = run_client_until(
            cmd,
            build_dir,
            make_client_env(deps_dir),
            tmp / "s3.log",
            lambda _t: any(s.received_usercmds >= 1 for s in srv.sessions.values()),
            timeout_secs=25.0,
        )
        time.sleep(0.2)
    finally:
        proxy.stop()
        prx_t.join(timeout=2.0)
        proxy.close()
        srv.stop()
        srv_t.join(timeout=2.0)
        srv.close()
        master0.close()

    assert "received retail 2.85 connect response" in log, f"missing connectResponse log:\n{log[-2000:]}"
    assert "entered retail 2.85 game" in log, f"missing ENTERGAME log:\n{log[-2000:]}"
    assert "malformed connect response" not in log, f"retail timing rejected:\n{log[-2000:]}"
    s3_summary = summarize_q4pcap(cap_path)
    assert s3_summary["errors"] == 0, f"scenario 3 proxy errors: {s3_summary}"
    assert s3_summary["unreliables"].get("c2s:USERCMD", 0) >= 1, s3_summary

    game_auths = [e for e in master0.events if e["command"].lower() == "gameauth"]
    assert len(game_auths) == 1, f"expected 1 gameAuth to master0, got {len(game_auths)}: {master0.events}"
    assert game_auths[0]["protocol"] == "2.85" and game_auths[0]["cdkey"] == fake_key_clean, game_auths[0]

    for secret in (fake_key_formatted, fake_key_clean, fake_guid):
        assert secret not in log, "secret leaked into client log!"
    cap_text = cap_path.read_text(encoding="utf-8")
    for secret in (fake_key_formatted, fake_key_clean, fake_guid):
        assert secret not in cap_text, "secret leaked into sanitized capture!"

    recs = read_q4pcap(cap_path)
    connects = [r for r in recs if r.get("direction") == "c2s" and r.get("command", "").lower() == "connect"]
    assert any(cn.get("guid_present") for cn in connects), f"expected connect carrying authKey guid: {connects}"
    assert all(cn["client_data_checksum"] == fixture_decl_checksum for cn in connects), connects
    con_resps = [r for r in recs if r.get("direction") == "s2c" and r.get("command", "").lower() == "connectresponse"]
    assert len(con_resps) >= 1 and con_resps[0]["client_num"] == 0, con_resps
    print("[e2e_client_285] PASS scenario 3: unpure 2.85 connectResponse with computed retail decl checksum, q4key gameAuth, zero secret leaks")


def scenario_4_pure_disk_gamepak_and_rejections(
    client_bin: Path, build_dir: Path, deps_dir: Path, _fixture_dir: Path, tmp: Path
) -> None:
    base_dir = tmp / "s4-retail"
    write_pk4(base_dir / "baseoq4" / "zz_llab_decls.pk4", _llab_decl_entries())
    mat_body = b"{\n\t{\n\t\tmap _white\n\t}\n}"
    c01 = write_pk4(
        base_dir / "q4base" / "pak001.pk4",
        {"materials/s13_base.mtr": b"material s13/base_mat\n" + mat_body + b"\n"},
    )
    gp_base_win = write_pk4(
        base_dir / "q4base" / "game000.pk4",
        {
            "binary.conf": b"0\n",
            "gamex86.dll": b"SYNTHETIC_WIN32_Q4BASE_GAME_PAYLOAD_S13",
        },
    )
    expected_decl = compute_retail_decl_checksum([mat_body])

    srv_base = MockServer285(
        fs_game="",
        pure=True,
        si_map="mp/liquid_lab",
        expected_decl_checksum=expected_decl,
        pure_paks=[(c01, "q4base/pak001.pk4")],
        game_paks_by_os={0: [gp_base_win]},
        synced_cvars={"si_fps": "90", "pm_speed": "195"},
    )
    t_base = start_mock_285_thread(srv_base)
    cap_base = tmp / "s4-base.q4pcap"
    prx_base = Q4ProtoUDPProxy("127.0.0.1", 0, "127.0.0.1", srv_base.address[1], capture_path=cap_base, sanitize=True)
    t_prx_base = start_proxy_thread(prx_base)
    try:
        save_base = tmp / "s4-base-save"
        write_cfg(
            save_base,
            "e2e_s4_base.cfg",
            [
                f"connect 127.0.0.1:{prx_base.listen_addr[1]}",
                "waitMsec 2000",
                "waitMsec 1500",
                "pm_speed",
                "disconnect",
                "waitMsec 300",
                "pm_speed",
                "quit",
            ],
        )
        cmd_base = build_client_cmd(
            client_bin,
            base_dir,
            save_base,
            "e2e_s4_base.cfg",
            {"net_master0": "127.0.0.1:1", "net_retailMaster": "", "com_nextGameModule": "game_mp"},
        )
        rc_base, log_base = run_client_until(
            cmd_base,
            build_dir,
            make_client_env(deps_dir),
            tmp / "s4-base.log",
            lambda _t: False,
            timeout_secs=25.0,
            expect_self_exit=True,
        )
        assert rc_base == 0, f"s4-base exited {rc_base}:\n{log_base[-2000:]}"
        assert "Ignoring unneeded game binary pk4" in log_base, f"expected q4base/game000.pk4 to be unmounted:\n{log_base[-2000:]}"
        assert "sent retail 2.85 pureClient" in log_base, f"missing pureClient on q4base disk-scan:\n{log_base[-2000:]}"
        assert "entered retail 2.85 game" in log_base, f"missing ENTERGAME on s4-base:\n{log_base[-2000:]}"
        assert '"pm_speed" is:"195"' in log_base, f"SYNCEDCVARS pm_speed=195 not applied:\n{log_base[-2000:]}"
        assert '"pm_speed" is:"160"' in log_base, f"SYNCEDCVARS pm_speed not restored after disconnect:\n{log_base[-2000:]}"
        pc_events = [e for e in srv_base.received_events if e.get("command", "").lower() == "pureclient"]
        assert len(pc_events) >= 1 and to_i32(pc_events[-1]["game_pak"]) == gp_base_win, pc_events
        assert [to_i32(p["checksum"]) for p in pc_events[-1]["paks"]] == [c01], pc_events
    finally:
        prx_base.stop()
        t_prx_base.join(timeout=2.0)
        prx_base.close()
        srv_base.stop()
        t_base.join(timeout=2.0)
        srv_base.close()

    s4_summary = summarize_q4pcap(cap_base)
    assert s4_summary["errors"] == 0, f"s4-base proxy errors: {s4_summary}"
    assert s4_summary["reliables"].get("c2s:DISCONNECT", 0) >= 1, f"expected c2s:DISCONNECT on disconnect: {s4_summary}"
    assert s4_summary["unreliables"].get("c2s:USERCMD", 0) >= 1, f"expected c2s:USERCMD on s4-base: {s4_summary}"

    srv_nodll = MockServer285(
        fs_game="",
        pure=True,
        expected_decl_checksum=expected_decl,
        pure_paks=[(c01, "q4base/pak001.pk4")],
        game_paks_by_os={0: [0x12345678]},
    )
    t_nodll = start_mock_285_thread(srv_nodll)
    try:
        save_nodll = tmp / "s4-nodll-save"
        write_cfg(save_nodll, "e2e_s4_nodll.cfg", [f"connect 127.0.0.1:{srv_nodll.address[1]}"])
        cmd_nodll = build_client_cmd(
            client_bin,
            base_dir,
            save_nodll,
            "e2e_s4_nodll.cfg",
            {"net_master0": "127.0.0.1:1", "net_retailMaster": "", "logFile": "2"},
        )
        _rc, log_nodll = run_client_until(
            cmd_nodll,
            build_dir,
            make_client_env(deps_dir),
            tmp / "s4-nodll.log",
            lambda _t: "MessageBox: Missing Mod Game Pak - " in read_console(save_nodll),
            timeout_secs=20.0,
        )
        assert "requires OS-0 Windows game pak 0x12345678" in log_nodll, f"missing PURE_NODLL log:\n{log_nodll[-2000:]}"
        assert "0x12345678" in log_nodll.split("MessageBox: Missing Mod Game Pak - ", 1)[1], (
            f"PURE_NODLL MessageBox missing game pak checksum:\n{log_nodll[-2000:]}"
        )
        pc_nodll = [e for e in srv_nodll.received_events if e.get("command", "").lower() == "pureclient"]
        assert len(pc_nodll) == 0, f"client must not send pureClient without matching game pak on disk: {pc_nodll}"
    finally:
        srv_nodll.stop()
        t_nodll.join(timeout=2.0)
        srv_nodll.close()

    srv_missing = MockServer285(
        fs_game="",
        pure=True,
        expected_decl_checksum=expected_decl,
        pure_paks=[(c01, "q4base/pak001.pk4"), (0x0BADF00D, "q4base/pak999.pk4")],
        game_paks_by_os={0: [gp_base_win]},
    )
    t_missing = start_mock_285_thread(srv_missing)
    try:
        save_missing = tmp / "s4-missing-save"
        write_cfg(save_missing, "e2e_s4_missing.cfg", [f"connect 127.0.0.1:{srv_missing.address[1]}"])
        cmd_missing = build_client_cmd(
            client_bin,
            base_dir,
            save_missing,
            "e2e_s4_missing.cfg",
            {"net_master0": "127.0.0.1:1", "net_retailMaster": "", "logFile": "2"},
        )
        _rc, log_missing = run_client_until(
            cmd_missing,
            build_dir,
            make_client_env(deps_dir),
            tmp / "s4-missing.log",
            lambda _t: "MessageBox: Missing Required Files - " in read_console(save_missing),
            timeout_secs=20.0,
        )
        assert "requires missing paks: q4base/pak999.pk4(0x0badf00d)" in log_missing, (
            f"missing PURE_MISSING log:\n{log_missing[-2000:]}"
        )
        assert "q4base/pak999.pk4" in log_missing.split("MessageBox: Missing Required Files - ", 1)[1], (
            f"PURE_MISSING MessageBox missing pak name:\n{log_missing[-2000:]}"
        )
        pc_missing = [e for e in srv_missing.received_events if e.get("command", "").lower() == "pureclient"]
        assert len(pc_missing) == 0, f"client must not send pureClient when asset pak is missing: {pc_missing}"
    finally:
        srv_missing.stop()
        t_missing.join(timeout=2.0)
        srv_missing.close()

    print("[e2e_client_285] PASS scenario 4: q4base/game000.pk4 disk-scan match, PURE_NODLL + PURE_MISSING MessageBox refusals")


def scenario_5_openq4_243_and_refusal(
    client_bin: Path, build_dir: Path, deps_dir: Path, fixture_dir: Path, tmp: Path
) -> None:
    srv_243 = MockGenericServer(PROTOCOL_243, "Mock OpenQ4 2.43", fs_game="baseoq4", accept_connect=True)
    srv_241 = MockGenericServer(PROTOCOL_241, "Mock Old 2.41", fs_game="baseoq4")
    try:
        save_243 = tmp / "s4-243"
        write_cfg(save_243, "e2e_243.cfg", [f"connect 127.0.0.1:{srv_243.address[1]}"])
        cmd_243 = build_client_cmd(
            client_bin, fixture_dir, save_243, "e2e_243.cfg", {"net_master0": "127.0.0.1:1", "net_retailMaster": ""}
        )
        _rc, log_243 = run_client_until(
            cmd_243,
            build_dir,
            make_client_env(deps_dir),
            tmp / "s4-243.log",
            lambda _t: len(srv_243.channel_packets) >= 1,
            timeout_secs=15.0,
        )
        ch_243 = [e for e in srv_243.events if e["command"].lower() == "challenge"]
        cn_243 = [e for e in srv_243.events if e["command"].lower() == "connect"]
        assert len(ch_243) >= 1 and ch_243[0]["retail_5byte"] is False, f"2.43 must send 4-byte challenge: {ch_243}"
        assert len(cn_243) >= 1 and cn_243[0]["protocol"] == "2.43" and cn_243[0]["trailing_bytes"] == 8, f"2.43 connect regression: {cn_243}"
        assert "entering retail285 mode" not in log_243
        pkt_243 = srv_243.channel_packets[0]
        assert len(pkt_243) >= 10, f"2.43 channel packet too short: {len(pkt_243)}"
        pkt_id, seq_word, tag_u16 = struct.unpack_from("<hIH", pkt_243, 0)
        expected_tag = openq4_packet_tag(srv_243.challenge, seq_word)
        assert pkt_id == (cn_243[-1]["client_id"] & 0xFFFF), f"2.43 channel id mismatch: {pkt_id} vs {cn_243[-1]['client_id']}"
        assert tag_u16 == expected_tag, f"2.43 channel challenge tag mismatch: got 0x{tag_u16:04x}, expected 0x{expected_tag:04x}"

        save_241 = tmp / "s4-241"
        write_cfg(save_241, "e2e_241.cfg", [f"connect 127.0.0.1:{srv_241.address[1]}"])
        cmd_241 = build_client_cmd(
            client_bin, fixture_dir, save_241, "e2e_241.cfg", {"net_master0": "127.0.0.1:1", "net_retailMaster": "", "logFile": "2"}
        )
        _rc, log_241 = run_client_until(
            cmd_241,
            build_dir,
            make_client_env(deps_dir),
            tmp / "s4-241.log",
            lambda _t: "uses protocol 2.41, expected 2.43 - connection refused" in read_console(save_241),
            timeout_secs=15.0,
        )
        cn_241 = [e for e in srv_241.events if e["command"].lower() == "connect"]
        assert len(cn_241) == 0, f"2.41 server should be refused before connect: {cn_241}"
        print("[e2e_client_285] PASS scenario 5: 2.43 regression (4-byte challenge + capability tag) and 2.41 refusal")
    finally:
        srv_243.close()
        srv_241.close()


def scenario_6_real_retail_contract(
    client_bin: Path,
    build_dir: Path,
    deps_dir: Path,
    retail_dir: Path,
    retail_demo: Path,
    tmp: Path,
) -> None:
    if not retail_demo.is_file():
        raise FileNotFoundError(f"missing retail demo: {retail_demo}")
    demo = parse_ndmo85(retail_demo.read_bytes(), decode_packets=False)
    pure_paks = [(to_i32(p["checksum"]), p["name"]) for p in demo["paks"]]
    game_pak_os0 = to_i32(demo["game_paks"][0]["checksum"])
    expected_decl = to_i32(demo["client_data_checksum"])
    expected_hex = f"0x{expected_decl & 0xFFFFFFFF:08x}"

    clean_dir = tmp / "s6-clean-142"
    (clean_dir / "q4base").mkdir(parents=True, exist_ok=True)
    (clean_dir / "q4mp").mkdir(parents=True, exist_ok=True)
    demo_pak_names = {Path(name).name.lower() for _, name in pure_paks}
    for src_pak in sorted((retail_dir / "q4base").glob("*.pk4")):
        lname = src_pak.name.lower()
        if (
            lname in demo_pak_names
            or lname == "pak018.pk4"
            or lname.startswith("zpak_")
            or lname.startswith("game")
        ):
            (clean_dir / "q4base" / src_pak.name).symlink_to(src_pak)
    for src_pak in sorted((retail_dir / "q4mp").glob("*.pk4")):
        (clean_dir / "q4mp" / src_pak.name).symlink_to(src_pak)

    clean_checksum, clean_count = probe_retail_decl_checksum(
        client_bin, build_dir, deps_dir, clean_dir, tmp, "s6-clean"
    )
    assert clean_checksum == expected_decl, (
        f"clean 1.4.2 retailDeclChecksum mismatch: got 0x{clean_checksum & 0xFFFFFFFF:08x} ({clean_count} decls), "
        f"expected {expected_hex} from {retail_demo}"
    )

    full_checksum, full_count = probe_retail_decl_checksum(
        client_bin, build_dir, deps_dir, retail_dir, tmp, "s6-full"
    )

    has_extra_q4base_paks = any(
        p.name.lower() not in demo_pak_names
        and p.name.lower() != "pak018.pk4"
        and not p.name.lower().startswith("zpak_")
        and not p.name.lower().startswith("game")
        for p in (retail_dir / "q4base").glob("*.pk4")
    )

    srv = MockServer285(
        fs_game=demo["fs_game"] or "q4mp",
        pure=True,
        auth_delay_ms=500,
        si_fps=90,
        expected_decl_checksum=expected_decl,
        pure_paks=pure_paks,
        game_paks_by_os={0: [game_pak_os0]},
    )
    srv_t = start_mock_285_thread(srv)
    cap_path = tmp / "s6-retail-pure.q4pcap"
    proxy = Q4ProtoUDPProxy("127.0.0.1", 0, "127.0.0.1", srv.address[1], capture_path=cap_path, sanitize=True)
    prx_t = start_proxy_thread(proxy)

    try:
        save_dir = tmp / "s6-save"
        write_cfg(save_dir, "e2e_s6.cfg", [f"connect 127.0.0.1:{proxy.listen_addr[1]}"])
        cmd = build_client_cmd(
            client_bin,
            retail_dir,
            save_dir,
            "e2e_s6.cfg",
            {"net_master0": "127.0.0.1:1", "net_retailMaster": ""},
        )
        _rc, log = run_client_until(
            cmd,
            build_dir,
            make_client_env(deps_dir),
            tmp / "s6.log",
            lambda _t: any(s.received_usercmds >= 2 for s in srv.sessions.values()),
            timeout_secs=60.0,
        )
        time.sleep(0.25)
    finally:
        proxy.stop()
        prx_t.join(timeout=2.0)
        proxy.close()
        srv.stop()
        srv_t.join(timeout=2.0)
        srv.close()

    s6_summary = summarize_q4pcap(cap_path)
    assert s6_summary["errors"] == 0, f"scenario 6 proxy errors: {s6_summary}"
    assert s6_summary["reliables"].get("s2c:ENTERGAME", 0) >= 1, s6_summary
    assert s6_summary["reliables"].get("s2c:APPLYSNAPSHOT", 0) >= 1, s6_summary
    assert s6_summary["unreliables"].get("c2s:USERCMD", 0) >= 2, s6_summary
    assert "entered retail 2.85 game" in log, f"missing ENTERGAME in scenario 6:\n{log[-2000:]}"
    for bad in ("malformed snapshot", "couldn't apply snapshot", "write/read mismatch", "ERROR:"):
        assert bad not in log, f"scenario 6 logged {bad!r}:\n{log[-2000:]}"

    recs = read_q4pcap(cap_path)
    connects = [r for r in recs if r.get("direction") == "c2s" and r.get("command", "").lower() == "connect"]
    pure_clients = [r for r in recs if r.get("direction") == "c2s" and r.get("command", "").lower() == "pureclient"]
    con_resps = [r for r in recs if r.get("direction") == "s2c" and r.get("command", "").lower() == "connectresponse"]
    assert len(pure_clients) >= 1, f"missing pureClient in real retail handshake:\n{log[-2000:]}"
    assert len(con_resps) >= 1 and con_resps[0]["client_num"] == 0, f"missing connectResponse:\n{log[-2000:]}"
    if has_extra_q4base_paks:
        assert "requires pure restart" in log, f"expected PURE_RESTART to drop extra retail paks:\n{log[-2000:]}"
    expected_paks = [c for c, _ in pure_paks]
    sent_paks = [to_i32(p["checksum"]) for p in pure_clients[-1]["paks"]]
    assert sent_paks == expected_paks, f"real retail pureClient pak mismatch: got {len(sent_paks)} expected {len(expected_paks)}"
    assert to_i32(pure_clients[-1]["game_pak"]) == game_pak_os0, (
        f"real retail OS-0 game pak mismatch: got {pure_clients[-1]['game_pak']} expected {game_pak_os0}"
    )
    assert to_i32(connects[-1]["client_data_checksum"]) == expected_decl, (
        f"post-pure connect checksum mismatch: got {connects[-1]['client_data_checksum_hex']} expected {expected_hex}"
    )
    baseoq4_cksums = {pk4_checksum(p) for p in (build_dir / "baseoq4").glob("*.pk4") if p.is_file()}
    assert not (set(sent_paks) & baseoq4_cksums), "baseoq4 pack leaked into real retail pureClient"
    print(
        f"[e2e_client_285] PASS scenario 6: real retail contract "
        f"(clean={expected_hex} ({clean_count} decls) == {retail_demo.name}, "
        f"unpure_full=0x{full_checksum & 0xFFFFFFFF:08x} ({full_count} decls), "
        f"pure_paks={len(sent_paks)}, game_pak=0x{game_pak_os0 & 0xFFFFFFFF:08x}, connectResponse=ok)"
    )


def scenario_7_runtime_tick_rates_90_and_240(
    client_bin: Path, build_dir: Path, deps_dir: Path, fixture_dir: Path, tmp: Path
) -> None:
    live_base = _build_live_llab_base(fixture_dir, tmp, "s7-live-base")
    fixture_decl_checksum, _ = probe_retail_decl_checksum(
        client_bin, build_dir, deps_dir, live_base, tmp, "s7-fixture"
    )

    def run_tick_session(
        tag: str,
        fs_game: str,
        gamename: str,
        si_fps: int,
        expected_hz: int,
        expected_msec: int,
        min_rate_hz: float,
        max_rate_hz: float,
    ) -> float:
        srv = MockServer285(
            fs_game=fs_game,
            pure=False,
            si_fps=si_fps,
            si_map="mp/liquid_lab",
            gamename=gamename,
            expected_decl_checksum=fixture_decl_checksum,
            realtime_clock=True,
            snapshot_interval_ms=33.0,
        )
        srv_t = start_mock_285_thread(srv)
        cap_path = tmp / f"{tag}.q4pcap"
        proxy = Q4ProtoUDPProxy("127.0.0.1", 0, "127.0.0.1", srv.address[1], capture_path=cap_path, sanitize=True)
        prx_t = start_proxy_thread(proxy)
        try:
            save_dir = tmp / f"{tag}-save"
            write_cfg(
                save_dir,
                f"{tag}.cfg",
                [
                    "openq4_tickInfo",
                    f"connect 127.0.0.1:{proxy.listen_addr[1]}",
                    "waitMsec 2000",
                    "waitMsec 2000",
                    "openq4_tickInfo",
                    "disconnect",
                    "waitMsec 300",
                    "openq4_tickInfo",
                    "quit",
                ],
            )
            cmd = build_client_cmd(
                client_bin,
                live_base,
                save_dir,
                f"{tag}.cfg",
                {
                    "net_master0": "127.0.0.1:1",
                    "net_retailMaster": "",
                    "com_nextGameModule": "game_mp",
                    "com_maxfps": "0",
                    "com_hiddenWindowCap": "0",
                    "r_swapInterval": "0",
                },
            )
            rc, log = run_client_until(
                cmd,
                build_dir,
                make_client_env(deps_dir),
                tmp / f"{tag}.log",
                lambda _t: False,
                timeout_secs=30.0,
                expect_self_exit=True,
                slots=TICK_SENSITIVE_SLOTS,
            )
            assert rc == 0, f"{tag} exited {rc}:\n{log[-2000:]}"
        finally:
            proxy.stop()
            prx_t.join(timeout=2.0)
            proxy.close()
            srv.stop()
            srv_t.join(timeout=2.0)
            srv.close()

        summary = summarize_q4pcap(cap_path)
        assert summary["errors"] == 0, f"{tag} proxy errors: {summary}"
        assert summary["reliables"].get("s2c:ENTERGAME", 0) >= 1, summary
        assert summary["reliables"].get("c2s:DISCONNECT", 0) >= 1, summary

        tick_lines = re.findall(
            r"tickInfo:\s*hz=(\d+)\s+msec=(\d+)\s+delta=(\d+)\s+exact60=(\d+)\s+si_fps=(\d+)",
            log,
        )
        assert len(tick_lines) >= 3, f"{tag} missing tickInfo lines ({tick_lines}):\n{log[-2000:]}"
        assert tick_lines[0] == ("60", "16", "16", "1", "60"), f"{tag} initial tickInfo unexpected: {tick_lines}"
        assert tick_lines[1] == (
            str(expected_hz),
            str(expected_msec),
            str(expected_msec),
            "0",
            str(si_fps),
        ), f"{tag} connected tickInfo mismatch: {tick_lines}"
        assert tick_lines[-1] == ("60", "16", "16", "1", "60"), f"{tag} post-disconnect tickInfo not restored: {tick_lines}"

        recs = read_q4pcap(cap_path)
        ucmd_recs = [
            r for r in recs
            if r.get("direction") == "c2s"
            and r.get("kind") == "channel"
            and r.get("unreliable", {}).get("name") == "USERCMD"
        ]
        assert len(ucmd_recs) >= 25, f"{tag} too few USERCMD packets: {len(ucmd_recs)}"
        synced = [r for r in ucmd_recs if int(r["unreliable"].get("snapshot_sequence", 0)) >= 2]
        base_recs = synced if len(synced) >= 20 else ucmd_recs
        window = base_recs[5:] if len(base_recs) > 15 else base_recs
        frames = [int(r["unreliable"]["game_frame"]) for r in window]
        times = [float(r["ts"]) for r in window]
        preds = [int(r["unreliable"]["client_prediction"]) for r in window]
        assert all(frames[i] >= frames[i - 1] for i in range(1, len(frames))), f"{tag} non-monotonic gameFrame: {frames[:20]}"
        elapsed = times[-1] - times[0]
        frame_span = frames[-1] - frames[0]
        assert elapsed >= 0.35 and frame_span > 0, f"{tag} insufficient window elapsed={elapsed:.3f}s span={frame_span}"
        measured_hz = frame_span / elapsed
        assert min_rate_hz <= measured_hz <= max_rate_hz, (
            f"{tag} measured usercmd rate {measured_hz:.1f} Hz outside [{min_rate_hz}, {max_rate_hz}] "
            f"(span={frame_span} over {elapsed:.3f}s)"
        )
        assert max(preds) <= 200, f"{tag} runaway clientPrediction: max={max(preds)}"
        return measured_hz

    hz_90 = run_tick_session("s7_90hz", "", "Q4MP 1.4.2", 90, 90, 11, 70.0, 115.0)
    hz_240 = run_tick_session("s7_240hz", "", "Q4MAX 0.82", 240, 250, 4, 175.0, 290.0)
    assert hz_240 > hz_90 * 1.8, f"expected 240/250 Hz tick significantly faster than 90 Hz ({hz_240:.1f} vs {hz_90:.1f})"

    srv_switch = MockServer285(
        fs_game="",
        pure=False,
        si_fps=90,
        si_map="mp/liquid_lab",
        gamename="Q4MAX 0.82",
        expected_decl_checksum=fixture_decl_checksum,
        realtime_clock=True,
        synced_si_fps_switch=(12, 240),
    )
    t_sw = start_mock_285_thread(srv_switch)
    cap_sw = tmp / "s7-switch.q4pcap"
    prx_sw = Q4ProtoUDPProxy("127.0.0.1", 0, "127.0.0.1", srv_switch.address[1], capture_path=cap_sw, sanitize=True)
    t_prx_sw = start_proxy_thread(prx_sw)
    try:
        save_sw = tmp / "s7-switch-save"
        write_cfg(
            save_sw,
            "s7_switch.cfg",
            [
                "si_fps 240",
                "si_fps",
                "si_fps 500",
                "si_fps",
                "si_fps 10",
                "si_fps",
                "si_fps 60",
                "si_fps",
                f"connect 127.0.0.1:{prx_sw.listen_addr[1]}",
                "waitMsec 2000",
                "waitMsec 2000",
                "openq4_tickInfo",
                "disconnect",
                "waitMsec 300",
                "openq4_tickInfo",
                "quit",
            ],
        )
        cmd_sw = build_client_cmd(
            client_bin,
            live_base,
            save_sw,
            "s7_switch.cfg",
            {
                "net_master0": "127.0.0.1:1",
                "net_retailMaster": "",
                "com_nextGameModule": "game_mp",
                "com_maxfps": "0",
                "com_hiddenWindowCap": "0",
                "r_swapInterval": "0",
            },
        )
        rc_sw, log_sw = run_client_until(
            cmd_sw,
            build_dir,
            make_client_env(deps_dir),
            tmp / "s7-switch.log",
            lambda _t: False,
            timeout_secs=30.0,
            expect_self_exit=True,
            slots=TICK_SENSITIVE_SLOTS,
        )
        assert rc_sw == 0, f"s7-switch exited {rc_sw}:\n{log_sw[-2000:]}"
    finally:
        prx_sw.stop()
        t_prx_sw.join(timeout=2.0)
        prx_sw.close()
        srv_switch.stop()
        t_sw.join(timeout=2.0)
        srv_switch.close()

    sw_summary = summarize_q4pcap(cap_sw)
    assert sw_summary["errors"] == 0, f"s7-switch proxy errors: {sw_summary}"
    assert '"si_fps" is:"240"' in log_sw, f"si_fps cvar did not accept 240:\n{log_sw[-2000:]}"
    assert '"si_fps" is:"30"' in log_sw, f"si_fps cvar did not clamp low value to 30:\n{log_sw[-2000:]}"
    assert "usercmd tick: 90 Hz (11 ms, si_fps=90, mode=integer-msec)" in log_sw, f"missing initial 90 Hz switch:\n{log_sw[-2000:]}"
    assert "usercmd tick: 250 Hz (4 ms, si_fps=240, mode=integer-msec)" in log_sw, f"missing SYNCEDCVARS 250 Hz switch:\n{log_sw[-2000:]}"
    sw_ticks = re.findall(
        r"tickInfo:\s*hz=(\d+)\s+msec=(\d+)\s+delta=(\d+)\s+exact60=(\d+)\s+si_fps=(\d+)",
        log_sw,
    )
    assert len(sw_ticks) >= 2, f"s7-switch missing tickInfo lines: {sw_ticks}"
    assert sw_ticks[0] == ("250", "4", "4", "0", "240"), f"s7-switch did not apply SYNCEDCVARS 240->250Hz: {sw_ticks}"
    assert sw_ticks[-1] == ("60", "16", "16", "1", "60"), f"s7-switch did not restore 60Hz on disconnect: {sw_ticks}"
    print(
        f"[e2e_client_285] PASS scenario 7: runtime ticks 90Hz={hz_90:.1f}Hz(11ms), "
        f"240Hz={hz_240:.1f}Hz(4ms/250Hz), SYNCEDCVARS 90->240 switch, si_fps clamp 30..240, 60Hz restore"
    )


_FIXED_PORTS = iter(random.sample(range(20000, 28000), 8000))


def _alloc_free_udp_port() -> int:
    for port in _FIXED_PORTS:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
            try:
                sock.bind(("127.0.0.1", port))
            except OSError:
                continue
        return port
    raise RuntimeError("no free UDP port in 20000-27999")


def _llab_decl_entries() -> dict[str, bytes]:
    md5mesh = (
        'MD5Version 10\n'
        'commandline ""\n'
        'numJoints 1\n'
        'numMeshes 1\n'
        'joints {\n'
        '\t"origin" -1 ( 0 0 0 ) ( 0 0 0 )\n'
        '}\n'
        'mesh {\n'
        '\tshader "_white"\n'
        '\tnumverts 3\n'
        '\tvert 0 ( 0 0 ) 0 1\n'
        '\tvert 1 ( 1 0 ) 1 1\n'
        '\tvert 2 ( 0 1 ) 2 1\n'
        '\tnumtris 1\n'
        '\ttri 0 0 1 2\n'
        '\tnumweights 3\n'
        '\tweight 0 0 1 ( 0 0 0 )\n'
        '\tweight 1 0 1 ( 1 0 0 )\n'
        '\tweight 2 0 1 ( 0 1 0 )\n'
        '}\n'
    ).encode("utf-8")

    md5anim = (
        'MD5Version 10\n'
        'commandline ""\n'
        'numFrames 2\n'
        'numJoints 1\n'
        'frameRate 24\n'
        'numAnimatedComponents 0\n'
        'hierarchy {\n'
        '\t"origin" -1 0 0\n'
        '}\n'
        'bounds {\n'
        '\t( -16 -16 0 ) ( 16 16 72 )\n'
        '\t( -16 -16 0 ) ( 16 16 72 )\n'
        '}\n'
        'baseframe {\n'
        '\t( 0 0 0 ) ( 0 0 0 )\n'
        '}\n'
        'frame 0 {\n}\n'
        'frame 1 {\n}\n'
    ).encode("utf-8")

    mtr = (
        'material _tracemodel {\n\tsolid\n\tnonsolid\n\t{\n\t\tmap _white\n\t}\n}\n'
        'material textures/common/clip {\n\tplayerclip\n\tnoshadows\n\tnoimpact\n}\n'
        'material textures/common/playerclip {\n\tplayerclip\n\tnoshadows\n\tnoimpact\n}\n'
        'material textures/common/nodraw {\n\tnonsolid\n\tnoshadows\n}\n'
    ).encode("utf-8")

    defs = (
        'model model_zz_stub {\n'
        '\tmesh models/zz_stub.md5mesh\n'
        '\tanim idle models/zz_stub.md5anim\n'
        '\tanim af_pose models/zz_stub.md5anim\n'
        '}\n'
        'model model_player_marine {\n'
        '\tmesh models/zz_stub.md5mesh\n'
        '\tanim idle models/zz_stub.md5anim\n'
        '\tanim af_pose models/zz_stub.md5anim\n'
        '\tanim crouch models/zz_stub.md5anim\n'
        '\tanim crouch_idle models/zz_stub.md5anim\n'
        '\tanim jump models/zz_stub.md5anim\n'
        '\tanim fall models/zz_stub.md5anim\n'
        '\tanim run_forward models/zz_stub.md5anim\n'
        '\tanim walk_forward models/zz_stub.md5anim\n'
        '}\n'
        'entityDef ammo_types {\n\t"ammo_none" "0"\n\t"ammo_blaster" "1"\n}\n'
        'entityDef ammo_names {\n\t"ammo_none" "none"\n\t"ammo_blaster" "blaster"\n}\n'
        'entityDef player_viewweapon {\n\t"spawnclass" "rvViewWeapon"\n\t"model" "model_zz_stub"\n}\n'
        'entityDef player_animatedentity {\n\t"spawnclass" "idAnimatedEntity"\n\t"model" "model_zz_stub"\n}\n'
        'entityDef worldspawn {\n\t"spawnclass" "idWorldspawn"\n}\n'
        'entityDef info_player_deathmatch {\n\t"spawnclass" "idPlayerStart"\n}\n'
        'entityDef info_player_start {\n\t"spawnclass" "idPlayerStart"\n}\n'
        'entityDef light {\n\t"spawnclass" "idLight"\n}\n'
        'entityDef func_static {\n\t"spawnclass" "idStaticEntity"\n}\n'
        'entityDef func_fx {\n\t"spawnclass" "idStaticEntity"\n}\n'
        'entityDef speaker {\n\t"spawnclass" "idSound"\n}\n'
        'entityDef target_give {\n\t"spawnclass" "idTarget"\n}\n'
        'entityDef weapon_blaster {\n'
        '\t"spawnclass" "rvWeaponBlaster"\n'
        '\t"model_view" "model_zz_stub"\n'
        '\t"model_world" "model_zz_stub"\n'
        '\t"inv_weapon" "weapon_blaster"\n'
        '\t"inv_name" "Blaster"\n'
        '\t"weaponname" "Blaster"\n'
        '\t"fireRate" "0.2"\n'
        '\t"clipSize" "0"\n'
        '\t"ammoType" "ammo_none"\n'
        '\t"ammoRequired" "0"\n'
        '\t"def_projectile" "projectile_blaster"\n'
        '\t"def_viewStyle" "weapon_blaster"\n'
        '}\n'
        'entityDef projectile_blaster {\n'
        '\t"spawnclass" "idProjectile"\n'
        '\t"mins" "-2 -2 -2"\n'
        '\t"maxs" "2 2 2"\n'
        '\t"speed" "1000"\n'
        '\t"velocity" "1000 0 0"\n'
        '\t"fuse" "2"\n'
        '\t"mass" "1"\n'
        '\t"gravity" "0"\n'
        '}\n'
        'playerModel model_player_marine_pm {\n'
        '\t"model" "model_player_marine"\n'
        '\t"description" "Marine"\n'
        '}\n'
        'entityDef player_marine {\n'
        '\t"spawnclass" "idPlayer"\n'
        '\t"model" "model_player_marine"\n'
        '\t"def_default_model" "model_player_marine_pm"\n'
        '\t"snd_voc_yes" "voc_yes"\n'
        '}\n'
        'entityDef player_marine_mp {\n'
        '\t"inherit" "player_marine"\n'
        '\t"spawnclass" "idPlayer"\n'
        '\t"model" "model_player_marine"\n'
        '\t"def_default_model" "model_player_marine_pm"\n'
        '\t"def_default_model_marine" "model_player_marine_pm"\n'
        '\t"def_default_model_strogg" "model_player_marine_pm"\n'
        '\t"ragdoll" ""\n'
        '\t"health" "100"\n'
        '\t"maxhealth" "100"\n'
        '\t"def_weapon0" "weapon_blaster"\n'
        '\t"weapon" "weapon_blaster"\n'
        '\t"current_weapon" "0"\n'
        '\t"joint_hips" "origin"\n'
        '\t"joint_chest" "origin"\n'
        '\t"joint_head" "origin"\n'
        '\t"joint_neckLean" "origin"\n'
        '\t"pm_normalviewheight" "68"\n'
        '\t"pm_crouchviewheight" "32"\n'
        '\t"pm_normalheight" "74"\n'
        '\t"pm_crouchheight" "38"\n'
        '\t"pm_bboxwidth" "32"\n'
        '}\n'
    ).encode("utf-8")

    stub_menu_gui = b"windowDef Desktop {\n\trect 0, 0, 640, 480\n\tmenugui 1\n}\n"
    stub_gui = b"windowDef Desktop {\n\trect 0, 0, 640, 480\n}\n"
    return {
        "models/zz_stub.md5mesh": md5mesh,
        "models/zz_stub.md5anim": md5anim,
        "materials/zz_llab.mtr": mtr,
        "def/zz_llab.def": defs,
        "guis/netmenu.gui": stub_menu_gui,
        "guis/msg.gui": stub_menu_gui,
        "guis/restart.gui": stub_menu_gui,
        "guis/takeNotes.gui": stub_menu_gui,
        "guis/intro.gui": stub_menu_gui,
        "guis/mpmsgmode.gui": stub_gui,
    }


def _build_live_llab_base(fixture_dir: Path, tmp: Path, dirname: str = "s8-live-base") -> Path:
    live_base = tmp / dirname
    q4base = live_base / "q4base"
    q4base.mkdir(parents=True, exist_ok=True)
    for pak in sorted((fixture_dir / "q4base").glob("*.pk4")):
        dst = q4base / pak.name
        if not dst.exists():
            dst.symlink_to(pak)
    write_pk4(q4base / "zz_llab_decls.pk4", _llab_decl_entries())
    return live_base


def scenario_8_live_game_soak_60_90_240(
    client_bin: Path, build_dir: Path, deps_dir: Path, fixture_dir: Path, tmp: Path
) -> None:
    live_base = _build_live_llab_base(fixture_dir, tmp)
    env = make_client_env(deps_dir)
    tick_re = re.compile(r"tickInfo:\s*hz=(\d+)\s+msec=(\d+)\s+delta=(\d+)\s+exact60=(\d+)\s+si_fps=(\d+)")
    sample_re = re.compile(
        r"presentationClockSample\s+rt=(-?\d+)\s+t=(-?\d+)\s+f=([0-9.eE+-]+)\s+"
        r"hrt=([0-9.eE+-]+)\s+step=(\d+)\s+hz=(\d+).*?drawZ=([0-9.eE+-]+)"
    )

    summaries: list[str] = []
    for si_fps, expected_hz, expected_msec, expected_exact60 in (
        (60, 60, 16, 1),
        (90, 90, 11, 0),
        (240, 250, 4, 0),
    ):
        srv_port = _alloc_free_udp_port()
        cli_port = _alloc_free_udp_port()
        while cli_port == srv_port:
            cli_port = _alloc_free_udp_port()

        srv_save = tmp / f"s8-srv-{si_fps}"
        cli_save = tmp / f"s8-cli-{si_fps}"
        write_cfg(
            srv_save,
            f"s8_srv_{si_fps}.cfg",
            [
                "openq4_tickInfo",
                "spawnServer mp/liquid_lab",
                "waitMsec 400",
                "openq4_tickInfo",
                "waitMsec 9000",
                "openq4_tickInfo",
                "disconnect",
                "waitMsec 250",
                "openq4_tickInfo",
                "quit",
            ],
        )
        write_cfg(
            cli_save,
            f"s8_cli_{si_fps}.cfg",
            [
                "openq4_tickInfo",
                f"connect 127.0.0.1:{srv_port}",
                "waitMsec 1200",
                "waitMsec 600",
                "g_presentationClockCapture 32",
                'in_movementProbe "_forward _moveUp"',
                "waitMsec 900",
                'in_movementProbe ""',
                "waitMsec 300",
                "openq4_tickInfo",
                "quit",
            ],
        )

        srv_cmd = build_client_cmd(
            client_bin,
            live_base,
            srv_save,
            f"s8_srv_{si_fps}.cfg",
            {
                "net_master0": "127.0.0.1:1",
                "net_retailMaster": "",
                "net_LANServer": "1",
                "net_serverDedicated": "1",
                "net_port": str(srv_port),
                "net_allowCheats": "1",
                "sv_cheats": "1",
                "si_map": "mp/liquid_lab",
                "si_gameType": "DM",
                "si_pure": "0",
                "si_warmup": "0",
                "si_fps": str(si_fps),
                "si_maxPlayers": "4",
                "com_nextGameModule": "game_mp",
                "com_maxfps": "0",
                "com_hiddenWindowCap": "0",
                "r_swapInterval": "0",
            },
        )
        cli_cmd = build_client_cmd(
            client_bin,
            live_base,
            cli_save,
            f"s8_cli_{si_fps}.cfg",
            {
                "net_master0": "127.0.0.1:1",
                "net_retailMaster": "",
                "net_port": str(cli_port),
                "com_nextGameModule": "game_mp",
                "com_maxfps": "250",
                "com_hiddenWindowCap": "0",
                "r_swapInterval": "0",
            },
        )

        srv_log_path = tmp / f"s8-srv-{si_fps}.log"
        srv_err_path = srv_log_path.with_suffix(".err")
        with CLIENT_SLOTS.hold(TICK_SENSITIVE_SLOTS), srv_log_path.open("w", encoding="utf-8") as srv_out, srv_err_path.open("w", encoding="utf-8") as srv_err:
            srv_proc = subprocess.Popen(srv_cmd, cwd=build_dir, env=env, stdout=srv_out, stderr=srv_err)
            try:
                ready_deadline = time.monotonic() + 20.0
                srv_ready = False
                probe_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
                probe_sock.settimeout(0.1)
                try:
                    w = BitWriter()
                    w.write_short(CONNECTIONLESS_ID)
                    w.write_string("getInfo")
                    w.write_long(0x12345678)
                    probe_pkt = w.to_bytes()
                    while time.monotonic() < ready_deadline:
                        if srv_proc.poll() is not None:
                            break
                        try:
                            probe_sock.sendto(probe_pkt, ("127.0.0.1", srv_port))
                            resp, _ = probe_sock.recvfrom(8192)
                            rec = decode_oob(resp, sanitize=False)
                            if rec.get("command", "").lower() == "inforesponse":
                                si = rec.get("server_info", {})
                                if "liquid_lab" in si.get("si_map", ""):
                                    srv_ready = True
                                    break
                        except socket.timeout:
                            pass
                        except OSError:
                            time.sleep(0.05)
                finally:
                    probe_sock.close()
                if srv_ready:
                    time.sleep(0.45)
                assert srv_ready, (
                    f"s8 server (si_fps={si_fps}) failed to spawn mp/liquid_lab:\n"
                    f"{srv_log_path.read_text(encoding='utf-8', errors='replace')[-2000:]}"
                )

                cli_rc, cli_log = run_client_until(
                    cli_cmd,
                    build_dir,
                    env,
                    tmp / f"s8-cli-{si_fps}.log",
                    lambda _t: False,
                    timeout_secs=25.0,
                    expect_self_exit=True,
                    slots=0,
                )

                try:
                    srv_proc.wait(timeout=15.0)
                except subprocess.TimeoutExpired:
                    srv_proc.terminate()
                    srv_proc.wait(timeout=5.0)
            finally:
                if srv_proc.poll() is None:
                    srv_proc.kill()
                    srv_proc.wait(timeout=5.0)

        srv_out_text = srv_log_path.read_text(encoding="utf-8", errors="replace")
        srv_err_text = srv_err_path.read_text(encoding="utf-8", errors="replace")
        srv_log = f"{srv_out_text}\n{srv_err_text}" if srv_err_text else srv_out_text

        assert srv_proc.returncode == 0, f"s8 server (si_fps={si_fps}) exited {srv_proc.returncode}:\n{srv_log[-2000:]}"
        assert cli_rc == 0, f"s8 client (si_fps={si_fps}) exited {cli_rc}:\n{cli_log[-2000:]}"

        expected_active = (
            str(expected_hz),
            str(expected_msec),
            str(expected_msec),
            str(expected_exact60),
            str(si_fps),
        )
        srv_ticks = tick_re.findall(srv_log)
        cli_ticks = tick_re.findall(cli_log)
        assert len(srv_ticks) >= 4, f"s8 server (si_fps={si_fps}) missing tickInfo: {srv_ticks}\n{srv_log[-1500:]}"
        assert srv_ticks[0] == ("60", "16", "16", "1", "60"), f"s8 server initial tickInfo: {srv_ticks}"
        assert srv_ticks[1] == expected_active, f"s8 server active tickInfo mismatch: {srv_ticks}"
        assert srv_ticks[2] == expected_active, f"s8 server soak tickInfo mismatch: {srv_ticks}"
        assert srv_ticks[-1] == ("60", "16", "16", "1", "60"), f"s8 server post-killServer tickInfo: {srv_ticks}"

        assert len(cli_ticks) >= 2, f"s8 client (si_fps={si_fps}) missing tickInfo: {cli_ticks}\n{cli_log[-1500:]}"
        assert cli_ticks[0] == ("60", "16", "16", "1", "60"), f"s8 client initial tickInfo: {cli_ticks}"
        assert cli_ticks[1] == expected_active, f"s8 client connected tickInfo mismatch: {cli_ticks}"
        if si_fps != 60:
            assert "usercmd tick: 60 Hz (16 ms, si_fps=60, mode=openq4-60)" in cli_log, (
                f"s8 client (si_fps={si_fps}) did not restore 60 Hz on shutdown:\n{cli_log[-1500:]}"
            )

        for bad in (
            "core and game frame counters are out of sync",
            "invalid snapshot timing",
            "invalid game-init timing",
            "malformed connect response",
            "malformed snapshot",
            "ERROR:",
        ):
            assert bad not in srv_log, f"s8 server (si_fps={si_fps}) logged {bad!r}:\n{srv_log[-2000:]}"
            assert bad not in cli_log, f"s8 client (si_fps={si_fps}) logged {bad!r}:\n{cli_log[-2000:]}"

        assert "client 0 connected." in srv_log, f"s8 server (si_fps={si_fps}) never saw client 0 connect:\n{srv_log[-1500:]}"
        assert "SpawnPlayer: 0" in cli_log, f"s8 client (si_fps={si_fps}) never spawned player 0:\n{cli_log[-1500:]}"

        samples = sample_re.findall(cli_log)
        assert len(samples) >= 24, f"s8 client (si_fps={si_fps}) missing presentationClockSample lines:\n{cli_log[-2000:]}"
        game_times = [int(s[1]) for s in samples]
        steps = {int(s[4]) for s in samples}
        hzs = {int(s[5]) for s in samples}
        draw_zs = [float(s[6]) for s in samples]
        assert steps == {expected_msec}, f"s8 client (si_fps={si_fps}) gameLocal.GetMSec() mismatch: {steps}"
        assert hzs == {expected_hz}, f"s8 client (si_fps={si_fps}) gameLocal.GetMHz() mismatch: {hzs}"
        assert game_times[-1] > game_times[0], f"s8 client (si_fps={si_fps}) gameTime did not advance: {game_times}"
        assert max(draw_zs) - min(draw_zs) > 0.01, f"s8 client (si_fps={si_fps}) drawZ static ({draw_zs[:5]})"
        summaries.append(
            f"si_fps={si_fps}->hz={expected_hz}/step={expected_msec}ms(dt={game_times[-1] - game_times[0]}ms,dz={max(draw_zs) - min(draw_zs):.2f})"
        )

    print(f"[e2e_client_285] PASS scenario 8: live 2-process mp/liquid_lab soak ({', '.join(summaries)}, 0 desyncs)")


def scenario_9_full_live_retail285_session(
    client_bin: Path, build_dir: Path, deps_dir: Path, _fixture_dir: Path, tmp: Path
) -> None:
    base_dir = tmp / "s9-retail"
    c01 = write_pk4(base_dir / "q4base" / "pak001.pk4", _llab_decl_entries())
    gp_win = write_pk4(
        base_dir / "q4mp" / "game000.pk4",
        {
            "binary.conf": b"0\n",
            "gamex86.dll": b"SYNTHETIC_WIN32_Q4MP_GAME_PAYLOAD_S18",
        },
    )
    shift_defs = b"".join(
        f'entityDef openq4_shift_s18_{i} {{\n\t"spawnclass" "idEntity"\n}}\n'.encode("utf-8")
        for i in range(6)
    )
    write_pk4(
        base_dir / "baseoq4" / "zz_s18_shift.pk4",
        {"def/aaa_s18_openq4_shift.def": shift_defs},
    )

    expected_decl, decl_count = probe_retail_decl_checksum(
        client_bin, build_dir, deps_dir, base_dir, tmp, "s9-decl"
    )
    assert decl_count > 0

    llab_def_text = _llab_decl_entries()["def/zz_llab.def"].decode("utf-8")
    retail_entity_defs = re.findall(r"^\s*entityDef\s+(\S+)\s*\{", llab_def_text, re.M)
    player_retail_idx = retail_entity_defs.index("player_marine_mp")
    entity_def_bits = len(retail_entity_defs).bit_length() + 1

    srv = MockServer285(
        fs_game="q4mp",
        pure=True,
        si_fps=90,
        si_map="mp/liquid_lab",
        gamename="Q4MP 1.4.2",
        expected_decl_checksum=expected_decl,
        pure_paks=[(c01, "q4base/pak001.pk4")],
        game_paks_by_os={0: [gp_win]},
        realtime_clock=True,
        snapshot_interval_ms=150.0,
        player_def_index=player_retail_idx,
        entity_def_bits=entity_def_bits,
        player_origin=(0.0, 0.0, 64.0),
        map_change_after_usercmds=(450, "mp/liquid_lab"),
        reload_after_map_change_usercmds=25,
        allow_cheats=True,
    )
    srv_t = start_mock_285_thread(srv)
    cap_path = tmp / "s9-full-session.q4pcap"
    proxy = Q4ProtoUDPProxy("127.0.0.1", 0, "127.0.0.1", srv.address[1], capture_path=cap_path, sanitize=True)
    prx_t = start_proxy_thread(proxy)

    try:
        save_dir = tmp / "s9-save"
        write_cfg(
            save_dir,
            "s9_live.cfg",
            [
                "openq4_tickInfo",
                f"connect 127.0.0.1:{proxy.listen_addr[1]}",
                "waitMsec 1000",
                "waitMsec 2000",
                "waitMsec 1500",
                "openq4_tickInfo",
                "waitMsec 200",
                'in_movementProbe "_forward _moveUp"',
                "g_presentationClockCapture 16",
                "waitMsec 450",
                "in_presentationViewProbeAttack 1",
                "waitMsec 450",
                "in_presentationViewProbeAttack 0",
                'in_movementProbe ""',
                'say "hello retail 285"',
                'sayTeam "team retail 285"',
                "callVote map mp/liquid_lab",
                "callVote kick MockPlayer",
                "callVote mute MockPlayer",
                "callVote ruleset classic",
                "vote yes",
                "clientVoiceChat voc_yes",
                "kill",
                "ready",
                "mymap mp/liquid_lab",
                "ghost ABCDEF",
                "waitMsec 500",
                "waitMsec 3000",
                "waitMsec 2000",
                "waitMsec 4000",
                "disconnect",
                "waitMsec 300",
                "openq4_tickInfo",
                "quit",
            ],
        )
        cmd = build_client_cmd(
            client_bin,
            base_dir,
            save_dir,
            "s9_live.cfg",
            {
                "net_master0": "127.0.0.1:1",
                "net_retailMaster": "",
                "net_allowCheats": "1",
                "sv_cheats": "1",
                "ui_autoJoin": "1",
                "net_retailDemoDebug": "2",
                "developer": "1",
                "com_nextGameModule": "game_mp",
                "com_maxfps": "250",
                "com_hiddenWindowCap": "0",
                "r_swapInterval": "0",
            },
        )
        rc, log = run_client_until(
            cmd,
            build_dir,
            make_client_env(deps_dir),
            tmp / "s9.log",
            lambda _t: False,
            timeout_secs=45.0,
            expect_self_exit=True,
            slots=TICK_SENSITIVE_SLOTS,
        )
        assert rc == 0, f"scenario 9 exited {rc}:\n{log[-3000:]}"
    finally:
        proxy.stop()
        prx_t.join(timeout=2.0)
        proxy.close()
        srv.stop()
        srv_t.join(timeout=2.0)
        srv.close()

    for bad in (
        "malformed snapshot",
        "couldn't apply snapshot",
        "write/read mismatch",
        "Invalid entity header",
        "ERROR:",
    ):
        assert bad not in log, f"scenario 9 logged {bad!r}:\n{log[-3000:]}"

    remap_match = re.search(r"retail entityDef (\d+) = (\d+) player_marine_mp\b", log)
    assert remap_match is not None, f"missing retail entityDef remap log:\n{log[-3000:]}"
    mapped_retail = int(remap_match.group(1))
    mapped_local = int(remap_match.group(2))
    assert mapped_retail == player_retail_idx, f"expected retail idx {player_retail_idx}, got {mapped_retail}"
    assert mapped_local != mapped_retail, f"expected baseoq4 decl shift ({mapped_local} != {mapped_retail})"

    assert "entered retail 2.85 game" in log, f"missing ENTERGAME:\n{log[-2000:]}"
    assert "received retail 2.85 gameinit" in log, f"missing map-change GAMEINIT:\n{log[-2000:]}"
    assert "hello retail 285" in log, f"missing echoed retail chat in client log:\n{log[-2000:]}"
    assert "not supported on a retail 1.4.2 server" in log, f"missing openQ4 vote refusal log:\n{log[-2000:]}"
    assert "Restoring fs_game from 'q4mp' to 'baseoq4' after retail 2.85 disconnect" in log, (
        f"expected fs_game restore after q4mp disconnect:\n{log[-2000:]}"
    )

    sample_re = re.compile(
        r"presentationClockSample\s+rt=(-?\d+)\s+t=(-?\d+)\s+f=([0-9.eE+-]+)\s+"
        r"hrt=([0-9.eE+-]+)\s+step=(\d+)\s+hz=(\d+).*?drawZ=([0-9.eE+-]+)"
    )
    samples = sample_re.findall(log)
    assert len(samples) >= 16, f"missing 90Hz prediction presentationClockSample lines:\n{log[-2000:]}"
    assert {int(s[4]) for s in samples} == {11}, f"expected 11ms step in prediction samples: {samples[:5]}"
    assert {int(s[5]) for s in samples} == {90}, f"expected 90Hz in prediction samples: {samples[:5]}"
    draw_zs = [float(s[6]) for s in samples]
    assert max(draw_zs) - min(draw_zs) > 0.01, f"predicted drawZ did not move: {draw_zs[:5]}"

    ticks = re.findall(r"tickInfo:\s*hz=(\d+)\s+msec=(\d+)\s+delta=(\d+)\s+exact60=(\d+)\s+si_fps=(\d+)", log)
    assert len(ticks) >= 3, f"missing tickInfo lines: {ticks}"
    assert ticks[0] == ("60", "16", "16", "1", "60"), ticks
    assert ticks[1] == ("90", "11", "11", "0", "90"), ticks
    assert ticks[-1] == ("60", "16", "16", "1", "60"), ticks

    summary = summarize_q4pcap(cap_path)
    assert summary["errors"] == 0, f"scenario 9 proxy errors: {summary}"
    for key in (
        "s2c:ENTERGAME",
        "s2c:APPLYSNAPSHOT",
        "s2c:PURE",
        "s2c:RELOAD",
        "s2c:GAME",
        "c2s:PURE",
        "c2s:CLIENTINFO",
        "c2s:GAME",
        "c2s:DISCONNECT",
    ):
        assert summary["reliables"].get(key, 0) >= 1, f"missing reliable {key}: {summary}"
    assert summary["unreliables"].get("s2c:GAMEINIT", 0) >= 1, f"missing map-change GAMEINIT: {summary}"
    assert summary["unreliables"].get("s2c:SNAPSHOT", 0) >= 4, summary
    assert summary["unreliables"].get("c2s:USERCMD", 0) >= 40, summary

    all_sessions = list(srv.completed_sessions) + list(srv.sessions.values())
    assert len(all_sessions) >= 2, f"expected initial session + RELOAD reconnect session, got {len(all_sessions)}"
    first_sess = all_sessions[0]
    assert first_sess.map_change_completed, "map change GAMEINIT+PURE did not complete"
    assert first_sess.reload_sent, "RELOAD reliable was not exercised"
    assert first_sess.death_sent and first_sess.respawn_sent, "DEATH + dead/respawn snapshot cycle did not complete"
    assert first_sess.received_move_usercmds >= 1, "expected movement usercmds"
    assert first_sess.received_fire_usercmds >= 1, "expected weapon-fire BUTTON_ATTACK usercmds"

    all_c2s_games = [r for s in all_sessions for r in s.received_game_reliables]
    sent_game_names = {r.get("game_reliable_name") for r in all_c2s_games}
    for expected_name in ("CHAT", "CALLPACKEDVOTE", "CASTVOTE", "VCHAT", "KILL"):
        assert expected_name in sent_game_names, f"missing C->S {expected_name} in {sent_game_names}"
    has_retail_kick = any(
        (r.get("game_reliable_name") == "CALLPACKEDVOTE" and (int(r.get("vote_flags", 0)) & 0x0010) != 0 and r.get("vote_kick") == 0)
        or (r.get("game_reliable_name") == "CALLVOTE" and r.get("vote_value") == "0")
        for r in all_c2s_games
    )
    assert has_retail_kick, f"expected retail kick vote without kickIdentity in {all_c2s_games}"
    recs = read_q4pcap(cap_path)
    has_s2c_death = any(
        r.get("direction") == "s2c"
        and any(rel.get("name") == "GAME" and rel.get("game_reliable_name") == "DEATH" for rel in r.get("reliables", []))
        for r in recs
    )
    assert has_s2c_death, "expected S->C DEATH reliable in capture"
    for s in all_sessions:
        for r in s.received_game_reliables:
            assert int(r["game_reliable_id"]) <= 38, f"openQ4-only reliable leaked: {r}"

    print(
        f"[e2e_client_285] PASS scenario 9: full live 2.85 session "
        f"(decl_remap {mapped_retail}->{mapped_local}, 90Hz pred dz={max(draw_zs) - min(draw_zs):.2f}, "
        f"move_cmds={first_sess.received_move_usercmds}, fire_cmds={first_sess.received_fire_usercmds}, "
        f"c2s_game={sorted(sent_game_names)}, retail_kick+death_respawn+map_change+RELOAD+disconnect, 0 proxy errors)"
    )


def scenario_10_q4max_duel240_live_session(
    client_bin: Path, build_dir: Path, deps_dir: Path, _fixture_dir: Path, tmp: Path
) -> None:
    base_dir = tmp / "s10-q4max"
    c01 = write_pk4(base_dir / "q4base" / "pak001.pk4", _llab_decl_entries())
    q4max_media_def = 'entityDef q4max_duel240_marker {\n\t"spawnclass" "idEntity"\n}\n'.encode("utf-8")
    q4max_fx = b"effect effects/zz_s10_test.fx {\n\tsize 1\n}\n"
    c_media = write_pk4(
        base_dir / "q4max" / "zz-q4max-media-082.pk4",
        {
            "def/zz_q4max_s10.def": q4max_media_def,
            "effects/zz_s10_test.fx": q4max_fx,
            "default.cfg": b'set cg_q4max_default_hijack "1"\n',
            "guis/mainmenu.gui": (
                b'windowDef Desktop {\n\trect 0,0,640,480\n\twindowDef Q4MaxLegacyMain {\n'
                b'\t\trect 0,0,640,480\n\t\ttext "$gui::cg_q4max_legacy_hijack"\n\t}\n}\n'
            ),
            "guis/mpmain.gui": (
                b'windowDef Desktop {\n\trect 0,0,640,480\n\twindowDef Q4MaxLegacyMpMain {\n'
                b'\t\trect 0,0,640,480\n\t\ttext "$gui::cg_q4max_legacy_mpmain"\n\t}\n}\n'
            ),
        },
    )
    gp_q4max = write_pk4(
        base_dir / "q4max" / "zz-q4max-game-082.pk4",
        {
            "binary.conf": b"0\n",
            "gamex86.dll": b"SYNTHETIC_WIN32_Q4MAX_082_GAME_PAYLOAD_S10",
        },
    )

    expected_decl, decl_count = probe_retail_decl_checksum(
        client_bin, build_dir, deps_dir, base_dir, tmp, "s10-q4max-decl", fs_game="q4max"
    )
    assert decl_count > 0

    write_pk4(
        base_dir / "q4base" / "pak025.pk4",
        {"def/zz_extra_143_unpure.def": b'entityDef steam_143_extra_s10 {\n\t"spawnclass" "idEntity"\n}\n'},
    )
    shift_defs = b"".join(
        f'entityDef openq4_shift_s10_{i} {{\n\t"spawnclass" "idEntity"\n}}\n'.encode("utf-8")
        for i in range(6)
    )
    write_pk4(
        base_dir / "baseoq4" / "zz_s10_shift.pk4",
        {"def/aaa_s10_openq4_shift.def": shift_defs},
    )

    llab_def_text = _llab_decl_entries()["def/zz_llab.def"].decode("utf-8")
    retail_entity_defs = re.findall(r"^\s*entityDef\s+(\S+)\s*\{", llab_def_text, re.M)
    retail_entity_defs.append("q4max_duel240_marker")
    player_retail_idx = retail_entity_defs.index("player_marine_mp")
    proj_retail_idx = retail_entity_defs.index("projectile_blaster")
    entity_def_bits = len(retail_entity_defs).bit_length() + 1

    srv = MockServer285(
        fs_game="q4max",
        pure=True,
        si_fps=240,
        si_map="mp/liquid_lab",
        si_gameType="Duel",
        si_mode="DUEL240",
        si_name="Mock Q4Max Duel240",
        gamename="Q4MAX 0.82",
        q4max_mode=True,
        expected_decl_checksum=expected_decl,
        pure_paks=[(c_media, "q4max/zz-q4max-media-082.pk4"), (c01, "q4base/pak001.pk4")],
        game_paks_by_os={0: [gp_q4max]},
        realtime_clock=True,
        snapshot_interval_ms=150.0,
        player_def_index=player_retail_idx,
        include_remote_player=True,
        projectile_def_index=proj_retail_idx,
        effect_def_index=0,
        entity_def_bits=entity_def_bits,
        player_origin=(0.0, 0.0, 64.0),
        allow_cheats=True,
    )
    srv_t = start_mock_285_thread(srv)
    cap_path = tmp / "s10-q4max-duel240.q4pcap"
    proxy = Q4ProtoUDPProxy("127.0.0.1", 0, "127.0.0.1", srv.address[1], capture_path=cap_path, sanitize=True)
    prx_t = start_proxy_thread(proxy)

    try:
        save_dir = tmp / "s10-save"
        write_cfg(
            save_dir,
            "s10_q4max.cfg",
            [
                "openq4_tickInfo",
                f"connect 127.0.0.1:{proxy.listen_addr[1]}",
                "waitMsec 1500",
                "waitMsec 2000",
                "waitMsec 2000",
                "waitMsec 1000",
                "openq4_tickInfo",
                "waitMsec 500",
                'in_movementProbe "_forward _moveUp"',
                "g_presentationClockCapture 16",
                "waitMsec 600",
                "in_presentationViewProbeAttack 1",
                "waitMsec 600",
                "in_presentationViewProbeAttack 0",
                'in_movementProbe ""',
                'say "gg q4max duel240"',
                "kill",
                "waitMsec 800",
                "fs_game",
                "ui_retainedStatus",
                "disconnect",
                "wait 10",
                "fs_game",
                "ui_retainedStatus",
                "openq4_tickInfo",
                "quit",
            ],
        )
        cmd = build_client_cmd(
            client_bin,
            base_dir,
            save_dir,
            "s10_q4max.cfg",
            {
                "net_master0": "127.0.0.1:1",
                "net_retailMaster": "",
                "net_allowCheats": "1",
                "sv_cheats": "1",
                "ui_autoJoin": "1",
                "net_retailDemoDebug": "2",
                "developer": "1",
                "com_nextGameModule": "game_mp",
                "com_maxfps": "250",
                "com_hiddenWindowCap": "0",
                "r_swapInterval": "0",
            },
        )
        rc, log = run_client_until(
            cmd,
            build_dir,
            make_client_env(deps_dir),
            tmp / "s10.log",
            lambda _t: False,
            timeout_secs=45.0,
            expect_self_exit=True,
            slots=TICK_SENSITIVE_SLOTS,
        )
        assert rc == 0, f"scenario 10 exited {rc}:\n{log[-3000:]}"
    finally:
        proxy.stop()
        prx_t.join(timeout=2.0)
        proxy.close()
        srv.stop()
        srv_t.join(timeout=2.0)
        srv.close()

    for bad in (
        "malformed snapshot",
        "couldn't apply snapshot",
        "write/read mismatch",
        "Invalid entity header",
        "Ignoring malformed Duel state",
        "Ignoring malformed Q4Max Duel state",
        "truncated Q4Max remote player state",
        "unreliable-message tag mismatch",
        "ERROR:",
    ):
        assert bad not in log, f"scenario 10 logged {bad!r}:\n{log[-3000:]}"

    assert "entered retail 2.85 game" in log, f"missing ENTERGAME in scenario 10:\n{log[-2000:]}"
    assert "gg q4max duel240" in log, f"missing echoed Q4Max chat in scenario 10:\n{log[-2000:]}"
    assert "requires pure restart" in log, f"expected PURE_RESTART to exclude pak025.pk4:\n{log[-2000:]}"
    assert "Restoring fs_game from 'q4max' to 'baseoq4' after retail 2.85 disconnect" in log, (
        f"expected fs_game restore after q4max disconnect in scenario 10:\n{log[-2000:]}"
    )
    assert '"fs_game" is:"q4max"' in log, f"expected fs_game=q4max while connected in scenario 10:\n{log[-2000:]}"
    assert '"fs_game" is:"baseoq4"' in log, f"expected fs_game=baseoq4 after disconnect in scenario 10:\n{log[-2000:]}"
    assert "cg_q4max_default_hijack" not in log, f"Q4Max default.cfg must not execute:\n{log[-2000:]}"
    retained_lines = re.findall(r"OPENQ4_RETAINED [^\n]+", log)
    assert len(retained_lines) >= 2, f"missing OPENQ4_RETAINED status lines in scenario 10:\n{log[-2000:]}"
    assert all("stock=-" in line for line in retained_lines), f"RetainedUI fell back to stock in scenario 10: {retained_lines}"
    assert "home=guis/menu/title.rui" in retained_lines[-1], f"expected title.rui after disconnect: {retained_lines[-1]}"
    for expected_q4max_log in (
        "Ignoring Q4Max reliable game message 42",
        "Q4Max reliable frame sync 100",
        "Ignoring Q4Max reliable game message 55",
        "Ignoring Q4Max unreliable message 9",
        "oq4_announce_general_fight",
    ):
        assert expected_q4max_log in log, f"scenario 10 missing expected Q4Max handler output {expected_q4max_log!r}"

    sample_re = re.compile(
        r"presentationClockSample\s+rt=(-?\d+)\s+t=(-?\d+)\s+f=([0-9.eE+-]+)\s+"
        r"hrt=([0-9.eE+-]+)\s+step=(\d+)\s+hz=(\d+).*?drawZ=([0-9.eE+-]+)"
    )
    samples = sample_re.findall(log)
    assert len(samples) >= 16, f"missing 250Hz Q4Max prediction samples:\n{log[-2000:]}"
    assert {int(s[4]) for s in samples} == {4}, f"expected 4ms step in Q4Max 250Hz prediction samples: {samples[:5]}"
    assert {int(s[5]) for s in samples} == {250}, f"expected 250Hz in Q4Max prediction samples: {samples[:5]}"
    draw_zs = [float(s[6]) for s in samples]
    assert max(draw_zs) - min(draw_zs) > 0.01, f"predicted Q4Max drawZ did not move: {draw_zs[:5]}"
    assert max(draw_zs) - min(draw_zs) < 500.0, f"unbounded Q4Max drawZ prediction: {draw_zs[:5]}"

    ticks = re.findall(r"tickInfo:\s*hz=(\d+)\s+msec=(\d+)\s+delta=(\d+)\s+exact60=(\d+)\s+si_fps=(\d+)", log)
    assert len(ticks) >= 3, f"missing tickInfo lines in scenario 10: {ticks}"
    assert ticks[0] == ("60", "16", "16", "1", "60"), ticks
    assert ticks[1] == ("250", "4", "4", "0", "240"), ticks
    assert ticks[-1] == ("60", "16", "16", "1", "60"), ticks

    summary = summarize_q4pcap(cap_path)
    assert summary["errors"] == 0, f"scenario 10 proxy errors: {summary}"
    for key in (
        "s2c:ENTERGAME",
        "s2c:APPLYSNAPSHOT",
        "s2c:GAME",
        "c2s:CLIENTINFO",
        "c2s:GAME",
        "c2s:DISCONNECT",
    ):
        assert summary["reliables"].get(key, 0) >= 1, f"missing reliable {key} in scenario 10: {summary}"
    assert summary["unreliables"].get("s2c:SNAPSHOT", 0) >= 6, summary
    assert summary["unreliables"].get("c2s:USERCMD", 0) >= 40, summary

    recs = read_q4pcap(cap_path)
    pure_clients = [r for r in recs if r.get("direction") == "c2s" and r.get("command", "").lower() == "pureclient"]
    assert len(pure_clients) >= 1, "missing pureClient in scenario 10"
    sent_paks = [to_i32(p["checksum"]) for p in pure_clients[-1]["paks"]]
    assert sent_paks == [to_i32(c_media), to_i32(c01)], f"scenario 10 pureClient paks mismatch: {sent_paks}"
    assert to_i32(pure_clients[-1]["game_pak"]) == to_i32(gp_q4max), (
        f"scenario 10 OS-0 q4max game pak mismatch: got {pure_clients[-1]['game_pak']} expected {gp_q4max}"
    )

    all_sessions = list(srv.completed_sessions) + list(srv.sessions.values())
    assert len(all_sessions) >= 1, "no completed Q4Max session"
    sess = all_sessions[0]
    assert sess.death_sent and sess.respawn_sent, "Q4Max DEATH + dead/respawn snapshot cycle did not complete"
    assert sess.received_move_usercmds >= 1, "expected Q4Max movement usercmds"
    assert sess.received_fire_usercmds >= 1, "expected Q4Max weapon-fire usercmds"
    for r in sess.received_game_reliables:
        assert int(r["game_reliable_id"]) <= 38, f"openQ4-only reliable leaked in Q4Max mode: {r}"

    print(
        f"[e2e_client_285] PASS scenario 10: Q4Max 0.82 Duel240 250Hz live session "
        f"(pure=1 q4max OS-0=0x{gp_q4max & 0xFFFFFFFF:08x}, 250Hz/4ms pred dz={max(draw_zs) - min(draw_zs):.2f}, "
        f"tagless local+remote+proj+unrel(2/5/6/9)+rel(21/42/47/55)+death_respawn+disconnect, 0 proxy errors)"
    )


def scenario_11_q4max_retained_ui_and_pure_popups(
    client_bin: Path, build_dir: Path, deps_dir: Path, _fixture_dir: Path, tmp: Path
) -> None:
    base_dir = tmp / "s11-q4max-ui"
    s11_entries = _llab_decl_entries()
    s11_entries["def/zz_llab.def"] = s11_entries["def/zz_llab.def"].replace(
        b'entityDef player_marine_mp {\n',
        b'entityDef player_marine_mp {\n\t"mtr_crosshair0"\t"_white"\n',
    )
    c01 = write_pk4(base_dir / "q4base" / "pak001.pk4", s11_entries)
    q4max_media_def = 'entityDef q4max_ui_marker {\n\t"spawnclass" "idEntity"\n}\n'.encode("utf-8")
    toxic_mainmenu = (
        b'windowDef Desktop {\n\trect 0,0,640,480\n\twindowDef LegacyQ4MaxMenu {\n'
        b'\t\trect 0,0,640,480\n\t\ttext "$gui::cg_q4max_legacy_hijack"\n\t}\n}\n'
    )
    toxic_mpmain = (
        b'windowDef Desktop {\n\trect 0,0,640,480\n\twindowDef LegacyQ4MaxMpMenu {\n'
        b'\t\trect 0,0,640,480\n\t\ttext "$gui::cg_q4max_legacy_mpmain"\n\t}\n}\n'
    )
    c_media = write_pk4(
        base_dir / "q4max" / "zz-q4max-media-082.pk4",
        {
            "def/zz_q4max_s11.def": q4max_media_def,
            "default.cfg": b'set cg_q4max_default_hijack "1"\n',
            "guis/mainmenu.gui": toxic_mainmenu,
            "guis/mpmain.gui": toxic_mpmain,
            "guis/summary.gui": toxic_mpmain,
            "guis/mphud.gui": toxic_mpmain,
        },
    )
    gp_q4max = write_pk4(
        base_dir / "q4max" / "zz-q4max-game-082.pk4",
        {
            "binary.conf": b"0\n",
            "gamex86.dll": b"SYNTHETIC_WIN32_Q4MAX_082_GAME_PAYLOAD_S11",
        },
    )

    expected_decl, decl_count = probe_retail_decl_checksum(
        client_bin, build_dir, deps_dir, base_dir, tmp, "s11-q4max-decl", fs_game="q4max"
    )
    assert decl_count > 0

    llab_def_text = _llab_decl_entries()["def/zz_llab.def"].decode("utf-8")
    retail_entity_defs = re.findall(r"^\s*entityDef\s+(\S+)\s*\{", llab_def_text, re.M)
    retail_entity_defs.append("q4max_ui_marker")
    player_retail_idx = retail_entity_defs.index("player_marine_mp")
    entity_def_bits = len(retail_entity_defs).bit_length() + 1

    srv_welcome = MockServer285(
        fs_game="q4max",
        pure=True,
        si_fps=240,
        si_map="mp/liquid_lab",
        si_gameType="Duel",
        si_mode="DUEL240",
        si_name="Mock Q4Max Welcome UI",
        gamename="Q4MAX 0.82",
        q4max_mode=True,
        expected_decl_checksum=expected_decl,
        pure_paks=[(c_media, "q4max/zz-q4max-media-082.pk4"), (c01, "q4base/pak001.pk4")],
        game_paks_by_os={0: [gp_q4max]},
        realtime_clock=True,
        snapshot_interval_ms=150.0,
        player_def_index=player_retail_idx,
        entity_def_bits=entity_def_bits,
        player_origin=(0.0, 0.0, 64.0),
        allow_cheats=True,
    )
    t_welcome = start_mock_285_thread(srv_welcome)
    try:
        save_welcome = tmp / "s11-welcome-save"
        write_cfg(
            save_welcome,
            "s11_welcome.cfg",
            [
                f"connect 127.0.0.1:{srv_welcome.address[1]}",
                "waitMsec 2000",
                "waitMsec 2000",
                "waitMsec 1000",
                "openq4_matchControl open",
                "waitMsec 400",
                "fs_game",
                "ui_retainedStatus",
                "openq4_retainedGui report",
                "disconnect",
                "wait 10",
                "fs_game",
                "ui_retainedStatus",
                "openq4_retainedGui report",
                "quit",
            ],
        )
        cmd_welcome = build_client_cmd(
            client_bin,
            base_dir,
            save_welcome,
            "s11_welcome.cfg",
            {
                "net_master0": "127.0.0.1:1",
                "net_retailMaster": "",
                "ui_autoJoin": "0",
                "ui_retained": "1",
                "com_nextGameModule": "game_mp",
            },
        )
        rc_w, log_w = run_client_until(
            cmd_welcome,
            build_dir,
            make_client_env(deps_dir),
            tmp / "s11-welcome.log",
            lambda _t: False,
            timeout_secs=35.0,
            expect_self_exit=True,
        )
        assert rc_w == 0, f"s11-welcome exited {rc_w}:\n{log_w[-3000:]}"
        assert "entered retail 2.85 game" in log_w, f"s11-welcome did not enter game:\n{log_w[-2000:]}"
        assert "the mod supplies its own 'guis/mpmain.gui'" not in log_w, (
            f"q4max mpmain.gui hijacked RetainedUI:\n{log_w[-2000:]}"
        )
        assert "the main menu has no '" not in log_w, (
            f"q4max mainmenu.gui hijacked RetainedUI home:\n{log_w[-2000:]}"
        )
        assert "cg_q4max_default_hijack" not in log_w, f"q4max default.cfg executed:\n{log_w[-2000:]}"
        w_lines = re.findall(r"OPENQ4_RETAINED [^\n]+", log_w)
        assert len(w_lines) >= 2, f"missing OPENQ4_RETAINED lines in s11-welcome:\n{log_w[-2000:]}"
        assert ("mp=welcome" in w_lines[0] or "mp=escape" in w_lines[0]) and "stock=-" in w_lines[0], (
            f"expected RetainedUI mp=welcome/escape and stock=- while on q4max server, got: {w_lines[0]}"
        )
        assert (
            "RETAINED_GUI path=guis/menu/mp_welcome.rui" in log_w
            or "RETAINED_GUI path=guis/menu/mp_escape.rui" in log_w
        ), f"expected RetainedUI mp card active in s11-welcome:\n{log_w[-2000:]}"
        assert "RETAINED_GUI path=guis/menu/title.rui" in log_w, (
            f"expected RetainedUI title.rui active after disconnect:\n{log_w[-2000:]}"
        )
        assert '"fs_game" is:"q4max"' in log_w, f"expected fs_game=q4max while connected:\n{log_w[-2000:]}"
        assert "Restoring fs_game from 'q4max' to 'baseoq4' after retail 2.85 disconnect" in log_w, (
            f"missing fs_game restore after q4max disconnect:\n{log_w[-2000:]}"
        )
        assert '"fs_game" is:"baseoq4"' in log_w, f"expected fs_game=baseoq4 after disconnect:\n{log_w[-2000:]}"
        assert "home=guis/menu/title.rui" in w_lines[-1] and "stock=-" in w_lines[-1], (
            f"expected RetainedUI title.rui and stock=- after disconnect, got: {w_lines[-1]}"
        )
    finally:
        srv_welcome.stop()
        t_welcome.join(timeout=2.0)
        srv_welcome.close()

    srv_missing = MockServer285(
        fs_game="q4max",
        pure=True,
        expected_decl_checksum=expected_decl,
        pure_paks=[
            (c_media, "q4max/zz-q4max-media-082.pk4"),
            (c01, "q4base/pak001.pk4"),
            (0x0BAD0001, "q4base/map_missing1.pk4"),
            (0x0BAD0002, "q4base/map_missing2.pk4"),
            (0x0BAD0003, "q4base/map_missing3.pk4"),
            (0x0BAD0004, "q4base/map_missing4.pk4"),
            (0x0BAD0005, "q4base/map_missing5.pk4"),
        ],
        game_paks_by_os={0: [gp_q4max]},
    )
    t_missing = start_mock_285_thread(srv_missing)
    try:
        save_m = tmp / "s11-missing-save"
        write_cfg(
            save_m,
            "s11_missing.cfg",
            [
                f"connect 127.0.0.1:{srv_missing.address[1]}",
                "waitMsec 2000",
                "waitMsec 2000",
                "waitMsec 1000",
                "wait 10",
                "fs_game",
                "openq4_retainedGui report",
                "quit",
            ],
        )
        cmd_m = build_client_cmd(
            client_bin,
            base_dir,
            save_m,
            "s11_missing.cfg",
            {
                "net_master0": "127.0.0.1:1",
                "net_retailMaster": "",
                "ui_retained": "1",
                "com_nextGameModule": "game_mp",
            },
        )
        rc_m, log_m = run_client_until(
            cmd_m,
            build_dir,
            make_client_env(deps_dir),
            tmp / "s11-missing.log",
            lambda _t: False,
            timeout_secs=30.0,
            expect_self_exit=True,
        )
        assert rc_m == 0, f"s11-missing exited {rc_m}:\n{log_m[-2000:]}"
        assert "MessageBox: Missing Required Files - " in log_m, f"expected PURE_MISSING MessageBox:\n{log_m[-2000:]}"
        assert "requires 5 missing paks:" in log_m and "(+1 more)" in log_m, (
            f"expected 5-pak summary with (+1 more):\n{log_m[-2000:]}"
        )
        assert "guis/menu/msgbox.rui" in log_m, f"expected RetainedUI msgbox.rui active:\n{log_m[-2000:]}"
        assert '"fs_game" is:"baseoq4"' in log_m, f"expected fs_game restored to baseoq4 after PURE_MISSING:\n{log_m[-2000:]}"
    finally:
        srv_missing.stop()
        t_missing.join(timeout=2.0)
        srv_missing.close()

    srv_nodll = MockServer285(
        fs_game="q4max",
        pure=True,
        expected_decl_checksum=expected_decl,
        pure_paks=[(c_media, "q4max/zz-q4max-media-082.pk4"), (c01, "q4base/pak001.pk4")],
        game_paks_by_os={0: [0x2468ACE0]},
    )
    t_nodll = start_mock_285_thread(srv_nodll)
    try:
        save_n = tmp / "s11-nodll-save"
        write_cfg(
            save_n,
            "s11_nodll.cfg",
            [
                f"connect 127.0.0.1:{srv_nodll.address[1]}",
                "waitMsec 2000",
                "waitMsec 2000",
                "waitMsec 1000",
                "wait 10",
                "fs_game",
                "openq4_retainedGui report",
                "quit",
            ],
        )
        cmd_n = build_client_cmd(
            client_bin,
            base_dir,
            save_n,
            "s11_nodll.cfg",
            {
                "net_master0": "127.0.0.1:1",
                "net_retailMaster": "",
                "ui_retained": "1",
                "com_nextGameModule": "game_mp",
            },
        )
        rc_n, log_n = run_client_until(
            cmd_n,
            build_dir,
            make_client_env(deps_dir),
            tmp / "s11-nodll.log",
            lambda _t: False,
            timeout_secs=30.0,
            expect_self_exit=True,
        )
        assert rc_n == 0, f"s11-nodll exited {rc_n}:\n{log_n[-2000:]}"
        assert "MessageBox: Missing Mod Game Pak - " in log_n, f"expected PURE_NODLL MessageBox:\n{log_n[-2000:]}"
        assert "0x2468ace0" in log_n and "mod 'q4max'" in log_n, (
            f"expected PURE_NODLL popup naming checksum and mod 'q4max':\n{log_n[-2000:]}"
        )
        assert "guis/menu/msgbox.rui" in log_n, f"expected RetainedUI msgbox.rui active:\n{log_n[-2000:]}"
        assert '"fs_game" is:"baseoq4"' in log_n, f"expected fs_game restored to baseoq4 after PURE_NODLL:\n{log_n[-2000:]}"
    finally:
        srv_nodll.stop()
        t_nodll.join(timeout=2.0)
        srv_nodll.close()

    print(
        "[e2e_client_285] PASS scenario 11: Q4Max RetainedUI immunity (mp_welcome.rui/title.rui, stock=-), "
        "fs_game=baseoq4 restore on disconnect, PURE_MISSING/PURE_NODLL msgbox.rui popups"
    )


class FastHTTPServer(ThreadingHTTPServer):
    def server_bind(self) -> None:
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address


def _start_loopback_http_server(
    routes: dict[str, tuple[int, bytes, dict[str, str]]],
) -> tuple[ThreadingHTTPServer, threading.Thread, list[str], str]:
    hits: list[str] = []

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self) -> None:
            hits.append(self.path)
            spec = routes.get(self.path)
            if spec is None:
                self.send_response(404)
                self.end_headers()
                return
            status, body, headers = spec
            self.send_response(status)
            for k, v in headers.items():
                self.send_header(k, v)
            if "Content-Length" not in headers:
                self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            if body:
                self.wfile.write(body)

        def log_message(self, _fmt: str, *_args: Any) -> None:
            return

    httpd = FastHTTPServer(("127.0.0.1", 0), Handler)
    port = httpd.server_address[1]
    t = threading.Thread(target=httpd.serve_forever, kwargs={"poll_interval": 0.05}, daemon=True)
    t.start()
    return httpd, t, hits, f"http://127.0.0.1:{port}"


def run_http_case(
    case: Callable[[list[str], str], None], routes: dict[str, tuple[int, bytes, dict[str, str]]]
) -> None:
    httpd, thread, http_hits, base_url = _start_loopback_http_server(routes)
    try:
        case(http_hits, base_url)
    finally:
        httpd.shutdown()
        thread.join(timeout=2.0)
        httpd.server_close()


def scenario_12_retail285_auto_download(
    client_bin: Path, build_dir: Path, deps_dir: Path, _fixture_dir: Path, tmp: Path
) -> None:
    base_dir = tmp / "s12-autodl-base"
    s12_entries = _llab_decl_entries()
    c01 = write_pk4(base_dir / "q4base" / "pak001.pk4", s12_entries)
    gp_q4max = write_pk4(
        base_dir / "q4max" / "zz-q4max-game-082.pk4",
        {
            "binary.conf": b"0\n",
            "gamex86.dll": b"SYNTHETIC_WIN32_Q4MAX_082_GAME_PAYLOAD_S12",
        },
    )

    staging_dir = tmp / "s12-http-paks"
    dl_relpaths = [
        "q4max/zz-q4max-media-082.pk4",
        "q4base/map_autodl_1.pk4",
        "q4base/map_autodl_2.pk4",
        "q4base/map_autodl_3.pk4",
        "q4base/map_autodl_4.pk4",
        "q4base/map_autodl_5.pk4",
    ]
    pak_checksums: dict[str, int] = {}
    pak_bytes: dict[str, bytes] = {}
    for idx, rel in enumerate(dl_relpaths):
        p = staging_dir / rel
        ck = write_pk4(p, {f"autodl_marker_{idx}.txt": f"S12_AUTODL_PAK_{idx}_PAYLOAD".encode("utf-8")})
        pak_checksums[rel] = ck
        pak_bytes[rel] = p.read_bytes()

    bad_pak_path = staging_dir / "q4base" / "map_bad_hash.pk4"
    bad_pak_ck = write_pk4(bad_pak_path, {"bad_marker.txt": b"VALID_ZIP_WRONG_CONTENT_PAYLOAD_001"})
    bad_pak_expected_ck = to_i32(bad_pak_ck ^ 0x12345678)
    bad_pak_data = bad_pak_path.read_bytes()

    expected_decl, decl_count = probe_retail_decl_checksum(
        client_bin, build_dir, deps_dir, base_dir, tmp, "s12-decl", fs_game="q4max"
    )
    assert decl_count > 0

    llab_def_text = s12_entries["def/zz_llab.def"].decode("utf-8")
    retail_entity_defs = re.findall(r"^\s*entityDef\s+(\S+)\s*\{", llab_def_text, re.M)
    player_retail_idx = retail_entity_defs.index("player_marine_mp")
    entity_def_bits = len(retail_entity_defs).bit_length() + 1

    routes: dict[str, tuple[int, bytes, dict[str, str]]] = {}
    for rel in dl_relpaths:
        routes["/" + rel] = (200, pak_bytes[rel], {"Content-Type": "application/octet-stream"})
    routes["/q4base/map_bad_hash.pk4"] = (200, bad_pak_data, {"Content-Type": "application/octet-stream"})
    routes["/q4base/map_redir.pk4"] = (302, b"", {"Location": "/q4base/map_autodl_1.pk4"})

    redir_ck = pak_checksums[dl_relpaths[1]]
    base_collide = tmp / "s12-collide-base"
    c01_col = write_pk4(base_collide / "q4base" / "pak001.pk4", s12_entries)
    assert c01_col == c01
    gp_col = write_pk4(
        base_collide / "q4max" / "zz-q4max-game-082.pk4",
        {
            "binary.conf": b"0\n",
            "gamex86.dll": b"SYNTHETIC_WIN32_Q4MAX_082_GAME_PAYLOAD_S12",
        },
    )
    assert gp_col == gp_q4max
    depot_xtrafe_path = base_collide / "q4base" / "xtrafe.pk4"
    ck_depot_xtrafe = write_pk4(
        depot_xtrafe_path,
        {"xtrafe_depot_only.txt": b"ORIGINAL_DEPOT_XTRAFE_BYTES_UNTOUCHED"},
    )
    depot_xtrafe_orig = depot_xtrafe_path.read_bytes()

    srv_xtrafe_path = staging_dir / "q4base" / "xtrafe.pk4"
    ck_srv_xtrafe = write_pk4(
        srv_xtrafe_path,
        {"xtrafe_server_only.txt": b"SERVER_VARIANT_XTRAFE_DLCACHE_PAYLOAD"},
    )
    assert ck_srv_xtrafe != ck_depot_xtrafe
    srv_xtrafe_bytes = srv_xtrafe_path.read_bytes()
    routes["/q4base/xtrafe.pk4"] = (
        200,
        srv_xtrafe_bytes,
        {"Content-Type": "application/octet-stream"},
    )
    dlcache_expected_name = f"xtrafe_{ck_srv_xtrafe & 0xffffffff:08x}.pk4"

    def make_collide_server(base_url: str) -> MockServer285:
        return MockServer285(
            fs_game="q4max",
            pure=True,
            si_fps=240,
            si_map="mp/liquid_lab",
            si_gameType="Duel",
            si_mode="DUEL240",
            si_name="Mock Q4Max Colliding Xtrafe",
            gamename="Q4MAX 0.82",
            q4max_mode=True,
            expected_decl_checksum=expected_decl,
            pure_paks=[(c01, "q4base/pak001.pk4"), (ck_srv_xtrafe, "q4base/xtrafe.pk4")],
            game_paks_by_os={0: [gp_q4max]},
            realtime_clock=True,
            snapshot_interval_ms=150.0,
            player_def_index=player_retail_idx,
            entity_def_bits=entity_def_bits,
            player_origin=(0.0, 0.0, 64.0),
            download_mode="list",
            download_table={
                ck_srv_xtrafe: (
                    "q4base/xtrafe.pk4",
                    f"{base_url}/q4base/xtrafe.pk4",
                    len(srv_xtrafe_bytes),
                )
            },
        )

    def case_ok(http_hits: list[str], base_url: str) -> None:
        pure_list_6 = [(pak_checksums[dl_relpaths[0]], dl_relpaths[0]), (c01, "q4base/pak001.pk4")] + [
            (pak_checksums[rel], rel) for rel in dl_relpaths[1:]
        ]
        dl_table_6 = {
            pak_checksums[rel]: (rel, f"{base_url}/{rel}", len(pak_bytes[rel]))
            for rel in dl_relpaths
        }
        srv_ok = MockServer285(
            fs_game="q4max",
            pure=True,
            si_fps=240,
            si_map="mp/liquid_lab",
            si_gameType="Duel",
            si_mode="DUEL240",
            si_name="Mock Q4Max AutoDL 6-Pak",
            gamename="Q4MAX 0.82",
            q4max_mode=True,
            expected_decl_checksum=expected_decl,
            pure_paks=pure_list_6,
            game_paks_by_os={0: [gp_q4max]},
            realtime_clock=True,
            snapshot_interval_ms=150.0,
            player_def_index=player_retail_idx,
            entity_def_bits=entity_def_bits,
            player_origin=(0.0, 0.0, 64.0),
            download_mode="list",
            download_table=dl_table_6,
        )
        t_ok = start_mock_285_thread(srv_ok)
        cap_ok = tmp / "s12-ok.q4pcap"
        proxy_ok = Q4ProtoUDPProxy("127.0.0.1", 0, "127.0.0.1", srv_ok.address[1], cap_ok, sanitize=True)
        t_proxy_ok = threading.Thread(target=proxy_ok.serve, daemon=True)
        t_proxy_ok.start()
        try:
            http_hits.clear()
            save_ok = tmp / "s12-ok-save"
            write_cfg(
                save_ok,
                "s12_ok.cfg",
                [
                    f"connect 127.0.0.1:{proxy_ok.listen_addr[1]}",
                    "waitMsec 2000",
                    "waitMsec 2000",
                    "waitMsec 2000",
                    "waitMsec 2000",
                    "disconnect",
                    "wait 10",
                    "quit",
                ],
                subdirs=("baseoq4",),
            )
            stale_dir = save_ok / "q4mp"
            stale_dir.mkdir(parents=True, exist_ok=True)
            stale_tmp = stale_dir / ".q4dl-deadbeef01234567.tmp"
            stale_tmp.write_bytes(b"stale-partial-download")
            keep_file = stale_dir / "keep_me.txt"
            keep_file.write_text("keep", encoding="utf-8")
            assert not (save_ok / "q4base").exists() and not (save_ok / "q4max").exists(), (
                "fresh save dir must not pre-create q4base/ or q4max/"
            )
            cmd_ok = build_client_cmd(
                client_bin,
                base_dir,
                save_ok,
                "s12_ok.cfg",
                {
                    "net_master0": "127.0.0.1:1",
                    "net_retailMaster": "",
                    "net_clientDownload": "2",
                    "ui_autoJoin": "0",
                    "ui_retained": "1",
                    "com_nextGameModule": "game_mp",
                    "r_fullscreen": "1",
                    "r_mode": "-2",
                },
            )
            rc_ok, log_ok = run_client_until(
                cmd_ok,
                build_dir,
                make_client_env(deps_dir),
                tmp / "s12-ok.log",
                lambda _t: False,
                timeout_secs=45.0,
                expect_self_exit=True,
            )
            assert rc_ok == 0, f"s12-ok exited {rc_ok}:\n{log_ok[-3000:]}"
            assert "Swept 1 stale staged download temp file" in log_ok, (
                f"expected startup stale .q4dl-*.tmp sweep:\n{log_ok[:2000]}"
            )
            assert not stale_tmp.exists(), f"stale temp file was not swept: {stale_tmp}"
            assert keep_file.is_file(), f"non-tmp file was unexpectedly removed: {keep_file}"
            assert "retail 2.85 auto-download complete (6 paks); triggering PURE_RESTART" in log_ok, (
                f"expected PURE_RESTART after 6-pak auto-download:\n{log_ok[-3000:]}"
            )
            assert "entered retail 2.85 game" in log_ok, f"s12-ok did not reach ENTERGAME:\n{log_ok[-3000:]}"
            ok_reloads = log_ok.count("============= ReloadEngine start =============")
            ok_reused = log_ok.count("SDL3: reusing preserved Metal window")
            ok_fs_skipped = log_ok.count("SDL3: preserving active fullscreen window without transition")
            assert ok_reloads == 3, f"expected 3 ReloadEngine cycles (mod switch, PURE_RESTART, disconnect restore), got {ok_reloads}"
            assert ok_reused == ok_reloads, (
                f"expected every ReloadEngine to preserve Metal window ({ok_reused}/{ok_reloads}):\n{log_ok[-3000:]}"
            )
            assert ok_fs_skipped == ok_reloads, (
                f"expected every ReloadEngine to skip fullscreen transition ({ok_fs_skipped}/{ok_reloads}):\n{log_ok[-3000:]}"
            )
            assert len(srv_ok.download_requests) == 2, (
                f"expected 2 batched downloadRequests (4+2), got {len(srv_ok.download_requests)}: {srv_ok.download_requests}"
            )
            assert [len(r["paks"]) for r in srv_ok.download_requests] == [4, 2], (
                f"expected [4, 2] batch sizes, got {[len(r['paks']) for r in srv_ok.download_requests]}"
            )
            assert all(r["game_pak"] == 0 for r in srv_ok.download_requests), (
                f"client must never request game pak slot: {srv_ok.download_requests}"
            )
            assert srv_ok.download_requests[0]["dl_request"] != srv_ok.download_requests[1]["dl_request"], (
                "each batch must use a fresh dlRequest id"
            )
            assert sorted(http_hits) == sorted("/" + r for r in dl_relpaths), (
                f"unexpected HTTP hits: {http_hits}"
            )
            for rel in dl_relpaths:
                dest = save_ok / rel
                assert dest.is_file(), f"missing downloaded pak {dest}"
                assert pk4_checksum(dest) == pak_checksums[rel], f"checksum mismatch on disk for {dest}"
            leftover_tmps = list(save_ok.rglob("*.tmp"))
            assert not leftover_tmps, f"leftover temp files after success: {leftover_tmps}"
            summary_ok = summarize_q4pcap(cap_ok)
            assert summary_ok["errors"] == 0, f"proxy decode errors in s12-ok: {summary_ok}"
        finally:
            proxy_ok.stop()
            t_proxy_ok.join(timeout=2.0)
            proxy_ok.close()
            srv_ok.stop()
            t_ok.join(timeout=2.0)
            srv_ok.close()

    def case_truncated(http_hits: list[str], base_url: str) -> None:
        trunc_rels = dl_relpaths[1:5]
        pure_list_trunc = [(c01, "q4base/pak001.pk4")] + [(pak_checksums[rel], rel) for rel in trunc_rels]
        dl_table_trunc = {
            pak_checksums[rel]: (rel, f"{base_url}/{rel}", len(pak_bytes[rel]))
            for rel in trunc_rels
        }
        one_url_len = len(f"{base_url}/{trunc_rels[0]}") + 1
        srv_trunc = MockServer285(
            fs_game="q4max",
            pure=True,
            si_fps=240,
            si_map="mp/liquid_lab",
            si_gameType="Duel",
            si_mode="DUEL240",
            si_name="Mock Q4Max Truncated DL",
            gamename="Q4MAX 0.82",
            q4max_mode=True,
            expected_decl_checksum=expected_decl,
            pure_paks=pure_list_trunc,
            game_paks_by_os={0: [gp_q4max]},
            realtime_clock=True,
            snapshot_interval_ms=150.0,
            player_def_index=player_retail_idx,
            entity_def_bits=entity_def_bits,
            player_origin=(0.0, 0.0, 64.0),
            download_mode="list",
            download_table=dl_table_trunc,
            download_max_url_bytes=one_url_len + 12,
        )
        t_trunc = start_mock_285_thread(srv_trunc)
        try:
            http_hits.clear()
            save_trunc = tmp / "s12-trunc-save"
            write_cfg(
                save_trunc,
                "s12_trunc.cfg",
                [
                    f"connect 127.0.0.1:{srv_trunc.address[1]}",
                    "waitMsec 2000",
                    "waitMsec 2000",
                    "waitMsec 2000",
                    "waitMsec 2000",
                    "disconnect",
                    "wait 10",
                    "quit",
                ],
            )
            cmd_trunc = build_client_cmd(
                client_bin,
                base_dir,
                save_trunc,
                "s12_trunc.cfg",
                {
                    "net_master0": "127.0.0.1:1",
                    "net_retailMaster": "",
                    "net_clientDownload": "2",
                    "ui_autoJoin": "0",
                    "ui_retained": "1",
                    "com_nextGameModule": "game_mp",
                },
            )
            rc_t, log_t = run_client_until(
                cmd_trunc,
                build_dir,
                make_client_env(deps_dir),
                tmp / "s12-trunc.log",
                lambda _t: False,
                timeout_secs=45.0,
                expect_self_exit=True,
            )
            assert rc_t == 0, f"s12-trunc exited {rc_t}:\n{log_t[-3000:]}"
            assert "downloadInfo truncated" in log_t, f"expected truncation recovery log:\n{log_t[-3000:]}"
            assert "entered retail 2.85 game" in log_t, f"s12-trunc did not reach ENTERGAME:\n{log_t[-3000:]}"
            assert len(srv_trunc.download_requests) >= 3, (
                f"expected adaptive batch retries on truncation, got {len(srv_trunc.download_requests)}"
            )
            assert sorted(http_hits) == sorted("/" + r for r in trunc_rels), (
                f"unexpected HTTP hits after truncation recovery: {http_hits}"
            )
        finally:
            srv_trunc.stop()
            t_trunc.join(timeout=2.0)
            srv_trunc.close()

    def case_bad_hash(http_hits: list[str], base_url: str) -> None:
        srv_badhash = MockServer285(
            fs_game="q4max",
            pure=True,
            expected_decl_checksum=expected_decl,
            pure_paks=[(c01, "q4base/pak001.pk4"), (bad_pak_expected_ck, "q4base/map_bad_hash.pk4")],
            game_paks_by_os={0: [gp_q4max]},
            download_mode="list",
            download_table={
                bad_pak_expected_ck: (
                    "q4base/map_bad_hash.pk4",
                    f"{base_url}/q4base/map_bad_hash.pk4",
                    len(bad_pak_data),
                )
            },
        )
        t_badhash = start_mock_285_thread(srv_badhash)
        try:
            save_bh = tmp / "s12-badhash-save"
            write_cfg(
                save_bh,
                "s12_badhash.cfg",
                [
                    f"connect 127.0.0.1:{srv_badhash.address[1]}",
                    "waitMsec 2000",
                    "waitMsec 2000",
                    "wait 10",
                    "fs_game",
                    "quit",
                ],
            )
            cmd_bh = build_client_cmd(
                client_bin,
                base_dir,
                save_bh,
                "s12_badhash.cfg",
                {
                    "net_master0": "127.0.0.1:1",
                    "net_retailMaster": "",
                    "net_clientDownload": "2",
                    "ui_retained": "1",
                    "com_nextGameModule": "game_mp",
                },
            )
            rc_bh, log_bh = run_client_until(
                cmd_bh,
                build_dir,
                make_client_env(deps_dir),
                tmp / "s12-badhash.log",
                lambda _t: False,
                timeout_secs=30.0,
                expect_self_exit=True,
            )
            assert rc_bh == 0, f"s12-badhash exited {rc_bh}:\n{log_bh[-2000:]}"
            assert "checksum mismatch" in log_bh, f"expected checksum mismatch:\n{log_bh[-2000:]}"
            assert "MessageBox: Download Failed - " in log_bh, f"expected Download Failed MessageBox:\n{log_bh[-2000:]}"
            assert not (save_bh / "q4base" / "map_bad_hash.pk4").exists(), "bad checksum pak must not be committed"
            assert not list(save_bh.rglob("*.tmp")), "temp file must be deleted on checksum mismatch"
            assert '"fs_game" is:"baseoq4"' in log_bh, f"fs_game must restore after bad checksum:\n{log_bh[-2000:]}"
        finally:
            srv_badhash.stop()
            t_badhash.join(timeout=2.0)
            srv_badhash.close()

    def case_traversal(http_hits: list[str], base_url: str) -> None:
        trav_ck = pak_checksums[dl_relpaths[1]]
        srv_trav = MockServer285(
            fs_game="q4max",
            pure=True,
            expected_decl_checksum=expected_decl,
            pure_paks=[(c01, "q4base/pak001.pk4"), (trav_ck, "q4base/map_autodl_1.pk4")],
            game_paks_by_os={0: [gp_q4max]},
            download_mode="list",
            download_table={
                trav_ck: ("../evil.pk4", f"{base_url}/q4base/map_autodl_1.pk4", len(pak_bytes[dl_relpaths[1]]))
            },
        )
        t_trav = start_mock_285_thread(srv_trav)
        try:
            http_hits.clear()
            save_tr = tmp / "s12-trav-save"
            write_cfg(
                save_tr,
                "s12_trav.cfg",
                [
                    f"connect 127.0.0.1:{srv_trav.address[1]}",
                    "waitMsec 2000",
                    "waitMsec 1000",
                    "wait 10",
                    "fs_game",
                    "quit",
                ],
            )
            cmd_tr = build_client_cmd(
                client_bin,
                base_dir,
                save_tr,
                "s12_trav.cfg",
                {
                    "net_master0": "127.0.0.1:1",
                    "net_retailMaster": "",
                    "net_clientDownload": "2",
                    "ui_retained": "1",
                    "com_nextGameModule": "game_mp",
                },
            )
            rc_tr, log_tr = run_client_until(
                cmd_tr,
                build_dir,
                make_client_env(deps_dir),
                tmp / "s12-trav.log",
                lambda _t: False,
                timeout_secs=30.0,
                expect_self_exit=True,
            )
            assert rc_tr == 0, f"s12-trav exited {rc_tr}:\n{log_tr[-2000:]}"
            assert "unsafe or mismatched download path '../evil.pk4'" in log_tr, (
                f"expected path-traversal rejection:\n{log_tr[-2000:]}"
            )
            assert "MessageBox: Download Failed - " in log_tr, f"expected Download Failed MessageBox:\n{log_tr[-2000:]}"
            assert len(http_hits) == 0, f"client must not issue HTTP GET on unsafe path: {http_hits}"
            assert not (save_tr.parent / "evil.pk4").exists(), "traversal target must never exist"
            assert '"fs_game" is:"baseoq4"' in log_tr, f"fs_game must restore after traversal rejection:\n{log_tr[-2000:]}"
        finally:
            srv_trav.stop()
            t_trav.join(timeout=2.0)
            srv_trav.close()

    def case_protected_baseoq4(http_hits: list[str], base_url: str) -> None:
        srv_prot = MockServer285(
            fs_game="q4max",
            pure=True,
            expected_decl_checksum=expected_decl,
            pure_paks=[(c01, "q4base/pak001.pk4"), (0x0BAD7777, "baseoq4/pak9.pk4")],
            game_paks_by_os={0: [gp_q4max]},
            download_mode="list",
            download_table={0x0BAD7777: ("baseoq4/pak9.pk4", f"{base_url}/q4base/map_autodl_1.pk4", 64)},
        )
        t_prot = start_mock_285_thread(srv_prot)
        try:
            save_pr = tmp / "s12-prot-save"
            write_cfg(
                save_pr,
                "s12_prot.cfg",
                [
                    f"connect 127.0.0.1:{srv_prot.address[1]}",
                    "waitMsec 2000",
                    "wait 10",
                    "quit",
                ],
            )
            cmd_pr = build_client_cmd(
                client_bin,
                base_dir,
                save_pr,
                "s12_prot.cfg",
                {
                    "net_master0": "127.0.0.1:1",
                    "net_retailMaster": "",
                    "net_clientDownload": "2",
                    "ui_retained": "1",
                    "com_nextGameModule": "game_mp",
                },
            )
            rc_pr, log_pr = run_client_until(
                cmd_pr,
                build_dir,
                make_client_env(deps_dir),
                tmp / "s12-prot.log",
                lambda _t: False,
                timeout_secs=30.0,
                expect_self_exit=True,
            )
            assert rc_pr == 0, f"s12-prot exited {rc_pr}:\n{log_pr[-2000:]}"
            assert "refusing auto-download for unsafe or protected pak 'baseoq4/pak9.pk4'" in log_pr, (
                f"expected protected baseoq4 refusal:\n{log_pr[-2000:]}"
            )
            assert len(srv_prot.download_requests) == 0, "must not send downloadRequest for baseoq4 pak"
        finally:
            srv_prot.stop()
            t_prot.join(timeout=2.0)
            srv_prot.close()

    def case_redirect(http_hits: list[str], base_url: str) -> None:
        srv_redir = MockServer285(
            fs_game="q4max",
            pure=True,
            expected_decl_checksum=expected_decl,
            pure_paks=[(c01, "q4base/pak001.pk4"), (redir_ck, "q4base/map_autodl_1.pk4")],
            game_paks_by_os={0: [gp_q4max]},
            download_mode="list",
            download_table={
                redir_ck: ("q4base/map_autodl_1.pk4", f"{base_url}/q4base/map_redir.pk4", len(pak_bytes[dl_relpaths[1]]))
            },
        )
        t_redir = start_mock_285_thread(srv_redir)
        try:
            http_hits.clear()
            save_rd = tmp / "s12-redir-save"
            write_cfg(
                save_rd,
                "s12_redir.cfg",
                [
                    f"connect 127.0.0.1:{srv_redir.address[1]}",
                    "waitMsec 2000",
                    "waitMsec 1000",
                    "wait 10",
                    "quit",
                ],
            )
            cmd_rd = build_client_cmd(
                client_bin,
                base_dir,
                save_rd,
                "s12_redir.cfg",
                {
                    "net_master0": "127.0.0.1:1",
                    "net_retailMaster": "",
                    "net_clientDownload": "2",
                    "ui_retained": "1",
                    "com_nextGameModule": "game_mp",
                },
            )
            rc_rd, log_rd = run_client_until(
                cmd_rd,
                build_dir,
                make_client_env(deps_dir),
                tmp / "s12-redir.log",
                lambda _t: False,
                timeout_secs=30.0,
                expect_self_exit=True,
            )
            assert rc_rd == 0, f"s12-redir exited {rc_rd}:\n{log_rd[-2000:]}"
            assert "HTTP 302" in log_rd, f"expected HTTP 302 refusal:\n{log_rd[-2000:]}"
            assert "MessageBox: Download Failed - " in log_rd, f"expected Download Failed MessageBox:\n{log_rd[-2000:]}"
            assert http_hits == ["/q4base/map_redir.pk4"], f"must not follow redirect: {http_hits}"
            assert not (save_rd / "q4base" / "map_autodl_1.pk4").exists()
            assert not list(save_rd.rglob("*.tmp"))
        finally:
            srv_redir.stop()
            t_redir.join(timeout=2.0)
            srv_redir.close()

    def case_pak_no(http_hits: list[str], base_url: str) -> None:
        srv_pakno = MockServer285(
            fs_game="q4max",
            pure=True,
            expected_decl_checksum=expected_decl,
            pure_paks=[(c01, "q4base/pak001.pk4"), (redir_ck, "q4base/map_autodl_1.pk4")],
            game_paks_by_os={0: [gp_q4max]},
            download_mode="list",
            download_table={},
        )
        t_pakno = start_mock_285_thread(srv_pakno)
        try:
            save_pn = tmp / "s12-pakno-save"
            write_cfg(
                save_pn,
                "s12_pakno.cfg",
                [f"connect 127.0.0.1:{srv_pakno.address[1]}", "waitMsec 2000", "wait 10", "fs_game", "quit"],
            )
            cmd_pn = build_client_cmd(
                client_bin,
                base_dir,
                save_pn,
                "s12_pakno.cfg",
                {
                    "net_master0": "127.0.0.1:1",
                    "net_retailMaster": "",
                    "net_clientDownload": "2",
                    "ui_retained": "1",
                    "com_nextGameModule": "game_mp",
                },
            )
            rc_pn, log_pn = run_client_until(
                cmd_pn,
                build_dir,
                make_client_env(deps_dir),
                tmp / "s12-pakno.log",
                lambda _t: False,
                timeout_secs=30.0,
                expect_self_exit=True,
            )
            assert rc_pn == 0, f"s12-pakno exited {rc_pn}:\n{log_pn[-2000:]}"
            assert "MessageBox: Missing Required Files - " in log_pn and "does not offer" in log_pn, (
                f"expected SERVER_PAK_NO MessageBox:\n{log_pn[-2000:]}"
            )
            assert '"fs_game" is:"baseoq4"' in log_pn
        finally:
            srv_pakno.stop()
            t_pakno.join(timeout=2.0)
            srv_pakno.close()

    def case_symlink_dir(http_hits: list[str], base_url: str) -> None:
        srv_sym = MockServer285(
            fs_game="q4max",
            pure=True,
            expected_decl_checksum=expected_decl,
            pure_paks=[(c01, "q4base/pak001.pk4"), (redir_ck, "q4base/map_autodl_1.pk4")],
            game_paks_by_os={0: [gp_q4max]},
            download_mode="list",
            download_table={
                redir_ck: ("q4base/map_autodl_1.pk4", f"{base_url}/q4base/map_autodl_1.pk4", len(pak_bytes[dl_relpaths[1]]))
            },
        )
        t_sym = start_mock_285_thread(srv_sym)
        try:
            http_hits.clear()
            save_sym = tmp / "s12-sym-save"
            sym_escape = tmp / "s12-sym-escape"
            sym_escape.mkdir(parents=True, exist_ok=True)
            save_sym.mkdir(parents=True, exist_ok=True)
            os.symlink(sym_escape, save_sym / "q4base")
            write_cfg(
                save_sym,
                "s12_sym.cfg",
                [f"connect 127.0.0.1:{srv_sym.address[1]}", "waitMsec 2000", "waitMsec 1000", "wait 10", "quit"],
            )
            cmd_sym = build_client_cmd(
                client_bin,
                base_dir,
                save_sym,
                "s12_sym.cfg",
                {
                    "net_master0": "127.0.0.1:1",
                    "net_retailMaster": "",
                    "net_clientDownload": "2",
                    "ui_retained": "1",
                    "com_nextGameModule": "game_mp",
                },
            )
            rc_sym, log_sym = run_client_until(
                cmd_sym,
                build_dir,
                make_client_env(deps_dir),
                tmp / "s12-sym.log",
                lambda _t: False,
                timeout_secs=30.0,
                expect_self_exit=True,
            )
            assert rc_sym == 0, f"s12-sym exited {rc_sym}:\n{log_sym[-2000:]}"
            assert "refusing non-directory or symlink target" in log_sym, (
                f"expected symlink refusal:\n{log_sym[-2000:]}"
            )
            assert len(http_hits) == 0, f"client must not HTTP GET into symlink target: {http_hits}"
            assert not list(sym_escape.glob("*.pk4")) and not list(sym_escape.glob("*.tmp")), (
                f"no pk4 or tmp may be written through symlink: {list(sym_escape.iterdir())}"
            )
        finally:
            srv_sym.stop()
            t_sym.join(timeout=2.0)
            srv_sym.close()

    def case_unsolicited_game_pak(http_hits: list[str], base_url: str) -> None:
        srv_unsol = MockServer285(
            fs_game="q4max",
            pure=True,
            expected_decl_checksum=expected_decl,
            pure_paks=[(c01, "q4base/pak001.pk4"), (redir_ck, "q4base/map_autodl_1.pk4")],
            game_paks_by_os={0: [gp_q4max]},
            download_mode="list",
            download_table={
                redir_ck: ("q4base/map_autodl_1.pk4", f"{base_url}/q4base/map_autodl_1.pk4", len(pak_bytes[dl_relpaths[1]]))
            },
            download_unsolicited_game_pak=("q4max/zz-q4max-game-082.pk4", f"{base_url}/q4base/map_autodl_1.pk4", 64),
        )
        t_unsol = start_mock_285_thread(srv_unsol)
        try:
            http_hits.clear()
            save_un = tmp / "s12-unsol-save"
            write_cfg(
                save_un,
                "s12_unsol.cfg",
                [f"connect 127.0.0.1:{srv_unsol.address[1]}", "waitMsec 2000", "wait 10", "quit"],
            )
            cmd_un = build_client_cmd(
                client_bin,
                base_dir,
                save_un,
                "s12_unsol.cfg",
                {
                    "net_master0": "127.0.0.1:1",
                    "net_retailMaster": "",
                    "net_clientDownload": "2",
                    "ui_retained": "1",
                    "com_nextGameModule": "game_mp",
                },
            )
            rc_un, log_un = run_client_until(
                cmd_un,
                build_dir,
                make_client_env(deps_dir),
                tmp / "s12-unsol.log",
                lambda _t: False,
                timeout_secs=30.0,
                expect_self_exit=True,
            )
            assert rc_un == 0, f"s12-unsol exited {rc_un}:\n{log_un[-2000:]}"
            assert "unsolicited game-code pak" in log_un, f"expected unsolicited game-pak refusal:\n{log_un[-2000:]}"
            assert len(http_hits) == 0
        finally:
            srv_unsol.stop()
            t_unsol.join(timeout=2.0)
            srv_unsol.close()

    def case_symlink_root(http_hits: list[str], base_url: str) -> None:
        srv_symroot = MockServer285(
            fs_game="q4max",
            pure=True,
            expected_decl_checksum=expected_decl,
            pure_paks=[(c01, "q4base/pak001.pk4"), (redir_ck, "q4base/map_autodl_1.pk4")],
            game_paks_by_os={0: [gp_q4max]},
            download_mode="list",
            download_table={
                redir_ck: ("q4base/map_autodl_1.pk4", f"{base_url}/q4base/map_autodl_1.pk4", len(pak_bytes[dl_relpaths[1]]))
            },
        )
        t_symroot = start_mock_285_thread(srv_symroot)
        try:
            http_hits.clear()
            symroot_real = tmp / "s12-symroot-real"
            symroot_real.mkdir(parents=True, exist_ok=True)
            save_symroot = tmp / "s12-symroot-link"
            os.symlink(symroot_real, save_symroot)
            write_cfg(
                symroot_real,
                "s12_symroot.cfg",
                [f"connect 127.0.0.1:{srv_symroot.address[1]}", "waitMsec 2000", "waitMsec 1000", "wait 10", "quit"],
                subdirs=("baseoq4",),
            )
            cmd_symroot = build_client_cmd(
                client_bin,
                base_dir,
                save_symroot,
                "s12_symroot.cfg",
                {
                    "net_master0": "127.0.0.1:1",
                    "net_retailMaster": "",
                    "net_clientDownload": "2",
                    "ui_retained": "1",
                    "com_nextGameModule": "game_mp",
                },
            )
            rc_sr, log_sr = run_client_until(
                cmd_symroot,
                build_dir,
                make_client_env(deps_dir),
                tmp / "s12-symroot.log",
                lambda _t: False,
                timeout_secs=30.0,
                expect_self_exit=True,
            )
            assert rc_sr == 0, f"s12-symroot exited {rc_sr}:\n{log_sr[-2000:]}"
            assert "refusing non-directory or symlink target" in log_sr, (
                f"expected symlink saveRoot refusal:\n{log_sr[-2000:]}"
            )
            assert len(http_hits) == 0, f"client must not HTTP GET into symlinked saveRoot: {http_hits}"
            assert not (symroot_real / "q4base").exists(), "must not create q4base inside symlinked saveRoot"
        finally:
            srv_symroot.stop()
            t_symroot.join(timeout=2.0)
            srv_symroot.close()

    def case_spoofed_endpoint(http_hits: list[str], base_url: str) -> None:
        srv_spoof = MockServer285(
            fs_game="q4max",
            pure=True,
            si_fps=240,
            si_map="mp/liquid_lab",
            si_gameType="Duel",
            si_mode="DUEL240",
            si_name="Mock Q4Max Spoofed DLInfo",
            gamename="Q4MAX 0.82",
            q4max_mode=True,
            expected_decl_checksum=expected_decl,
            pure_paks=[(c01, "q4base/pak001.pk4"), (redir_ck, "q4base/map_autodl_1.pk4")],
            game_paks_by_os={0: [gp_q4max]},
            realtime_clock=True,
            snapshot_interval_ms=150.0,
            player_def_index=player_retail_idx,
            entity_def_bits=entity_def_bits,
            player_origin=(0.0, 0.0, 64.0),
            download_mode="list",
            download_table={
                redir_ck: ("q4base/map_autodl_1.pk4", f"{base_url}/q4base/map_autodl_1.pk4", len(pak_bytes[dl_relpaths[1]]))
            },
            download_spoof_url=f"{base_url}/q4base/evil_spoof.pk4",
        )
        t_spoof = start_mock_285_thread(srv_spoof)
        try:
            http_hits.clear()
            save_sp = tmp / "s12-spoof-save"
            write_cfg(
                save_sp,
                "s12_spoof.cfg",
                [
                    f"connect 127.0.0.1:{srv_spoof.address[1]}",
                    "waitMsec 2000",
                    "waitMsec 2000",
                    "waitMsec 2000",
                    "disconnect",
                    "wait 10",
                    "quit",
                ],
                subdirs=("baseoq4",),
            )
            assert not (save_sp / "q4base").exists()
            cmd_sp = build_client_cmd(
                client_bin,
                base_dir,
                save_sp,
                "s12_spoof.cfg",
                {
                    "net_master0": "127.0.0.1:1",
                    "net_retailMaster": "",
                    "net_clientDownload": "2",
                    "ui_autoJoin": "0",
                    "ui_retained": "1",
                    "com_nextGameModule": "game_mp",
                    "r_fullscreen": "1",
                    "r_mode": "-2",
                },
            )
            rc_sp, log_sp = run_client_until(
                cmd_sp,
                build_dir,
                make_client_env(deps_dir),
                tmp / "s12-spoof.log",
                lambda _t: False,
                timeout_secs=45.0,
                expect_self_exit=True,
            )
            assert rc_sp == 0, f"s12-spoof exited {rc_sp}:\n{log_sp[-2000:]}"
            assert (
                "got game control message 'downloadInfo' from bad source:" in log_sp
                or "ignoring retail 2.85 downloadInfo from unexpected endpoint" in log_sp
            ), f"expected AsyncClient_SameEndpoint rejection on spoofed downloadInfo:\n{log_sp[-2000:]}"
            assert "/q4base/evil_spoof.pk4" not in http_hits, f"client fetched spoofed URL: {http_hits}"
            assert http_hits == ["/q4base/map_autodl_1.pk4"], f"expected real download after spoof ignored: {http_hits}"
            assert "entered retail 2.85 game" in log_sp, f"real download should still complete after spoof ignored:\n{log_sp[-2000:]}"
            assert (save_sp / "q4base" / "map_autodl_1.pk4").is_file()
            sp_reloads = log_sp.count("============= ReloadEngine start =============")
            sp_reused = log_sp.count("SDL3: reusing preserved Metal window")
            sp_fs_skipped = log_sp.count("SDL3: preserving active fullscreen window without transition")
            assert sp_reloads == 3 and sp_reused == sp_reloads and sp_fs_skipped == sp_reloads, (
                f"expected 3/3 preserved fullscreen reloads in s12-spoof, got {sp_reused}/{sp_fs_skipped}/{sp_reloads}"
            )
        finally:
            srv_spoof.stop()
            t_spoof.join(timeout=2.0)
            srv_spoof.close()

    def case_dlcache_collision(http_hits: list[str], base_url: str) -> None:
        srv_collide = make_collide_server(base_url)
        t_collide = start_mock_285_thread(srv_collide)
        try:
            http_hits.clear()
            save_col = tmp / "s12-collide-save"
            stale_dlcache_dir = save_col / "q4base" / "dlcache"
            stale_dlcache_dir.mkdir(parents=True, exist_ok=True)
            stale_dlcache_tmp = stale_dlcache_dir / ".q4dl-cafebabe01234567.tmp"
            stale_dlcache_tmp.write_bytes(b"stale-dlcache-partial")
            write_cfg(
                save_col,
                "s12_collide_1.cfg",
                [
                    f"connect 127.0.0.1:{srv_collide.address[1]}",
                    "waitMsec 2000",
                    "waitMsec 2000",
                    "waitMsec 2000",
                    "dir \"\" .txt",
                    "disconnect",
                    "wait 10",
                    "fs_game",
                    "dir \"\" .txt",
                    "set g_allowAssetlessStartup 1",
                    f"connect 127.0.0.1:{srv_collide.address[1]}",
                    "waitMsec 2000",
                    "waitMsec 2000",
                    "waitMsec 2000",
                    "disconnect",
                    "wait 10",
                    "quit",
                ],
                subdirs=("baseoq4",),
            )
            cmd_col1 = build_client_cmd(
                client_bin,
                base_collide,
                save_col,
                "s12_collide_1.cfg",
                {
                    "net_master0": "127.0.0.1:1",
                    "net_retailMaster": "",
                    "net_clientDownload": "2",
                    "ui_autoJoin": "0",
                    "ui_retained": "1",
                    "com_nextGameModule": "game_mp",
                },
            )
            rc_c1, log_c1 = run_client_until(
                cmd_col1,
                build_dir,
                make_client_env(deps_dir),
                tmp / "s12-collide-1.log",
                lambda _t: False,
                timeout_secs=45.0,
                expect_self_exit=True,
            )
            assert rc_c1 == 0, f"s12-collide-1 exited {rc_c1}:\n{log_c1[-3000:]}"
            assert not stale_dlcache_tmp.exists(), "stale dlcache .q4dl-*.tmp must be swept at startup"
            assert "collides with an existing local file; will cache in dlcache" in log_c1, (
                f"expected colliding-pak dlcache notice:\n{log_c1[-3000:]}"
            )
            assert "Mounted dlcache pk4" in log_c1 and dlcache_expected_name in log_c1, (
                f"expected dlcache mount for {dlcache_expected_name}:\n{log_c1[-3000:]}"
            )
            assert log_c1.count("entered retail 2.85 game") == 2, (
                f"expected 2 joins (download + in-session cache hit), got {log_c1.count('entered retail 2.85 game')}:\n{log_c1[-3000:]}"
            )
            assert http_hits == ["/q4base/xtrafe.pk4"], (
                f"expected single HTTP GET across initial + repeat join, got {http_hits}"
            )
            assert len(srv_collide.download_requests) == 1, (
                f"expected 1 downloadRequest across initial + repeat join, got {srv_collide.download_requests}"
            )
            assert depot_xtrafe_path.read_bytes() == depot_xtrafe_orig, (
                "fs_basepath/q4base/xtrafe.pk4 must remain byte-for-byte untouched"
            )
            assert not (save_col / "q4base" / "xtrafe.pk4").exists(), (
                "colliding pak must NOT be written directly to fs_savepath/q4base/xtrafe.pk4"
            )
            cached_xtrafe = save_col / "q4base" / "dlcache" / dlcache_expected_name
            assert cached_xtrafe.is_file(), f"missing cached colliding pak {cached_xtrafe}"
            assert pk4_checksum(cached_xtrafe) == ck_srv_xtrafe
            assert not list(save_col.rglob("*.tmp")), "leftover temp files after colliding download"
            assert "Restoring normal search paths after dlcache disconnect" in log_c1, (
                f"expected in-session dlcache disconnect restore log:\n{log_c1[-3000:]}"
            )
            txt_listings = re.findall(r"Listing of /\*\.txt\n-+\n(.*?)\d+ files", log_c1, re.S)
            assert len(txt_listings) == 2, f"expected 2 txt listings (pure + post-disconnect), got {len(txt_listings)}"
            assert "xtrafe_server_only.txt" in txt_listings[0] and "xtrafe_depot_only.txt" not in txt_listings[0], (
                f"expected pure listing to serve dlcache xtrafe only: {txt_listings[0]!r}"
            )
            assert "xtrafe_depot_only.txt" in txt_listings[1] and "xtrafe_server_only.txt" not in txt_listings[1], (
                f"expected post-disconnect listing to restore depot xtrafe and hide dlcache: {txt_listings[1]!r}"
            )
            assert '"fs_game" is:"baseoq4"' in log_c1

            http_hits.clear()
            srv_collide.download_requests.clear()
            write_cfg(
                save_col,
                "s12_collide_2.cfg",
                [
                    "dir \"\" .txt",
                    f"connect 127.0.0.1:{srv_collide.address[1]}",
                    "waitMsec 2000",
                    "waitMsec 2000",
                    "waitMsec 2000",
                    "disconnect",
                    "wait 10",
                    "dir \"\" .txt",
                    "quit",
                ],
                subdirs=("baseoq4",),
            )
            cmd_col2 = build_client_cmd(
                client_bin,
                base_collide,
                save_col,
                "s12_collide_2.cfg",
                {
                    "net_master0": "127.0.0.1:1",
                    "net_retailMaster": "",
                    "net_clientDownload": "2",
                    "ui_autoJoin": "0",
                    "ui_retained": "1",
                    "com_nextGameModule": "game_mp",
                },
            )
            rc_c2, log_c2 = run_client_until(
                cmd_col2,
                build_dir,
                make_client_env(deps_dir),
                tmp / "s12-collide-2.log",
                lambda _t: False,
                timeout_secs=45.0,
                expect_self_exit=True,
            )
            assert rc_c2 == 0, f"s12-collide-2 exited {rc_c2}:\n{log_c2[-3000:]}"
            assert "Staged dormant dlcache pk4" in log_c2 and dlcache_expected_name in log_c2, (
                f"expected dormant dlcache staging on fresh client launch:\n{log_c2[-3000:]}"
            )
            assert "Mounted dlcache pk4" in log_c2 and dlcache_expected_name in log_c2
            assert "entered retail 2.85 game" in log_c2, f"repeat join failed:\n{log_c2[-3000:]}"
            assert http_hits == [], f"repeat join must reuse dlcache with 0 HTTP requests: {http_hits}"
            assert len(srv_collide.download_requests) == 0, (
                f"repeat join must send 0 downloadRequests: {srv_collide.download_requests}"
            )
            assert "xtrafe_depot_only.txt" in log_c2
            assert "xtrafe_server_only.txt" not in log_c2, (
                f"dormant dlcache pak must never leak into normal non-pure dir listing:\n{log_c2[-3000:]}"
            )

            pak0_ck = pk4_checksum(build_dir / "baseoq4" / "pak0.pk4")
            oq4_pure_paks = [pak0_ck, c01, ck_srv_xtrafe]
            oq4_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            oq4_sock.bind(("127.0.0.1", 0))
            oq4_sock.settimeout(0.1)
            oq4_stop = threading.Event()
            oq4_state: dict[str, Any] = {"pure_server_sent": 0, "pure_client_paks": [], "connect_ok": 0}

            def _serve_openq4_pure_dlcache() -> None:
                chal = 0x51525354
                pure_ok = False
                oq4_info = {
                    "si_name": "Mock OpenQ4 2.43 Pure DlCache",
                    "si_map": "mp/liquid_lab",
                    "si_gameType": "Duel",
                    "si_pure": "1",
                    "fs_game": "baseoq4",
                    "fs_game_base": "",
                }
                while not oq4_stop.is_set():
                    try:
                        data, addr = oq4_sock.recvfrom(65536)
                    except socket.timeout:
                        continue
                    except OSError:
                        break
                    try:
                        pkt = decode_oob(data)
                    except Exception:
                        continue
                    cmd = pkt.get("command")
                    if cmd == "getInfo":
                        raw_chal = pkt["challenge"]
                        chal_int = int(raw_chal, 16) if isinstance(raw_chal, str) else int(raw_chal)
                        w = BitWriter()
                        w.write_short(CONNECTIONLESS_ID)
                        w.write_string("infoResponse")
                        w.write_long(chal_int)
                        w.write_long(PROTOCOL_243)
                        w.write_delta_dict(oq4_info)
                        w.write_byte(MAX_CLIENTS)
                        w.write_long(0)
                        oq4_sock.sendto(w.to_bytes(), addr)
                    elif cmd == "challenge":
                        resp = build_challenge_response(chal, 7, "", "baseoq4")
                        oq4_sock.sendto(resp, addr)
                    elif cmd == "connect":
                        if not pure_ok:
                            w = BitWriter()
                            w.write_short(CONNECTIONLESS_ID)
                            w.write_string("pureServer")
                            for ck in oq4_pure_paks:
                                w.write_long(ck)
                            w.write_long(0)
                            w.write_long(0x68FB90B1)
                            oq4_sock.sendto(w.to_bytes(), addr)
                            oq4_state["pure_server_sent"] += 1
                        else:
                            oq4_sock.sendto(build_connect_response(0, 1, 0, 0, oq4_info), addr)
                            oq4_state["connect_ok"] += 1
                    elif cmd == "pureClient":
                        paks = [p["checksum"] for p in pkt.get("paks", [])]
                        oq4_state["pure_client_paks"].append(paks)
                        if ck_srv_xtrafe in paks:
                            pure_ok = True
                            oq4_sock.sendto(build_connect_response(0, 1, 0, 0, oq4_info), addr)
                            oq4_state["connect_ok"] += 1

            t_oq4 = threading.Thread(target=_serve_openq4_pure_dlcache, daemon=True)
            t_oq4.start()
            try:
                oq4_port = oq4_sock.getsockname()[1]
                write_cfg(
                    save_col,
                    "s12_oq4_dlcache.cfg",
                    [
                        f"connect 127.0.0.1:{oq4_port}",
                        "waitMsec 2000",
                        "waitMsec 2000",
                        "waitMsec 1000",
                        "disconnect",
                        "wait 10",
                        "dir \"\" .txt",
                        "quit",
                    ],
                    subdirs=("baseoq4",),
                )
                cmd_oq4 = build_client_cmd(
                    client_bin,
                    base_collide,
                    save_col,
                    "s12_oq4_dlcache.cfg",
                    {
                        "net_master0": "127.0.0.1:1",
                        "net_masterCustom": "",
                        "net_retailMaster": "",
                        "ui_autoJoin": "0",
                        "ui_retained": "1",
                        "com_nextGameModule": "game_mp",
                    },
                )
                rc_oq4, log_oq4 = run_client_until(
                    cmd_oq4,
                    build_dir,
                    make_client_env(deps_dir),
                    tmp / "s12-oq4-dlcache.log",
                    lambda _t: False,
                    timeout_secs=35.0,
                    expect_self_exit=True,
                )
                assert rc_oq4 == 0, f"s12-oq4-dlcache exited {rc_oq4}:\n{log_oq4[-3000:]}"
                assert log_oq4.count("Mounted dlcache pk4") == 1, (
                    f"expected exactly 1 dlcache mount on openQ4 pure server (no reconnect loop), "
                    f"got {log_oq4.count('Mounted dlcache pk4')} (pureServer sent={oq4_state['pure_server_sent']}):\n{log_oq4[-3000:]}"
                )
                assert oq4_state["connect_ok"] >= 1 and any(ck_srv_xtrafe in p for p in oq4_state["pure_client_paks"]), (
                    f"openQ4 pure server did not receive pureClient with cached dlcache checksum: {oq4_state}\n{log_oq4[-2500:]}"
                )
                assert "received connect response from" in log_oq4, (
                    f"openQ4 client did not receive connectResponse with cached dlcache pak:\n{log_oq4[-2500:]}"
                )
                assert "Restoring normal search paths after dlcache disconnect" in log_oq4, (
                    f"expected dlcache disconnect restore after openQ4 pure session:\n{log_oq4[-2500:]}"
                )
                assert "xtrafe_depot_only.txt" in log_oq4 and "xtrafe_server_only.txt" not in log_oq4, (
                    f"dlcache leaked after openQ4 pure disconnect:\n{log_oq4[-2500:]}"
                )
            finally:
                oq4_stop.set()
                try:
                    oq4_sock.close()
                except OSError:
                    pass
                t_oq4.join(timeout=2.0)

        finally:
            srv_collide.stop()
            t_collide.join(timeout=2.0)
            srv_collide.close()

    def case_dlcache_symlink(http_hits: list[str], base_url: str) -> None:
        srv_collide = make_collide_server(base_url)
        t_collide = start_mock_285_thread(srv_collide)
        try:
            save_dl_sym = tmp / "s12-dlsym-save"
            dl_sym_escape = tmp / "s12-dlsym-escape"
            dl_sym_escape.mkdir(parents=True, exist_ok=True)
            (save_dl_sym / "q4base").mkdir(parents=True, exist_ok=True)
            os.symlink(dl_sym_escape, save_dl_sym / "q4base" / "dlcache")
            write_cfg(
                save_dl_sym,
                "s12_dlsym.cfg",
                [f"connect 127.0.0.1:{srv_collide.address[1]}", "waitMsec 2000", "waitMsec 1000", "wait 10", "quit"],
                subdirs=("baseoq4",),
            )
            cmd_dlsym = build_client_cmd(
                client_bin,
                base_collide,
                save_dl_sym,
                "s12_dlsym.cfg",
                {
                    "net_master0": "127.0.0.1:1",
                    "net_retailMaster": "",
                    "net_clientDownload": "2",
                    "ui_retained": "1",
                    "com_nextGameModule": "game_mp",
                },
            )
            rc_dlsym, log_dlsym = run_client_until(
                cmd_dlsym,
                build_dir,
                make_client_env(deps_dir),
                tmp / "s12-dlsym.log",
                lambda _t: False,
                timeout_secs=30.0,
                expect_self_exit=True,
            )
            assert rc_dlsym == 0, f"s12-dlsym exited {rc_dlsym}:\n{log_dlsym[-2000:]}"
            assert "refusing non-directory or symlink target" in log_dlsym, (
                f"expected dlcache symlink refusal:\n{log_dlsym[-2000:]}"
            )
            assert http_hits == [], f"must not HTTP GET into symlinked dlcache: {http_hits}"
            assert not list(dl_sym_escape.iterdir()), "nothing may be written through symlinked dlcache"
        finally:
            srv_collide.stop()
            t_collide.join(timeout=2.0)
            srv_collide.close()

    def case_protected_collision(prot_rel: str, prot_ck: int, http_hits: list[str], base_url: str) -> None:
        srv_prot_col = MockServer285(
            fs_game="q4max",
            pure=True,
            expected_decl_checksum=expected_decl,
            pure_paks=[(c01, "q4base/pak001.pk4"), (prot_ck, prot_rel)],
            game_paks_by_os={0: [gp_q4max]},
            download_mode="list",
            download_table={prot_ck: (prot_rel, f"{base_url}/q4base/xtrafe.pk4", len(srv_xtrafe_bytes))},
        )
        t_prot_col = start_mock_285_thread(srv_prot_col)
        try:
            http_hits.clear()
            tag = prot_rel.replace("/", "_").replace(".", "_")
            save_pc = tmp / f"s12-prot-{tag}-save"
            write_cfg(
                save_pc,
                f"s12_{tag}.cfg",
                [f"connect 127.0.0.1:{srv_prot_col.address[1]}", "waitMsec 2000", "wait 10", "quit"],
                subdirs=("baseoq4",),
            )
            cmd_pc = build_client_cmd(
                client_bin,
                base_collide,
                save_pc,
                f"s12_{tag}.cfg",
                {
                    "net_master0": "127.0.0.1:1",
                    "net_retailMaster": "",
                    "net_clientDownload": "2",
                    "ui_retained": "1",
                    "com_nextGameModule": "game_mp",
                },
            )
            rc_pc, log_pc = run_client_until(
                cmd_pc,
                build_dir,
                make_client_env(deps_dir),
                tmp / f"s12-prot-{tag}.log",
                lambda _t: False,
                timeout_secs=30.0,
                expect_self_exit=True,
            )
            assert rc_pc == 0, f"s12-prot-{tag} exited {rc_pc}:\n{log_pc[-2000:]}"
            assert f"refusing auto-download for unsafe or protected pak '{prot_rel}'" in log_pc, (
                f"expected protected refusal for {prot_rel}:\n{log_pc[-2000:]}"
            )
            assert len(srv_prot_col.download_requests) == 0, f"must not request protected {prot_rel}"
            assert http_hits == [], f"must not HTTP GET protected {prot_rel}"
            assert not (save_pc / "q4base" / "dlcache").exists(), f"must not create dlcache for protected {prot_rel}"
        finally:
            srv_prot_col.stop()
            t_prot_col.join(timeout=2.0)
            srv_prot_col.close()

    cases = [
        case_dlcache_collision,
        case_ok,
        case_truncated,
        case_spoofed_endpoint,
        case_bad_hash,
        case_traversal,
        case_protected_baseoq4,
        case_redirect,
        case_pak_no,
        case_symlink_dir,
        case_unsolicited_game_pak,
        case_symlink_root,
        case_dlcache_symlink,
        partial(case_protected_collision, "q4base/pak001.pk4", to_i32(c01 ^ 0x55555555)),
        partial(case_protected_collision, "q4base/zpak_english.pk4", 0x0BAD8888),
    ]
    run_concurrently([partial(run_http_case, case, routes) for case in cases])

    print(
        "[e2e_client_285] PASS scenario 12: retail 2.85 auto-download (fresh save dir without q4base/q4max, "
        "stale .q4dl-*.tmp sweep, 6-pak 4+2 batched HTTP -> MD4 -> PURE_RESTART -> ENTERGAME, "
        "100% preserved fullscreen ReloadEngine, spoofed downloadInfo endpoint rejection, "
        "UK truncation recovery, bad-MD4/path-traversal/baseoq4/302-redirect/PAK_NO/symlink-dir+root/game-pak rejections, 0 proxy errors)"
    )


def scenario_13_retained_ui_competitive_240_and_gunbob(
    client_bin: Path, build_dir: Path, deps_dir: Path, fixture_dir: Path, tmp: Path
) -> None:
    live_base = _build_live_llab_base(fixture_dir, tmp, "s13-live-base")
    env = make_client_env(deps_dir)

    save_ui = tmp / "s13-ui-save"
    port_duel = _alloc_free_udp_port()
    write_cfg(
        save_ui,
        "s13_ui_duel.cfg",
        [
            "set r_forceAmbient 0",
            "set si_fps 60",
            "set si_itemTimers 0",
            "set g_matchProfile casual",
            "set g_gunViewStyle 0",
            "set g_weaponFovEffect 0",
            "set cl_gunBob 1",
            "set g_weaponMuzzleKick 1",
            "set g_viewKick 0",
            "set g_simpleItems 2",
            "set hud_showSpeed 1",
            "set hud_itemTimers 1",
            "set cl_player_brightskin_enemy 1",
            "testGUI guis/menu/settings/game.rui",
            "wait 2",
            "openq4_retainedGui report",
            "openq4_retainedGui event tab_viewweapon",
            "wait 1",
            "openq4_retainedGui widget game_gunviewstyle",
            "openq4_retainedGui widget game_weaponfoveffect",
            "openq4_retainedGui widget game_gunbob",
            "openq4_retainedGui focus game_gunviewstyle",
            "openq4_retainedGui menu right 1",
            "openq4_retainedGui menu right 0",
            "openq4_retainedGui focus game_weaponfoveffect",
            "openq4_retainedGui menu accept 1",
            "openq4_retainedGui menu accept 0",
            "openq4_retainedGui focus game_weaponkick",
            "openq4_retainedGui menu accept 1",
            "openq4_retainedGui menu accept 0",
            "openq4_retainedGui focus game_gunbob",
            *([line for _ in range(10) for line in ("openq4_retainedGui menu left 1", "openq4_retainedGui menu left 0")]),
            "wait 1",
            "g_gunViewStyle",
            "g_weaponFovEffect",
            "g_weaponMuzzleKick",
            "cl_gunBob",
            "testGUI guis/menu/mp_preferences.rui",
            "wait 2",
            "openq4_retainedGui report",
            "testGUI",
            "disconnect",
            "wait 5",
            "openq4_retainedGui report",
            "openq4_retainedGui focus nav_multiplayer",
            "openq4_retainedGui menu accept 1",
            "openq4_retainedGui menu accept 0",
            "waitMsec 600",
            "openq4_retainedGui report",
            "openq4_retainedGui focus create",
            "openq4_retainedGui menu accept 1",
            "openq4_retainedGui menu accept 0",
            "waitMsec 600",
            "openq4_retainedGui report",
            'openq4_retainedGui widget "create-matchtype"',
            'openq4_retainedGui focus "create-matchtype"',
            "openq4_retainedGui menu right 1",
            "openq4_retainedGui menu right 0",
            "openq4_retainedGui menu right 1",
            "openq4_retainedGui menu right 0",
            "wait 2",
            "g_matchProfile",
            "si_fps",
            "si_itemTimers",
            "r_forceAmbient",
            "openq4_retainedGui event tab_server",
            "wait 1",
            'openq4_retainedGui widget "create-tickrate"',
            'openq4_retainedGui focus "create-tickrate"',
            "openq4_retainedGui menu left 1",
            "openq4_retainedGui menu left 0",
            "wait 1",
            "si_fps",
            "openq4_retainedGui menu right 1",
            "openq4_retainedGui menu right 0",
            "wait 1",
            "si_fps",
            "writeConfig",
            "set si_gameType Duel",
            "set si_maxPlayers 2",
            "set bot_enable 1",
            "set bot_pause 1",
            "set bot_minPlayers 2",
            "set si_autoJoin 1",
            "set si_ownerAutoJoin 1",
            "spawnServer mp/liquid_lab",
            "waitMsec 2500",
            "openq4_tickInfo",
            "si_matchRules",
            "si_managedMatch",
            "si_itemTimers",
            "r_forceAmbient",
            "ready",
            "waitMsec 11500",
            "openq4_tickInfo",
            "disconnect",
            "wait 5",
            "quit",
        ],
    )
    cmd_duel = build_client_cmd(
        client_bin,
        live_base,
        save_ui,
        "s13_ui_duel.cfg",
        {
            "net_master0": "127.0.0.1:1",
            "net_retailMaster": "",
            "net_LANServer": "1",
            "net_port": str(port_duel),
            "si_pure": "0",
            "ui_retained": "1",
            "com_nextGameModule": "game_mp",
            "com_maxfps": "0",
            "com_hiddenWindowCap": "0",
            "r_swapInterval": "0",
        },
    )
    rc_duel, log_duel = run_client_until(
        cmd_duel,
        build_dir,
        env,
        tmp / "s13-ui-duel.log",
        lambda _t: False,
        timeout_secs=60.0,
        expect_self_exit=True,
        slots=TICK_SENSITIVE_SLOTS,
    )
    assert rc_duel == 0, f"s13 UI+Duel exited {rc_duel}:\n{log_duel[-3000:]}"
    for banned in (
        "retained UI: failed",
        "stopped drawing; the stock screen presents instead",
        "undefined cvar",
        "a managed match admits registered players only",
    ):
        assert banned.lower() not in log_duel.lower(), f"unexpected error {banned!r} in s13:\n{log_duel[-3000:]}"

    assert "RETAINED_GUI path=guis/menu/settings/game.rui" in log_duel, f"settings/game.rui did not load:\n{log_duel[-3000:]}"
    assert "RETAINED_GUI path=guis/menu/mp_preferences.rui" in log_duel, f"mp_preferences.rui did not load:\n{log_duel[-3000:]}"
    assert "RETAINED_GUI path=guis/menu/createserver.rui" in log_duel, f"createserver.rui did not open:\n{log_duel[-3000:]}"
    assert "RETAINED_GUI_WIDGET id=game_gunviewstyle " in log_duel
    assert "RETAINED_GUI_WIDGET id=game_weaponfoveffect " in log_duel
    assert "RETAINED_GUI_WIDGET id=game_gunbob " in log_duel

    assert '"g_gunViewStyle" is:"1"' in log_duel, f"g_gunViewStyle did not bind via RetainedUI:\n{log_duel[-3000:]}"
    assert '"g_weaponFovEffect" is:"1"' in log_duel, f"g_weaponFovEffect did not bind via RetainedUI:\n{log_duel[-3000:]}"
    assert '"g_weaponMuzzleKick" is:"0"' in log_duel, f"g_weaponMuzzleKick did not bind via RetainedUI:\n{log_duel[-3000:]}"
    assert '"cl_gunBob" is:"0"' in log_duel, f"cl_gunBob did not reach 0 via RetainedUI:\n{log_duel[-3000:]}"
    assert '"g_matchProfile" is:"competitive_q4max_240"' in log_duel, f"Create Server matchtype 2 failed:\n{log_duel[-3000:]}"
    assert '"si_fps" is:"90"' in log_duel and '"si_fps" is:"240"' in log_duel, f"Create Server tickrate step failed:\n{log_duel[-3000:]}"
    assert '"si_itemTimers" is:"1"' in log_duel, f"Q4Max 240 profile did not enable si_itemTimers:\n{log_duel[-3000:]}"
    assert '"r_forceAmbient" is:"0"' in log_duel and '"r_forceAmbient" is:"1"' not in log_duel, (
        f"r_forceAmbient was modified:\n{log_duel[-3000:]}"
    )

    assert "tickInfo: hz=250 msec=4 delta=4 exact60=0 si_fps=240" in log_duel, (
        f"local 240 Hz server did not run 4 ms / 250 Hz tick:\n{log_duel[-3000:]}"
    )
    assert re.search(r'"si_matchRules" is:"v\d+;competitive_q4max_240;', log_duel), (
        f"si_matchRules missing competitive_q4max_240:\n{log_duel[-3000:]}"
    )
    assert '"si_managedMatch" is:"0"' in log_duel
    assert re.search(r"addbot: '[^']+' joined as client 1", log_duel), f"bot failed to join Duel:\n{log_duel[-3000:]}"
    assert "MP match phase: 1 -> 2" in log_duel and "MP match phase: 2 -> 3" in log_duel, (
        f"Duel + bot did not advance WARMUP -> COUNTDOWN -> GAMEON after ready:\n{log_duel[-3000:]}"
    )

    cfg_path = save_ui / "baseoq4" / "openQ4Config.cfg"
    assert cfg_path.is_file(), f"missing persisted config {cfg_path}"
    cfg_txt = cfg_path.read_text(encoding="utf-8", errors="replace")
    for expected_cfg in (
        'seta g_gunViewStyle "1"',
        'seta g_weaponFovEffect "1"',
        'seta cl_gunBob "0"',
        'seta g_weaponMuzzleKick "0"',
        'seta g_viewKick "0"',
        'seta g_simpleItems "2"',
        'seta hud_showSpeed "1"',
        'seta hud_itemTimers "1"',
        'seta cl_player_brightskin_enemy "1"',
        'seta si_fps "240"',
        'seta g_matchProfile "competitive_q4max_240"',
    ):
        assert expected_cfg in cfg_txt, f"missing {expected_cfg!r} in {cfg_path}:\n{cfg_txt}"

    save_tdm = tmp / "s13-tdm-save"
    port_tdm = _alloc_free_udp_port()
    write_cfg(
        save_tdm,
        "s13_tdm.cfg",
        [
            "set r_forceAmbient 0",
            "set g_matchProfile competitive_q4max_240",
            "set si_fps 240",
            "set si_gameType \"Team DM\"",
            "set si_maxPlayers 4",
            "set bot_enable 1",
            "set bot_pause 1",
            "set bot_minPlayers 2",
            "set si_autoJoin 1",
            "set si_ownerAutoJoin 1",
            "spawnServer mp/liquid_lab",
            "waitMsec 2500",
            "openq4_tickInfo",
            "si_matchRules",
            "r_forceAmbient",
            "ready",
            "waitMsec 11500",
            "disconnect",
            "wait 5",
            "quit",
        ],
    )
    cmd_tdm = build_client_cmd(
        client_bin,
        live_base,
        save_tdm,
        "s13_tdm.cfg",
        {
            "net_master0": "127.0.0.1:1",
            "net_retailMaster": "",
            "net_LANServer": "1",
            "net_port": str(port_tdm),
            "si_pure": "0",
            "ui_retained": "1",
            "com_nextGameModule": "game_mp",
            "com_maxfps": "0",
            "com_hiddenWindowCap": "0",
            "r_swapInterval": "0",
        },
    )
    rc_tdm, log_tdm = run_client_until(
        cmd_tdm,
        build_dir,
        env,
        tmp / "s13-tdm.log",
        lambda _t: False,
        timeout_secs=45.0,
        expect_self_exit=True,
        slots=TICK_SENSITIVE_SLOTS,
    )
    assert rc_tdm == 0, f"s13 TDM exited {rc_tdm}:\n{log_tdm[-3000:]}"
    assert "tickInfo: hz=250 msec=4 delta=4 exact60=0 si_fps=240" in log_tdm
    assert re.search(r'"si_matchRules" is:"v\d+;competitive_q4max_240;', log_tdm)
    assert '"r_forceAmbient" is:"0"' in log_tdm and '"r_forceAmbient" is:"1"' not in log_tdm
    assert re.search(r"addbot: '[^']+' joined as client 1", log_tdm)
    assert "MP match phase: 1 -> 2" in log_tdm and "MP match phase: 2 -> 3" in log_tdm

    print(
        "[e2e_client_285] PASS scenario 13: RetainedUI (createserver.rui + settings/game.rui + mp_preferences.rui, "
        "0 errors), Q4Max 240 (Bots OK) Duel & TDM local 250 Hz / 4 ms bot-ready start, r_forceAmbient untouched, "
        "cl_gunBob/g_gunViewStyle/g_weaponFovEffect bound & persisted"
    )


SCENARIOS = {
    13: scenario_13_retained_ui_competitive_240_and_gunbob,
    12: scenario_12_retail285_auto_download,
    8: scenario_8_live_game_soak_60_90_240,
    9: scenario_9_full_live_retail285_session,
    7: scenario_7_runtime_tick_rates_90_and_240,
    10: scenario_10_q4max_duel240_live_session,
    11: scenario_11_q4max_retained_ui_and_pure_popups,
    4: scenario_4_pure_disk_gamepak_and_rejections,
    2: scenario_2_pure_authwait_reload,
    3: scenario_3_unpure_connect_and_gameauth,
    5: scenario_5_openq4_243_and_refusal,
    1: scenario_1_server_browser,
}


def main(argv: Optional[list[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="End-to-end tests for openQ4-client protocol 2.85 browser, connect & pure")
    parser.add_argument(
        "--q4m-work",
        type=Path,
        default=Path(os.environ.get("Q4M_WORK", str(REPO_ROOT / "work" / "q4m"))),
    )
    parser.add_argument(
        "--retail-dir",
        type=Path,
        default=Path(os.environ["Q4PROTO_RETAIL_DIR"]) if os.environ.get("Q4PROTO_RETAIL_DIR") else None,
        help="Optional retail Quake 4 directory containing q4base/ and q4mp/ for Scenario 6 contract verification",
    )
    parser.add_argument(
        "--retail-demo",
        type=Path,
        default=None,
        help="Optional ground-truth .ndmo85 demo (default: <retail-dir>/q4mp/demos/id_perftest.ndmo85)",
    )
    parser.add_argument(
        "--retail-only",
        action="store_true",
        help="Run only Scenario 6 (requires --retail-dir or Q4PROTO_RETAIL_DIR)",
    )
    selection = parser.add_mutually_exclusive_group()
    selection.add_argument("--only", type=int, choices=sorted(SCENARIOS), help="Run a single scenario")
    selection.add_argument("--skip", type=int, choices=sorted(SCENARIOS), help="Run every scenario but this one")
    parser.add_argument(
        "--jobs",
        type=int,
        default=os.cpu_count() or 1,
        help="Client slots shared by all scenarios (default: CPU count); tick-rate sensitive sessions take 2, and 1 runs clients one at a time",
    )
    args = parser.parse_args(argv)
    if args.jobs < 1:
        parser.error("--jobs must be at least 1")
    global CLIENT_SLOTS
    CLIENT_SLOTS = ClientSlots(args.jobs)
    if args.retail_only and args.retail_dir is None:
        parser.error("--retail-only requires --retail-dir or Q4PROTO_RETAIL_DIR")
    selected = [number for number in SCENARIOS if args.only in (None, number) and number != args.skip]
    client_bin, build_dir, deps_dir, fixture_dir = resolve_q4m_paths(args.q4m_work.resolve())

    tmp = Path(tempfile.mkdtemp(prefix="q4-e2e-285-"))
    try:
        if not args.retail_only:
            run_concurrently([
                partial(SCENARIOS[number], client_bin, build_dir, deps_dir, fixture_dir, tmp) for number in selected
            ])
        if args.retail_dir is not None:
            retail_dir = args.retail_dir.resolve()
            retail_demo = (
                args.retail_demo.resolve()
                if args.retail_demo is not None
                else retail_dir / "q4mp" / "demos" / "id_perftest.ndmo85"
            )
            scenario_6_real_retail_contract(client_bin, build_dir, deps_dir, retail_dir, retail_demo, tmp)
        else:
            print("[e2e_client_285] SKIP scenario 6: Q4PROTO_RETAIL_DIR / --retail-dir not set")
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    if args.retail_only:
        print("[e2e_client_285] REAL RETAIL CONTRACT PASSED")
    else:
        total = len(selected) + (args.retail_dir is not None)
        print(f"[e2e_client_285] ALL {total} SCENARIOS PASSED")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
