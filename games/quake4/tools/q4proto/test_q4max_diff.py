#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later

from __future__ import annotations

import json
import os
import socket
import struct
import tempfile
import threading
import unittest
import zipfile
from pathlib import Path
from typing import Any

from tools.q4proto.q4max_diff import (
    BitView,
    DEMO_RECORD_CLIENTNUM,
    DEMO_RECORD_EXCLUDE,
    DEMO_RECORD_INSTANCE,
    ENTITYNUM_NONE,
    GAME_UNRELIABLE_RECORD_AREAS,
    GAME_UNRELIABLE_RECORD_CLIENTNUM,
    GENTITYNUM_BITS,
    IdRandom,
    SPAWNID_BITS,
    SanitizingRawCaptureProxy,
    _AnalysisSession,
    analyze_ndmo85,
    analyze_q4pcap,
    build_entity_def_table,
    decode_snapshot_tag_synced,
    diff_reports,
    format_diff_markdown,
    inspect_paks,
)
from tools.q4proto.q4proto_proxy import (
    BitWriter,
    GAME_PAK_SLOTS,
    MAX_CLIENTS,
    MAX_ENTITIES,
    NDMO_IDENT,
    NDMO_VERSION,
    PROTOCOL_285,
    PVS_WORDS,
    ProtocolError,
    USERCMD_BACKUP,
    build_challenge_response,
    build_connect,
    build_connect_response,
    build_retail_pure_server,
    pack_retail_channel_message,
    to_i32,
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


def _build_tagged_game_snapshot(
    tag_seed: int,
    entities: list[dict[str, Any]],
    unreliable_records: list[bytes] | None = None,
    base_pvs: list[int] | None = None,
    gamestate_bits: int = 40,
    relayed_tail_bits: int = 8,
    entity_def_bits: int = 12,
    corrupt_unrel_tag: bool = False,
) -> tuple[bytes, list[int]]:
    rng = IdRandom(tag_seed)
    w = BitWriter()
    w.write_long(tag_seed)

    q_buf = bytearray()
    for rec in unreliable_records or []:
        q_buf.extend(struct.pack("<H", len(rec)))
        q_buf.extend(rec)
    w.write_ushort(len(q_buf))
    if q_buf:
        w.write_data(bytes(q_buf))

    unrel_tag = rng.random_int()
    if corrupt_unrel_tag:
        unrel_tag ^= 0x5555
    w.write_long(unrel_tag)

    snap_pvs = list(base_pvs) if base_pvs is not None else [0] * PVS_WORDS
    for ent in entities:
        ent_num = ent["entity_num"]
        snap_pvs[ent_num >> 5] |= 1 << (ent_num & 31)
        w.write_bits(ent_num, GENTITYNUM_BITS)
        if not ent.get("has_base", False):
            w.write_bits(ent["spawn_id"], SPAWNID_BITS)
            w.write_bits(ent["entity_def"], entity_def_bits)
        else:
            if ent.get("spawn_changed", False):
                w.write_bits(1, 1)
                w.write_bits(ent["spawn_id"], SPAWNID_BITS)
            else:
                w.write_bits(0, 1)
            if ent.get("def_changed", False):
                w.write_bits(1, 1)
                w.write_bits(ent["entity_def"], entity_def_bits)
            else:
                w.write_bits(0, 1)
        payload_bits: list[tuple[int, int]] = ent.get("state_chunks", [])
        if payload_bits:
            for val, width in payload_bits:
                w.write_bits(val, width)
        else:
            remaining = ent.get("state_bits", 32)
            while remaining > 0:
                chunk = min(remaining, 16)
                w.write_bits(0xA5A5 & ((1 << chunk) - 1), chunk)
                remaining -= chunk
        ent_tag = rng.random_int()
        w.write_long(ent_tag)

    w.write_bits(ENTITYNUM_NONE, GENTITYNUM_BITS)

    prev_pvs = base_pvs if base_pvs is not None else [0] * PVS_WORDS
    for idx in range(PVS_WORDS):
        if snap_pvs[idx] == prev_pvs[idx]:
            w.write_bits(0, 1)
        else:
            w.write_bits(1, 1)
            w.write_long(snap_pvs[idx])

    rem = gamestate_bits
    while rem > 0:
        chunk = min(rem, 16)
        w.write_bits(0, chunk)
        rem -= chunk
    if relayed_tail_bits >= 8:
        w.write_byte(MAX_CLIENTS)
        extra = relayed_tail_bits - 8
        while extra > 0:
            chunk = min(extra, 16)
            w.write_bits(0, chunk)
            extra -= chunk
    return w.to_bytes(), snap_pvs


def _wrap_server_snapshot_unreliable(
    game_init_id: int,
    snap_seq: int,
    game_frame: int,
    game_time: int,
    game_payload: bytes,
) -> bytes:
    header = struct.pack("<iBiiiBh", game_init_id, 3, snap_seq, game_frame, game_time, 0, 0)
    return header + game_payload


def _build_synthetic_ndmo85(
    packets: list[bytes],
    *,
    server_demo: bool = False,
    fs_game: str = "q4mp",
    server_id: int = 777,
    game_init_id: int = 1,
    client_num: int = 0,
    initial_bases: dict[int, tuple[int, int]] | None = None,
    initial_pvs: list[int] | None = None,
    server_info: dict[str, str] | None = None,
    entity_def_bits: int = 12,
) -> bytes:
    buf = bytearray()
    buf.extend(struct.pack("<iiii", NDMO_IDENT, NDMO_VERSION, PROTOCOL_285, 0))
    _demo_write_str(buf, "q4base")
    _demo_write_str(buf, fs_game)
    buf.extend(struct.pack("<i", 1))
    _demo_write_str(buf, "q4base/pak001.pk4")
    buf.extend(struct.pack("<i", to_i32(0xF2CBC998)))
    buf.extend(struct.pack("<i", 2 if server_demo else 0))
    for slot in range(GAME_PAK_SLOTS):
        if slot == 0:
            _demo_write_str(buf, "q4mp/game000.pk4")
            buf.extend(struct.pack("<i", to_i32(0x540BBE81)))
        else:
            _demo_write_str(buf, "")
            buf.extend(struct.pack("<i", 0))
    buf.append(1 if server_demo else 0)
    cnum = MAX_CLIENTS if server_demo else client_num
    buf.extend(struct.pack("<7i", to_i32(0x3B164158), 1000, 1234, cnum, 0, 0, 0))
    buf.extend(struct.pack("<IH", 0, 0))
    buf.extend(struct.pack("<10i", server_id, 0, 0, 0, 10, 1000, game_init_id, 10, 1000, 0))
    if not server_demo:
        for _ in range(MAX_CLIENTS * USERCMD_BACKUP):
            buf.extend(struct.pack("<i", -1))
    buf.extend(struct.pack("<iiiiiii", 0, 0, 0, 0, 0, 0, 0))
    for _ in range(MAX_CLIENTS):
        _demo_write_dict(buf, {})
    _demo_write_dict(buf, server_info or {"si_map": "mp/q4dm1", "si_mode": "DUEL240"})
    _demo_write_dict(buf, {})

    bases = initial_bases or {}
    if not server_demo:
        for num in range(MAX_ENTITIES):
            if num in bases:
                bw = BitWriter()
                bw.write_bits(bases[num][0], SPAWNID_BITS)
                bw.write_bits(bases[num][1], entity_def_bits)
                bw.write_bits(0, 8)
                st = bw.to_bytes()
                buf.append(1)
                buf.extend(struct.pack("<ii", num, len(st)))
                buf.extend(st)
            else:
                buf.append(0)
        pvs_arr = initial_pvs if initial_pvs is not None else [0] * PVS_WORDS
        for slot in range(MAX_CLIENTS):
            if slot == cnum:
                buf.extend(struct.pack(f"<{PVS_WORDS}I", *pvs_arr))
            else:
                buf.extend(b"\x00" * (PVS_WORDS * 4))

    buf.extend(struct.pack("<i", 1))
    buf.extend(struct.pack("<ii", 0 if server_demo else cnum, 1))
    if not server_demo:
        buf.extend(struct.pack("<i", 0))
    for _ in range(2):
        buf.extend(struct.pack("<i", 4))
        buf.extend(b"\x00\x00\x00\x00")

    t = 1000
    for pkt in packets:
        t += 11
        buf.extend(struct.pack("<ii", t, len(pkt)))
        buf.extend(pkt)
    buf.extend(struct.pack("<i", 0))
    usercmd_start = len(buf)
    struct.pack_into("<i", buf, 12, usercmd_start)
    buf.extend(struct.pack("<i", -1))
    return bytes(buf)


class TestIdRandomAndBitView(unittest.TestCase):
    def test_idrandom_matches_idlib_lcg(self) -> None:
        rng = IdRandom(0)
        expected = []
        seed = 0
        for _ in range(12):
            seed = (69069 * (seed & 0xFFFFFFFF) + 1) & 0xFFFFFFFF
            expected.append(seed & 0x7FFF)
        got = [rng.random_int() for _ in range(12)]
        self.assertEqual(got, expected)

        neg_rng = IdRandom(-1)
        self.assertEqual(neg_rng.random_int(), ((69069 * 0xFFFFFFFF + 1) & 0xFFFFFFFF) & 0x7FFF)
        self.assertTrue(-0x80000000 <= neg_rng.seed <= 0x7FFFFFFF)

    def test_bitview_find_u32_tag_all_alignments(self) -> None:
        tag = 0x00005A3C
        for shift in range(8):
            w = BitWriter()
            if shift:
                w.write_bits((1 << shift) - 1, shift)
            w.write_long(0x11223344)
            tag_pos = shift + 32
            w.write_long(tag)
            w.write_long(0x99AABBCC)
            view = BitView(w.to_bytes())
            hits = view.find_u32_tag(tag, 0, view.total_bits - 32)
            self.assertEqual(hits, [tag_pos], f"alignment {shift} failed")


class TestTagSyncedSnapshotDecoder(unittest.TestCase):
    def test_decode_full_and_delta_entities_and_unreliables(self) -> None:
        unrel_recs = [
            bytes([0, 1, 2, 3, 4, 5]),
            bytes([4, 0xDE, 0xAD, 0xBE, 0xEF]),
        ]
        snap1, pvs1 = _build_tagged_game_snapshot(
            tag_seed=123456,
            entities=[
                {"entity_num": 0, "spawn_id": 10, "entity_def": 485, "state_bits": 1340},
                {"entity_num": 1, "spawn_id": 11, "entity_def": 485, "state_bits": 420},
                {"entity_num": 40, "spawn_id": 55, "entity_def": 334, "state_bits": 1},
                {"entity_num": 120, "spawn_id": 88, "entity_def": 1775, "state_bits": 161},
            ],
            unreliable_records=unrel_recs,
            gamestate_bits=64,
            relayed_tail_bits=8,
        )
        res1 = decode_snapshot_tag_synced(snap1, entity_bases={}, server_demo=False, base_pvs=[0] * PVS_WORDS)
        self.assertEqual(res1["entity_count"], 4)
        self.assertEqual([e["entity_num"] for e in res1["entities"]], [0, 1, 40, 120])
        self.assertEqual([e["state_bits"] for e in res1["entities"]], [1340, 420, 1, 161])
        self.assertEqual([e["body_bits"] for e in res1["entities"]], [1372, 452, 33, 193])
        self.assertEqual(len(res1["unreliable_messages"]), 2)
        self.assertTrue(res1["unreliable_messages"][0]["known"])
        self.assertFalse(res1["unreliable_messages"][1]["known"])
        self.assertEqual(res1["unreliable_messages"][1]["id"], 4)
        self.assertEqual(res1["unreliable_messages"][1]["sample_hex"], "deadbeef")

        bases = {e["entity_num"]: (e["spawn_id"], e["entity_def"]) for e in res1["entities"]}
        snap2, _ = _build_tagged_game_snapshot(
            tag_seed=654321,
            entities=[
                {"entity_num": 0, "has_base": True, "state_bits": 276},
                {"entity_num": 40, "has_base": True, "state_bits": 2},
                {"entity_num": 120, "has_base": True, "spawn_changed": True, "spawn_id": 89, "state_bits": 165},
            ],
            base_pvs=pvs1,
            gamestate_bits=48,
            relayed_tail_bits=8,
        )
        res2 = decode_snapshot_tag_synced(snap2, entity_bases=bases, server_demo=False, base_pvs=pvs1)
        self.assertEqual([e["entity_num"] for e in res2["entities"]], [0, 40, 120])
        self.assertEqual([e["header_bits"] for e in res2["entities"]], [2, 2, 22])
        self.assertEqual([e["state_bits"] for e in res2["entities"]], [276, 2, 165])
        self.assertEqual(res2["entities"][2]["spawn_id"], 89)
        self.assertEqual(res2["entities"][2]["entity_def"], 1775)

    def test_false_tag_collision_backtracks_via_pvs_invariant(self) -> None:
        seed = 98765
        probe_rng = IdRandom(seed)
        probe_rng.random_int()
        tag0 = probe_rng.random_int()

        decoy_chunks = [
            (0x1234, 16),
            (tag0, 32),
            (2560, GENTITYNUM_BITS),
            (0, SPAWNID_BITS),
            (500, 12),
            (0xBEEF, 16),
        ]
        true_state_bits = sum(w for _, w in decoy_chunks)
        snap, pvs = _build_tagged_game_snapshot(
            tag_seed=seed,
            entities=[
                {"entity_num": 6, "has_base": True, "state_chunks": decoy_chunks},
                {"entity_num": 7, "has_base": True, "state_bits": 180},
            ],
            base_pvs=[0] * PVS_WORDS,
            gamestate_bits=40,
            relayed_tail_bits=8,
        )
        bases = {6: (100, 485), 7: (101, 485)}
        res = decode_snapshot_tag_synced(snap, entity_bases=bases, server_demo=False, base_pvs=[0] * PVS_WORDS)
        self.assertEqual(res["snapshot_pvs"], pvs)
        self.assertEqual([e["entity_num"] for e in res["entities"]], [6, 7])
        self.assertEqual(res["entities"][0]["state_bits"], true_state_bits)
        self.assertEqual(res["entities"][1]["state_bits"], 180)

    def test_tagless_short_and_routed_server_snapshots(self) -> None:
        for payload in (b"\0\0abc", bytes.fromhex("0a00 0800 0000 0300 09000000")):
            session = _AnalysisSession("demo", "", True, None, None, 12)
            session.process_snapshot(1, payload)
            self.assertEqual(session.snapshots_tagless, 1, session.failure_samples)
            self.assertEqual(session.snapshots_failed, 0)

    def test_corrupted_unreliable_tag_raises(self) -> None:
        snap, _ = _build_tagged_game_snapshot(
            tag_seed=42,
            entities=[{"entity_num": 0, "spawn_id": 1, "entity_def": 10, "state_bits": 16}],
            corrupt_unrel_tag=True,
        )
        with self.assertRaises(ProtocolError):
            decode_snapshot_tag_synced(snap)

    def test_large_snapshot_1100_entities_no_recursion_error(self) -> None:
        entities = [
            {"entity_num": i, "has_base": True, "state_bits": 4}
            for i in range(1100)
        ]
        bases = {i: (i + 1, 10) for i in range(1100)}
        snap, pvs = _build_tagged_game_snapshot(
            tag_seed=77777,
            entities=entities,
            base_pvs=[0] * PVS_WORDS,
            gamestate_bits=32,
            relayed_tail_bits=8,
        )
        res = decode_snapshot_tag_synced(snap, entity_bases=bases, server_demo=False, base_pvs=[0] * PVS_WORDS)
        self.assertEqual(res["snapshot_pvs"], pvs)
        self.assertEqual(res["entity_count"], 1100)
        self.assertEqual(res["entities"][0]["entity_num"], 0)
        self.assertEqual(res["entities"][-1]["entity_num"], 1099)


class TestDemoAnalysisAndDiff(unittest.TestCase):
    def test_synthetic_client_and_server_demos_and_q4max_diff(self) -> None:
        defs = [
            {"index": 1, "name": "item_health_mega", "spawnclass": "idItem", "file": "def/items.def"},
            {"index": 2, "name": "player_marine_mp", "spawnclass": "idPlayer", "file": "def/player.def"},
            {"index": 3, "name": "projectile_rocket_mp", "spawnclass": "idProjectile", "file": "def/weapons/rl.def"},
            {"index": 4, "name": "domination_point", "spawnclass": "DominationPoint", "file": "def/domination.def"},
        ]

        base_snap1, base_pvs1 = _build_tagged_game_snapshot(
            tag_seed=1001,
            entities=[
                {"entity_num": 0, "spawn_id": 10, "entity_def": 2, "state_bits": 1340},
                {"entity_num": 50, "spawn_id": 20, "entity_def": 1, "state_bits": 1},
                {"entity_num": 90, "spawn_id": 30, "entity_def": 3, "state_bits": 161},
            ],
            unreliable_records=[bytes([GAME_UNRELIABLE_RECORD_CLIENTNUM, 0, 1]) + b"\x00" * 42],
            gamestate_bits=594,
            relayed_tail_bits=0,
        )
        base_snap2, _ = _build_tagged_game_snapshot(
            tag_seed=1002,
            entities=[
                {"entity_num": 0, "has_base": True, "state_bits": 225},
                {"entity_num": 50, "has_base": True, "state_bits": 2},
            ],
            base_pvs=base_pvs1,
            gamestate_bits=594,
            relayed_tail_bits=0,
        )
        base_pkts = []
        base_pkts.extend(
            pack_retail_channel_message(
                777,
                1,
                0,
                [(1, bytes([6, DEMO_RECORD_CLIENTNUM, 0, 18]) + b"\x00" * 15)],
                _wrap_server_snapshot_unreliable(1, 1, 11, 1011, base_snap1),
            )
        )
        base_pkts.extend(
            pack_retail_channel_message(
                777,
                2,
                0,
                [
                    (2, bytes([6, DEMO_RECORD_EXCLUDE, 0xFF, 20]) + b"\x00" * 6),
                    (3, bytes([6, DEMO_RECORD_INSTANCE, 0xFF, 0, 38]) + b"\x00" * 4),
                ],
                _wrap_server_snapshot_unreliable(1, 2, 12, 1022, base_snap2),
            )
        )

        q4max_snap1, q4max_pvs1 = _build_tagged_game_snapshot(
            tag_seed=2001,
            entities=[
                {"entity_num": 0, "spawn_id": 10, "entity_def": 2, "state_bits": 1364},
                {"entity_num": 50, "spawn_id": 20, "entity_def": 1, "state_bits": 1},
                {"entity_num": 90, "spawn_id": 30, "entity_def": 3, "state_bits": 161},
                {"entity_num": 110, "spawn_id": 40, "entity_def": 4, "state_bits": 96},
            ],
            unreliable_records=[
                bytes([GAME_UNRELIABLE_RECORD_AREAS]) + b"\x00" * 8 + bytes([4, 0xAA, 0xBB]),
            ],
            gamestate_bits=626,
            relayed_tail_bits=0,
        )
        q4max_pkts = pack_retail_channel_message(
            777,
            1,
            0,
            [
                (1, bytes([6, DEMO_RECORD_CLIENTNUM, 0, 18]) + b"\x00" * 15),
                (2, bytes([6, DEMO_RECORD_CLIENTNUM, 0, 39]) + b"\x11\x22\x33\x44\x55\x66"),
                (3, bytes([6, DEMO_RECORD_CLIENTNUM, 0, 40]) + b"\x77\x88"),
            ],
            _wrap_server_snapshot_unreliable(1, 1, 11, 1004, q4max_snap1),
        )

        with tempfile.TemporaryDirectory() as tmp:
            base_path = Path(tmp) / "vanilla.ndmo85"
            targ_path = Path(tmp) / "q4max.ndmo85"
            base_path.write_bytes(_build_synthetic_ndmo85(base_pkts, server_demo=True, fs_game="q4mp"))
            targ_path.write_bytes(_build_synthetic_ndmo85(q4max_pkts, server_demo=True, fs_game="q4max"))

            base_rep = analyze_ndmo85(base_path, entity_defs=defs, entity_def_bits=12)
            targ_rep = analyze_ndmo85(targ_path, entity_defs=defs, entity_def_bits=12)

            self.assertEqual(base_rep["snapshots"]["decoded"], 2)
            self.assertEqual(base_rep["snapshots"]["failed"], 0)
            self.assertEqual([r["id"] for r in base_rep["game_reliables"]["s2c"]], [18, 20, 38])
            self.assertEqual(targ_rep["game_reliables"]["unknown_s2c_ids"], [39, 40])
            self.assertEqual(targ_rep["game_unreliables"]["unknown_s2c_ids"], [4])

            diff = diff_reports(base_rep, targ_rep)
            by_cls = {c["class_key"]: c for c in diff["class_diffs"]}
            self.assertEqual(by_cls["player_marine_mp [local]"]["status"], "changed_full_bits")
            self.assertEqual(by_cls["player_marine_mp [local]"]["full_bits_delta_median"], 24)
            self.assertEqual(by_cls["projectile_rocket_mp"]["status"], "unchanged")
            self.assertEqual(by_cls["domination_point"]["status"], "target_only")
            self.assertAlmostEqual(diff["post_pvs_bits_delta"]["median_delta"], 32, delta=7)

            rel_by_id = {m["id"]: m for m in diff["s2c_game_reliable_diffs"]}
            self.assertEqual(rel_by_id[39]["status"], "new_unknown")
            self.assertEqual(rel_by_id[40]["status"], "new_unknown")

            md = format_diff_markdown(diff)
            self.assertIn("player_marine_mp [local]", md)
            self.assertIn("+24", md)
            self.assertIn("UNKNOWN_39", md)
            self.assertIn("C->S `GAME_RELIABLE_MESSAGE_*` diff", md)
            self.assertIn("S->C `GAME_UNRELIABLE_MESSAGE_*` diff", md)
            self.assertIn("Post-PVS `GameState` (`post_pvs_bits`) diff", md)

    def test_diff_client_capture_against_server_demo_splits_local_and_remote_players(self) -> None:
        defs = [
            {"index": 2, "name": "player_marine_mp", "spawnclass": "idPlayer", "file": "def/player.def"},
        ]
        srv_snap, _ = _build_tagged_game_snapshot(
            tag_seed=4001,
            entities=[
                {"entity_num": 0, "spawn_id": 10, "entity_def": 2, "state_bits": 1340},
                {"entity_num": 1, "spawn_id": 11, "entity_def": 2, "state_bits": 1340},
            ],
            gamestate_bits=600,
            relayed_tail_bits=0,
        )
        srv_pkts = pack_retail_channel_message(
            777, 1, 0, [], _wrap_server_snapshot_unreliable(1, 1, 11, 1011, srv_snap)
        )
        cli_snap, _ = _build_tagged_game_snapshot(
            tag_seed=4002,
            entities=[
                {"entity_num": 0, "spawn_id": 10, "entity_def": 2, "state_bits": 1364},
                {"entity_num": 1, "spawn_id": 11, "entity_def": 2, "state_bits": 420},
            ],
            gamestate_bits=600,
            relayed_tail_bits=8,
        )
        cli_pkts = pack_retail_channel_message(
            777, 1, 0, [], _wrap_server_snapshot_unreliable(1, 1, 11, 1004, cli_snap)
        )
        with tempfile.TemporaryDirectory() as tmp:
            srv_path = Path(tmp) / "srv.ndmo85"
            cli_path = Path(tmp) / "cli.ndmo85"
            srv_path.write_bytes(_build_synthetic_ndmo85(srv_pkts, server_demo=True, fs_game="q4mp"))
            cli_path.write_bytes(_build_synthetic_ndmo85(cli_pkts, server_demo=False, client_num=0, fs_game="q4max"))
            srv_rep = analyze_ndmo85(srv_path, entity_defs=defs, entity_def_bits=12)
            cli_rep = analyze_ndmo85(cli_path, entity_defs=defs, entity_def_bits=12)
            diff = diff_reports(srv_rep, cli_rep)
            by_cls = {c["class_key"]: c for c in diff["class_diffs"]}
            self.assertEqual(by_cls["player_marine_mp [local]"]["status"], "changed_full_bits")
            self.assertEqual(by_cls["player_marine_mp [local]"]["full_bits_delta_median"], 24)
            self.assertEqual(by_cls["player_marine_mp [remote]"]["status"], "target_only")
            self.assertEqual(by_cls["player_marine_mp [remote]"]["target_full_bits"]["median"], 420)

    def test_client_demo_applysnapshot_base_tracking(self) -> None:
        init_pvs = [0] * PVS_WORDS
        init_pvs[0] = 1
        snap1, pvs1 = _build_tagged_game_snapshot(
            tag_seed=3001,
            entities=[
                {"entity_num": 0, "has_base": True, "state_bits": 270},
                {"entity_num": 5, "has_base": False, "spawn_id": 77, "entity_def": 2, "state_bits": 400},
            ],
            base_pvs=init_pvs,
            gamestate_bits=40,
            relayed_tail_bits=8,
        )
        snap2, _ = _build_tagged_game_snapshot(
            tag_seed=3002,
            entities=[
                {"entity_num": 5, "has_base": True, "state_bits": 120},
            ],
            base_pvs=pvs1,
            gamestate_bits=40,
            relayed_tail_bits=8,
        )
        pkts = []
        pkts.extend(
            pack_retail_channel_message(
                777, 1, 0, [], _wrap_server_snapshot_unreliable(1, 1, 11, 1011, snap1)
            )
        )
        pkts.extend(
            pack_retail_channel_message(
                777,
                2,
                0,
                [(1, struct.pack("<Bi", 5, 1))],
                _wrap_server_snapshot_unreliable(1, 2, 12, 1022, snap2),
            )
        )
        with tempfile.TemporaryDirectory() as tmp:
            demo_path = Path(tmp) / "client.ndmo85"
            demo_path.write_bytes(
                _build_synthetic_ndmo85(
                    pkts,
                    server_demo=False,
                    initial_bases={0: (10, 2)},
                    initial_pvs=init_pvs,
                )
            )
            rep = analyze_ndmo85(demo_path)
            self.assertEqual(rep["snapshots"]["decoded"], 2)
            self.assertEqual(rep["snapshots"]["entities_full"], 1)
            self.assertEqual(rep["snapshots"]["entities_delta"], 2)
            self.assertEqual(rep["engine_reliables"]["s2c"]["APPLYSNAPSHOT"], 1)


class TestSanitizingCaptureAndPaks(unittest.TestCase):
    def test_raw_capture_preserves_only_server_channel_errors(self) -> None:
        bad = struct.pack("<HIh", 1, 2, -1)
        with tempfile.TemporaryDirectory() as tmp:
            capture = Path(tmp) / "errors.q4pcap"
            proxy = SanitizingRawCaptureProxy("127.0.0.1", 0, "127.0.0.1", 1, capture)
            try:
                proxy._emit("s2c", bad)
                proxy._emit("c2s", bad)
                proxy._emit("s2c", b"\xff\xffconnect\0")
            finally:
                proxy.close()
            server, client, oob = map(json.loads, capture.read_text().splitlines())
            self.assertEqual(server["raw_hex"], bad.hex())
            self.assertNotIn("raw_hex", client)
            self.assertNotIn("raw_hex", oob)
            self.assertEqual(analyze_q4pcap(capture)["metadata"]["packet_errors"], 1)

    def test_sanitizing_raw_capture_proxy_and_analyze_q4pcap(self) -> None:
        server_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        server_sock.bind(("127.0.0.1", 0))
        server_port = server_sock.getsockname()[1]

        client_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        client_sock.bind(("127.0.0.1", 0))
        client_sock.settimeout(2.0)
        server_sock.settimeout(2.0)

        with tempfile.TemporaryDirectory() as tmp:
            cap_path = Path(tmp) / "raw.q4pcap"
            proxy = SanitizingRawCaptureProxy("127.0.0.1", 0, "127.0.0.1", server_port, cap_path)
            proxy_addr = proxy.listen_addr
            t = threading.Thread(target=proxy.serve, kwargs={"max_packets": 6, "idle_timeout": 3.0}, daemon=True)
            t.start()

            try:
                secret_guid = "SECRET-GUID-99999"
                secret_pass = "TOPSECRET-PASS"
                c_connect = build_connect(PROTOCOL_285, 0, 0x3B164158, 0x1111, 55, 25000, secret_guid, secret_pass, 0)
                client_sock.sendto(c_connect, proxy_addr)
                _, srv_peer = server_sock.recvfrom(65535)

                server_sock.sendto(build_challenge_response(0x1111, 888, "", "q4max"), srv_peer)
                client_sock.recvfrom(65535)

                server_sock.sendto(
                    build_retail_pure_server([(to_i32(0x84855B3B), "q4max/zz-q4max-media-082.pk4")], [0x422CF46B]),
                    srv_peer,
                )
                client_sock.recvfrom(65535)

                server_sock.sendto(
                    build_connect_response(0, 1, 10, 1000, {"fs_game": "q4max", "si_mode": "DUEL240"}),
                    srv_peer,
                )
                client_sock.recvfrom(65535)

                snap, _ = _build_tagged_game_snapshot(
                    tag_seed=5555,
                    entities=[{"entity_num": 0, "spawn_id": 1, "entity_def": 485, "state_bits": 1360}],
                    gamestate_bits=48,
                    relayed_tail_bits=8,
                )
                s2c_chan = pack_retail_channel_message(
                    888,
                    1,
                    0,
                    [(1, bytes([6, 41, 0x01, 0x02, 0x03]))],
                    _wrap_server_snapshot_unreliable(1, 1, 11, 1004, snap),
                )[0]
                server_sock.sendto(s2c_chan, srv_peer)
                client_sock.recvfrom(65535)

                c2s_userinfo = BitWriter()
                c2s_userinfo.write_byte(1)
                c2s_userinfo.write_delta_dict({"ui_name": "PRIVATE-USERINFO-SECRET"})
                c2s_chan = pack_retail_channel_message(
                    55,
                    1,
                    1,
                    [
                        (1, c2s_userinfo.to_bytes()),
                        (2, bytes([4, 42, 0xFE, 0xED])),
                    ],
                    b"",
                )[0]
                client_sock.sendto(c2s_chan, proxy_addr)
                server_sock.recvfrom(65535)

                t.join(timeout=3.0)
            finally:
                proxy.stop()
                proxy.close()
                client_sock.close()
                server_sock.close()

            raw_text = cap_path.read_text(encoding="utf-8")
            self.assertNotIn(secret_guid, raw_text)
            self.assertNotIn(secret_pass, raw_text)
            self.assertNotIn(secret_guid.encode("latin-1").hex(), raw_text)
            self.assertNotIn("PRIVATE-USERINFO-SECRET", raw_text)
            for line in raw_text.splitlines():
                rec = json.loads(line)
                if rec.get("direction") == "c2s":
                    self.assertNotIn("raw_hex", rec)

            rep = analyze_q4pcap(cap_path)
            self.assertTrue(rep["metadata"]["has_raw_snapshots"])
            self.assertEqual(rep["snapshots"]["decoded"], 1)
            self.assertEqual(rep["snapshots"]["failed"], 0)
            self.assertEqual(rep["entity_classes"][0]["full_state_bits"]["min"], 1360)
            self.assertEqual(rep["game_reliables"]["unknown_s2c_ids"], [41])
            self.assertEqual(rep["game_reliables"]["unknown_c2s_ids"], [42])
            self.assertEqual(rep["metadata"]["pure_game_paks"][0]["checksum_hex"], "0x422cf46b")

            summary_path = Path(tmp) / "summary_only.q4pcap"
            summary_lines = [
                json.dumps({
                    "kind": "channel",
                    "direction": "s2c",
                    "status": "decoded",
                    "reliables": [{"id": 6, "name": "GAME", "delivered": True, "game_reliable_id": 45, "game_bytes": 9}],
                    "unreliable": {"present": True, "id": 3, "name": "SNAPSHOT", "snapshot_payload_bytes": 200},
                }),
            ]
            summary_path.write_text("\n".join(summary_lines) + "\n", encoding="utf-8")
            sum_rep = analyze_q4pcap(summary_path)
            self.assertFalse(sum_rep["metadata"]["has_raw_snapshots"])
            self.assertEqual(sum_rep["metadata"]["summary_only_snapshots"], 1)
            self.assertEqual(sum_rep["game_reliables"]["unknown_s2c_ids"], [45])
            self.assertEqual(sum_rep["metadata"]["packet_errors"], 0)

    def test_analyze_q4pcap_counts_packet_errors_and_decodes_tagless_q4max(self) -> None:
        q_buf = bytearray()
        for rec in (
            bytes([2]) + b"\x00" * 19,
            bytes([5]) + struct.pack("<fff", 1.0, 2.0, 3.0),
            bytes([6]) + b"\x00" * 27,
        ):
            q_buf.extend(struct.pack("<H", len(rec)))
            q_buf.extend(rec)
        tagless_snap = struct.pack("<H", len(q_buf)) + bytes(q_buf) + b"\x11\x22\x33\x44"
        s2c_good = pack_retail_channel_message(
            888,
            1,
            0,
            [(1, bytes([6, 47, 0x10, 0x00, 0x00, 0x00]))],
            _wrap_server_snapshot_unreliable(1, 1, 11, 1004, tagless_snap),
        )[0]

        with tempfile.TemporaryDirectory() as tmp:
            cap_path = Path(tmp) / "tagless_and_err.q4pcap"
            lines = [
                json.dumps({
                    "kind": "channel",
                    "direction": "s2c",
                    "status": "decoded",
                    "raw_hex": s2c_good.hex(),
                }),
                json.dumps({
                    "kind": "channel",
                    "direction": "s2c",
                    "status": "decoded",
                    "raw_hex": (struct.pack("<Hii", 888, 2, 0) + b"\x01\x00\x00\x00\xff\xff").hex(),
                }),
            ]
            cap_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
            rep = analyze_q4pcap(cap_path)
            self.assertEqual(rep["metadata"]["packet_errors"], 1)
            self.assertTrue(rep["metadata"]["tagless_mode"])
            self.assertEqual(rep["snapshots"]["seen"], 1)
            self.assertEqual(rep["snapshots"]["decoded"], 0)
            self.assertEqual(rep["snapshots"]["tagless"], 1)
            self.assertEqual(rep["snapshots"]["failed"], 0)
            self.assertEqual(rep["game_reliables"]["unknown_s2c_ids"], [47])
            self.assertEqual(rep["game_unreliables"]["unknown_s2c_ids"], [5, 6])

            tagged_snap, _ = _build_tagged_game_snapshot(
                tag_seed=1111,
                entities=[{"entity_num": 0, "spawn_id": 1, "entity_def": 10, "state_bits": 16}],
            )
            bad_snap, _ = _build_tagged_game_snapshot(
                tag_seed=1112,
                entities=[{"entity_num": 0, "spawn_id": 1, "entity_def": 10, "state_bits": 16}],
                corrupt_unrel_tag=True,
            )
            p1 = pack_retail_channel_message(888, 1, 0, [], _wrap_server_snapshot_unreliable(1, 1, 11, 1011, tagged_snap))[0]
            p2 = pack_retail_channel_message(888, 2, 0, [], _wrap_server_snapshot_unreliable(1, 2, 12, 1022, bad_snap))[0]
            vanilla_err_path = Path(tmp) / "vanilla_corrupt.q4pcap"
            vanilla_err_path.write_text(
                "\n".join(
                    json.dumps({"kind": "channel", "direction": "s2c", "status": "decoded", "raw_hex": p.hex()})
                    for p in (p1, p2)
                ) + "\n",
                encoding="utf-8",
            )
            v_rep = analyze_q4pcap(vanilla_err_path)
            self.assertFalse(v_rep["metadata"]["tagless_mode"])
            self.assertEqual(v_rep["snapshots"]["decoded"], 1)
            self.assertEqual(v_rep["snapshots"]["failed"], 1)

    def test_build_entity_def_table_and_inspect_paks(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            q4base = Path(tmp) / "q4base"
            q4base.mkdir()
            with zipfile.ZipFile(q4base / "pak001.pk4", "w") as pk:
                pk.writestr(
                    "def/items.def",
                    '/* entityDef commented_out { "spawnclass" "idFake" } */\n'
                    'entityDef item_base { "spawnclass" "idItem" }\n'
                    'entityDef item_health_mega { "inherit" "item_base" }\n',
                )
                pk.writestr(
                    "def/weapons/rocket.def",
                    '// entityDef commented_line { "spawnclass" "idFake" }\n'
                    'entityDef projectile_rocket_mp { "spawnclass" "idProjectile" }\n',
                )

            game_pk4 = Path(tmp) / "zz-q4max-game-082.pk4"
            with zipfile.ZipFile(game_pk4, "w") as pk:
                pk.writestr("gamex86.dll", b"MZ-SYNTHETIC-TEST")

            media_pk4 = Path(tmp) / "zz-q4max-media-082.pk4"
            with zipfile.ZipFile(media_pk4, "w") as pk:
                pk.writestr(
                    "def/domination.def",
                    'entityDef domination_point { "spawnclass" "DominationPoint" }\n',
                )
                pk.writestr(
                    "def/items.def",
                    'entityDef item_base { "spawnclass" "idItem" }\n'
                    'entityDef item_health_mega { "inherit" "item_base" }\n'
                    'entityDef item_armor_jacket { "inherit" "item_base" }\n',
                )
                pk.writestr("skins/domination.skin", "skin skins/domination_point {}\n")
                pk.writestr("materials/domination.mtr", "dom/point {}\n")
                pk.writestr("guis/hud.gui", "windowDef Desktop {}\n")
                pk.writestr("default.cfg", "seta si_mode DUEL240\n")

            bundle_zip = Path(tmp) / "q4max082.zip"
            with zipfile.ZipFile(bundle_zip, "w") as zf:
                zf.write(game_pk4, "q4max/zz-q4max-game-082.pk4")
                zf.write(media_pk4, "q4max/zz-q4max-media-082.pk4")

            base_table = build_entity_def_table([q4base])
            self.assertEqual([e["name"] for e in base_table], ["item_base", "item_health_mega", "projectile_rocket_mp"])
            self.assertEqual(base_table[1]["spawnclass"], "idItem")

            merged_table = build_entity_def_table([q4base, bundle_zip])
            self.assertEqual(
                [e["name"] for e in merged_table],
                ["domination_point", "item_base", "item_health_mega", "item_armor_jacket", "projectile_rocket_mp"],
            )
            self.assertEqual(merged_table[0]["spawnclass"], "DominationPoint")
            self.assertEqual(merged_table[3]["spawnclass"], "idItem")

            pk_rep = inspect_paks([bundle_zip], base_pak_dir=q4base)
            self.assertEqual(pk_rep["pak_count"], 2)
            by_name = {p["name"]: p for p in pk_rep["paks"]}
            self.assertTrue(by_name["q4max/zz-q4max-game-082.pk4"]["has_windows_gamex86_dll"])
            media = by_name["q4max/zz-q4max-media-082.pk4"]
            self.assertEqual(media["new_entity_defs"], ["domination_point", "item_armor_jacket"])
            self.assertEqual(media["new_spawnclasses"], ["DominationPoint"])
            self.assertEqual(media["skin_count"], 1)

    def test_optional_real_retail_ndmo85_tag_sync_if_present(self) -> None:
        retail_dir = os.environ.get("Q4PROTO_RETAIL_DIR")
        if not retail_dir:
            self.skipTest("Q4PROTO_RETAIL_DIR not set")
        root = Path(retail_dir)
        perftest_path = root / "q4mp" / "demos" / "id_perftest.ndmo85"
        serverdemo_path = root / "q4mp" / "demos" / "id_serverdemo.ndmo85"
        if not perftest_path.is_file() or not serverdemo_path.is_file():
            self.skipTest("id_perftest.ndmo85 / id_serverdemo.ndmo85 not present in Q4PROTO_RETAIL_DIR")
        q4base = root / "q4base"
        defs = build_entity_def_table([q4base])
        self.assertEqual(len(defs), 1804)

        perftest = analyze_ndmo85(perftest_path, entity_defs=defs)
        self.assertEqual(perftest["snapshots"]["decoded"], 1892)
        self.assertEqual(perftest["snapshots"]["failed"], 0)
        self.assertEqual(perftest["snapshots"]["entities_total"], 9930)
        self.assertEqual(perftest["game_reliables"]["unknown_s2c_ids"], [])
        self.assertEqual(perftest["game_unreliables"]["unknown_s2c_ids"], [])

        serverdemo = analyze_ndmo85(serverdemo_path, entity_defs=defs)
        self.assertEqual(serverdemo["snapshots"]["decoded"], 922)
        self.assertEqual(serverdemo["snapshots"]["failed"], 0)
        self.assertEqual(serverdemo["snapshots"]["entities_total"], 8742)
        self.assertEqual(serverdemo["game_reliables"]["unknown_s2c_ids"], [])
        self.assertEqual(serverdemo["game_unreliables"]["unknown_s2c_ids"], [])


if __name__ == "__main__":
    unittest.main()
