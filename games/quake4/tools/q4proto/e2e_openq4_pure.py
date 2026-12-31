#!/usr/bin/env python3

from __future__ import annotations

import argparse
import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import e2e_client_285 as h


PROTOCOL_242 = (2 << 16) + 42
PROTOCOL_243 = (2 << 16) + 43
JOIN_PASSWORD = "pure-e2e-pass"
KEEP_EMPTY_SERVER_RUNNING = "e2e_unused.cfg"
STOCK_PAK_CFG = "openq4_profile_couch.cfg"

ERROR_PATTERNS = (
    r"malformed",
    r"truncated",
    r"overflow",
    r"Decl checksum mismatch",
    r"#str_04842",
    r"#str_04844",
    r"Unknown server->client reliable",
    r"Unknown client->server reliable",
    r"Ignoring packed vote",
    r"Ignoring vote update",
    r"Failed to restart with pure mode",
    r"PURE_MISSING",
    r"PURE_NODLL",
    r"FatalError",
    r"Unknown string id #str_",
)


def _check_no_wire_errors(label: str, text: str) -> None:
    for pat in ERROR_PATTERNS:
        m = re.search(pat, text, re.IGNORECASE)
        if m:
            start = max(0, m.start() - 200)
            end = min(len(text), m.end() + 200)
            raise AssertionError(f"{label} matched error pattern {pat!r}:\n...{text[start:end]}...")


def _stage_retail_q4base(retail_dir: Path, dest_q4base: Path) -> None:
    dest_q4base.mkdir(parents=True, exist_ok=True)
    src_q4base = retail_dir / "q4base"
    for i in range(1, 23):
        name = f"pak{i:03d}.pk4"
        src = src_q4base / name
        if not src.is_file():
            raise FileNotFoundError(f"missing required retail pak: {src}")
        os.symlink(src, dest_q4base / name)
    for zpak in sorted(src_q4base.glob("zpak_*.pk4")):
        os.symlink(zpak, dest_q4base / zpak.name)


def _stage_custom_map(cli_save: Path) -> None:
    dest = cli_save / "q4base"
    dest.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(dest / "map_e2e_custom.pk4", "w") as pk4:
        pk4.writestr("def/e2e_custom.def", 'mapDef mp/e2e_custom\n{\n\t"name" "E2E Custom"\n}\n')
        pk4.writestr("maps/mp/e2e_custom.map", "Version 3\n")


def _wait_for_log(log_path: Path, predicate, timeout_secs: float, proc: subprocess.Popen) -> str:
    deadline = time.monotonic() + timeout_secs
    text = ""
    while time.monotonic() < deadline:
        if log_path.is_file():
            text = log_path.read_text(encoding="utf-8", errors="replace")
            if predicate(text):
                return text
        if proc.poll() is not None:
            if log_path.is_file():
                text = log_path.read_text(encoding="utf-8", errors="replace")
            raise RuntimeError(f"process exited early ({proc.returncode}):\n{text[-2500:]}")
        time.sleep(0.15)
    raise TimeoutError(f"timed out waiting for server ready:\n{text[-2500:]}")


def _run_pure_ded_session(
    *,
    label: str,
    expected_proto: int,
    expected_tag: str,
    expected_compat_pak_name: str,
    ded_bin: Path,
    ded_baseoq4: Path,
    ded_cwd: Path,
    client_bin: Path,
    build_dir: Path,
    deps_dir: Path,
    retail_dir: Path,
    play_secs: float,
    test_242_gating: bool,
) -> None:
    port = h._alloc_free_udp_port()
    with tempfile.TemporaryDirectory(prefix=f"q4-pure-{label}-") as td:
        root = Path(td)
        ded_base = root / "ded-base"
        ded_save = root / "ded-save"
        ded_save.mkdir(parents=True, exist_ok=True)
        _stage_retail_q4base(retail_dir, ded_base / "q4base")
        os.symlink(ded_baseoq4, ded_base / "baseoq4")

        cli_base = root / "cli-base"
        cli_save = root / "cli-save"
        cli_save.mkdir(parents=True, exist_ok=True)
        _stage_retail_q4base(retail_dir, cli_base / "q4base")
        _stage_custom_map(cli_save)

        ded_log = root / "ded.log"
        ded_cmd = [
            "stdbuf", "-oL", "-eL",
            str(ded_bin),
            "+set", "fs_basepath", str(ded_base),
            "+set", "fs_savepath", str(ded_save),
            "+set", "net_LANServer", "1",
            "+set", "net_enableIPv4", "1",
            "+set", "net_enableIPv6", "0",
            "+set", "net_ip", "127.0.0.1",
            "+set", "net_port", str(port),
            "+set", "si_pure", "1",
            "+set", "g_autoExecAfterMapLoad", KEEP_EMPTY_SERVER_RUNNING,
            "+set", "si_name", f"Real {label} Pure",
            "+set", "si_usePass", "1",
            "+set", "g_password", JOIN_PASSWORD,
            "+set", "si_map", "mp/q4dm1",
            "+set", "si_autoJoin", "1",
            "+set", "si_gameType", "DM",
            "+set", "si_maxPlayers", "8",
            "+set", "si_allowVoting", "1",
            "+set", "net_allowCheats", "1",
            "+set", "developer", "1",
            "+spawnServer", "mp/q4dm1",
        ]
        ded_fh = ded_log.open("wb")
        ded_proc = subprocess.Popen(
            ded_cmd,
            cwd=str(ded_cwd),
            stdout=ded_fh,
            stderr=subprocess.STDOUT,
        )
        master = h.MockMasterServer({expected_proto: [("127.0.0.1", port)]})
        try:
            _wait_for_log(
                ded_log,
                lambda t: "Dedicated map ready: mp/q4dm1" in t,
                timeout_secs=35.0,
                proc=ded_proc,
            )

            play_ms = int(play_secs * 1000)
            half_ms = max(2000, play_ms // 2)
            cfg_lines = [
                "NETScan",
                "waitMsec 1500",
                "listServers",
                f"connect 127.0.0.1:{port}",
                "waitMsec 14000",
                "say \"hello from q4-metal pure e2e\"",
                "+forward",
                "+moveright",
                "+attack",
                f"waitMsec {half_ms}",
                "-attack",
                "-moveright",
                "-forward",
                "+moveleft",
                "+attack",
            ]
            if test_242_gating:
                cfg_lines.extend([
                    "ghost 1234",
                    "callvote preset duel",
                ])
            cfg_lines.extend([
                f"waitMsec {play_ms - half_ms + 1500}",
                "-attack",
                "-moveleft",
                f"exec {STOCK_PAK_CFG}",
                "testid #str_41487",
                "testid #str_600075",
                "waitMsec 500",
                "openq4_reportMPState",
                "disconnect",
                "waitMsec 2500",
                "net_clientOpenQ4242",
                "dir botfiles/characters .bot",
                "mapdb list",
                "quit",
            ])
            h.write_cfg(cli_save, "e2e_pure.cfg", cfg_lines)

            cli_cmd = h.build_client_cmd(
                client_bin,
                cli_base,
                cli_save,
                "e2e_pure.cfg",
                {
                    "fs_validateOfficialPaks": "1",
                    "g_allowAssetlessStartup": "0",
                    "net_master0": "127.0.0.1:1",
                    "net_masterCustom": f"127.0.0.1:{master.address[1]}",
                    "net_retailMaster": "",
                    "password": JOIN_PASSWORD,
                    "com_nextGameModule": "game_mp",
                    "com_hiddenWindowCap": "0",
                    "r_swapInterval": "0",
                    "ui_spectate": "Play",
                    "ui_autoJoin": "1",
                    "ui_retained": "1",
                },
            )
            rc, cli_log = h.run_client_until(
                cli_cmd,
                build_dir,
                h.make_client_env(deps_dir),
                root / "client.log",
                lambda _t: False,
                timeout_secs=play_secs + 45.0,
                expect_self_exit=True,
            )
            ded_text = ded_log.read_text(encoding="utf-8", errors="replace")

            assert rc == 0, f"[{label}] client exited {rc}:\n{cli_log[-3000:]}"

            cm_protos = {e["protocol"] for e in master.events if e["command"].lower() == "getservers"}
            want_proto_str = f"{expected_proto >> 16}.{expected_proto & 0xffff}"
            assert want_proto_str in cm_protos, f"[{label}] net_masterCustom did not query {want_proto_str}: {cm_protos}"
            assert f"[{expected_tag}] Real {label} Pure" in cli_log, (
                f"[{label}] missing [{expected_tag}] row in listServers:\n{cli_log[:4000]}"
            )

            assert "Mounted pure-compat pk4" in cli_log and expected_compat_pak_name in cli_log, (
                f"[{label}] expected pure-compat mount of {expected_compat_pak_name}:\n{cli_log[-3500:]}"
            )
            assert "restarting in pure mode" in cli_log, f"[{label}] expected pure restart:\n{cli_log[-3500:]}"

            if not (
                "received connect response from localhost:" in cli_log
                or "received connect response from 127.0.0.1:" in cli_log
            ):
                interesting_cli = "\n".join(
                    l for l in cli_log.splitlines()
                    if "Loading non pre-cached" not in l and any(k in l.lower() for k in ("pure", "decl", "checksum", "connect", "challenge", "2.42", "242", "reload", "restore", "str_", "protocol", "error", "disconnect", "reconnect", "pak0"))
                )
                interesting_ded = "\n".join(
                    l for l in ded_text.splitlines()
                    if "Loading non pre-cached" not in l and any(k in l.lower() for k in ("pure", "decl", "checksum", "connect", "challenge", "2.42", "str_", "protocol", "error", "client"))
                )
                raise AssertionError(
                    f"[{label}] missing connectResponse:\n=== CLI ===\n{interesting_cli[-3500:]}\n=== DED ===\n{interesting_ded[-3500:]}"
                )
            assert (
                "sending connect response to localhost:" in ded_text
                or "sending connect response to 127.0.0.1:" in ded_text
            ), f"[{label}] ded did not send connectResponse:\n{ded_text[-3500:]}"
            assert "passed pure checks" in ded_text, (
                f"[{label}] ded did not report passed pure checks:\n{ded_text[-3500:]}"
            )
            assert "client 0 connected." in ded_text, (
                f"[{label}] ded did not register client 0 connected:\n{ded_text[-3500:]}"
            )
            assert "mp/q4dm1" in cli_log, (
                f"[{label}] client did not enter mp/q4dm1:\n{cli_log[-3500:]}"
            )
            if "hello from q4-metal pure e2e" not in ded_text and "hello from q4-metal pure e2e" not in cli_log:
                interesting = "\n".join(
                    l for l in cli_log.splitlines()
                    if any(k in l.lower() for k in ("hello", "mpstate", "reportmp", "chat", "say", "spawn", "callvote", "ghost", "2.42", "242", "disconnect", "restore"))
                )
                raise AssertionError(
                    f"[{label}] chat message not echoed in live session:\nINTERESTING CLI:\n{interesting[-3500:]}\nDED:\n{ded_text[-2500:]}"
                )
            assert "spectate = 0" in ded_text, (
                f"[{label}] player never left spectate mode (expected spectate = 0 in ded log):\n{ded_text[-2500:]}"
            )
            assert "(spectating): hello from q4-metal pure e2e" not in ded_text and "(spectating): hello from q4-metal pure e2e" not in cli_log, (
                f"[{label}] client chatted while spectating instead of active play:\nCLI:\n{cli_log[-2000:]}\nDED:\n{ded_text[-2000:]}"
            )

            if test_242_gating:
                assert "entering openQ4242 mode" in cli_log or "net_clientOpenQ4242" in cli_log
                assert "Client 2.42 decl checksum: 0x845729af" in cli_log, (
                    f"[{label}] expected 0x845729af 2.42 decl checksum:\n{cli_log[-2500:]}"
                )
                assert "Unknown client->server reliable message" not in ded_text, (
                    f"[{label}] 2.43-only reliable leaked to 2.42 server:\n{ded_text[-2500:]}"
                )
            assert f"execing {STOCK_PAK_CFG}" in cli_log, (
                f"[{label}] commands from the mounted {expected_compat_pak_name} are blocked:\n{cli_log[-3000:]}"
            )
            assert "Waiting for 1 more player" in cli_log, (
                f"[{label}] #str_41487 did not resolve to 'Waiting for 1 more player':\n{cli_log[-3000:]}"
            )
            assert "Q4Max 240 (Bots OK)" in cli_log, (
                f"[{label}] #str_600075 did not resolve to 'Q4Max 240 (Bots OK)':\n{cli_log[-3000:]}"
            )
            for raw_id in ("#str_41487", "#str_600075"):
                leaked = [
                    line for line in cli_log.splitlines()
                    if raw_id in line and "testid " not in line
                ]
                assert not leaked, f"[{label}] raw {raw_id} leaked into client log: {leaked[:5]}"

            assert "Restoring default baseoq4 packs after pure-compat disconnect" in cli_log, (
                f"[{label}] missing pure-compat restore after disconnect:\n{cli_log[-3000:]}"
            )
            assert '"net_clientOpenQ4242" is:"0"' in cli_log, (
                f"[{label}] net_clientOpenQ4242 did not reset to 0 after disconnect:\n{cli_log[-2000:]}"
            )
            assert "q4ntum.bot" in cli_log, (
                f"[{label}] default 0.16.0 q4ntum.bot not visible after pure-compat restore:\n{cli_log[-2000:]}"
            )

            assert re.search(r"mp/e2e_custom .* duel", cli_log.rsplit("Restoring default baseoq4 packs", 1)[1]), (
                f"[{label}] custom map from the home q4base is not offered for Duel after the pure session:\n{cli_log[-2000:]}"
            )

            _check_no_wire_errors(f"{label} client", cli_log)
            _check_no_wire_errors(f"{label} server", ded_text)

            print(
                f"[e2e_openq4_pure] PASS {label}: masterCustom ({want_proto_str}) -> [{expected_tag}] -> "
                f"PURE_RESTART ({expected_compat_pak_name}) -> connectResponse -> mp/q4dm1 live play ({play_secs:.0f}s) -> "
                f"disconnect -> restored default 0.16.0 (0 wire/parse errors)"
            )
        finally:
            master.close()
            if ded_proc.poll() is None:
                ded_proc.terminate()
                try:
                    ded_proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    ded_proc.kill()
                    ded_proc.wait(timeout=5)
            ded_fh.close()


class _DropGetInfoUdpProxy:

    def __init__(self, target_host: str, target_port: int) -> None:
        self.target = (target_host, target_port)
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.bind(("127.0.0.1", 0))
        self.sock.settimeout(0.1)
        self.address = self.sock.getsockname()
        self.dropped_getinfo = 0
        self._stop = threading.Event()
        self._clients: dict[tuple[str, int], socket.socket] = {}
        self._thread = threading.Thread(target=self._run, daemon=True)
        self._thread.start()

    def _forward_back(self, client_addr: tuple[str, int], upstream: socket.socket) -> None:
        upstream.settimeout(0.1)
        while not self._stop.is_set():
            try:
                data, _ = upstream.recvfrom(65535)
            except socket.timeout:
                continue
            except OSError:
                break
            try:
                self.sock.sendto(data, client_addr)
            except OSError:
                break

    def _run(self) -> None:
        while not self._stop.is_set():
            try:
                data, addr = self.sock.recvfrom(65535)
            except socket.timeout:
                continue
            except OSError:
                break
            if len(data) >= 10 and data[:2] == b"\xff\xff" and data[2:10].lower().startswith(b"getinfo"):
                self.dropped_getinfo += 1
                continue
            upstream = self._clients.get(addr)
            if upstream is None:
                upstream = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
                upstream.bind(("127.0.0.1", 0))
                self._clients[addr] = upstream
                threading.Thread(target=self._forward_back, args=(addr, upstream), daemon=True).start()
            try:
                upstream.sendto(data, self.target)
            except OSError:
                pass

    def close(self) -> None:
        self._stop.set()
        try:
            self.sock.close()
        except OSError:
            pass
        for s in list(self._clients.values()):
            try:
                s.close()
            except OSError:
                pass
        self._thread.join(timeout=2.0)


def _run_direct_and_badprotocol_fallback(
    *,
    ded_bin: Path,
    ded_baseoq4: Path,
    ded_cwd: Path,
    client_bin: Path,
    build_dir: Path,
    deps_dir: Path,
    retail_dir: Path,
) -> None:
    port = h._alloc_free_udp_port()
    with tempfile.TemporaryDirectory(prefix="q4-pure-fallback-") as td:
        root = Path(td)
        ded_base = root / "ded-base"
        ded_save = root / "ded-save"
        ded_save.mkdir(parents=True, exist_ok=True)
        _stage_retail_q4base(retail_dir, ded_base / "q4base")
        os.symlink(ded_baseoq4, ded_base / "baseoq4")

        cli_base = root / "cli-base"
        cli_save = root / "cli-save"
        cli_save.mkdir(parents=True, exist_ok=True)
        _stage_retail_q4base(retail_dir, cli_base / "q4base")

        ded_log = root / "ded.log"
        ded_cmd = [
            "stdbuf", "-oL", "-eL",
            str(ded_bin),
            "+set", "fs_basepath", str(ded_base),
            "+set", "fs_savepath", str(ded_save),
            "+set", "net_LANServer", "1",
            "+set", "net_enableIPv4", "1",
            "+set", "net_enableIPv6", "0",
            "+set", "net_ip", "127.0.0.1",
            "+set", "net_port", str(port),
            "+set", "si_pure", "1",
            "+set", "g_autoExecAfterMapLoad", KEEP_EMPTY_SERVER_RUNNING,
            "+set", "si_name", "Real v0.15.0 Fallback",
            "+set", "si_map", "mp/q4dm1",
            "+set", "si_autoJoin", "1",
            "+set", "si_gameType", "DM",
            "+set", "si_maxPlayers", "8",
            "+set", "developer", "1",
            "+spawnServer", "mp/q4dm1",
        ]
        ded_fh = ded_log.open("wb")
        ded_proc = subprocess.Popen(
            ded_cmd,
            cwd=str(ded_cwd),
            stdout=ded_fh,
            stderr=subprocess.STDOUT,
        )
        proxy = _DropGetInfoUdpProxy("127.0.0.1", port)
        unused_master = h.MockMasterServer({PROTOCOL_242: [("127.0.0.1", port)]})
        try:
            _wait_for_log(
                ded_log,
                lambda t: "Dedicated map ready: mp/q4dm1" in t,
                timeout_secs=35.0,
                proc=ded_proc,
            )
            cfg_lines = [
                "NETScan",
                "waitMsec 1000",
                f"connect 127.0.0.1:{proxy.address[1]}",
                "waitMsec 14000",
                "disconnect",
                "waitMsec 2500",
                "net_clientOpenQ4242",
                "dir botfiles/characters .bot",
                "quit",
            ]
            h.write_cfg(cli_save, "e2e_fallback.cfg", cfg_lines)
            cli_cmd = h.build_client_cmd(
                client_bin,
                cli_base,
                cli_save,
                "e2e_fallback.cfg",
                {
                    "fs_validateOfficialPaks": "1",
                    "g_allowAssetlessStartup": "0",
                    "net_master0": "127.0.0.1:1",
                    "net_masterCustom": "",
                    "net_retailMaster": "",
                    "com_nextGameModule": "game_mp",
                    "com_hiddenWindowCap": "0",
                    "r_swapInterval": "0",
                    "ui_spectate": "Play",
                    "ui_autoJoin": "1",
                    "ui_retained": "1",
                },
            )
            rc, cli_log = h.run_client_until(
                cli_cmd,
                build_dir,
                h.make_client_env(deps_dir),
                root / "client.log",
                lambda _t: False,
                timeout_secs=45.0,
                expect_self_exit=True,
            )
            ded_text = ded_log.read_text(encoding="utf-8", errors="replace")
            assert rc == 0, f"[fallback] client exited {rc}:\n{cli_log[-3000:]}"
            assert len(unused_master.events) == 0, f"[fallback] disabled custom master got traffic: {unused_master.events}"
            assert proxy.dropped_getinfo >= 1, "[fallback] proxy did not intercept getInfo probe"
            assert "reported protocol 2.42 - retrying in openQ4242 mode" in cli_log, (
                f"[fallback] missing BADPROTOCOL 2.42 fallback log:\n{cli_log[-3500:]}"
            )
            assert "passed pure checks" in ded_text and "client 0 connected." in ded_text, (
                f"[fallback] ded did not accept client after BADPROTOCOL fallback:\n{ded_text[-3000:]}"
            )
            assert "Restoring default baseoq4 packs after pure-compat disconnect" in cli_log
            assert '"net_clientOpenQ4242" is:"0"' in cli_log
            assert "q4ntum.bot" in cli_log
            _check_no_wire_errors("fallback client", cli_log)
            _check_no_wire_errors("fallback server", ded_text)
            print(
                f"[e2e_openq4_pure] PASS fallback+optout: net_masterCustom '' (0 pkts), "
                f"getInfo dropped ({proxy.dropped_getinfo}x) -> BADPROTOCOL 2.42 fallback -> "
                f"PURE_RESTART -> client 0 connected -> disconnect -> restored default 0.16.0"
            )
        finally:
            proxy.close()
            unused_master.close()
            if ded_proc.poll() is None:
                ded_proc.terminate()
                try:
                    ded_proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    ded_proc.kill()
                    ded_proc.wait(timeout=5)
            ded_fh.close()


def _run_direct_getinfo_and_server_switch(
    *,
    ded015_bin: Path,
    ded015_baseoq4: Path,
    ded015_cwd: Path,
    ded016_bin: Path,
    ded016_baseoq4: Path,
    ded016_cwd: Path,
    client_bin: Path,
    build_dir: Path,
    deps_dir: Path,
    retail_dir: Path,
) -> None:
    port_015 = h._alloc_free_udp_port()
    port_016 = h._alloc_free_udp_port()
    while port_016 == port_015:
        port_016 = h._alloc_free_udp_port()

    with tempfile.TemporaryDirectory(prefix="q4-pure-switch-") as td:
        root = Path(td)
        ded15_base, ded15_save = root / "ded15-base", root / "ded15-save"
        ded16_base, ded16_save = root / "ded16-base", root / "ded16-save"
        cli_base, cli_save = root / "cli-base", root / "cli-save"
        for d in (ded15_save, ded16_save, cli_save):
            d.mkdir(parents=True, exist_ok=True)
        _stage_retail_q4base(retail_dir, ded15_base / "q4base")
        os.symlink(ded015_baseoq4, ded15_base / "baseoq4")
        _stage_retail_q4base(retail_dir, ded16_base / "q4base")
        os.symlink(ded016_baseoq4, ded16_base / "baseoq4")
        _stage_retail_q4base(retail_dir, cli_base / "q4base")

        def start_ded(bin_path: Path, base: Path, save: Path, cwd: Path, port: int, name: str, log_path: Path):
            fh = log_path.open("wb")
            proc = subprocess.Popen(
                [
                    "stdbuf", "-oL", "-eL",
                    str(bin_path),
                    "+set", "fs_basepath", str(base),
                    "+set", "fs_savepath", str(save),
                    "+set", "net_LANServer", "1",
                    "+set", "net_enableIPv4", "1",
                    "+set", "net_enableIPv6", "0",
                    "+set", "net_ip", "127.0.0.1",
                    "+set", "net_port", str(port),
                    "+set", "si_pure", "1",
                    "+set", "g_autoExecAfterMapLoad", KEEP_EMPTY_SERVER_RUNNING,
                    "+set", "si_name", name,
                    "+set", "si_map", "mp/q4dm1",
                    "+set", "si_autoJoin", "1",
                    "+set", "si_gameType", "DM",
                    "+set", "si_maxPlayers", "8",
                    "+set", "developer", "1",
                    "+spawnServer", "mp/q4dm1",
                ],
                cwd=str(cwd),
                stdout=fh,
                stderr=subprocess.STDOUT,
            )
            return proc, fh

        ded15_log = root / "ded15.log"
        ded16_log = root / "ded16.log"
        ded15_proc, ded15_fh = start_ded(ded015_bin, ded15_base, ded15_save, ded015_cwd, port_015, "Direct 0.15 Pure", ded15_log)
        ded16_proc, ded16_fh = start_ded(ded016_bin, ded16_base, ded16_save, ded016_cwd, port_016, "Switch 0.16 Pure", ded16_log)
        try:
            _wait_for_log(ded15_log, lambda t: "Dedicated map ready: mp/q4dm1" in t, 35.0, ded15_proc)
            _wait_for_log(ded16_log, lambda t: "Dedicated map ready: mp/q4dm1" in t, 35.0, ded16_proc)

            cfg_lines = [
                f"connect 127.0.0.1:{port_015}",
                "waitMsec 14000",
                "say \"active on 2.42 before switch\"",
                "waitMsec 1500",
                f"connect 127.0.0.1:{port_016}",
                "waitMsec 14000",
                "say \"active on 2.43 after switch\"",
                "waitMsec 1500",
                "disconnect",
                "waitMsec 2500",
                "net_clientOpenQ4242",
                "dir botfiles/characters .bot",
                "quit",
            ]
            h.write_cfg(cli_save, "e2e_switch.cfg", cfg_lines)
            cli_cmd = h.build_client_cmd(
                client_bin,
                cli_base,
                cli_save,
                "e2e_switch.cfg",
                {
                    "fs_validateOfficialPaks": "1",
                    "g_allowAssetlessStartup": "0",
                    "net_master0": "127.0.0.1:1",
                    "net_masterCustom": "",
                    "net_retailMaster": "",
                    "com_nextGameModule": "game_mp",
                    "com_hiddenWindowCap": "0",
                    "r_swapInterval": "0",
                    "ui_spectate": "Play",
                    "ui_autoJoin": "1",
                    "ui_retained": "1",
                },
            )
            rc, cli_log = h.run_client_until(
                cli_cmd,
                build_dir,
                h.make_client_env(deps_dir),
                root / "client.log",
                lambda _t: False,
                timeout_secs=65.0,
                expect_self_exit=True,
            )
            ded15_text = ded15_log.read_text(encoding="utf-8", errors="replace")
            ded16_text = ded16_log.read_text(encoding="utf-8", errors="replace")

            assert rc == 0, f"[switch] client exited {rc}:\n{cli_log[-3000:]}"
            assert "uses openQ4 0.15 protocol 2.42 - entering openQ4242 mode" in cli_log, (
                f"[switch] missing direct getInfo -> openQ4242 log:\n{cli_log[-3500:]}"
            )
            assert "passed pure checks" in ded15_text and "client 0 connected." in ded15_text and "spectate = 0" in ded15_text, (
                f"[switch] v0.15.0 ded did not accept active player:\n{ded15_text[-2500:]}"
            )
            assert "Restoring default baseoq4 packs before connecting to" in cli_log, (
                f"[switch] ConnectToServer did not restore default packs before switching servers:\n{cli_log[-3500:]}"
            )
            assert "passed pure checks" in ded16_text and "client 0 connected." in ded16_text and "spectate = 0" in ded16_text, (
                f"[switch] stock 0.16.0 ded did not accept switched player:\n{ded16_text[-2500:]}"
            )
            assert "active on 2.42 before switch" in ded15_text or "active on 2.42 before switch" in cli_log
            assert "active on 2.43 after switch" in ded16_text or "active on 2.43 after switch" in cli_log
            assert "(spectating): active on 2.42 before switch" not in ded15_text and "(spectating): active on 2.42 before switch" not in cli_log
            assert "(spectating): active on 2.43 after switch" not in ded16_text and "(spectating): active on 2.43 after switch" not in cli_log
            assert '"net_clientOpenQ4242" is:"0"' in cli_log
            assert "q4ntum.bot" in cli_log
            _check_no_wire_errors("switch client", cli_log)
            _check_no_wire_errors("switch ded015", ded15_text)
            _check_no_wire_errors("switch ded016", ded16_text)
            print(
                "[e2e_openq4_pure] PASS direct+switch: direct connect (getInfo -> 2.42, spectate=0) -> "
                "mid-session connect to 2.43 pure (pre-InitPort restore -> spectate=0) -> disconnect -> restored default 0.16.0"
            )
        finally:
            for proc, fh in ((ded15_proc, ded15_fh), (ded16_proc, ded16_fh)):
                if proc.poll() is None:
                    proc.terminate()
                    try:
                        proc.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        proc.kill()
                        proc.wait(timeout=5)
                fh.close()


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--q4m-work", type=Path, default=Path("work/q4m"))
    parser.add_argument("--retail-dir", type=Path, default=Path.home() / ".cache" / "q4-metal" / "retail-data")
    parser.add_argument("--v015-dir", type=Path, default=Path.home() / ".cache" / "q4-metal" / "tmp-369" / "v0150-linux")
    parser.add_argument("--stock16-ded", type=Path, default=None, help="Path to stock 0.16.0 openQ4-ded_x64 binary")
    parser.add_argument("--stock16-baseoq4", type=Path, default=None, help="Path to stock 0.16.0 baseoq4 dir")
    parser.add_argument("--play-secs", type=float, default=16.0)
    parser.add_argument("--only", choices=("all", "015", "016", "fallback", "switch"), default="all")
    args = parser.parse_args()

    client_bin, build_dir, deps_dir, _ = h.resolve_q4m_paths(args.q4m_work.resolve())

    if args.only in ("all", "015"):
        ded_015 = args.v015_dir / "openQ4-ded_x64"
        baseoq4_015 = args.v015_dir / "baseoq4"
        assert ded_015.is_file(), f"missing v0.15.0 ded: {ded_015}"
        assert (baseoq4_015 / "pak0.pk4").is_file(), f"missing v0.15.0 pak0.pk4 in {baseoq4_015}"
        _run_pure_ded_session(
            label="v0.15.0 (2.42)",
            expected_proto=PROTOCOL_242,
            expected_tag="openQ4 0.15",
            expected_compat_pak_name="pak0-0.15.0.pk4",
            ded_bin=ded_015,
            ded_baseoq4=baseoq4_015,
            ded_cwd=args.v015_dir,
            client_bin=client_bin,
            build_dir=build_dir,
            deps_dir=deps_dir,
            retail_dir=args.retail_dir,
            play_secs=args.play_secs,
            test_242_gating=True,
        )

    if args.only in ("all", "fallback"):
        ded_015 = args.v015_dir / "openQ4-ded_x64"
        baseoq4_015 = args.v015_dir / "baseoq4"
        assert ded_015.is_file(), f"missing v0.15.0 ded: {ded_015}"
        _run_direct_and_badprotocol_fallback(
            ded_bin=ded_015,
            ded_baseoq4=baseoq4_015,
            ded_cwd=args.v015_dir,
            client_bin=client_bin,
            build_dir=build_dir,
            deps_dir=deps_dir,
            retail_dir=args.retail_dir,
        )

    if args.only in ("all", "016"):
        assert args.stock16_ded is not None and args.stock16_ded.is_file(), "pass --stock16-ded for 0.16.0 pure test"
        assert args.stock16_baseoq4 is not None and (args.stock16_baseoq4 / "pak0.pk4").is_file(), "pass --stock16-baseoq4"
        _run_pure_ded_session(
            label="stock 0.16.0 (2.43)",
            expected_proto=PROTOCOL_243,
            expected_tag="openQ4",
            expected_compat_pak_name="pak0-0.16.0-stock.pk4",
            ded_bin=args.stock16_ded,
            ded_baseoq4=args.stock16_baseoq4,
            ded_cwd=args.stock16_ded.parent,
            client_bin=client_bin,
            build_dir=build_dir,
            deps_dir=deps_dir,
            retail_dir=args.retail_dir,
            play_secs=args.play_secs,
            test_242_gating=False,
        )

    if args.only in ("all", "switch"):
        ded_015 = args.v015_dir / "openQ4-ded_x64"
        baseoq4_015 = args.v015_dir / "baseoq4"
        assert ded_015.is_file(), f"missing v0.15.0 ded: {ded_015}"
        assert args.stock16_ded is not None and args.stock16_ded.is_file(), "pass --stock16-ded for switch test"
        assert args.stock16_baseoq4 is not None and (args.stock16_baseoq4 / "pak0.pk4").is_file(), "pass --stock16-baseoq4"
        _run_direct_getinfo_and_server_switch(
            ded015_bin=ded_015,
            ded015_baseoq4=baseoq4_015,
            ded015_cwd=args.v015_dir,
            ded016_bin=args.stock16_ded,
            ded016_baseoq4=args.stock16_baseoq4,
            ded016_cwd=args.stock16_ded.parent,
            client_bin=client_bin,
            build_dir=build_dir,
            deps_dir=deps_dir,
            retail_dir=args.retail_dir,
        )

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
