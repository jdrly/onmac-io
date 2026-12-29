#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later

from __future__ import annotations

import io
import json
import os
import random
import socket
import struct
import tempfile
import threading
import time
import unittest
import zipfile
from pathlib import Path

from tools.q4proto.mock_server_285 import (
    DEFAULT_PURE_PAKS,
    MockServer285,
    RETAIL_CLIENT_DATA_CHECKSUM,
    RETAIL_Q4MP_GAME_PAK_WIN,
    build_info_response,
    build_server_reliable_applysnapshot,
    build_server_reliable_client_tags,
    build_server_reliable_clientinfo,
    build_server_reliable_disconnect,
    build_server_reliable_entergame,
    build_server_reliable_game,
    build_server_reliable_resend_userinfo,
    build_server_reliable_syncedcvars,
    build_server_unreliable_gameinit,
    build_server_unreliable_ping,
    build_server_unreliable_snapshot,
)
from tools.q4proto.q4proto_proxy import (
    BitReader,
    BitWriter,
    CONNECTIONLESS_ID,
    FRAGMENT_BIT,
    FRAGMENT_SIZE,
    GAME_PAK_SLOTS,
    MAX_CLIENTS,
    MAX_ENTITIES,
    NDMO_IDENT,
    NDMO_VERSION,
    PROTOCOL_285,
    PVS_WORDS,
    ProtocolError,
    Q4ProtoSessionDecoder,
    Q4ProtoUDPProxy,
    REDACTED,
    RetailChannelDecoder,
    SERVER_DL_LIST,
    SERVER_DL_NONE,
    SERVER_DL_REDIRECT,
    SERVER_PAK_NO,
    SERVER_PAK_YES,
    USERCMD_BACKUP,
    decode_reliable_body,
    build_challenge_response,
    build_connect,
    build_connect_response,
    build_download_info_list,
    build_download_info_none,
    build_download_info_redirect,
    build_download_request,
    build_get_info,
    build_get_servers,
    build_oob,
    build_print,
    build_pure_client,
    build_retail_challenge,
    build_retail_pure_server,
    decode_oob,
    decode_retail_usercmd_delta,
    decode_zero_run,
    encode_retail_usercmd_delta,
    encode_zero_run,
    pack_retail_channel_message,
    parse_ndmo85,
    pk4_checksum,
    summarize_q4pcap,
    u32_hex,
)


def _demo_write_str(buf: bytearray, text: str) -> None:
    raw = text.encode("latin-1")
    buf.extend(struct.pack("<i", len(raw)))
    buf.extend(raw)


def _demo_write_dict(buf: bytearray, mapping: dict[str, str]) -> None:
    buf.extend(struct.pack("<i", len(mapping)))
    for k, v in mapping.items():
        _demo_write_str(buf, k)
        _demo_write_str(buf, v)


def _build_synthetic_ndmo85(
    server_demo: bool = True,
    client_data_checksum: int = RETAIL_CLIENT_DATA_CHECKSUM,
    server_id: int = 10183,
    game_init_id: int = 344449,
) -> bytes:
    body = bytearray()
    _demo_write_str(body, "")
    _demo_write_str(body, "q4mp")
    body.extend(struct.pack("<i", len(DEFAULT_PURE_PAKS)))
    for cksum, name in DEFAULT_PURE_PAKS:
        _demo_write_str(body, name)
        body.extend(struct.pack("<i", cksum))
    body.extend(struct.pack("<i", 2 if server_demo else 0))
    for slot in range(GAME_PAK_SLOTS):
        if slot == 0:
            _demo_write_str(body, "q4mp/game000.pk4")
            body.extend(struct.pack("<i", RETAIL_Q4MP_GAME_PAK_WIN))
        else:
            _demo_write_str(body, "")
            body.extend(struct.pack("<i", 0))

    body.append(1 if server_demo else 0)
    client_num = MAX_CLIENTS if server_demo else 2
    fields = [client_data_checksum, 1000, 0 if server_demo else 24302, client_num, 0, 0, 1]
    body.extend(struct.pack("<7i", *fields))
    body.extend(b"\x7f\x00\x00\x01")
    body.extend(struct.pack("<H", 28004))
    rest = [server_id, 0x11223344, 0, 0, 10, 160, game_init_id, 10, 160, 0]
    body.extend(struct.pack("<10i", *rest))

    if not server_demo:
        body.extend(struct.pack("<i", -1) * (MAX_CLIENTS * USERCMD_BACKUP))

    body.extend(struct.pack("<iii", 0, 0, 0))
    body.extend(struct.pack("<iiii", 0, 0, 0, 0))

    for i in range(MAX_CLIENTS):
        _demo_write_dict(body, {"ui_name": "Tester"} if i == 2 else {})
    _demo_write_dict(body, {"si_map": "mp/q4dm7", "si_fps": "60", "si_pure": "1"})
    _demo_write_dict(body, {"g_knockback": "1000"})

    if not server_demo:
        body.extend(b"\x00" * MAX_ENTITIES)
        body.extend(b"\x00" * (MAX_CLIENTS * PVS_WORDS * 4))

    body.extend(struct.pack("<i", 1))
    body.extend(struct.pack("<ii", 2, 1001))

    if not server_demo:
        body.extend(struct.pack("<i", 0))

    for msg_bytes in (b"\x01\x02\x03\x04", b"\x05\x06\x07\x08"):
        body.extend(struct.pack("<i", len(msg_bytes)))
        body.extend(msg_bytes)

    rel_game = bytes([6, 0x0A, 0x0B, 0x0C])
    rel_apply = build_server_reliable_applysnapshot(1)
    unrel_snap = build_server_unreliable_snapshot(game_init_id, 1, 11, 176, 0, 0, b"\xAA\xBB\xCC\xDD")
    pkt1 = pack_retail_channel_message(server_id, 1, 0, [(1, rel_game), (2, rel_apply)], unrel_snap)[0]
    unrel_snap2 = build_server_unreliable_snapshot(game_init_id, 2, 12, 192, 0, 0, b"\x11\x22\x33\x44")
    pkt2 = pack_retail_channel_message(server_id, 2, 0, [], unrel_snap2)[0]

    for ts, pkt in ((1016, pkt1), (1032, pkt2)):
        body.extend(struct.pack("<ii", ts, len(pkt)))
        body.extend(pkt)
    body.extend(struct.pack("<i", 0))

    usercmd_start = 16 + len(body)
    if not server_demo:
        body.extend(struct.pack("<iiiih3bhhh2B", 11, 176, 1016, 0, 1, 127, 0, 0, 10, 20, 0, 0, 0))
    body.extend(struct.pack("<i", -1))

    header = struct.pack("<4i", NDMO_IDENT, NDMO_VERSION, PROTOCOL_285, usercmd_start)
    return header + bytes(body)


class TestOOBCodecs(unittest.TestCase):
    def test_get_servers_and_servers_list(self) -> None:
        req = build_get_servers(PROTOCOL_285, "q4mp", (0, 1, 2))
        dec = decode_oob(req)
        self.assertEqual(dec["command"], "getServers")
        self.assertEqual(dec["protocol"], "2.85")
        self.assertEqual(dec["fs_game"], "q4mp")
        self.assertEqual(dec["filters"], [0, 1, 2])

        resp = build_oob("servers", bytes([2, 56, 99, 191]) + struct.pack("<H", 28004) + bytes([74, 91, 114, 56]) + struct.pack("<H", 28004))
        dec_resp = decode_oob(resp)
        self.assertEqual(dec_resp["server_count"], 2)
        self.assertEqual(dec_resp["servers"], ["2.56.99.191:28004", "74.91.114.56:28004"])

    def test_info_response_q4_trailer_and_sanitization(self) -> None:
        pkt = build_info_response(
            0x51510002,
            {"si_version": "Quake4  V1.4.2 linux-x86 Jun 15 2007", "fs_game": "q4mp", "si_fps": "90"},
            players=[
                {"slot": 0, "ping": 22, "rate": 25000, "name": "SecretPlayerName", "clan": "[CLAN]"},
                {"slot": 1, "ping": 15, "rate": 25000, "name": "NoClanPlayer"},
            ],
            os_mask=7,
            q4_gametype="dm",
            q4_flags=b"\x00\x01",
        )
        san = decode_oob(pkt, sanitize=True)
        self.assertEqual(san["protocol"], "2.85")
        self.assertEqual(san["os_mask"], 7)
        self.assertEqual(san["q4_gametype"], "dm")
        self.assertEqual(san["q4_flags"], [0, 1])
        self.assertEqual(san["player_count"], 2)
        self.assertEqual(san["players"][0]["name"], REDACTED)
        self.assertEqual(san["players"][0]["clan"], REDACTED)
        self.assertEqual(san["players"][1]["name"], REDACTED)
        self.assertEqual(san["players"][1]["clan"], "")
        self.assertNotIn("SecretPlayerName", json.dumps(san))
        self.assertNotIn("[CLAN]", json.dumps(san))

    def test_info_response_retail_bot_clan_preserves_os_mask(self) -> None:
        raw_bot_info = (
            b"\xff\xffinfoResponse\x00"
            + struct.pack("<iI", 0x12345678, PROTOCOL_285)
            + b"fs_game\x00q4max\x00si_name\x00Q4Max240\x00gamename\x00Q4MAX 0.82\x00\x00\x00"
            + b"\x05\x00\x00\x50\xc3\x00\x00Uber Pro\x00[BOT]\x00"
            + b"\x06\x00\x00\x50\xc3\x00\x00Anderson\x00[BOT]\x00"
            + b"\x20"
            + struct.pack("<i", 7)
            + b"dm\x00\x00\x01"
        )
        dec = decode_oob(raw_bot_info, sanitize=False)
        self.assertEqual(dec["protocol"], "2.85")
        self.assertEqual(dec["os_mask"], 7)
        self.assertEqual(dec["player_count"], 2)
        self.assertEqual(dec["players"][0]["slot"], 5)
        self.assertEqual(dec["players"][0]["name"], "Uber Pro")
        self.assertEqual(dec["players"][0]["clan"], "[BOT]")
        self.assertEqual(dec["players"][1]["slot"], 6)
        self.assertEqual(dec["players"][1]["name"], "Anderson")
        self.assertEqual(dec["players"][1]["clan"], "[BOT]")
        self.assertEqual(dec["q4_gametype"], "dm")
        self.assertEqual(dec["q4_flags"], [0, 1])

        raw_243_info = (
            b"\xff\xffinfoResponse\x00"
            + struct.pack("<iI", 0x12345678, (2 << 16) | 43)
            + b"fs_game\x00baseoq4\x00si_name\x00OpenQ4 Server\x00\x00\x00"
            + b"\x00\x0f\x00\xa8\x61\x00\x00Marine\x00"
            + b"\x20"
            + struct.pack("<i", 7)
        )
        dec_243 = decode_oob(raw_243_info, sanitize=False)
        self.assertEqual(dec_243["protocol"], "2.43")
        self.assertEqual(dec_243["os_mask"], 7)
        self.assertEqual(dec_243["player_count"], 1)
        self.assertEqual(dec_243["players"][0]["name"], "Marine")
        self.assertNotIn("clan", dec_243["players"][0])

    def test_challenge_and_challenge_response_exact_layout(self) -> None:
        ch_req = build_retail_challenge(12345, 0)
        dec_req = decode_oob(ch_req)
        self.assertEqual(dec_req["client_id"], 12345)
        self.assertTrue(dec_req["retail_5byte"])
        self.assertEqual(dec_req["is_dedicated"], 0)

        ch_resp = build_challenge_response(0x16C3114F, 4367, "", "q4mp")
        self.assertEqual(len(ch_resp), 32)
        dec_resp = decode_oob(ch_resp)
        self.assertEqual(dec_resp["challenge"], "0x16c3114f")
        self.assertEqual(dec_resp["server_id"], 4367)
        self.assertEqual(dec_resp["fs_game_base"], "")
        self.assertEqual(dec_resp["fs_game"], "q4mp")
        self.assertEqual(dec_resp["trailing_bytes"], 0)

    def test_connect_and_auth_redaction(self) -> None:
        fake_guid = "TESTGUID999"
        fake_pass = "supersecretpw"
        pkt = build_connect(PROTOCOL_285, 0, RETAIL_CLIENT_DATA_CHECKSUM, 0x16C3114F, 12345, 25000, fake_guid, fake_pass, 0)
        san = decode_oob(pkt, sanitize=True)
        self.assertEqual(san["protocol"], "2.85")
        self.assertEqual(san["os"], 0)
        self.assertEqual(san["client_data_checksum"], RETAIL_CLIENT_DATA_CHECKSUM)
        self.assertEqual(san["client_data_checksum_hex"], "0x3b164158")
        self.assertTrue(san["guid_present"])
        self.assertEqual(san["guid"], REDACTED)
        self.assertEqual(san["password"], REDACTED)
        blob = json.dumps(san)
        self.assertNotIn(fake_guid, blob)
        self.assertNotIn(fake_pass, blob)

        w_ga = BitWriter()
        w_ga.write_short(CONNECTIONLESS_ID)
        w_ga.write_string("gameAuth")
        w_ga.write_long(PROTOCOL_285)
        w_ga.write_byte(1)
        w_ga.write_string("AAAA-BBBB-CCCC-DDDD")
        w_ga.write_byte(0)
        w_ga.write_string("")
        dec_ga = decode_oob(w_ga.to_bytes(), sanitize=True)
        self.assertEqual(dec_ga["command"], "gameAuth")
        self.assertTrue(dec_ga["cdkey_present"])
        self.assertEqual(dec_ga["cdkey"], REDACTED)
        self.assertNotIn("AAAA-BBBB-CCCC-DDDD", json.dumps(dec_ga))

        w_sa = BitWriter()
        w_sa.write_short(CONNECTIONLESS_ID)
        w_sa.write_string("srvAuth")
        w_sa.write_long(PROTOCOL_285)
        w_sa.write_data(bytes([203, 0, 113, 42]))
        w_sa.write_ushort(28004)
        w_sa.write_long(12345)
        w_sa.write_string(fake_guid)
        dec_sa = decode_oob(w_sa.to_bytes(), sanitize=True)
        self.assertEqual(dec_sa["phase"], "connect")
        self.assertEqual(dec_sa["client_addr"], REDACTED)
        self.assertEqual(dec_sa["guid"], REDACTED)
        self.assertNotIn(fake_guid, json.dumps(dec_sa))
        self.assertNotIn("203.0.113.42", json.dumps(dec_sa))

        w_ak = BitWriter()
        w_ak.write_short(CONNECTIONLESS_ID)
        w_ak.write_string("authKey")
        w_ak.write_byte(1)
        w_ak.write_string(fake_guid)
        dec_ak = decode_oob(w_ak.to_bytes(), sanitize=True)
        self.assertEqual(dec_ak["command"], "authKey")
        self.assertEqual(dec_ak["auth_ok"], 1)
        self.assertEqual(dec_ak["guid"], REDACTED)
        self.assertNotIn(fake_guid, json.dumps(dec_ak))

        w_rcon = BitWriter()
        w_rcon.write_short(CONNECTIONLESS_ID)
        w_rcon.write_string("rcon")
        w_rcon.write_string("rcon_secret_pw")
        w_rcon.write_string("g_password another_secret")
        dec_rcon = decode_oob(w_rcon.to_bytes(), sanitize=True)
        self.assertEqual(dec_rcon["command"], "rcon")
        self.assertEqual(dec_rcon["password"], REDACTED)
        self.assertEqual(dec_rcon["rcon_command"], REDACTED)
        self.assertNotIn("rcon_secret_pw", json.dumps(dec_rcon))
        self.assertNotIn("another_secret", json.dumps(dec_rcon))

    def test_pure_server_retail_and_checksum_only(self) -> None:
        retail_pkt = build_retail_pure_server(DEFAULT_PURE_PAKS, [RETAIL_Q4MP_GAME_PAK_WIN])
        dec = decode_oob(retail_pkt)
        self.assertEqual(dec["format"], "retail_285")
        self.assertEqual(len(dec["paks"]), len(DEFAULT_PURE_PAKS))
        self.assertEqual(dec["paks"][0]["name"], "q4base/pak022.pk4")
        self.assertEqual(dec["paks"][0]["checksum_hex"], "0x4e390eec")
        self.assertEqual(dec["game_paks"][0]["checksum_hex"], "0x540bbe81")
        self.assertEqual(dec["trailing_bytes"], 0)

        w = BitWriter()
        w.write_short(CONNECTIONLESS_ID)
        w.write_string("pureServer")
        w.write_long(0x4E390EEC)
        w.write_long(0)
        w.write_long(0x68FB90B1)
        dec_d3 = decode_oob(w.to_bytes())
        self.assertEqual(dec_d3["format"], "checksum_only")
        self.assertEqual(dec_d3["paks"][0]["checksum_hex"], "0x4e390eec")
        self.assertEqual(dec_d3["game_paks"][0]["checksum_hex"], "0x68fb90b1")

    def test_print_and_authrequired(self) -> None:
        ar = decode_oob(build_oob("authrequired"))
        self.assertEqual(ar["command"], "authrequired")
        self.assertEqual(ar["trailing_bytes"], 0)

        pr = decode_oob(build_print(0, "#str_107204"))
        self.assertEqual(pr["opcode"], 0)
        self.assertEqual(pr["opcode_name"], "MISC")
        self.assertEqual(pr["text"], "#str_107204")

        deny = decode_oob(build_print(3, "Invalid password", game_deny_reply=2))
        self.assertEqual(deny["opcode_name"], "GAMEDENY")
        self.assertEqual(deny["game_deny_reply"], 2)
        self.assertEqual(deny["text"], "Invalid password")


class TestZeroRunAndChannel(unittest.TestCase):
    def test_zero_run_roundtrip_edge_cases(self) -> None:
        rng = random.Random(285)
        cases = [
            b"",
            b"\x00",
            b"\x00" * 17,
            b"\x00" * 512,
            b"\xff" * 64,
            b"\x88" * 200,
            bytes(range(256)),
            bytes(rng.getrandbits(8) for _ in range(1337)),
        ]
        for sample in cases:
            encoded = encode_zero_run(sample)
            decoded = decode_zero_run(encoded, len(sample))
            self.assertEqual(decoded, sample)

    def test_zero_run_rejects_truncated_and_invalid_size(self) -> None:
        with self.assertRaises(ProtocolError):
            decode_zero_run(b"", 4)
        with self.assertRaises(ProtocolError):
            decode_zero_run(b"\x00", 20000)

    def test_channel_commits_only_delivered_userinfo(self) -> None:
        dec = RetailChannelDecoder("s2c")
        info = build_server_reliable_clientinfo(2, False, 1, {"ui_name": "current"})
        stale = build_server_reliable_clientinfo(2, False, 2, {"ui_name": "stale"})
        dec.feed(pack_retail_channel_message(1, 1, 0, [(1, info)], b"")[0])
        dec.feed(pack_retail_channel_message(1, 2, 0, [(1, stale), (3, stale)], b"")[0])
        self.assertEqual(dec.user_info_cache[2]["ui_name"], "current")
        with self.assertRaises(ProtocolError):
            dec.feed(pack_retail_channel_message(1, 9, 0, [(2, stale), (3, b"\x02")], b"")[0])
        self.assertEqual(dec.user_info_cache[2]["ui_name"], "current")
        self.assertEqual(dec.reliable_last, 1)
        self.assertEqual(dec.incoming_sequence, 2)
        self.assertEqual(dec.feed(build_oob("x"))["command"], "x")

    def test_channel_fragmentation_reassembly_and_exact_boundary(self) -> None:
        decoder = RetailChannelDecoder(direction="s2c", expected_id=0x110F)
        big_snap = build_server_unreliable_snapshot(344449, 1, 100, 1100, 0, 0, bytes((i * 19 + 7) & 0xFF for i in range(3200)))
        rel_ci = build_server_reliable_clientinfo(2, False, 0xCAFEBABE, {"ui_name": "P2", "ui_team": "Marine"})
        rel_sc = build_server_reliable_syncedcvars({"si_fps": "90"})
        rel_eg = build_server_reliable_entergame()
        datagrams = pack_retail_channel_message(
            channel_id=0x110F,
            sequence=1,
            reliable_ack=0,
            reliables=[(1, rel_ci), (2, rel_sc), (3, rel_eg)],
            unreliable_payload=big_snap,
        )
        self.assertGreaterEqual(len(datagrams), 3)
        for dgram in datagrams[:-1]:
            rec = decoder.feed(dgram)
            self.assertEqual(rec["status"], "fragment_buffered")
        final = decoder.feed(datagrams[-1])
        self.assertEqual(final["status"], "decoded")
        self.assertTrue(final["fragmented"])
        self.assertEqual([r["name"] for r in final["reliables"]], ["CLIENTINFO", "SYNCEDCVARS", "ENTERGAME"])
        self.assertEqual(final["reliables"][0]["client_num"], 2)
        self.assertEqual(final["reliables"][0]["checksum"], "0xcafebabe")
        self.assertNotIn("user_info", final["reliables"][0])
        self.assertNotIn("P2", json.dumps(final))
        self.assertEqual(final["reliables"][1]["cvars"]["si_fps"], "90")
        self.assertEqual(final["unreliable"]["name"], "SNAPSHOT")
        self.assertEqual(final["unreliable"]["snapshot_sequence"], 1)
        self.assertEqual(final["unreliable"]["snapshot_payload_bytes"], 3200)

        dup = decoder.feed(datagrams[-1])
        self.assertEqual(dup["status"], "duplicate_or_old")

    def test_channel_exact_fragment_multiple_trailing_empty_fragment(self) -> None:
        datagrams = pack_retail_channel_message(0x2222, 1, 0, [], build_server_unreliable_ping(1, 500))
        self.assertEqual(len(datagrams), 1)

        dec = RetailChannelDecoder(direction="s2c", expected_id=0x2222)
        base_unrel = build_server_unreliable_snapshot(1, 1, 1, 11, 0, 0, b"")
        target_payload = 2 * FRAGMENT_SIZE
        raw_unrel = b""
        for pad_len in range(target_payload - 64, target_payload + 16):
            cand_unrel = base_unrel + (b"\xff" * pad_len)
            cand_inner = struct.pack("<ih", 0, 0) + cand_unrel
            cand_payload = struct.pack("<h", len(cand_inner)) + encode_zero_run(cand_inner)
            if len(cand_payload) == target_payload:
                raw_unrel = cand_unrel
                break
        self.assertTrue(raw_unrel)
        dgrams_exact = pack_retail_channel_message(0x2222, 2, 0, [], raw_unrel)
        self.assertGreaterEqual(len(dgrams_exact), 3)
        _, _, last_start, last_len = struct.unpack_from("<HIhh", dgrams_exact[-1], 0)
        self.assertEqual(last_len, 0)
        self.assertEqual(last_start % FRAGMENT_SIZE, 0)
        for dg in dgrams_exact[:-1]:
            self.assertEqual(dec.feed(dg)["status"], "fragment_buffered")
        reassembled = dec.feed(dgrams_exact[-1])
        self.assertEqual(reassembled["status"], "decoded")
        self.assertTrue(reassembled["fragmented"])
        self.assertEqual(reassembled["unreliable"]["name"], "SNAPSHOT")

        unrel_gameinit = build_server_unreliable_gameinit(42, 10, 110, {"si_map": "mp/q4dm1"})
        d_gi = pack_retail_channel_message(0x2222, 3, 0, [], unrel_gameinit)
        out = dec.feed(d_gi[0])
        self.assertEqual(out["status"], "decoded")
        self.assertEqual(out["unreliable"]["name"], "GAMEINIT")
        self.assertEqual(out["unreliable"]["server_info"]["si_map"], "mp/q4dm1")

    def test_reliable_deduplication_and_client_unreliables(self) -> None:
        c2s_dec = RetailChannelDecoder(direction="c2s", expected_id=0x3333)
        rel_ci = BitWriter()
        rel_ci.write_byte(1)
        rel_ci.write_delta_dict({"ui_name": "Anon", "ui_model": "marine"})
        w_ucmd = BitWriter()
        cmd0 = {"buttons": 0x12, "forwardmove": 127, "rightmove": 0, "upmove": 0, "angles": [100, -200, 0]}
        cmd1 = {"buttons": 0x13, "forwardmove": 127, "rightmove": -127, "upmove": 42, "angles": [100, -180, 5]}
        encode_retail_usercmd_delta(w_ucmd, cmd0, None)
        encode_retail_usercmd_delta(w_ucmd, cmd1, cmd0)
        delta_bytes = w_ucmd.to_bytes()
        unrel_ucmd = struct.pack("<iiiBhiB", 1, 344449, 1, 2, 15, 101, 2) + delta_bytes
        p1 = pack_retail_channel_message(0x3333, 1, 3, [(1, rel_ci.to_bytes())], unrel_ucmd)[0]
        p2 = pack_retail_channel_message(0x3333, 2, 3, [(1, rel_ci.to_bytes()), (2, bytes([3]))], struct.pack("<iiiB", 2, 344449, 1, 0))[0]
        r1 = c2s_dec.feed(p1)
        r2 = c2s_dec.feed(p2)
        self.assertTrue(r1["reliables"][0]["delivered"])
        self.assertNotIn("user_info", r1["reliables"][0])
        self.assertNotIn("Anon", json.dumps(r1))
        self.assertEqual(r1["unreliable"]["name"], "USERCMD")
        self.assertEqual(r1["unreliable"]["num_usercmds"], 2)
        self.assertEqual(r1["unreliable"]["usercmd_delta_bytes"], len(delta_bytes))
        self.assertTrue(r1["unreliable"]["usercmd_decode_ok"])
        self.assertEqual(r1["unreliable"]["usercmds"], [cmd0, cmd1])
        self.assertFalse(r2["reliables"][0]["delivered"])
        self.assertTrue(r2["reliables"][1]["delivered"])
        self.assertEqual(r2["reliables"][1]["name"], "DISCONNECT")
        self.assertEqual(r2["unreliable"]["name"], "EMPTY")

    def test_retail_usercmd_delta_roundtrip_and_errors(self) -> None:
        cmds = [
            {"buttons": 0x12, "forwardmove": 0, "rightmove": 127, "upmove": -127, "angles": [1024, -4096, 0]},
            {"buttons": 0x12, "forwardmove": -64, "rightmove": 63, "upmove": -128, "angles": [1024, -4096, 0]},
            {"buttons": 0x01FF, "forwardmove": 127, "rightmove": -127, "upmove": 0, "angles": [-32768, 32767, -12]},
        ]
        w = BitWriter()
        prev = None
        for cmd in cmds:
            encode_retail_usercmd_delta(w, cmd, prev)
            prev = cmd
        r = BitReader(w.to_bytes())
        decoded = []
        prev = None
        for _ in cmds:
            item = decode_retail_usercmd_delta(r, prev)
            decoded.append(item)
            prev = item
        self.assertEqual(decoded, cmds)
        self.assertLess(r.remaining_bits, 8)

        w_masked = BitWriter()
        encode_retail_usercmd_delta(w_masked, {"buttons": 0x3FFF, "forwardmove": 0, "rightmove": 0, "upmove": 0, "angles": [0, 0, 0]}, None)
        dec_masked = decode_retail_usercmd_delta(BitReader(w_masked.to_bytes()), None)
        self.assertEqual(dec_masked["buttons"], 0x01FF)

        c2s_dec = RetailChannelDecoder(direction="c2s", expected_id=0x4444)
        bad_ucmd = struct.pack("<iiiBhiB", 1, 344449, 1, 2, 10, 101, 2) + b"\x00"
        pkt = pack_retail_channel_message(0x4444, 1, 0, [], bad_ucmd)[0]
        with self.assertRaises(ProtocolError):
            c2s_dec.feed(pkt)

    def test_retail_server_reliable_ids_all_decoded(self) -> None:
        s2c_dec = RetailChannelDecoder(direction="s2c", expected_id=0x5555)
        rels = [
            (1, build_server_reliable_clientinfo(0, False, 0x11223344, {"ui_name": "P0"})),
            (2, build_server_reliable_syncedcvars({"pm_speed": "195"})),
            (3, build_server_reliable_disconnect(3, "left")),
            (4, build_server_reliable_applysnapshot(7)),
            (5, build_server_reliable_game(b"\x05\xAA")),
            (6, build_server_reliable_entergame()),
            (7, build_server_reliable_client_tags([(0, "TAG0")])),
            (8, build_server_reliable_resend_userinfo()),
        ]
        pkt = pack_retail_channel_message(0x5555, 1, 0, rels, build_server_unreliable_ping(344449, 1100))[0]
        res = s2c_dec.feed(pkt)
        self.assertEqual(res["status"], "decoded")
        self.assertEqual(
            [r["name"] for r in res["reliables"]],
            ["CLIENTINFO", "SYNCEDCVARS", "DISCONNECT", "APPLYSNAPSHOT", "GAME", "ENTERGAME", "CLIENT_TAGS", "RESEND_USERINFO"],
        )
        self.assertEqual(res["reliables"][2]["client_num"], 3)
        self.assertEqual(res["reliables"][2]["reason"], "left")
        self.assertEqual(res["reliables"][3]["snapshot_sequence"], 7)
        self.assertEqual(res["reliables"][4]["game_reliable_id"], 5)
        self.assertGreater(res["reliables"][6]["tag_bytes"], 0)


class TestDemoAndPk4(unittest.TestCase):
    def test_synthetic_client_and_server_ndmo85(self) -> None:
        for is_server in (False, True):
            blob = _build_synthetic_ndmo85(server_demo=is_server)
            parsed = parse_ndmo85(blob, decode_packets=True, sanitize=True)
            self.assertEqual(parsed["version"], NDMO_VERSION)
            self.assertEqual(parsed["protocol"], "2.85")
            self.assertEqual(parsed["server_demo"], is_server)
            self.assertEqual(parsed["client_data_checksum"], RETAIL_CLIENT_DATA_CHECKSUM)
            self.assertEqual(parsed["client_data_checksum_hex"], "0x3b164158")
            self.assertEqual(parsed["pak_count"], len(DEFAULT_PURE_PAKS))
            self.assertEqual(parsed["packets"], 2)
            self.assertEqual(parsed["decoded"]["snapshots"], 2)
            expected_reliables = 1 if is_server else 2
            self.assertEqual(parsed["decoded"]["reliables"], expected_reliables)
            self.assertEqual(parsed["usercmds"], 0 if is_server else 1)

    def test_damaged_ndmo85_rejected(self) -> None:
        blob = _build_synthetic_ndmo85(server_demo=True)
        with self.assertRaises(ProtocolError):
            parse_ndmo85(blob[:10])
        bad_ver = blob[:4] + struct.pack("<i", 11) + blob[8:]
        with self.assertRaises(ProtocolError):
            parse_ndmo85(bad_ver)
        bad_proto = blob[:8] + struct.pack("<i", (2 << 16) | 43) + blob[12:]
        with self.assertRaises(ProtocolError):
            parse_ndmo85(bad_proto)
        bad_ucmd = blob[:12] + struct.pack("<i", len(blob) + 99) + blob[16:]
        with self.assertRaises(ProtocolError):
            parse_ndmo85(bad_ucmd)

    def test_pk4_checksum_deterministic(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            p1 = Path(tmp) / "test1.pk4"
            p2 = Path(tmp) / "test2.pk4"
            with zipfile.ZipFile(p1, "w") as zf:
                zf.writestr("def/test.def", "entityDef test {}")
                zf.writestr("empty.txt", "")
            with zipfile.ZipFile(p2, "w") as zf:
                zf.writestr("def/test.def", "entityDef test {}")
            self.assertEqual(pk4_checksum(p1), pk4_checksum(p2))

    def test_optional_real_retail_ndmo85_if_present(self) -> None:
        retail_dir = os.environ.get("Q4PROTO_RETAIL_DIR")
        if not retail_dir:
            self.skipTest("Q4PROTO_RETAIL_DIR not set")
        perftest = Path(retail_dir) / "q4mp" / "demos" / "id_perftest.ndmo85"
        if not perftest.is_file():
            self.skipTest("id_perftest.ndmo85 not present in Q4PROTO_RETAIL_DIR")
        parsed = parse_ndmo85(perftest.read_bytes(), decode_packets=True, sanitize=True)
        self.assertEqual(parsed["client_data_checksum"], RETAIL_CLIENT_DATA_CHECKSUM)
        self.assertEqual(parsed["packets"], 2177)
        self.assertEqual(parsed["decoded"]["snapshots"], 1892)
        self.assertEqual(parsed["decoded"]["reliables"], 2322)


class TestLoopbackProxyAndMockServer(unittest.TestCase):
    def test_stopped_proxy_records_packets_already_sent(self) -> None:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as target, socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as client:
            target.bind(("127.0.0.1", 0))
            proxy = Q4ProtoUDPProxy("127.0.0.1", 0, *target.getsockname())
            try:
                for _ in range(3):
                    client.sendto(build_get_info(0x5151), proxy.listen_addr)
                proxy.stop()
                self.assertEqual(proxy.serve(), 3)
                self.assertEqual([record["command"] for record in proxy.records], ["getInfo"] * 3)
            finally:
                proxy.close()

    def test_full_handshake_auth_timeout_pure_and_fragmented_channel(self) -> None:
        server = MockServer285(
            host="127.0.0.1",
            port=0,
            pure=True,
            auth_delay_ms=60,
            fragment_test_pad=2600,
        )
        with tempfile.TemporaryDirectory() as tmp:
            cap_path = Path(tmp) / "session.q4pcap"
            proxy = Q4ProtoUDPProxy(
                listen_host="127.0.0.1",
                listen_port=0,
                target_host=server.address[0],
                target_port=server.address[1],
                capture_path=cap_path,
                sanitize=True,
            )
            t_srv = threading.Thread(target=server.serve, kwargs={"idle_timeout": 5.0}, daemon=True)
            t_prx = threading.Thread(target=proxy.serve, kwargs={"idle_timeout": 5.0}, daemon=True)
            t_srv.start()
            t_prx.start()

            client = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            client.bind(("127.0.0.1", 0))
            client.settimeout(2.0)
            try:
                client.sendto(build_get_info(0x51510009), proxy.listen_addr)
                info_raw, _ = client.recvfrom(65536)
                info = decode_oob(info_raw)
                self.assertEqual(info["command"], "infoResponse")
                self.assertEqual(info["protocol"], "2.85")

                cid = 22222
                client.sendto(build_retail_challenge(cid, 0), proxy.listen_addr)
                ch_raw, _ = client.recvfrom(65536)
                ch = decode_oob(ch_raw)
                self.assertEqual(ch["command"], "challengeResponse")
                chal_int = int(ch["challenge"], 16)
                server_id = ch["server_id"]

                connect_pkt = build_connect(
                    PROTOCOL_285,
                    0,
                    RETAIL_CLIENT_DATA_CHECKSUM,
                    chal_int,
                    cid,
                    25000,
                    "SENSITIVEGD",
                    "SECRET_PW",
                    0,
                )
                client.sendto(connect_pkt, proxy.listen_addr)
                ar_raw, _ = client.recvfrom(65536)
                pr_raw, _ = client.recvfrom(65536)
                self.assertEqual(decode_oob(ar_raw)["command"], "authrequired")
                self.assertEqual(decode_oob(pr_raw)["text"], "#str_107204")

                time.sleep(0.08)
                client.sendto(connect_pkt, proxy.listen_addr)
                pure_raw, _ = client.recvfrom(65536)
                pure = decode_oob(pure_raw)
                self.assertEqual(pure["command"], "pureServer")
                self.assertEqual(pure["format"], "retail_285")
                pak_cksums = [p["checksum"] for p in pure["paks"]]
                gp_cksum = pure["game_paks"][0]["checksum"]

                client.sendto(build_pure_client(chal_int, cid, pak_cksums, gp_cksum), proxy.listen_addr)
                time.sleep(0.02)
                client.sendto(connect_pkt, proxy.listen_addr)

                cr_raw, _ = client.recvfrom(65536)
                cr = decode_oob(cr_raw)
                self.assertEqual(cr["command"], "connectResponse")
                self.assertEqual(cr["client_num"], 0)
                game_init_id = cr["game_init_id"]

                s2c_dec = RetailChannelDecoder(direction="s2c", expected_id=server_id)
                first_chan_raw, _ = client.recvfrom(65536)
                first_chan = s2c_dec.feed(first_chan_raw)
                self.assertEqual(first_chan["status"], "decoded")
                self.assertEqual([r["name"] for r in first_chan["reliables"]], ["CLIENTINFO", "SYNCEDCVARS", "ENTERGAME", "GAME", "GAME", "GAME"])
                self.assertEqual([r["game_reliable_name"] for r in first_chan["reliables"][3:]], ["SPAWN_PLAYER", "GAMESTATE", "EVENT"])
                self.assertEqual(first_chan["unreliable"]["name"], "PING")
                ping_time = first_chan["unreliable"]["ping_time"]

                ping_resp = struct.pack("<iiiBi", 1, game_init_id, 0, 1, ping_time)
                c2s_pkt1 = pack_retail_channel_message(cid, 1, s2c_dec.reliable_last, [], ping_resp)[0]
                client.sendto(c2s_pkt1, proxy.listen_addr)

                snap_decoded = None
                for _ in range(8):
                    dgram, _ = client.recvfrom(65536)
                    res = s2c_dec.feed(dgram)
                    if res.get("status") == "decoded":
                        snap_decoded = res
                        break
                self.assertIsNotNone(snap_decoded)
                assert snap_decoded is not None
                self.assertTrue(snap_decoded["fragmented"])
                self.assertEqual(snap_decoded["unreliable"]["name"], "SNAPSHOT")

                w_u = BitWriter()
                encode_retail_usercmd_delta(
                    w_u,
                    {"buttons": 0x12, "forwardmove": 127, "rightmove": 0, "upmove": 0, "angles": [10, 20, 0]},
                    None,
                )
                ucmd_unrel = struct.pack("<iiiBhiB", 2, game_init_id, 1, 2, 12, 102, 1) + w_u.to_bytes()
                c2s_pkt2 = pack_retail_channel_message(cid, 2, s2c_dec.reliable_last, [], ucmd_unrel)[0]
                client.sendto(c2s_pkt2, proxy.listen_addr)

                snap2_decoded = None
                for _ in range(4):
                    dgram, _ = client.recvfrom(65536)
                    res = s2c_dec.feed(dgram)
                    if res.get("status") == "decoded":
                        snap2_decoded = res
                        break
                self.assertIsNotNone(snap2_decoded)
                assert snap2_decoded is not None
                self.assertEqual(snap2_decoded["reliables"][0]["name"], "APPLYSNAPSHOT")
                self.assertEqual(snap2_decoded["reliables"][0]["snapshot_sequence"], 1)

                c2s_disc = pack_retail_channel_message(
                    cid, 3, s2c_dec.reliable_last, [(1, bytes([3]))], struct.pack("<iiiB", 3, game_init_id, 2, 0)
                )[0]
                client.sendto(c2s_disc, proxy.listen_addr)
                time.sleep(0.05)
            finally:
                client.close()
                proxy.stop()
                server.stop()
                t_prx.join(timeout=2.0)
                t_srv.join(timeout=2.0)
                proxy.close()
                server.close()

            raw_capture = cap_path.read_text(encoding="utf-8")
            self.assertNotIn("SENSITIVEGD", raw_capture)
            self.assertNotIn("SECRET_PW", raw_capture)

            summary = summarize_q4pcap(cap_path)
            self.assertEqual(summary["errors"], 0)
            self.assertGreaterEqual(summary["oob_commands"].get("getInfo", 0), 1)
            self.assertGreaterEqual(summary["oob_commands"].get("challengeResponse", 0), 1)
            self.assertGreaterEqual(summary["oob_commands"].get("authrequired", 0), 1)
            self.assertGreaterEqual(summary["oob_commands"].get("pureServer", 0), 1)
            self.assertGreaterEqual(summary["oob_commands"].get("pureClient", 0), 1)
            self.assertGreaterEqual(summary["oob_commands"].get("connectResponse", 0), 1)
            self.assertGreaterEqual(summary["channel_decoded"], 4)
            self.assertIn("s2c:ENTERGAME", summary["reliables"])
            self.assertIn("s2c:APPLYSNAPSHOT", summary["reliables"])
            self.assertIn("c2s:DISCONNECT", summary["reliables"])
            self.assertIn("s2c:SNAPSHOT", summary["unreliables"])
            self.assertIn("c2s:PINGRESPONSE", summary["unreliables"])
            self.assertIn("c2s:USERCMD", summary["unreliables"])

    def test_mock_server_pure_multi_game_pak_and_rejection(self) -> None:
        gp_primary = 0x540BBE81
        gp_alt = 0x11223344
        paks = [(0x4E390EEC, "q4base/pak022.pk4"), (0x12345678, "q4base/pak001.pk4")]
        server = MockServer285(
            fs_game="q4mp",
            pure=True,
            auth_delay_ms=0,
            pure_paks=paks,
            game_paks_by_os={0: [gp_primary, gp_alt]},
            expected_decl_checksum=0x22334455,
        )
        t_srv = threading.Thread(target=server.serve, kwargs={"idle_timeout": 5.0}, daemon=True)
        t_srv.start()

        client = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        client.bind(("127.0.0.1", 0))
        client.settimeout(2.0)
        try:
            cid = 33333
            client.sendto(build_retail_challenge(cid, 0), server.address)
            ch = decode_oob(client.recvfrom(65536)[0])
            chal_int = int(ch["challenge"], 16)

            good_connect = build_connect(PROTOCOL_285, 0, 0x22334455, chal_int, cid, 25000, "", "", 0)
            client.sendto(good_connect, server.address)
            pure = decode_oob(client.recvfrom(65536)[0])
            self.assertEqual(pure["command"], "pureServer")
            self.assertEqual([p["checksum"] for p in pure["game_paks"]], [gp_primary, gp_alt])

            client.sendto(build_pure_client(chal_int, cid, [0x12345678, 0x4E390EEC], gp_alt), server.address)
            rej_order = decode_oob(client.recvfrom(65536)[0])
            self.assertEqual(rej_order["command"], "print")
            self.assertEqual(rej_order["text"], "#str_07144")

            client.sendto(build_pure_client(chal_int, cid, [0x4E390EEC, 0x12345678], 0x77777777), server.address)
            rej_gp = decode_oob(client.recvfrom(65536)[0])
            self.assertEqual(rej_gp["command"], "print")
            self.assertEqual(rej_gp["text"], "#str_07145")

            client.sendto(build_pure_client(chal_int, cid, [0x4E390EEC, 0x12345678], gp_alt), server.address)
            time.sleep(0.02)

            bad_connect = build_connect(PROTOCOL_285, 0, 0x0BAD0000, chal_int, cid, 25000, "", "", 0)
            client.sendto(bad_connect, server.address)
            deny = decode_oob(client.recvfrom(65536)[0])
            self.assertEqual(deny["command"], "print")
            self.assertEqual(deny["text"], "#str_104844")

            client.sendto(good_connect, server.address)
            cr = decode_oob(client.recvfrom(65536)[0])
            self.assertEqual(cr["command"], "connectResponse")
        finally:
            client.close()
            server.stop()
            t_srv.join(timeout=2.0)
            server.close()

    def test_retail_c2s_game_reliable_decoders_and_openq4_rejection(self) -> None:
        w_chat = BitWriter()
        w_chat.write_byte(4)
        w_chat.write_byte(2)
        w_chat.write_string("PlayerOne")
        w_chat.write_string("hello retail")
        w_chat.write_string("")
        dec = decode_reliable_body("c2s", w_chat.to_bytes(), {}, sanitize=False)
        self.assertEqual(dec["game_reliable_name"], "CHAT")
        self.assertEqual(dec["chat_name"], "PlayerOne")
        self.assertEqual(dec["chat_text"], "hello retail")

        w_vote = BitWriter()
        w_vote.write_byte(4)
        w_vote.write_byte(9)
        w_vote.write_byte(4)
        w_vote.write_string("0")
        dec_vote = decode_reliable_body("c2s", w_vote.to_bytes(), {})
        self.assertEqual(dec_vote["game_reliable_name"], "CALLVOTE")
        self.assertEqual(dec_vote["vote_index"], 4)
        self.assertEqual(dec_vote["vote_value"], "0")

        w_bad_vote = BitWriter()
        w_bad_vote.write_byte(4)
        w_bad_vote.write_byte(9)
        w_bad_vote.write_byte(4)
        w_bad_vote.write_string("0")
        w_bad_vote.write_long(0x1234)
        with self.assertRaises(ProtocolError):
            decode_reliable_body("c2s", w_bad_vote.to_bytes(), {})

        w_pv = BitWriter()
        w_pv.write_byte(4)
        w_pv.write_byte(28)
        w_pv.write_short(0x0020 | 0x0080)
        w_pv.write_string("mp/q4dm1")
        w_pv.write_byte(15)
        dec_pv = decode_reliable_body("c2s", w_pv.to_bytes(), {})
        self.assertEqual(dec_pv["game_reliable_name"], "CALLPACKEDVOTE")
        self.assertEqual(dec_pv["vote_map"], "mp/q4dm1")
        self.assertEqual(dec_pv["vote_timelimit"], 15)

        w_bad_pv = BitWriter()
        w_bad_pv.write_byte(4)
        w_bad_pv.write_byte(28)
        w_bad_pv.write_short(0x4000)
        with self.assertRaises(ProtocolError):
            decode_reliable_body("c2s", w_bad_pv.to_bytes(), {})

        for openq4_id in range(39, 50):
            with self.assertRaises(ProtocolError):
                decode_reliable_body("c2s", bytes([4, openq4_id, 0]), {})

    def test_download_request_and_info_wire_contracts(self) -> None:
        req_pkt = build_download_request(0x13D69AFB, 7048, 0x518768AD, [0x84855B3B, 0x9AF2BBC0], 0)
        req_dec = decode_oob(req_pkt)
        self.assertEqual(req_dec["command"], "downloadRequest")
        self.assertEqual(req_dec["challenge"], "0x13d69afb")
        self.assertEqual(req_dec["client_id"], 7048)
        self.assertEqual(req_dec["dl_request_hex"], "0x518768ad")
        self.assertEqual(req_dec["game_pak"], 0)
        self.assertEqual([p["checksum_hex"] for p in req_dec["paks"]], ["0x84855b3b", "0x9af2bbc0"])

        none_dec = decode_oob(build_download_info_none(0x12345678))
        self.assertEqual(none_dec["command"], "downloadInfo")
        self.assertEqual(none_dec["info_type"], SERVER_DL_NONE)
        self.assertEqual(none_dec["info_type_name"], "SERVER_DL_NONE")

        redir_dec = decode_oob(build_download_info_redirect(0x12345678, "http://maps.example.test/q4/"))
        self.assertEqual(redir_dec["info_type"], SERVER_DL_REDIRECT)
        self.assertEqual(redir_dec["url"], "http://maps.example.test/q4/")

        list_pkt = build_download_info_list(
            0x518768AD,
            [
                (SERVER_PAK_NO, "", "", 0),
                (SERVER_PAK_YES, "q4max/zz-q4max-media-082.pk4", "http://maps.example.test/q4max/zz-q4max-media-082.pk4", 15302494),
                (SERVER_PAK_NO, "", "", 0),
                (SERVER_PAK_YES, "q4base/map_q4aero.pk4", "http://maps.example.test/q4base/map_q4aero.pk4", 5891542),
            ],
        )
        list_dec = decode_oob(list_pkt)
        self.assertEqual(list_dec["info_type"], SERVER_DL_LIST)
        self.assertTrue(list_dec["saw_end"])
        self.assertEqual(len(list_dec["entries"]), 4)
        self.assertEqual(list_dec["entries"][0], {"yes": 0, "file": ""})
        self.assertEqual(list_dec["entries"][1]["size"], 15302494)
        self.assertEqual(list_dec["entries"][2], {"yes": 0, "file": ""})
        self.assertEqual(list_dec["entries"][3]["file"], "q4base/map_q4aero.pk4")

        uk_truncated_hex = (
            "ffff646f776e6c6f6164496e666f00bafa0512020000"
            "0171346d61782f7a7a2d71346d61782d6d656469612d3038322e706b3400"
            "687474703a2f2f64622e7175616b65342e6e65742f71346d61782f7a7a2d71346d61782d6d656469612d3038322e706b34005e7fe900"
            "017134626173652f6d61705f6c34646d335f312e706b3400"
            "687474703a2f2f64622e7100fb5fd20002"
        )
        trunc_dec = decode_oob(bytes.fromhex(uk_truncated_hex))
        self.assertEqual(trunc_dec["command"], "downloadInfo")
        self.assertEqual(trunc_dec["dl_request_hex"], "0x1205faba")
        self.assertEqual(trunc_dec["info_type"], SERVER_DL_LIST)
        self.assertTrue(trunc_dec["saw_end"])
        self.assertEqual(len(trunc_dec["entries"]), 3)
        self.assertEqual(trunc_dec["entries"][0], {"yes": 0, "file": ""})
        self.assertEqual(trunc_dec["entries"][2]["file"], "q4base/map_l4dm3_1.pk4")
        self.assertEqual(trunc_dec["entries"][2]["url"], "http://db.q")
        self.assertEqual(trunc_dec["entries"][2]["size"], 13787131)

    def test_mock_server_download_list_and_truncation_loopback(self) -> None:
        dl_table = {
            0x11111111: ("q4base/map_a.pk4", "http://127.0.0.1:9999/q4base/map_a.pk4", 1024),
            0x22222222: ("q4base/map_b.pk4", "http://127.0.0.1:9999/q4base/map_b.pk4", 2048),
            0x33333333: ("q4base/map_c.pk4", "http://127.0.0.1:9999/q4base/map_c.pk4", 4096),
        }
        server = MockServer285(
            pure=True,
            download_mode="list",
            download_table=dl_table,
            download_max_url_bytes=50,
        )
        t_srv = threading.Thread(target=server.serve, kwargs={"idle_timeout": 5.0}, daemon=True)
        t_srv.start()
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        sock.settimeout(2.0)
        try:
            cid = 4242
            sock.sendto(build_retail_challenge(cid, 0), server.address)
            ch = decode_oob(sock.recvfrom(65536)[0])
            chal = int(ch["challenge"], 16)
            sock.sendto(
                build_download_request(chal, cid, 0x01020304, [0x11111111, 0x22222222, 0x33333333], 0),
                server.address,
            )
            info = decode_oob(sock.recvfrom(65536)[0])
            self.assertEqual(info["command"], "downloadInfo")
            self.assertEqual(info["dl_request"], 0x01020304)
            self.assertEqual(info["info_type"], SERVER_DL_LIST)
            self.assertEqual(len(info["entries"]), 3)
            self.assertEqual(info["entries"][1]["url"], "http://127.0.0.1:9999/q4base/map_a.pk4")
            self.assertLess(len(info["entries"][2]["url"]), len("http://127.0.0.1:9999/q4base/map_b.pk4"))
        finally:
            sock.close()
            server.stop()
            t_srv.join(timeout=2.0)
            server.close()

    def test_promisor_clone_subtree_archive_skips_sparse_excluded_blobs(self) -> None:
        import subprocess
        import tarfile

        q4_script = Path(__file__).resolve().parents[2] / "scripts" / "q4-metal.zsh"
        script_txt = q4_script.read_text(encoding="utf-8")
        self.assertIn('archive "${OPENQ4_COMMIT}:content/baseoq4/pak0"', script_txt)

        with tempfile.TemporaryDirectory(prefix="q4-promisor-") as td:
            root = Path(td)
            origin = root / "origin.git"
            work = root / "work"
            partial = root / "partial"
            env = {**os.environ, "GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@t", "GIT_COMMITTER_NAME": "t", "GIT_COMMITTER_EMAIL": "t@t"}

            subprocess.run(["git", "init", "--bare", str(origin)], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            subprocess.run(["git", "-C", str(origin), "config", "uploadpack.allowFilter", "true"], check=True)
            subprocess.run(["git", "clone", f"file://{origin}", str(work)], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            (work / "content" / "baseoq4" / "pak0").mkdir(parents=True)
            (work / "content" / "baseoq4" / "pak1").mkdir(parents=True)
            (work / "content" / "baseoq4" / "pak0" / "hello.txt").write_text("pak0-stock", encoding="utf-8")
            (work / "content" / "baseoq4" / "pak1" / "excluded.bin").write_bytes(b"X" * 4096)
            subprocess.run(["git", "-C", str(work), "add", "."], check=True)
            subprocess.run(["git", "-C", str(work), "commit", "-m", "init"], check=True, env=env, stdout=subprocess.DEVNULL)
            subprocess.run(["git", "-C", str(work), "push", "origin", "HEAD:refs/heads/main"], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            sha = subprocess.check_output(["git", "-C", str(work), "rev-parse", "HEAD"], text=True).strip()

            subprocess.run(
                ["git", "clone", "--no-checkout", "--filter=blob:none", "-b", "main", f"file://{origin}", str(partial)],
                check=True,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            subprocess.run(
                ["git", "-C", str(partial), "sparse-checkout", "set", "--no-cone", "/*", "!/content/baseoq4/pak1/"],
                check=True,
            )
            subprocess.run(["git", "-C", str(partial), "checkout", sha], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

            no_lazy_env = {**env, "GIT_NO_LAZY_FETCH": "1"}
            tar_bytes = subprocess.check_output(
                ["git", "-C", str(partial), "archive", f"{sha}:content/baseoq4/pak0"],
                env=no_lazy_env,
            )
            out_dir = root / "out"
            out_dir.mkdir()
            with tarfile.open(fileobj=io.BytesIO(tar_bytes), mode="r:") as tf:
                tf.extractall(out_dir)
            self.assertEqual((out_dir / "hello.txt").read_text(encoding="utf-8"), "pak0-stock")
            self.assertFalse((out_dir / "excluded.bin").exists())


if __name__ == "__main__":
    unittest.main()
