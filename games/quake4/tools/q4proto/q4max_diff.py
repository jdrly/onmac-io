#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Observation-only Quake 4 1.4.2 / Q4Max 0.82 tag-synced snapshot bit-diff and reliable cataloger."""

from __future__ import annotations

import argparse
import io
import json
import re
import select
import signal
import socket
import statistics
import struct
import sys
import time
import zipfile
from collections import Counter, defaultdict
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Callable, Optional

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parents[2]))

from tools.q4proto.q4proto_proxy import (
    CONNECTIONLESS_ID,
    FRAGMENT_BIT,
    FRAGMENT_SIZE,
    GAME_PAK_SLOTS,
    MAX_CLIENTS,
    MAX_DICT_KEYS,
    MAX_ENTITIES,
    MAX_GAME_MESSAGE_SIZE,
    MAX_MESSAGE_SIZE,
    MAX_PURE_PAKS,
    MAX_QUEUE_SIZE,
    MAX_SNAPSHOTS,
    MAX_STATE_BYTES,
    MAX_STRING_LEN,
    NDMO_IDENT,
    NDMO_VERSION,
    PROTOCOL_MAJOR,
    PROTOCOL_MINOR,
    PVS_WORDS,
    ProtocolError,
    Q4ProtoSessionDecoder,
    RETAIL_CLIENT_RELIABLE,
    RETAIL_SERVER_RELIABLE,
    USERCMD_BACKUP,
    decode_zero_run,
    md4_block_checksum,
    to_i32,
    u32_hex,
)

GENTITYNUM_BITS = 12
ENTITYNUM_WORLD = (1 << GENTITYNUM_BITS) - 2
ENTITYNUM_NONE = (1 << GENTITYNUM_BITS) - 1
SPAWNID_BITS = 32 - GENTITYNUM_BITS
DEFAULT_ENTITY_DEF_BITS = 12
MAX_GLOBAL_SHADER_PARMS = 12
DEFAULT_MAX_ENTITY_BITS = MAX_STATE_BYTES * 8 + 2048
DEFAULT_MAX_BACKTRACK_NODES = 8192
MAX_NESTED_PK4_BYTES = 256 * 1024 * 1024

RETAIL_GAME_RELIABLE: dict[int, str] = {
    0: "SPAWN_PLAYER",
    1: "DELETE_ENT",
    2: "CHAT",
    3: "TCHAT",
    4: "DB",
    5: "KILL",
    6: "DROPWEAPON",
    7: "RESTART",
    8: "SERVERINFO",
    9: "CALLVOTE",
    10: "CASTVOTE",
    11: "STARTVOTE",
    12: "UPDATEVOTE",
    13: "PORTALSTATES",
    14: "PORTAL",
    15: "VCHAT",
    16: "STARTSTATE",
    17: "MENU",
    18: "EVENT",
    19: "ITEMACQUIRESOUND",
    20: "DEATH",
    21: "GAMESTATE",
    22: "STAT",
    23: "ALL_STATS",
    24: "INGAMEAWARD",
    25: "SET_INSTANCE",
    26: "VOICECHAT_MUTING",
    27: "SERVER_ADMIN",
    28: "CALLPACKEDVOTE",
    29: "STARTPACKEDVOTE",
    30: "GETADMINBANLIST",
    31: "PRINT",
    32: "VOICEDATA_CLIENT",
    33: "VOICEDATA_CLIENT_ECHO",
    34: "VOICEDATA_CLIENT_TEST",
    35: "VOICEDATA_CLIENT_ECHO_TEST",
    36: "GETVOTEMAPS",
    37: "UNRELIABLE_MESSAGE",
    38: "EVENT_ACK",
}
RETAIL_GAME_RELIABLE_MAX_ID = 38

RETAIL_GAME_UNRELIABLE: dict[int, str] = {
    0: "EVENT",
    1: "EFFECT",
    2: "HITSCAN",
    3: "VOICEDATA_SERVER",
}
RETAIL_GAME_UNRELIABLE_MAX_ID = 3

GAME_UNRELIABLE_RECORD_CLIENTNUM = 0
GAME_UNRELIABLE_RECORD_AREAS = 1
GAME_UNRELIABLE_RECORD_AREAS_INSTANCE = 2

DEMO_RECORD_CLIENTNUM = 0
DEMO_RECORD_EXCLUDE = 1
DEMO_RECORD_INSTANCE = 2

_BLOCK_COMMENT_RE = re.compile(r"/\*.*?\*/", re.DOTALL)
_LINE_COMMENT_RE = re.compile(r"//[^\r\n]*")
_ENTITY_DEF_RE = re.compile(r'(?m)^\s*entityDef\s+"?([^\s"{]+)"?\s*\{')
_SPAWNCLASS_RE = re.compile(r'"spawnclass"\s+"([^"]+)"', re.IGNORECASE)
_INHERIT_RE = re.compile(r'"inherit"\s+"([^"]+)"', re.IGNORECASE)
_SKIN_RE = re.compile(r'(?m)^\s*skin\s+"?([^\s"{]+)"?')


class IdRandom:
    """Exact id Tech 4 idRandom LCG matching idlib/math/Random.h."""

    MAX_RAND = 0x7FFF

    def __init__(self, seed: int = 0) -> None:
        self.seed = to_i32(seed)

    def random_int(self) -> int:
        next_seed = (69069 * (self.seed & 0xFFFFFFFF) + 1) & 0xFFFFFFFF
        self.seed = to_i32(next_seed)
        return next_seed & self.MAX_RAND


def bits_for_entity_defs(count: int) -> int:
    if count <= 1:
        return 2
    return count.bit_length() + 1


class BitView:
    """Fast LSB-first bit view with 8-alignment shifted views for C-speed 32-bit tag scanning."""

    def __init__(self, data: bytes) -> None:
        self.data = data
        self.byte_len = len(data)
        self.total_bits = self.byte_len * 8
        self._bits_int = int.from_bytes(data, "little") if data else 0
        self._shifted: list[bytes] = []
        if self.byte_len > 0:
            for shift in range(8):
                self._shifted.append((self._bits_int >> shift).to_bytes(self.byte_len, "little"))

    def read_bits(self, bit_pos: int, num_bits: int) -> int:
        if num_bits == 0 or num_bits < -31 or num_bits > 32:
            raise ValueError(f"invalid bit count {num_bits}")
        signed = num_bits < 0
        width = -num_bits if signed else num_bits
        if bit_pos < 0 or bit_pos + width > self.total_bits:
            raise ProtocolError(f"bit read out of range: pos={bit_pos} width={width} total={self.total_bits}")
        val = (self._bits_int >> bit_pos) & ((1 << width) - 1)
        if signed and (val & (1 << (width - 1))):
            val -= 1 << width
        return val

    def find_u32_tag(self, expected_u32: int, min_bit: int, max_bit: int) -> list[int]:
        if max_bit < min_bit or self.byte_len < 4:
            return []
        lo = max(0, min_bit)
        hi = min(max_bit, self.total_bits - 32)
        if hi < lo:
            return []
        needle = struct.pack("<I", expected_u32 & 0xFFFFFFFF)
        hits: list[int] = []
        for shift in range(8):
            buf = self._shifted[shift]
            start_byte = (lo - shift + 7) // 8 if lo > shift else 0
            end_byte = (hi - shift) // 8
            if end_byte < start_byte:
                continue
            search_end = min(self.byte_len, end_byte + 4)
            idx = buf.find(needle, start_byte, search_end)
            while idx != -1 and idx <= end_byte:
                bit_pos = idx * 8 + shift
                if lo <= bit_pos <= hi:
                    hits.append(bit_pos)
                idx = buf.find(needle, idx + 1, search_end)
        hits.sort()
        return hits


def _parse_unreliable_queue(queue_bytes: bytes, server_demo: bool) -> list[dict[str, Any]]:
    records: list[dict[str, Any]] = []
    off = 0
    total = len(queue_bytes)
    while off < total:
        if total - off < 2:
            raise ProtocolError("truncated nested unreliable record header")
        rec_size = struct.unpack_from("<H", queue_bytes, off)[0]
        off += 2
        if rec_size <= 0 or off + rec_size > total:
            raise ProtocolError(f"invalid nested unreliable record size {rec_size}")
        raw = queue_bytes[off : off + rec_size]
        off += rec_size
        cursor = 0
        route_type: Optional[int] = None
        if server_demo:
            if len(raw) < 1:
                raise ProtocolError("truncated server-demo unreliable route")
            route_type = raw[0]
            if route_type == GAME_UNRELIABLE_RECORD_CLIENTNUM:
                cursor = 2
            elif route_type == GAME_UNRELIABLE_RECORD_AREAS:
                cursor = 9
            elif route_type == GAME_UNRELIABLE_RECORD_AREAS_INSTANCE:
                cursor = 10
            else:
                raise ProtocolError(f"invalid server-demo unreliable route {route_type}")
            if cursor >= len(raw):
                raise ProtocolError("truncated server-demo unreliable payload")
        msg_id = raw[cursor]
        payload = raw[cursor + 1 :]
        known = msg_id in RETAIL_GAME_UNRELIABLE
        records.append({
            "id": msg_id,
            "name": RETAIL_GAME_UNRELIABLE.get(msg_id, f"UNKNOWN_{msg_id}"),
            "known": known,
            "route_type": route_type,
            "payload_bytes": len(payload),
            "raw_bytes": len(raw),
            "sample_hex": payload[:24].hex() if not known else None,
        })
    return records


def _unwrap_server_demo_game_reliable(raw: bytes) -> tuple[int, bytes]:
    if not raw:
        raise ProtocolError("empty server-demo game reliable")
    route = raw[0]
    if route in (DEMO_RECORD_CLIENTNUM, DEMO_RECORD_EXCLUDE):
        offset = 2
    elif route == DEMO_RECORD_INSTANCE:
        offset = 3
    else:
        raise ProtocolError(f"invalid server-demo reliable route {route}")
    if offset >= len(raw):
        raise ProtocolError("truncated server-demo game reliable")
    return raw[offset], raw[offset + 1 :]


def _walk_pvs_tail(
    view: BitView,
    start_bit: int,
    min_post_pvs_bits: int,
    base_pvs: Optional[list[int]] = None,
) -> Optional[dict[str, Any]]:
    pos = start_bit
    changed_words = 0
    snapshot_pvs = list(base_pvs) if base_pvs is not None else [0] * PVS_WORDS
    for idx in range(PVS_WORDS):
        if pos >= view.total_bits:
            return None
        flag = (view._bits_int >> pos) & 1
        pos += 1
        if flag:
            if pos + 32 > view.total_bits:
                return None
            snapshot_pvs[idx] = (view._bits_int >> pos) & 0xFFFFFFFF
            pos += 32
            changed_words += 1
    post_pvs_bits = view.total_bits - pos
    if post_pvs_bits < min_post_pvs_bits:
        return None
    return {
        "pvs_bits": pos - start_bit,
        "pvs_changed_words": changed_words,
        "post_pvs_bits": post_pvs_bits,
        "after_pvs_bit": pos,
        "snapshot_pvs": snapshot_pvs,
    }


def _decode_entity_header(
    view: BitView,
    body_start: int,
    body_bits: int,
    ent_num: int,
    entity_bases: dict[int, tuple[int, int]],
    entity_def_bits: int,
) -> dict[str, Any]:
    base = entity_bases.get(ent_num)
    pos = body_start
    if base is None:
        if body_bits < SPAWNID_BITS + entity_def_bits:
            return {
                "has_base": False,
                "header_ok": False,
                "header_bits": 0,
                "spawn_id": None,
                "entity_def": None,
            }
        spawn_id = view.read_bits(pos, SPAWNID_BITS)
        pos += SPAWNID_BITS
        entity_def = view.read_bits(pos, entity_def_bits)
        pos += entity_def_bits
        return {
            "has_base": False,
            "header_ok": True,
            "header_bits": pos - body_start,
            "spawn_id": spawn_id,
            "entity_def": entity_def,
        }

    base_spawn_id, base_entity_def = base
    spawn_id = base_spawn_id
    entity_def = base_entity_def
    if body_bits < 2:
        return {
            "has_base": True,
            "header_ok": False,
            "header_bits": 0,
            "spawn_id": spawn_id,
            "entity_def": entity_def,
        }
    spawn_changed = view.read_bits(pos, 1)
    pos += 1
    if spawn_changed:
        if pos + SPAWNID_BITS > body_start + body_bits:
            return {
                "has_base": True,
                "header_ok": False,
                "header_bits": 0,
                "spawn_id": None,
                "entity_def": None,
            }
        spawn_id = view.read_bits(pos, SPAWNID_BITS)
        pos += SPAWNID_BITS
    if pos + 1 > body_start + body_bits:
        return {
            "has_base": True,
            "header_ok": False,
            "header_bits": 0,
            "spawn_id": spawn_id,
            "entity_def": None,
        }
    def_changed = view.read_bits(pos, 1)
    pos += 1
    if def_changed:
        if pos + entity_def_bits > body_start + body_bits:
            return {
                "has_base": True,
                "header_ok": False,
                "header_bits": 0,
                "spawn_id": spawn_id,
                "entity_def": None,
            }
        entity_def = view.read_bits(pos, entity_def_bits)
        pos += entity_def_bits
    return {
        "has_base": True,
        "header_ok": True,
        "header_bits": pos - body_start,
        "spawn_id": spawn_id,
        "entity_def": entity_def,
    }


def decode_snapshot_tag_synced(
    game_payload: bytes,
    entity_bases: Optional[dict[int, tuple[int, int]]] = None,
    server_demo: bool = False,
    entity_def_bits: int = DEFAULT_ENTITY_DEF_BITS,
    max_entity_bits: int = DEFAULT_MAX_ENTITY_BITS,
    max_backtrack_nodes: int = DEFAULT_MAX_BACKTRACK_NODES,
    base_pvs: Optional[list[int]] = None,
    max_entity_def: Optional[int] = None,
) -> dict[str, Any]:
    """Decode every entity bit-boundary in a retail 1.4.2 / Q4Max snapshot via idRandom check tags."""
    if len(game_payload) < 10:
        raise ProtocolError(f"snapshot payload too short ({len(game_payload)} bytes)")
    bases = entity_bases if entity_bases is not None else {}
    def_upper = max_entity_def if max_entity_def is not None else (1 << (entity_def_bits - 1))
    view = BitView(game_payload)

    tag_seed = view.read_bits(0, 32)
    rng = IdRandom(tag_seed)

    encoded_queue_size = view.read_bits(32, 16)
    queue_start_byte = 6
    queue_end_byte = queue_start_byte + encoded_queue_size
    if queue_end_byte + 4 > len(game_payload):
        raise ProtocolError(
            f"unreliable queue size {encoded_queue_size} exceeds snapshot length {len(game_payload)}"
        )
    queue_bytes = game_payload[queue_start_byte:queue_end_byte]
    unreliable_messages = _parse_unreliable_queue(queue_bytes, server_demo=server_demo)

    unrel_tag_bit = queue_end_byte * 8
    unrel_tag = view.read_bits(unrel_tag_bit, 32)
    expected_unrel_tag = rng.random_int()
    if unrel_tag != expected_unrel_tag:
        raise ProtocolError(
            f"unreliable-message tag mismatch: got {u32_hex(unrel_tag)}, expected {u32_hex(expected_unrel_tag)}"
        )

    entity_loop_start = unrel_tag_bit + 32
    min_post_pvs_bits = MAX_GLOBAL_SHADER_PARMS if server_demo else (MAX_GLOBAL_SHADER_PARMS + 8)
    min_tail_bits = GENTITYNUM_BITS + PVS_WORDS + min_post_pvs_bits

    failed: set[tuple[int, int]] = set()
    nodes_visited = 0

    def header_plausible(next_pos: int, next_ent: int) -> bool:
        if next_ent == ENTITYNUM_NONE or next_ent in bases:
            return True
        if next_pos + GENTITYNUM_BITS + SPAWNID_BITS + entity_def_bits > view.total_bits:
            return False
        edef = view.read_bits(next_pos + GENTITYNUM_BITS + SPAWNID_BITS, entity_def_bits)
        return 1 <= edef < def_upper

    def solve_iterative() -> Optional[tuple[list[tuple[int, int, int, int]], dict[str, Any]]]:
        nonlocal nodes_visited
        seen_set: set[int] = set()
        path: list[tuple[int, int, int, int]] = []
        stack: list[dict[str, Any]] = [{
            "pos": entity_loop_start,
            "seed": rng.seed,
            "ent_num": -1,
            "body_start": 0,
            "expected_tag": 0,
            "next_seed": 0,
            "candidates": None,
            "cand_idx": 0,
            "pushed_ent": False,
            "depended_on_seen": False,
        }]

        def pop_frame() -> None:
            f = stack.pop()
            if f["pushed_ent"]:
                seen_set.discard(f["ent_num"])
            if stack and f["depended_on_seen"]:
                stack[-1]["depended_on_seen"] = True
            if path:
                path.pop()

        while stack:
            frame = stack[-1]
            if frame["candidates"] is None:
                if nodes_visited >= max_backtrack_nodes:
                    return None
                pos = frame["pos"]
                seed = frame["seed"]
                state_key = (pos, seed)
                if base_pvs is None and state_key in failed:
                    pop_frame()
                    continue
                nodes_visited += 1
                if pos + GENTITYNUM_BITS > view.total_bits:
                    if base_pvs is None and not frame["depended_on_seen"]:
                        failed.add(state_key)
                    pop_frame()
                    continue

                ent_num = view.read_bits(pos, GENTITYNUM_BITS)
                if ent_num == ENTITYNUM_NONE:
                    tail = _walk_pvs_tail(view, pos + GENTITYNUM_BITS, min_post_pvs_bits, base_pvs=base_pvs)
                    if tail is not None:
                        if base_pvs is None or all(
                            ((tail["snapshot_pvs"][e >> 5] >> (e & 31)) & 1) == 1 for e in seen_set
                        ):
                            return (list(path), tail)
                    if base_pvs is None and not frame["depended_on_seen"]:
                        failed.add(state_key)
                    pop_frame()
                    continue

                if ent_num >= ENTITYNUM_WORLD:
                    if base_pvs is None and not frame["depended_on_seen"]:
                        failed.add(state_key)
                    pop_frame()
                    continue
                if ent_num in seen_set:
                    frame["depended_on_seen"] = True
                    pop_frame()
                    continue

                step_rng = IdRandom(seed)
                expected_tag = step_rng.random_int()
                body_start = pos + GENTITYNUM_BITS
                min_body = (SPAWNID_BITS + entity_def_bits) if ent_num not in bases else 2
                max_tag_pos = min(body_start + max_entity_bits, view.total_bits - 32 - min_tail_bits)
                raw_candidates = view.find_u32_tag(expected_tag, body_start + min_body, max_tag_pos)

                seen_set.add(ent_num)
                frame["ent_num"] = ent_num
                frame["body_start"] = body_start
                frame["expected_tag"] = expected_tag
                frame["next_seed"] = step_rng.seed
                frame["pushed_ent"] = True

                filtered: list[tuple[int, int]] = []
                for tag_pos in raw_candidates:
                    next_pos = tag_pos + 32
                    if next_pos + GENTITYNUM_BITS > view.total_bits:
                        continue
                    next_ent = view.read_bits(next_pos, GENTITYNUM_BITS)
                    if next_ent != ENTITYNUM_NONE and next_ent >= ENTITYNUM_WORLD:
                        continue
                    if next_ent != ENTITYNUM_NONE and next_ent in seen_set:
                        frame["depended_on_seen"] = True
                        continue
                    if not header_plausible(next_pos, next_ent):
                        continue
                    prio = 0 if (next_ent == ENTITYNUM_NONE or next_ent in bases) else 1
                    filtered.append((prio, tag_pos))
                if len(filtered) > 1:
                    filtered.sort()
                frame["candidates"] = [tag_pos for _, tag_pos in filtered]
                frame["cand_idx"] = 0

            idx = frame["cand_idx"]
            candidates = frame["candidates"]
            if idx < len(candidates):
                tag_pos = candidates[idx]
                frame["cand_idx"] = idx + 1
                path.append((frame["ent_num"], frame["body_start"], tag_pos, frame["expected_tag"]))
                stack.append({
                    "pos": tag_pos + 32,
                    "seed": frame["next_seed"],
                    "ent_num": -1,
                    "body_start": 0,
                    "expected_tag": 0,
                    "next_seed": 0,
                    "candidates": None,
                    "cand_idx": 0,
                    "pushed_ent": False,
                    "depended_on_seen": False,
                })
                continue

            if base_pvs is None and not frame["depended_on_seen"]:
                failed.add((frame["pos"], frame["seed"]))
            pop_frame()
        return None

    solved = solve_iterative()
    if solved is None:
        raise ProtocolError(
            f"failed to resynchronize entity tags from bit {entity_loop_start}/{view.total_bits} "
            f"(nodes={nodes_visited})"
        )

    raw_entities, tail = solved
    entities: list[dict[str, Any]] = []
    for ent_num, body_start, tag_pos, expected_tag in raw_entities:
        body_bits = tag_pos - body_start
        hdr = _decode_entity_header(view, body_start, body_bits, ent_num, bases, entity_def_bits)
        entities.append({
            "entity_num": ent_num,
            "is_player_slot": ent_num < MAX_CLIENTS,
            "has_base": hdr["has_base"],
            "header_ok": hdr["header_ok"],
            "header_bits": hdr["header_bits"],
            "spawn_id": hdr["spawn_id"],
            "entity_def": hdr["entity_def"],
            "body_bits": body_bits,
            "state_bits": body_bits - hdr["header_bits"] if hdr["header_ok"] else None,
            "tag": expected_tag,
        })

    return {
        "tag_seed": to_i32(tag_seed),
        "tag_seed_hex": u32_hex(tag_seed),
        "unreliable_queue_bytes": encoded_queue_size,
        "unreliable_messages": unreliable_messages,
        "unreliable_tag": expected_unrel_tag,
        "entities": entities,
        "entity_count": len(entities),
        "pvs_bits": tail["pvs_bits"],
        "pvs_changed_words": tail["pvs_changed_words"],
        "post_pvs_bits": tail["post_pvs_bits"],
        "snapshot_pvs": tail["snapshot_pvs"],
        "total_bits": view.total_bits,
        "backtrack_nodes": nodes_visited,
    }


def decode_snapshot_tagless_unreliables(
    game_payload: bytes,
    server_demo: bool = False,
) -> dict[str, Any]:
    """Decode the tagless (ASYNC_WRITE_TAGS=0) unreliable queue used by Q4Max 0.82."""
    if len(game_payload) < 2:
        raise ProtocolError(f"tagless snapshot payload too short ({len(game_payload)} bytes)")
    encoded_queue_size = struct.unpack_from("<H", game_payload, 0)[0]
    queue_end = 2 + encoded_queue_size
    if queue_end > len(game_payload):
        raise ProtocolError(
            f"tagless unreliable queue size {encoded_queue_size} exceeds snapshot length {len(game_payload)}"
        )
    unreliable_messages = _parse_unreliable_queue(game_payload[2:queue_end], server_demo=server_demo)
    return {
        "tagless": True,
        "unreliable_queue_bytes": encoded_queue_size,
        "unreliable_messages": unreliable_messages,
        "entity_stream_offset_bits": queue_end * 8,
        "total_bits": len(game_payload) * 8,
    }


def _strip_def_comments(text: str) -> str:
    text = _BLOCK_COMMENT_RE.sub("", text)
    return _LINE_COMMENT_RE.sub("", text)


def _extract_entity_defs_from_text(text: str, rel_path: str) -> list[dict[str, Any]]:
    cleaned = _strip_def_comments(text)
    entries: list[dict[str, Any]] = []
    n = len(cleaned)
    for m in _ENTITY_DEF_RE.finditer(cleaned):
        name = m.group(1)
        pos = m.end()
        depth = 1
        while pos < n and depth > 0:
            ch = cleaned[pos]
            if ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
            pos += 1
        body = cleaned[m.end() : max(m.end(), pos - 1)]
        sc_m = _SPAWNCLASS_RE.search(body)
        inh_m = _INHERIT_RE.search(body)
        entries.append({
            "name": name,
            "spawnclass": sc_m.group(1) if sc_m else None,
            "inherit": inh_m.group(1) if inh_m else None,
            "file": rel_path,
        })
    return entries


def _is_game_binary_pk4(name: str) -> bool:
    low = name.lower()
    if low == "pak018.pk4":
        return True
    if low.startswith("game") and low.endswith(".pk4"):
        return True
    if "q4max-game" in low and low.endswith(".pk4"):
        return True
    return False


def _collect_def_files_from_source(source: Path, target_map: dict[str, str]) -> None:
    if source.is_dir():
        pk4s = sorted(
            (p for p in source.glob("*.pk4") if not _is_game_binary_pk4(p.name)),
            key=lambda p: p.name.lower(),
        )
        for pk4 in pk4s:
            _collect_def_files_from_source(pk4, target_map)
        def_root = source / "def"
        if def_root.is_dir():
            for fp in sorted(def_root.rglob("*.def"), key=lambda p: p.as_posix().lower()):
                rel = fp.relative_to(source).as_posix()
                target_map[rel.lower()] = fp.read_text(encoding="latin-1", errors="replace")
        return

    low = source.name.lower()
    if low.endswith(".pk4"):
        with zipfile.ZipFile(source) as pk:
            for info in pk.infolist():
                fn = info.filename.replace("\\", "/")
                if fn.lower().startswith("def/") and fn.lower().endswith(".def") and not info.is_dir():
                    target_map[fn.lower()] = pk.read(info.filename).decode("latin-1", errors="replace")
    elif low.endswith(".zip"):
        with zipfile.ZipFile(source) as zf:
            nested = sorted(
                (i for i in zf.infolist() if i.filename.lower().endswith(".pk4")),
                key=lambda i: i.filename.lower(),
            )
            for info in nested:
                if _is_game_binary_pk4(Path(info.filename).name):
                    continue
                if info.file_size > MAX_NESTED_PK4_BYTES:
                    raise ProtocolError(f"nested pk4 {info.filename} exceeds size limit ({info.file_size} bytes)")
                raw = zf.read(info.filename)
                with zipfile.ZipFile(io.BytesIO(raw)) as pk:
                    for pi in pk.infolist():
                        fn = pi.filename.replace("\\", "/")
                        if fn.lower().startswith("def/") and fn.lower().endswith(".def") and not pi.is_dir():
                            target_map[fn.lower()] = pk.read(pi.filename).decode("latin-1", errors="replace")


def _decl_folder_order_key(rel_path: str) -> tuple[Any, ...]:
    parts = rel_path.lower().split("/")
    key: list[tuple[int, str]] = []
    for folder in parts[:-1]:
        key.append((1, folder))
    key.append((0, parts[-1]))
    return tuple(key)


def build_entity_def_table(sources: list[Path]) -> list[dict[str, Any]]:
    """Build retail DeclManager entityDef index table from pak directories, .pk4s, or .zips."""
    def_files: dict[str, str] = {}
    for src in sources:
        _collect_def_files_from_source(src, def_files)

    ordered_paths = sorted(def_files.keys(), key=_decl_folder_order_key)
    by_name: dict[str, dict[str, Any]] = {}
    ordered_names: list[str] = []
    for rel_path in ordered_paths:
        for entry in _extract_entity_defs_from_text(def_files[rel_path], rel_path):
            key = entry["name"].lower()
            if key not in by_name:
                ordered_names.append(key)
            by_name[key] = entry

    def resolve_spawnclass(name_key: str) -> Optional[str]:
        seen: set[str] = set()
        cur = name_key
        while cur and cur not in seen:
            seen.add(cur)
            rec = by_name.get(cur)
            if rec is None:
                return None
            if rec.get("spawnclass"):
                return rec["spawnclass"]
            inh = rec.get("inherit")
            cur = inh.lower() if inh else ""
        return None

    table: list[dict[str, Any]] = []
    for idx, key in enumerate(ordered_names):
        rec = by_name[key]
        table.append({
            "index": idx,
            "name": rec["name"],
            "spawnclass": resolve_spawnclass(key),
            "file": rec["file"],
        })
    return table


def load_entity_def_map(path: Path) -> list[dict[str, Any]]:
    raw = json.loads(path.read_text(encoding="utf-8"))
    if isinstance(raw, list):
        return raw
    if isinstance(raw, dict):
        out: list[dict[str, Any]] = []
        for k, v in raw.items():
            idx = int(k)
            if isinstance(v, str):
                out.append({"index": idx, "name": v, "spawnclass": None, "file": ""})
            else:
                out.append({
                    "index": idx,
                    "name": v.get("name", f"def_{idx}"),
                    "spawnclass": v.get("spawnclass"),
                    "file": v.get("file", ""),
                })
        out.sort(key=lambda item: item["index"])
        return out
    raise ProtocolError("invalid entityDef map JSON format")


class _DemoStreamReader:
    def __init__(self, data: bytes) -> None:
        self.data = data
        self.pos = 0

    def need(self, count: int) -> None:
        if count < 0 or self.pos + count > len(self.data):
            raise ProtocolError(f"demo truncated at {self.pos} reading {count} bytes")

    def i32(self) -> int:
        self.need(4)
        val = struct.unpack_from("<i", self.data, self.pos)[0]
        self.pos += 4
        return val

    def u16(self) -> int:
        self.need(2)
        val = struct.unpack_from("<H", self.data, self.pos)[0]
        self.pos += 2
        return val

    def u8(self) -> int:
        self.need(1)
        val = self.data[self.pos]
        self.pos += 1
        return val

    def read_bytes(self, count: int) -> bytes:
        self.need(count)
        out = self.data[self.pos : self.pos + count]
        self.pos += count
        return out

    def skip(self, count: int) -> None:
        self.need(count)
        self.pos += count

    def string(self, limit: int) -> str:
        count = self.i32()
        if count < 0 or count > limit:
            raise ProtocolError(f"demo string length {count}")
        raw = self.read_bytes(count)
        if b"\x00" in raw:
            raise ProtocolError("demo string contains NUL")
        return raw.decode("latin-1", errors="replace")

    def dict(self) -> dict[str, str]:
        count = self.i32()
        if count < 0 or count > MAX_DICT_KEYS:
            raise ProtocolError(f"demo dict count {count}")
        return {self.string(MAX_STRING_LEN): self.string(MAX_STRING_LEN) for _ in range(count)}

    def usercmd(self) -> Optional[tuple[int, ...]]:
        frame = self.i32()
        if frame == -1:
            return None
        self.need(25)
        rest = struct.unpack_from("<iiih3bhhh2B", self.data, self.pos)
        self.pos += 25
        return (frame,) + rest


def _parse_ndmo85_raw(data: bytes) -> dict[str, Any]:
    r = _DemoStreamReader(data)
    if len(data) < 16 or r.i32() != NDMO_IDENT:
        raise ProtocolError("not a Quake 4 network demo")
    version = r.i32()
    proto_raw = r.i32() & 0xFFFFFFFF
    protocol = (proto_raw >> 16, proto_raw & 0xFFFF)
    usercmd_start = r.i32()
    if version != NDMO_VERSION or protocol != (PROTOCOL_MAJOR, PROTOCOL_MINOR):
        raise ProtocolError(f"unsupported demo version={version} protocol={protocol[0]}.{protocol[1]}")
    if usercmd_start <= 16 or usercmd_start > len(data) - 4:
        raise ProtocolError("command stream offset outside file")

    fs_game_base = r.string(260)
    fs_game = r.string(260)
    pak_count = r.i32()
    if pak_count < 0 or pak_count > MAX_PURE_PAKS:
        raise ProtocolError(f"invalid pak count {pak_count}")
    paks: list[dict[str, Any]] = []
    record_os = -1
    game_paks: list[dict[str, Any]] = []
    if pak_count > 0:
        for _ in range(pak_count):
            name = r.string(260)
            cksum = r.i32()
            paks.append({"name": name, "checksum": cksum, "checksum_hex": u32_hex(cksum)})
        record_os = r.i32()
        for slot in range(GAME_PAK_SLOTS):
            gp_name = r.string(260)
            gp_cksum = r.i32()
            if gp_name or gp_cksum:
                game_paks.append({
                    "os": slot // 10,
                    "slot": slot % 10,
                    "name": gp_name,
                    "checksum": gp_cksum,
                    "checksum_hex": u32_hex(gp_cksum),
                })

    kind = r.u8()
    if kind > 1:
        raise ProtocolError(f"invalid recording kind {kind}")
    server_demo = kind == 1

    fields = [r.i32() for _ in range(7)]
    r.skip(4)
    r.u16()
    rest = [r.i32() for _ in range(10)]
    client_data_checksum = fields[0]
    client_time = fields[1]
    client_id = fields[2]
    client_num = fields[3]
    server_id = rest[0]
    snapshot_seq = rest[3]
    game_init_id = rest[6]

    if not server_demo:
        for _ in range(MAX_CLIENTS * USERCMD_BACKUP):
            r.usercmd()

    incoming_seq = r.i32()
    fragment_seq = r.i32()
    frag_len = r.i32()
    if frag_len < 0 or frag_len > MAX_MESSAGE_SIZE:
        raise ProtocolError(f"invalid fragment length {frag_len}")
    initial_fragment = r.read_bytes(frag_len)
    r.i32()
    reliable_last = r.i32()
    q_start, q_end = r.i32(), r.i32()
    if q_start < 0 or q_end < q_start or q_end > MAX_QUEUE_SIZE or q_end != q_start:
        raise ProtocolError("invalid reliable queue state")

    for _ in range(MAX_CLIENTS):
        r.dict()
    server_info = r.dict()
    synced_cvars = r.dict()

    initial_entity_states: dict[int, bytes] = {}
    initial_pvs: list[int] = [0] * PVS_WORDS
    if not server_demo:
        for number in range(MAX_ENTITIES):
            valid = r.u8()
            if valid > 1:
                raise ProtocolError("invalid entity flag")
            if valid:
                ent_no = r.i32()
                if ent_no != number:
                    raise ProtocolError("entity number mismatch")
                size = r.i32()
                if size < 1 or size > MAX_STATE_BYTES:
                    raise ProtocolError(f"invalid entity state size {size}")
                initial_entity_states[number] = r.read_bytes(size)
        pvs_block = r.read_bytes(MAX_CLIENTS * PVS_WORDS * 4)
        if 0 <= client_num < MAX_CLIENTS:
            pvs_off = client_num * PVS_WORDS * 4
            initial_pvs = list(struct.unpack_from(f"<{PVS_WORDS}I", pvs_block, pvs_off))

    player_count = r.i32()
    if player_count < 0 or player_count > MAX_CLIENTS:
        raise ProtocolError("invalid player count")
    player_slots: list[int] = []
    for _ in range(player_count):
        slot = r.i32()
        r.i32()
        player_slots.append(slot)

    pending_snapshots: dict[int, dict[int, bytes]] = {}
    pending_pvs: dict[int, list[int]] = {}
    if not server_demo:
        pending_snaps = r.i32()
        if pending_snaps < 0 or pending_snaps > MAX_SNAPSHOTS:
            raise ProtocolError("invalid pending snapshots")
        for _ in range(pending_snaps):
            seq = r.i32()
            states = r.i32()
            if states < 0 or states > MAX_ENTITIES:
                raise ProtocolError("invalid pending snapshot state count")
            snap_states: dict[int, bytes] = {}
            for _ in range(states):
                num = r.i32()
                size = r.i32()
                if not (0 <= num < MAX_ENTITIES) or size < 1 or size > MAX_STATE_BYTES:
                    raise ProtocolError("invalid pending snapshot entity state")
                snap_states[num] = r.read_bytes(size)
            pending_snapshots[seq] = snap_states
            pending_pvs[seq] = list(struct.unpack_from(f"<{PVS_WORDS}I", r.read_bytes(PVS_WORDS * 4), 0))

    initial_game_messages: list[bytes] = []
    for _ in range(2):
        size = r.i32()
        if size < 1 or size > MAX_GAME_MESSAGE_SIZE:
            raise ProtocolError("invalid game state message size")
        initial_game_messages.append(r.read_bytes(size))

    packets: list[tuple[int, int, int]] = []
    prev_time = client_time
    while True:
        if r.pos > usercmd_start - 4:
            raise ProtocolError("packets overrun usercmd_start")
        pkt_time = r.i32()
        if pkt_time == 0:
            if r.pos == usercmd_start:
                break
            pkt_time = prev_time
        size = r.i32()
        if size < 0 or size > MAX_MESSAGE_SIZE or r.pos > usercmd_start - size:
            raise ProtocolError(f"invalid demo packet size {size}")
        if pkt_time < prev_time:
            raise ProtocolError("demo packet timestamp regression")
        packets.append((pkt_time, r.pos, size))
        r.skip(size)
        prev_time = pkt_time
    if r.pos != usercmd_start or not packets:
        raise ProtocolError("packet stream end mismatch")

    return {
        "fs_game_base": fs_game_base,
        "fs_game": fs_game,
        "server_demo": server_demo,
        "record_os": record_os,
        "client_data_checksum": client_data_checksum,
        "client_data_checksum_hex": u32_hex(client_data_checksum),
        "client_num": client_num,
        "client_id": client_id,
        "server_id": server_id,
        "game_init_id": game_init_id,
        "snapshot_seq": snapshot_seq,
        "incoming_seq": incoming_seq,
        "fragment_seq": fragment_seq,
        "initial_fragment": initial_fragment,
        "reliable_last": reliable_last,
        "paks": paks,
        "game_paks": game_paks,
        "server_info": server_info,
        "synced_cvars": synced_cvars,
        "player_slots": player_slots,
        "initial_entity_states": initial_entity_states,
        "initial_pvs": initial_pvs,
        "pending_snapshots": pending_snapshots,
        "pending_pvs": pending_pvs,
        "initial_game_messages": initial_game_messages,
        "packets": packets,
        "data": data,
    }


@dataclass
class _RawChannelStream:
    direction: str
    expected_id: Optional[int] = None
    incoming_sequence: int = 0
    fragment_sequence: int = 0
    fragment_buffer: bytearray = field(default_factory=bytearray)
    reliable_last: int = 0
    dropped_packets: int = 0

    def feed(self, packet: bytes) -> Optional[dict[str, Any]]:
        if len(packet) < 6:
            self.dropped_packets += 1
            return None
        pkt_id_signed = struct.unpack_from("<h", packet, 0)[0]
        if pkt_id_signed == CONNECTIONLESS_ID:
            return None
        pkt_id = pkt_id_signed & 0xFFFF
        if self.expected_id is not None and pkt_id != (self.expected_id & 0xFFFF):
            self.dropped_packets += 1
            return None
        seq_bits = struct.unpack_from("<I", packet, 2)[0]
        fragmented = bool(seq_bits & FRAGMENT_BIT)
        sequence = seq_bits & 0x7FFFFFFF
        cursor = 6
        if fragmented:
            if len(packet) < 10:
                self.dropped_packets += 1
                return None
            frag_start, frag_len = struct.unpack_from("<hh", packet, 6)
            cursor = 10
            if sequence <= self.incoming_sequence:
                return None
            if sequence != self.fragment_sequence:
                self.fragment_sequence = sequence
                self.fragment_buffer = bytearray()
            if (
                frag_start != len(self.fragment_buffer)
                or frag_len < 0
                or frag_len > FRAGMENT_SIZE
                or frag_len > len(packet) - cursor
                or len(self.fragment_buffer) + frag_len > MAX_MESSAGE_SIZE
            ):
                self.dropped_packets += 1
                return None
            self.fragment_buffer.extend(packet[cursor : cursor + frag_len])
            if frag_len == FRAGMENT_SIZE:
                return None
            payload = bytes(self.fragment_buffer)
            self.fragment_buffer = bytearray()
        else:
            if sequence <= self.incoming_sequence:
                return None
            payload = packet[cursor:]

        self.incoming_sequence = sequence
        if len(payload) < 2:
            self.dropped_packets += 1
            return None
        message_size = struct.unpack_from("<h", payload, 0)[0]
        if (
            message_size < 6
            or message_size > MAX_MESSAGE_SIZE
            or message_size > 4 * (len(payload) - 2) + 8
        ):
            raise ProtocolError(f"invalid channel message size {message_size}")
        message = decode_zero_run(payload[2:], message_size)
        at = 4
        reliables: list[tuple[int, bool, bytes]] = []
        while True:
            if at + 2 > len(message):
                raise ProtocolError("truncated reliable header")
            rel_size = struct.unpack_from("<h", message, at)[0]
            at += 2
            if rel_size == 0:
                break
            if rel_size < 0 or at + 4 + rel_size > len(message):
                raise ProtocolError(f"invalid reliable size {rel_size}")
            rel_seq = struct.unpack_from("<i", message, at)[0]
            rel_body = message[at + 4 : at + 4 + rel_size]
            at += 4 + rel_size
            is_new = rel_seq == self.reliable_last + 1
            if is_new:
                self.reliable_last = rel_seq
            reliables.append((rel_seq, is_new, rel_body))
        return {
            "sequence": sequence,
            "reliables": reliables,
            "unreliable_raw": message[at:],
        }


def _extract_base_header(state_bytes: bytes, entity_def_bits: int) -> Optional[tuple[int, int]]:
    if len(state_bytes) * 8 < SPAWNID_BITS + entity_def_bits:
        return None
    view = BitView(state_bytes)
    spawn_id = view.read_bits(0, SPAWNID_BITS)
    entity_def = view.read_bits(SPAWNID_BITS, entity_def_bits)
    return (spawn_id, entity_def)


def _summarize_ints(values: list[int]) -> Optional[dict[str, Any]]:
    if not values:
        return None
    s = sorted(values)
    return {
        "count": len(s),
        "min": s[0],
        "median": int(statistics.median(s)),
        "max": s[-1],
    }


@dataclass
class _ClassAccumulator:
    full_body_bits: list[int] = field(default_factory=list)
    full_state_bits: list[int] = field(default_factory=list)
    delta_body_bits: list[int] = field(default_factory=list)
    delta_state_bits: list[int] = field(default_factory=list)
    local_player_full_state_bits: list[int] = field(default_factory=list)
    remote_player_full_state_bits: list[int] = field(default_factory=list)
    local_player_delta_state_bits: list[int] = field(default_factory=list)
    remote_player_delta_state_bits: list[int] = field(default_factory=list)
    entity_nums: set[int] = field(default_factory=set)

    def to_dict(self, def_idx: Optional[int], meta: Optional[dict[str, Any]]) -> dict[str, Any]:
        top_full = [
            {"bits": bits, "count": cnt}
            for bits, cnt in Counter(self.full_state_bits).most_common(6)
        ]
        out: dict[str, Any] = {
            "entity_def": def_idx,
            "name": meta["name"] if meta else (f"def_{def_idx}" if def_idx is not None else "unknown"),
            "spawnclass": meta.get("spawnclass") if meta else None,
            "unique_entities": len(self.entity_nums),
            "full_body_bits": _summarize_ints(self.full_body_bits),
            "full_state_bits": _summarize_ints(self.full_state_bits),
            "full_state_bits_top": top_full,
            "delta_body_bits": _summarize_ints(self.delta_body_bits),
            "delta_state_bits": _summarize_ints(self.delta_state_bits),
        }
        if (
            self.local_player_full_state_bits
            or self.remote_player_full_state_bits
            or self.local_player_delta_state_bits
            or self.remote_player_delta_state_bits
        ):
            out["player_split"] = {
                "local_full_state_bits": _summarize_ints(self.local_player_full_state_bits),
                "remote_full_state_bits": _summarize_ints(self.remote_player_full_state_bits),
                "local_delta_state_bits": _summarize_ints(self.local_player_delta_state_bits),
                "remote_delta_state_bits": _summarize_ints(self.remote_player_delta_state_bits),
            }
        return out


@dataclass
class _MessageCatalogAccumulator:
    sizes: list[int] = field(default_factory=list)
    sample_hex: Optional[str] = None

    def add(self, size: int, sample: Optional[str] = None) -> None:
        self.sizes.append(size)
        if self.sample_hex is None and sample:
            self.sample_hex = sample

    def to_dict(self, msg_id: int, names: dict[int, str]) -> dict[str, Any]:
        stats = _summarize_ints(self.sizes) or {"count": 0, "min": 0, "median": 0, "max": 0}
        rec: dict[str, Any] = {
            "id": msg_id,
            "name": names.get(msg_id, f"UNKNOWN_{msg_id}"),
            "known": msg_id in names,
            "count": stats["count"],
            "min_bytes": stats["min"],
            "median_bytes": stats["median"],
            "max_bytes": stats["max"],
        }
        if self.sample_hex is not None:
            rec["sample_hex"] = self.sample_hex
        return rec


class _AnalysisSession:
    def __init__(
        self,
        source_kind: str,
        source_path: str,
        server_demo: bool,
        local_client_num: Optional[int],
        entity_defs: Optional[list[dict[str, Any]]],
        entity_def_bits: int,
    ) -> None:
        self.source_kind = source_kind
        self.source_path = source_path
        self.server_demo = server_demo
        self.local_client_num = local_client_num
        self.entity_def_bits = entity_def_bits
        self.def_by_index: dict[int, dict[str, Any]] = {
            entry["index"]: entry for entry in (entity_defs or [])
        }
        self.entity_bases: dict[int, tuple[int, int]] = {}
        self.unapplied_snapshots: dict[int, dict[int, tuple[int, int]]] = {}
        self.current_pvs: Optional[list[int]] = None
        self.unapplied_pvs: dict[int, list[int]] = {}
        self.classes: dict[Optional[int], _ClassAccumulator] = defaultdict(_ClassAccumulator)
        self.s2c_game_reliables: dict[int, _MessageCatalogAccumulator] = defaultdict(_MessageCatalogAccumulator)
        self.c2s_game_reliables: dict[int, _MessageCatalogAccumulator] = defaultdict(_MessageCatalogAccumulator)
        self.game_unreliables: dict[int, _MessageCatalogAccumulator] = defaultdict(_MessageCatalogAccumulator)
        self.engine_s2c_reliables: Counter[str] = Counter()
        self.engine_c2s_reliables: Counter[str] = Counter()
        self.snapshots_seen = 0
        self.snapshots_decoded = 0
        self.snapshots_tagless = 0
        self.snapshots_failed = 0
        self.tagless_mode = False
        self.failure_samples: list[dict[str, Any]] = []
        self.entities_total = 0
        self.entities_full = 0
        self.entities_delta = 0
        self.pvs_bits_list: list[int] = []
        self.post_pvs_bits_list: list[int] = []
        self.max_backtrack_nodes_seen = 0
        self.metadata: dict[str, Any] = {}

    def record_s2c_game_reliable(self, game_id: Optional[int], payload_bytes: int, raw_payload: Optional[bytes] = None) -> None:
        if game_id is None:
            return
        sample = raw_payload[:24].hex() if (raw_payload is not None and game_id not in RETAIL_GAME_RELIABLE) else None
        self.s2c_game_reliables[game_id].add(payload_bytes, sample)
        if game_id == 7:
            self.entity_bases.clear()
            self.unapplied_snapshots.clear()
            if self.current_pvs is not None:
                self.current_pvs = [0] * PVS_WORDS
            self.unapplied_pvs.clear()

    def record_c2s_game_reliable(self, game_id: Optional[int], payload_bytes: int, raw_payload: Optional[bytes] = None) -> None:
        if game_id is None:
            return
        sample = raw_payload[:24].hex() if (raw_payload is not None and game_id not in RETAIL_GAME_RELIABLE) else None
        self.c2s_game_reliables[game_id].add(payload_bytes, sample)

    def apply_snapshot(self, seq: int) -> None:
        updates = self.unapplied_snapshots.pop(seq, None)
        if updates:
            self.entity_bases.update(updates)
        pvs_update = self.unapplied_pvs.pop(seq, None)
        if pvs_update is not None:
            self.current_pvs = pvs_update
        stale = [k for k in self.unapplied_snapshots if k < seq]
        for k in stale:
            del self.unapplied_snapshots[k]
        stale_pvs = [k for k in self.unapplied_pvs if k < seq]
        for k in stale_pvs:
            del self.unapplied_pvs[k]

    def process_snapshot(self, seq: int, game_payload: bytes) -> None:
        self.snapshots_seen += 1
        if self.tagless_mode:
            try:
                tagless = decode_snapshot_tagless_unreliables(game_payload, server_demo=self.server_demo)
            except ProtocolError as err:
                self.snapshots_failed += 1
                if len(self.failure_samples) < 10:
                    self.failure_samples.append({"snapshot_sequence": seq, "error": str(err)})
                return
            self.snapshots_tagless += 1
            for unrel in tagless["unreliable_messages"]:
                self.game_unreliables[unrel["id"]].add(unrel["payload_bytes"], unrel.get("sample_hex"))
            return
        max_edef = (max(self.def_by_index) + 1) if self.def_by_index else None
        try:
            decoded = decode_snapshot_tag_synced(
                game_payload,
                entity_bases=self.entity_bases,
                server_demo=self.server_demo,
                entity_def_bits=self.entity_def_bits,
                base_pvs=self.current_pvs,
                max_entity_def=max_edef,
            )
        except ProtocolError as err:
            err_text = str(err)
            if (
                self.snapshots_decoded == 0
                and (
                    "unreliable-message tag mismatch" in err_text
                    or "unreliable queue size" in err_text
                    or "nested unreliable record" in err_text
                    or "unreliable queue truncated" in err_text
                )
            ):
                try:
                    tagless = decode_snapshot_tagless_unreliables(game_payload, server_demo=self.server_demo)
                except ProtocolError:
                    pass
                else:
                    self.tagless_mode = True
                    self.snapshots_tagless += 1
                    for unrel in tagless["unreliable_messages"]:
                        self.game_unreliables[unrel["id"]].add(unrel["payload_bytes"], unrel.get("sample_hex"))
                    return
            self.snapshots_failed += 1
            if len(self.failure_samples) < 10:
                self.failure_samples.append({"snapshot_sequence": seq, "error": str(err)})
            return

        self.snapshots_decoded += 1
        self.max_backtrack_nodes_seen = max(self.max_backtrack_nodes_seen, decoded["backtrack_nodes"])
        self.pvs_bits_list.append(decoded["pvs_bits"])
        self.post_pvs_bits_list.append(decoded["post_pvs_bits"])

        for unrel in decoded["unreliable_messages"]:
            self.game_unreliables[unrel["id"]].add(unrel["payload_bytes"], unrel.get("sample_hex"))

        snap_updates: dict[int, tuple[int, int]] = {}
        for ent in decoded["entities"]:
            self.entities_total += 1
            ent_num = ent["entity_num"]
            def_idx = ent["entity_def"]
            acc = self.classes[def_idx]
            acc.entity_nums.add(ent_num)
            body_bits = ent["body_bits"]
            state_bits = ent["state_bits"]
            is_player = ent["is_player_slot"]
            is_local = self.server_demo or (
                self.local_client_num is not None and ent_num == self.local_client_num
            )
            if ent["has_base"]:
                self.entities_delta += 1
                acc.delta_body_bits.append(body_bits)
                if state_bits is not None:
                    acc.delta_state_bits.append(state_bits)
                    if is_player:
                        if is_local:
                            acc.local_player_delta_state_bits.append(state_bits)
                        else:
                            acc.remote_player_delta_state_bits.append(state_bits)
            else:
                self.entities_full += 1
                acc.full_body_bits.append(body_bits)
                if state_bits is not None:
                    acc.full_state_bits.append(state_bits)
                    if is_player:
                        if is_local:
                            acc.local_player_full_state_bits.append(state_bits)
                        else:
                            acc.remote_player_full_state_bits.append(state_bits)
            if ent["header_ok"] and ent["spawn_id"] is not None and def_idx is not None:
                snap_updates[ent_num] = (ent["spawn_id"], def_idx)

        if self.server_demo:
            self.entity_bases.update(snap_updates)
            self.current_pvs = decoded["snapshot_pvs"]
        else:
            self.unapplied_snapshots[seq] = snap_updates
            self.unapplied_pvs[seq] = decoded["snapshot_pvs"]

    def finalize(self) -> dict[str, Any]:
        class_list = [
            acc.to_dict(def_idx, self.def_by_index.get(def_idx) if def_idx is not None else None)
            for def_idx, acc in sorted(
                self.classes.items(),
                key=lambda kv: (kv[0] is None, kv[0] if kv[0] is not None else -1),
            )
        ]

        spawnclass_groups: dict[str, dict[str, list[int]]] = defaultdict(lambda: {"full": [], "delta": []})
        for cls in class_list:
            sc = cls["spawnclass"] or f"unresolved({cls['name']})"
            acc = self.classes[cls["entity_def"]]
            spawnclass_groups[sc]["full"].extend(acc.full_state_bits)
            spawnclass_groups[sc]["delta"].extend(acc.delta_state_bits)

        by_spawnclass = [
            {
                "spawnclass": sc,
                "full_state_bits": _summarize_ints(vals["full"]),
                "delta_state_bits": _summarize_ints(vals["delta"]),
            }
            for sc, vals in sorted(spawnclass_groups.items())
        ]

        s2c_rel = [
            acc.to_dict(mid, RETAIL_GAME_RELIABLE)
            for mid, acc in sorted(self.s2c_game_reliables.items())
        ]
        c2s_rel = [
            acc.to_dict(mid, RETAIL_GAME_RELIABLE)
            for mid, acc in sorted(self.c2s_game_reliables.items())
        ]
        unrel = [
            acc.to_dict(mid, RETAIL_GAME_UNRELIABLE)
            for mid, acc in sorted(self.game_unreliables.items())
        ]

        return {
            "schema_version": 1,
            "source_kind": self.source_kind,
            "source_path": self.source_path,
            "server_demo": self.server_demo,
            "entity_def_bits": self.entity_def_bits,
            "entity_defs_loaded": len(self.def_by_index),
            "metadata": self.metadata,
            "snapshots": {
                "seen": self.snapshots_seen,
                "decoded": self.snapshots_decoded,
                "tagless": self.snapshots_tagless,
                "failed": self.snapshots_failed,
                "entities_total": self.entities_total,
                "entities_full": self.entities_full,
                "entities_delta": self.entities_delta,
                "max_backtrack_nodes": self.max_backtrack_nodes_seen,
                "pvs_bits": _summarize_ints(self.pvs_bits_list),
                "post_pvs_bits": _summarize_ints(self.post_pvs_bits_list),
                "failure_samples": self.failure_samples,
            },
            "engine_reliables": {
                "s2c": dict(sorted(self.engine_s2c_reliables.items())),
                "c2s": dict(sorted(self.engine_c2s_reliables.items())),
            },
            "game_reliables": {
                "s2c": s2c_rel,
                "c2s": c2s_rel,
                "unknown_s2c_ids": [r["id"] for r in s2c_rel if not r["known"]],
                "unknown_c2s_ids": [r["id"] for r in c2s_rel if not r["known"]],
            },
            "game_unreliables": {
                "s2c": unrel,
                "unknown_s2c_ids": [r["id"] for r in unrel if not r["known"]],
            },
            "entity_classes": class_list,
            "by_spawnclass": by_spawnclass,
        }


def analyze_ndmo85(
    path: Path,
    entity_defs: Optional[list[dict[str, Any]]] = None,
    entity_def_bits: Optional[int] = None,
    max_snapshots: Optional[int] = None,
) -> dict[str, Any]:
    """Run tag-synced snapshot bit-boundary and reliable message analysis on a .ndmo85 demo."""
    raw = _parse_ndmo85_raw(path.read_bytes())
    def_bits = (
        entity_def_bits
        if entity_def_bits is not None
        else (bits_for_entity_defs(len(entity_defs)) if entity_defs else DEFAULT_ENTITY_DEF_BITS)
    )
    session = _AnalysisSession(
        source_kind="ndmo85",
        source_path=str(path),
        server_demo=raw["server_demo"],
        local_client_num=None if raw["server_demo"] else raw["client_num"],
        entity_defs=entity_defs,
        entity_def_bits=def_bits,
    )
    session.metadata = {
        "fs_game_base": raw["fs_game_base"],
        "fs_game": raw["fs_game"],
        "record_os": raw["record_os"],
        "client_data_checksum": raw["client_data_checksum"],
        "client_data_checksum_hex": raw["client_data_checksum_hex"],
        "client_num": raw["client_num"],
        "pak_count": len(raw["paks"]),
        "game_paks": raw["game_paks"],
        "server_info": raw["server_info"],
        "initial_entity_bases": len(raw["initial_entity_states"]),
        "initial_pending_snapshots": len(raw["pending_snapshots"]),
        "initial_game_message_sizes": [len(m) for m in raw["initial_game_messages"]],
        "packets": len(raw["packets"]),
    }

    session.current_pvs = list(raw["initial_pvs"])
    for ent_num, state_bytes in raw["initial_entity_states"].items():
        hdr = _extract_base_header(state_bytes, def_bits)
        if hdr is not None:
            session.entity_bases[ent_num] = hdr

    for seq, snap_states in raw["pending_snapshots"].items():
        parsed_snap: dict[int, tuple[int, int]] = {}
        for ent_num, state_bytes in snap_states.items():
            hdr = _extract_base_header(state_bytes, def_bits)
            if hdr is not None:
                parsed_snap[ent_num] = hdr
        session.unapplied_snapshots[seq] = parsed_snap
    for seq, pvs_words in raw["pending_pvs"].items():
        session.unapplied_pvs[seq] = list(pvs_words)

    channel = _RawChannelStream(
        direction="s2c",
        expected_id=raw["server_id"],
        incoming_sequence=raw["incoming_seq"],
        fragment_sequence=raw["fragment_seq"],
        fragment_buffer=bytearray(raw["initial_fragment"]),
        reliable_last=raw["reliable_last"],
    )

    last_snap = 0 if raw["server_demo"] else raw["snapshot_seq"]
    game_init_id = raw["game_init_id"]
    data = raw["data"]

    packet_errors = 0
    for _, offset, size in raw["packets"]:
        try:
            decoded_pkt = channel.feed(data[offset : offset + size])
        except ProtocolError:
            packet_errors += 1
            channel.dropped_packets += 1
            continue
        if decoded_pkt is None:
            continue
        for _, is_new, rel_body in decoded_pkt["reliables"]:
            if not is_new or not rel_body:
                continue
            rel_id = rel_body[0]
            rel_name = RETAIL_SERVER_RELIABLE.get(rel_id, f"UNKNOWN_{rel_id}")
            session.engine_s2c_reliables[rel_name] += 1
            if rel_id == 5 and len(rel_body) >= 5 and not raw["server_demo"]:
                apply_seq = struct.unpack_from("<i", rel_body, 1)[0]
                session.apply_snapshot(apply_seq)
            elif rel_id == 6 and len(rel_body) >= 2:
                if raw["server_demo"]:
                    try:
                        game_id, game_payload = _unwrap_server_demo_game_reliable(rel_body[1:])
                    except ProtocolError:
                        packet_errors += 1
                        continue
                    session.record_s2c_game_reliable(game_id, len(game_payload), game_payload)
                else:
                    session.record_s2c_game_reliable(rel_body[1], len(rel_body) - 2, rel_body[2:])

        unrel = decoded_pkt["unreliable_raw"]
        if len(unrel) >= 20:
            pkt_init_id, unrel_id = struct.unpack_from("<iB", unrel, 0)
            if unrel_id == 3 and pkt_init_id == game_init_id:
                snap_seq = struct.unpack_from("<i", unrel, 5)[0]
                if snap_seq > last_snap:
                    last_snap = snap_seq
                    session.process_snapshot(snap_seq, unrel[20:])
                    if max_snapshots is not None and session.snapshots_seen >= max_snapshots:
                        break

    report = session.finalize()
    report["metadata"]["dropped_packets"] = channel.dropped_packets
    report["metadata"]["packet_errors"] = packet_errors
    return report


def analyze_q4pcap(
    path: Path,
    entity_defs: Optional[list[dict[str, Any]]] = None,
    entity_def_bits: Optional[int] = None,
    max_snapshots: Optional[int] = None,
) -> dict[str, Any]:
    """Analyze a standard or raw-channel .q4pcap JSONL capture."""
    def_bits = (
        entity_def_bits
        if entity_def_bits is not None
        else (bits_for_entity_defs(len(entity_defs)) if entity_defs else DEFAULT_ENTITY_DEF_BITS)
    )
    session = _AnalysisSession(
        source_kind="q4pcap",
        source_path=str(path),
        server_demo=False,
        local_client_num=None,
        entity_defs=entity_defs,
        entity_def_bits=def_bits,
    )
    s2c_raw = _RawChannelStream(direction="s2c")
    c2s_raw = _RawChannelStream(direction="c2s")
    raw_channel_packets = 0
    summary_only_snapshots = 0
    packet_errors = 0
    last_snap = -1
    game_init_id: Optional[int] = None
    server_info: dict[str, str] = {}
    pure_paks: list[dict[str, Any]] = []
    pure_game_paks: list[dict[str, Any]] = []
    total_records = 0

    with path.open("r", encoding="utf-8") as fp:
        for line in fp:
            text = line.strip()
            if not text:
                continue
            rec = json.loads(text)
            total_records += 1
            direction = rec.get("direction", "s2c")
            kind = rec.get("kind")

            if kind == "oob":
                cmd = rec.get("command", "").lower()
                if direction == "s2c" and cmd == "challengeresponse" and "server_id" in rec:
                    s2c_raw.expected_id = rec["server_id"] & 0xFFFF
                elif direction == "c2s" and cmd == "connect" and "client_id" in rec:
                    c2s_raw.expected_id = rec["client_id"] & 0xFFFF
                elif direction == "s2c" and cmd == "pureserver":
                    pure_paks = rec.get("paks", [])
                    pure_game_paks = rec.get("game_paks", [])
                elif direction == "s2c" and cmd == "connectresponse":
                    session.local_client_num = rec.get("client_num")
                    game_init_id = rec.get("game_init_id")
                    server_info = dict(rec.get("server_info", {}))
                    session.entity_bases.clear()
                    session.unapplied_snapshots.clear()
                    session.current_pvs = [0] * PVS_WORDS
                    session.unapplied_pvs.clear()
                    s2c_raw = _RawChannelStream(direction="s2c", expected_id=s2c_raw.expected_id)
                    c2s_raw = _RawChannelStream(direction="c2s", expected_id=c2s_raw.expected_id)
                    last_snap = -1
                continue

            raw_hex = rec.get("raw_hex")
            if raw_hex:
                raw_channel_packets += 1
                pkt_bytes = bytes.fromhex(raw_hex)
                stream = s2c_raw if direction == "s2c" else c2s_raw
                try:
                    decoded_pkt = stream.feed(pkt_bytes)
                except ProtocolError:
                    packet_errors += 1
                    continue
                if decoded_pkt is None:
                    continue
                for _, is_new, rel_body in decoded_pkt["reliables"]:
                    if not is_new or not rel_body:
                        continue
                    rel_id = rel_body[0]
                    if direction == "s2c":
                        rel_name = RETAIL_SERVER_RELIABLE.get(rel_id, f"UNKNOWN_{rel_id}")
                        session.engine_s2c_reliables[rel_name] += 1
                        if rel_id == 5 and len(rel_body) >= 5:
                            session.apply_snapshot(struct.unpack_from("<i", rel_body, 1)[0])
                        elif rel_id == 6 and len(rel_body) >= 2:
                            session.record_s2c_game_reliable(rel_body[1], len(rel_body) - 2, rel_body[2:])
                    else:
                        rel_name = RETAIL_CLIENT_RELIABLE.get(rel_id, f"UNKNOWN_{rel_id}")
                        session.engine_c2s_reliables[rel_name] += 1
                        if rel_id == 4 and len(rel_body) >= 2:
                            session.record_c2s_game_reliable(rel_body[1], len(rel_body) - 2, rel_body[2:])
                if direction == "s2c":
                    unrel = decoded_pkt["unreliable_raw"]
                    if len(unrel) >= 5:
                        pkt_init_id, unrel_id = struct.unpack_from("<iB", unrel, 0)
                        if unrel_id == 2:
                            game_init_id = pkt_init_id
                            session.entity_bases.clear()
                            session.unapplied_snapshots.clear()
                            session.current_pvs = [0] * PVS_WORDS
                            session.unapplied_pvs.clear()
                            last_snap = -1
                        elif unrel_id == 3 and len(unrel) >= 20:
                            if game_init_id is None:
                                game_init_id = pkt_init_id
                            if pkt_init_id == game_init_id:
                                snap_seq = struct.unpack_from("<i", unrel, 5)[0]
                                if snap_seq > last_snap:
                                    last_snap = snap_seq
                                    session.process_snapshot(snap_seq, unrel[20:])
                                    if max_snapshots is not None and session.snapshots_seen >= max_snapshots:
                                        break
                continue

            if kind == "channel" and rec.get("status") == "decoded":
                for rel in rec.get("reliables", []):
                    if not rel.get("delivered", True):
                        continue
                    rel_name = rel.get("name", f"UNKNOWN_{rel.get('id')}")
                    if direction == "s2c":
                        session.engine_s2c_reliables[rel_name] += 1
                        if rel.get("id") == 6:
                            session.record_s2c_game_reliable(
                                rel.get("game_reliable_id"),
                                max(0, int(rel.get("game_bytes", 0)) - 1),
                            )
                    else:
                        session.engine_c2s_reliables[rel_name] += 1
                        if rel.get("id") == 4:
                            session.record_c2s_game_reliable(
                                rel.get("game_reliable_id"),
                                max(0, int(rel.get("game_bytes", 0)) - 1),
                            )
                unrel = rec.get("unreliable", {})
                if direction == "s2c" and unrel.get("present"):
                    if unrel.get("id") == 2 and "server_info" in unrel:
                        server_info = dict(unrel["server_info"])
                    elif unrel.get("id") == 3:
                        summary_only_snapshots += 1

    session.metadata = {
        "total_records": total_records,
        "raw_channel_packets": raw_channel_packets,
        "packet_errors": packet_errors,
        "summary_only_snapshots": summary_only_snapshots,
        "has_raw_snapshots": raw_channel_packets > 0,
        "tagless_mode": session.tagless_mode,
        "server_info": server_info,
        "pure_paks": pure_paks,
        "pure_game_paks": pure_game_paks,
    }
    return session.finalize()


def diff_reports(baseline: dict[str, Any], target: dict[str, Any]) -> dict[str, Any]:
    """Compute per-class bit-length, spawnclass, reliable, unreliable, and GameState deltas."""
    def base_key_for_class(entry: dict[str, Any]) -> str:
        name = entry.get("name", "")
        if name and not name.startswith("def_"):
            return name
        return f"def_{entry.get('entity_def')}"

    def expand_classes(report: dict[str, Any]) -> dict[str, dict[str, Any]]:
        expanded: dict[str, dict[str, Any]] = {}
        for entry in report.get("entity_classes", []):
            key = base_key_for_class(entry)
            ps = entry.get("player_split")
            if ps:
                if ps.get("local_full_state_bits") or ps.get("local_delta_state_bits"):
                    expanded[f"{key} [local]"] = {
                        "spawnclass": entry.get("spawnclass"),
                        "full_state_bits": ps.get("local_full_state_bits"),
                        "delta_state_bits": ps.get("local_delta_state_bits"),
                    }
                if ps.get("remote_full_state_bits") or ps.get("remote_delta_state_bits"):
                    expanded[f"{key} [remote]"] = {
                        "spawnclass": entry.get("spawnclass"),
                        "full_state_bits": ps.get("remote_full_state_bits"),
                        "delta_state_bits": ps.get("remote_delta_state_bits"),
                    }
            else:
                expanded[key] = {
                    "spawnclass": entry.get("spawnclass"),
                    "full_state_bits": entry.get("full_state_bits"),
                    "delta_state_bits": entry.get("delta_state_bits"),
                }
        return expanded

    base_classes = expand_classes(baseline)
    targ_classes = expand_classes(target)
    all_keys = sorted(set(base_classes) | set(targ_classes))

    class_diffs: list[dict[str, Any]] = []
    for k in all_keys:
        b = base_classes.get(k)
        t = targ_classes.get(k)
        b_full = (b or {}).get("full_state_bits")
        t_full = (t or {}).get("full_state_bits")
        b_delta = (b or {}).get("delta_state_bits")
        t_delta = (t or {}).get("delta_state_bits")

        full_min_delta = (t_full["min"] - b_full["min"]) if (b_full and t_full) else None
        full_med_delta = (t_full["median"] - b_full["median"]) if (b_full and t_full) else None
        full_max_delta = (t_full["max"] - b_full["max"]) if (b_full and t_full) else None
        delta_med_delta = (t_delta["median"] - b_delta["median"]) if (b_delta and t_delta) else None

        if b is None:
            status = "target_only"
        elif t is None:
            status = "baseline_only"
        elif full_min_delta or full_med_delta or full_max_delta:
            status = "changed_full_bits"
        elif b_full is None or t_full is None:
            status = "delta_only_changed" if delta_med_delta else "delta_only"
        else:
            status = "unchanged"

        class_diffs.append({
            "class_key": k,
            "spawnclass": (t or b or {}).get("spawnclass"),
            "status": status,
            "baseline_full_bits": b_full,
            "target_full_bits": t_full,
            "full_bits_delta_min": full_min_delta,
            "full_bits_delta_median": full_med_delta,
            "full_bits_delta_max": full_max_delta,
            "baseline_delta_bits": b_delta,
            "target_delta_bits": t_delta,
            "delta_bits_delta_median": delta_med_delta,
        })

    base_sc = {s["spawnclass"]: s for s in baseline.get("by_spawnclass", [])}
    targ_sc = {s["spawnclass"]: s for s in target.get("by_spawnclass", [])}
    spawnclass_diffs: list[dict[str, Any]] = []
    for sc in sorted(set(base_sc) | set(targ_sc)):
        b_full = (base_sc.get(sc) or {}).get("full_state_bits")
        t_full = (targ_sc.get(sc) or {}).get("full_state_bits")
        med_delta = (t_full["median"] - b_full["median"]) if (b_full and t_full) else None
        min_delta = (t_full["min"] - b_full["min"]) if (b_full and t_full) else None
        max_delta = (t_full["max"] - b_full["max"]) if (b_full and t_full) else None
        spawnclass_diffs.append({
            "spawnclass": sc,
            "baseline_full_bits": b_full,
            "target_full_bits": t_full,
            "full_bits_delta_min": min_delta,
            "full_bits_delta_median": med_delta,
            "full_bits_delta_max": max_delta,
            "changed": bool(min_delta or med_delta or max_delta) if (b_full and t_full) else (sc not in base_sc),
        })

    def diff_msg_list(b_list: list[dict[str, Any]], t_list: list[dict[str, Any]]) -> list[dict[str, Any]]:
        b_map = {m["id"]: m for m in b_list}
        t_map = {m["id"]: m for m in t_list}
        out: list[dict[str, Any]] = []
        for mid in sorted(set(b_map) | set(t_map)):
            bm = b_map.get(mid)
            tm = t_map.get(mid)
            if bm is None:
                status = "new_unknown" if not tm["known"] else "target_only"
            elif tm is None:
                status = "baseline_only"
            elif bm["min_bytes"] != tm["min_bytes"] or bm["max_bytes"] != tm["max_bytes"]:
                status = "size_changed"
            else:
                status = "unchanged"
            out.append({
                "id": mid,
                "name": (tm or bm)["name"],
                "known": (tm or bm)["known"],
                "status": status,
                "baseline": bm,
                "target": tm,
                "min_bytes_delta": (tm["min_bytes"] - bm["min_bytes"]) if (bm and tm) else None,
                "max_bytes_delta": (tm["max_bytes"] - bm["max_bytes"]) if (bm and tm) else None,
            })
        return out

    b_post = (baseline.get("snapshots", {}) or {}).get("post_pvs_bits")
    t_post = (target.get("snapshots", {}) or {}).get("post_pvs_bits")

    return {
        "schema_version": 1,
        "baseline_source": baseline.get("source_path"),
        "target_source": target.get("source_path"),
        "changed_classes": [
            c for c in class_diffs if c["status"] in ("changed_full_bits", "delta_only_changed", "target_only")
        ],
        "class_diffs": class_diffs,
        "spawnclass_diffs": spawnclass_diffs,
        "s2c_game_reliable_diffs": diff_msg_list(
            baseline.get("game_reliables", {}).get("s2c", []),
            target.get("game_reliables", {}).get("s2c", []),
        ),
        "c2s_game_reliable_diffs": diff_msg_list(
            baseline.get("game_reliables", {}).get("c2s", []),
            target.get("game_reliables", {}).get("c2s", []),
        ),
        "s2c_game_unreliable_diffs": diff_msg_list(
            baseline.get("game_unreliables", {}).get("s2c", []),
            target.get("game_unreliables", {}).get("s2c", []),
        ),
        "post_pvs_bits_delta": {
            "baseline": b_post,
            "target": t_post,
            "min_delta": (t_post["min"] - b_post["min"]) if (b_post and t_post) else None,
            "median_delta": (t_post["median"] - b_post["median"]) if (b_post and t_post) else None,
            "max_delta": (t_post["max"] - b_post["max"]) if (b_post and t_post) else None,
        },
    }


def format_diff_markdown(diff: dict[str, Any]) -> str:
    """Render a diff_reports() dictionary as concise Markdown tables."""
    lines: list[str] = [
        f"### Entity class bit-length diff (`{diff.get('baseline_source')}` vs `{diff.get('target_source')}`)",
        "",
        "| EntityDef | Spawnclass | Status | Base full (min/med/max) | Target full (min/med/max) | Full delta (min/med/max) | Delta-mode median delta |",
        "|---|---|---|---|---|---|---|",
    ]

    def fmt_range(stats: Optional[dict[str, Any]]) -> str:
        if not stats:
            return "-"
        return f"{stats['min']} / {stats['median']} / {stats['max']}"

    def fmt_full_delta(c: dict[str, Any]) -> str:
        if c["full_bits_delta_median"] is None:
            return "-"
        return f"{c['full_bits_delta_min']:+d} / {c['full_bits_delta_median']:+d} / {c['full_bits_delta_max']:+d}"

    def fmt_delta_med(c: dict[str, Any]) -> str:
        if c["delta_bits_delta_median"] is None:
            return "-"
        return f"{c['delta_bits_delta_median']:+d}"

    for c in diff.get("class_diffs", []):
        lines.append(
            f"| `{c['class_key']}` | `{c['spawnclass'] or '-'}` | `{c['status']}` | "
            f"{fmt_range(c['baseline_full_bits'])} | {fmt_range(c['target_full_bits'])} | "
            f"{fmt_full_delta(c)} | {fmt_delta_med(c)} |"
        )

    def append_msg_table(title: str, rows: list[dict[str, Any]]) -> None:
        lines.extend([
            "",
            f"### {title}",
            "",
            "| ID | Name | Status | Base bytes (min..max, n) | Target bytes (min..max, n) |",
            "|---:|---|---|---|---|",
        ])
        if not rows:
            lines.append("| - | none | - | - | - |")
            return
        for m in rows:
            b = m["baseline"]
            t = m["target"]
            b_s = f"{b['min_bytes']}..{b['max_bytes']} ({b['count']})" if b else "-"
            t_s = f"{t['min_bytes']}..{t['max_bytes']} ({t['count']})" if t else "-"
            lines.append(f"| {m['id']} | `{m['name']}` | `{m['status']}` | {b_s} | {t_s} |")

    append_msg_table("S->C `GAME_RELIABLE_MESSAGE_*` diff", diff.get("s2c_game_reliable_diffs", []))
    append_msg_table("C->S `GAME_RELIABLE_MESSAGE_*` diff", diff.get("c2s_game_reliable_diffs", []))
    append_msg_table("S->C `GAME_UNRELIABLE_MESSAGE_*` diff", diff.get("s2c_game_unreliable_diffs", []))

    post = diff.get("post_pvs_bits_delta", {})
    b_post = post.get("baseline")
    t_post = post.get("target")
    p_delta = (
        f"{post['min_delta']:+d} / {post['median_delta']:+d} / {post['max_delta']:+d}"
        if post.get("median_delta") is not None
        else "-"
    )
    lines.extend([
        "",
        "### Post-PVS `GameState` (`post_pvs_bits`) diff",
        "",
        "| Base (min/med/max) | Target (min/med/max) | Delta (min/med/max) |",
        "|---|---|---|",
        f"| {fmt_range(b_post)} | {fmt_range(t_post)} | {p_delta} |",
    ])

    return "\n".join(lines) + "\n"


def _inspect_pk4_zip(pk: zipfile.ZipFile, label: str, size_bytes: int) -> dict[str, Any]:
    infos = pk.infolist()
    crcs = [pi.CRC for pi in infos if pi.file_size > 0]
    cksum = md4_block_checksum(struct.pack(f"<{len(crcs)}I", *crcs))
    ext_counts: Counter[str] = Counter()
    binaries: list[str] = []
    entity_defs: dict[str, dict[str, Any]] = {}
    skins: list[str] = []
    mtr_files: list[str] = []
    gui_files: list[str] = []
    cfg_files: list[str] = []
    def_files: list[str] = []

    for pi in infos:
        if pi.is_dir():
            continue
        fn = pi.filename.replace("\\", "/")
        low = fn.lower()
        ext = low.rsplit(".", 1)[-1] if "." in low else ""
        ext_counts[ext] += 1
        if low.endswith((".dll", ".so", ".dylib")):
            binaries.append(fn)
        elif low.endswith(".def"):
            def_files.append(fn)
            txt = pk.read(pi.filename).decode("latin-1", errors="replace")
            for entry in _extract_entity_defs_from_text(txt, fn):
                entity_defs[entry["name"]] = entry
        elif low.endswith(".skin"):
            txt = pk.read(pi.filename).decode("latin-1", errors="replace")
            skins.extend(_SKIN_RE.findall(_strip_def_comments(txt)))
        elif low.endswith(".mtr"):
            mtr_files.append(fn)
        elif low.endswith(".gui"):
            gui_files.append(fn)
        elif low.endswith(".cfg"):
            cfg_files.append(fn)

    return {
        "name": label,
        "size_bytes": size_bytes,
        "non_empty_files": len(crcs),
        "checksum": cksum,
        "checksum_hex": u32_hex(cksum),
        "has_windows_gamex86_dll": any(b.lower() == "gamex86.dll" for b in binaries),
        "binaries": sorted(binaries),
        "extensions": dict(sorted(ext_counts.items())),
        "def_file_count": len(def_files),
        "entity_def_count": len(entity_defs),
        "entity_defs": entity_defs,
        "skin_count": len(skins),
        "skins": sorted(skins),
        "mtr_count": len(mtr_files),
        "gui_count": len(gui_files),
        "cfg_count": len(cfg_files),
    }


def inspect_paks(paths: list[Path], base_pak_dir: Optional[Path] = None) -> dict[str, Any]:
    """Inspect .pk4 files or nested .pk4s inside a .zip read-only (zero extraction, zero disassembly)."""
    paks: list[dict[str, Any]] = []
    for p in paths:
        low = p.name.lower()
        if p.is_dir():
            for child in sorted(p.glob("*.pk4"), key=lambda c: c.name.lower()):
                with zipfile.ZipFile(child) as pk:
                    paks.append(_inspect_pk4_zip(pk, child.name, child.stat().st_size))
        elif low.endswith(".pk4"):
            with zipfile.ZipFile(p) as pk:
                paks.append(_inspect_pk4_zip(pk, p.name, p.stat().st_size))
        elif low.endswith(".zip"):
            with zipfile.ZipFile(p) as zf:
                for info in sorted(zf.infolist(), key=lambda i: i.filename.lower()):
                    if info.filename.lower().endswith(".pk4"):
                        if info.file_size > MAX_NESTED_PK4_BYTES:
                            raise ProtocolError(
                                f"nested pk4 {info.filename} exceeds size limit ({info.file_size} bytes)"
                            )
                        raw = zf.read(info.filename)
                        with zipfile.ZipFile(io.BytesIO(raw)) as pk:
                            paks.append(_inspect_pk4_zip(pk, info.filename, info.file_size))
        else:
            raise ProtocolError(f"unsupported pak inspection input: {p}")

    base_defs: set[str] = set()
    base_spawnclasses: set[str] = set()
    if base_pak_dir is not None:
        for entry in build_entity_def_table([base_pak_dir]):
            base_defs.add(entry["name"].lower())
            if entry["spawnclass"]:
                base_spawnclasses.add(entry["spawnclass"])

    summary_paks: list[dict[str, Any]] = []
    for pak in paks:
        edefs = pak.pop("entity_defs")
        if base_pak_dir is not None:
            new_defs = sorted(name for name in edefs if name.lower() not in base_defs)
            overridden_defs = sorted(name for name in edefs if name.lower() in base_defs)
            new_spawnclasses = sorted(
                {e["spawnclass"] for e in edefs.values() if e["spawnclass"] and e["spawnclass"] not in base_spawnclasses}
            )
            pak["new_entity_defs"] = new_defs
            pak["new_entity_def_count"] = len(new_defs)
            pak["overridden_entity_def_count"] = len(overridden_defs)
            pak["new_spawnclasses"] = new_spawnclasses
        summary_paks.append(pak)

    return {
        "pak_count": len(summary_paks),
        "paks": summary_paks,
    }


class SanitizingRawCaptureProxy:
    """UDP forwarding proxy that sanitizes OOB packets and logs raw hex only for post-handshake channel frames."""

    def __init__(
        self,
        listen_host: str,
        listen_port: int,
        target_host: str,
        target_port: int,
        capture_path: Path,
        on_record: Optional[Callable[[dict[str, Any]], None]] = None,
    ) -> None:
        self.target = (socket.gethostbyname(target_host), target_port)
        self.capture_path = capture_path
        self.on_record = on_record
        self.decoder = Q4ProtoSessionDecoder(sanitize=True, strict_retail_c2s=False)
        self.client_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.client_sock.bind((listen_host, listen_port))
        self.listen_addr = self.client_sock.getsockname()
        self.server_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.server_sock.bind(("0.0.0.0", 0))
        self.peer_client: Optional[tuple[str, int]] = None
        self._stop = False
        capture_path.parent.mkdir(parents=True, exist_ok=True)
        self._capture_fp = capture_path.open("w", encoding="utf-8")

    def stop(self) -> None:
        self._stop = True

    def close(self) -> None:
        self.client_sock.close()
        self.server_sock.close()
        if self._capture_fp is not None:
            self._capture_fp.close()
            self._capture_fp = None

    def _emit(self, direction: str, packet: bytes) -> None:
        is_oob = len(packet) >= 2 and struct.unpack_from("<h", packet, 0)[0] == CONNECTIONLESS_ID
        try:
            rec = self.decoder.decode(direction, packet)
        except ProtocolError as err:
            rec = {
                "kind": "error",
                "direction": direction,
                "ts": round(time.time(), 6),
                "size": len(packet),
                "error": str(err),
            }
        if not is_oob and direction == "s2c" and rec.get("kind") == "channel":
            rec["raw_hex"] = packet.hex()
        if self._capture_fp is not None:
            self._capture_fp.write(json.dumps(rec, sort_keys=True) + "\n")
            self._capture_fp.flush()
        if self.on_record is not None:
            self.on_record(rec)

    def serve(self, max_packets: Optional[int] = None, idle_timeout: Optional[float] = None) -> int:
        processed = 0
        last_activity = time.monotonic()
        while not self._stop:
            if max_packets is not None and processed >= max_packets:
                break
            timeout = 0.2
            if idle_timeout is not None:
                rem = idle_timeout - (time.monotonic() - last_activity)
                if rem <= 0:
                    break
                timeout = min(timeout, rem)
            ready, _, _ = select.select([self.client_sock, self.server_sock], [], [], timeout)
            for sock in ready:
                data, addr = sock.recvfrom(65536)
                last_activity = time.monotonic()
                if sock is self.client_sock:
                    is_oob = len(data) >= 2 and struct.unpack_from("<h", data, 0)[0] == CONNECTIONLESS_ID
                    if self.peer_client is None:
                        self.peer_client = addr
                    elif addr != self.peer_client:
                        if is_oob and addr[0] == self.peer_client[0]:
                            self.peer_client = addr
                        else:
                            continue
                    self._emit("c2s", data)
                    self.server_sock.sendto(data, self.target)
                    processed += 1
                else:
                    if addr != self.target:
                        continue
                    self._emit("s2c", data)
                    if self.peer_client is not None:
                        self.client_sock.sendto(data, self.peer_client)
                    processed += 1
        return processed


def _resolve_entity_defs(args: argparse.Namespace) -> Optional[list[dict[str, Any]]]:
    if getattr(args, "entity_def_map", None):
        return load_entity_def_map(Path(args.entity_def_map))
    pak_sources = getattr(args, "pak_source", None) or []
    if pak_sources:
        return build_entity_def_table([Path(p) for p in pak_sources])
    return None


def _load_or_analyze(
    path: Path,
    entity_defs: Optional[list[dict[str, Any]]],
    entity_def_bits: Optional[int],
    max_snapshots: Optional[int],
) -> dict[str, Any]:
    low = path.name.lower()
    if low.endswith(".json"):
        return json.loads(path.read_text(encoding="utf-8"))
    if low.endswith((".ndmo85", ".netdemo")):
        return analyze_ndmo85(path, entity_defs=entity_defs, entity_def_bits=entity_def_bits, max_snapshots=max_snapshots)
    return analyze_q4pcap(path, entity_defs=entity_defs, entity_def_bits=entity_def_bits, max_snapshots=max_snapshots)


def _cmd_analyze_demo(args: argparse.Namespace) -> int:
    entity_defs = _resolve_entity_defs(args)
    report = analyze_ndmo85(
        Path(args.path),
        entity_defs=entity_defs,
        entity_def_bits=args.entity_def_bits,
        max_snapshots=args.max_snapshots,
    )
    out = json.dumps(report, indent=2)
    if args.out:
        Path(args.out).write_text(out + "\n", encoding="utf-8")
    else:
        print(out)
    return 0 if report["snapshots"]["failed"] == 0 else 1


def _cmd_analyze_capture(args: argparse.Namespace) -> int:
    entity_defs = _resolve_entity_defs(args)
    report = analyze_q4pcap(
        Path(args.path),
        entity_defs=entity_defs,
        entity_def_bits=args.entity_def_bits,
        max_snapshots=args.max_snapshots,
    )
    out = json.dumps(report, indent=2)
    if args.out:
        Path(args.out).write_text(out + "\n", encoding="utf-8")
    else:
        print(out)
    return 0 if report["snapshots"]["failed"] == 0 else 1


def _cmd_diff(args: argparse.Namespace) -> int:
    base_defs = (
        build_entity_def_table([Path(p) for p in args.baseline_pak_source])
        if args.baseline_pak_source
        else _resolve_entity_defs(args)
    )
    targ_defs = (
        build_entity_def_table([Path(p) for p in args.target_pak_source])
        if args.target_pak_source
        else _resolve_entity_defs(args)
    )
    base_rep = _load_or_analyze(Path(args.baseline), base_defs, args.entity_def_bits, args.max_snapshots)
    targ_rep = _load_or_analyze(Path(args.target), targ_defs, args.entity_def_bits, args.max_snapshots)
    diff = diff_reports(base_rep, targ_rep)
    rendered = format_diff_markdown(diff) if args.markdown else (json.dumps(diff, indent=2) + "\n")
    if args.out:
        Path(args.out).write_text(rendered, encoding="utf-8")
    else:
        print(rendered, end="")
    return 0


def _cmd_inspect_paks(args: argparse.Namespace) -> int:
    base_dir = Path(args.base_pak_dir) if args.base_pak_dir else None
    report = inspect_paks([Path(p) for p in args.paths], base_pak_dir=base_dir)
    print(json.dumps(report, indent=2))
    return 0


def _cmd_capture(args: argparse.Namespace) -> int:
    proxy = SanitizingRawCaptureProxy(
        listen_host=args.listen_host,
        listen_port=args.listen_port,
        target_host=args.target_host,
        target_port=args.target_port,
        capture_path=Path(args.capture),
    )

    def handle_sig(_signum: int, _frame: Any) -> None:
        proxy.stop()

    signal.signal(signal.SIGINT, handle_sig)
    signal.signal(signal.SIGTERM, handle_sig)
    if not args.quiet:
        print(
            json.dumps({
                "event": "raw_capture_listening",
                "listen": f"{proxy.listen_addr[0]}:{proxy.listen_addr[1]}",
                "target": f"{args.target_host}:{args.target_port}",
                "capture": args.capture,
                "oob_sanitized": True,
            }),
            flush=True,
        )
    try:
        proxy.serve(max_packets=args.max_packets, idle_timeout=args.idle_timeout)
    finally:
        proxy.close()
    return 0


def main(argv: Optional[list[str]] = None) -> int:
    parser = argparse.ArgumentParser(
        description="Quake 4 1.4.2 / Q4Max 0.82 observation-only tag-synced snapshot diff & reliable cataloger"
    )
    sub = parser.add_subparsers(dest="subcommand", required=True)

    def add_common_analysis_args(p: argparse.ArgumentParser) -> None:
        p.add_argument("--pak-source", action="append", default=[], help="Pak dir, .pk4, or .zip for entityDef names")
        p.add_argument("--entity-def-map", help="JSON mapping entityDef index -> name/spawnclass")
        p.add_argument("--entity-def-bits", type=int, default=None, help="Override entityDef bit width (default 12)")
        p.add_argument("--max-snapshots", type=int, default=None, help="Stop after N snapshots")
        p.add_argument("--out", help="Write output to path instead of stdout")

    p_demo = sub.add_parser("analyze-demo", help="Tag-synced snapshot & reliable analysis on a .ndmo85 demo")
    p_demo.add_argument("path")
    add_common_analysis_args(p_demo)
    p_demo.set_defaults(func=_cmd_analyze_demo)

    p_cap = sub.add_parser("analyze-capture", help="Analyze a standard or raw-channel .q4pcap JSONL capture")
    p_cap.add_argument("path")
    add_common_analysis_args(p_cap)
    p_cap.set_defaults(func=_cmd_analyze_capture)

    p_diff = sub.add_parser("diff", help="Diff two reports, demos, or captures (baseline vs target)")
    p_diff.add_argument("baseline", help="Baseline .ndmo85, .q4pcap, or JSON report")
    p_diff.add_argument("target", help="Target .ndmo85, .q4pcap, or JSON report")
    p_diff.add_argument("--baseline-pak-source", action="append", default=[], help="Pak source(s) for baseline")
    p_diff.add_argument("--target-pak-source", action="append", default=[], help="Pak source(s) for target")
    p_diff.add_argument("--markdown", action="store_true", help="Render diff as Markdown tables")
    add_common_analysis_args(p_diff)
    p_diff.set_defaults(func=_cmd_diff)

    p_paks = sub.add_parser("inspect-paks", help="Read-only MD4 checksum and decl inventory for .pk4/.zip/dir")
    p_paks.add_argument("paths", nargs="+")
    p_paks.add_argument("--base-pak-dir", help="Optional vanilla q4base directory for new/overridden entityDef diff")
    p_paks.set_defaults(func=_cmd_inspect_paks)

    p_rec = sub.add_parser("capture", help="Run sanitizing UDP proxy capturing raw post-handshake channel frames")
    p_rec.add_argument("--listen-host", default="127.0.0.1")
    p_rec.add_argument("--listen-port", type=int, default=28014)
    p_rec.add_argument("--target-host", default="127.0.0.1")
    p_rec.add_argument("--target-port", type=int, default=28004)
    p_rec.add_argument("--capture", required=True, help="Output .q4pcap JSONL path")
    p_rec.add_argument("--max-packets", type=int, default=None)
    p_rec.add_argument("--idle-timeout", type=float, default=None)
    p_rec.add_argument("--quiet", action="store_true")
    p_rec.set_defaults(func=_cmd_capture)

    args = parser.parse_args(argv)
    return args.func(args)


if __name__ == "__main__":
    raise SystemExit(main())
