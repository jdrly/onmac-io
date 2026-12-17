#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Clean loopback mock Quake 4 1.4.2 (protocol 2.85) dedicated server responder."""

from __future__ import annotations

import argparse
import json
import secrets
import select
import signal
import socket
import struct
import time
from dataclasses import dataclass, field
from typing import Any, Optional

try:
    from .q4proto_proxy import (
        BitReader,
        BitWriter,
        CONNECTIONLESS_ID,
        MAX_CLIENTS,
        PROTOCOL_285,
        ProtocolError,
        RetailChannelDecoder,
        SERVER_PAK_NO,
        SERVER_PAK_YES,
        build_challenge_response,
        build_connect_response,
        build_download_info_list,
        build_download_info_none,
        build_download_info_redirect,
        build_oob,
        build_print,
        build_retail_pure_server,
        decode_oob,
        pack_retail_channel_message,
        to_i32,
        u32_hex,
    )
except ImportError:
    from q4proto_proxy import (
        BitReader,
        BitWriter,
        CONNECTIONLESS_ID,
        MAX_CLIENTS,
        PROTOCOL_285,
        ProtocolError,
        RetailChannelDecoder,
        SERVER_PAK_NO,
        SERVER_PAK_YES,
        build_challenge_response,
        build_connect_response,
        build_download_info_list,
        build_download_info_none,
        build_download_info_redirect,
        build_oob,
        build_print,
        build_retail_pure_server,
        decode_oob,
        pack_retail_channel_message,
        to_i32,
        u32_hex,
    )

RETAIL_CLIENT_DATA_CHECKSUM = 991314264
RETAIL_Q4MP_GAME_PAK_WIN = 1410055809
RETAIL_Q4MP_GAME_PAK_MAC = 874814290
RETAIL_Q4MP_GAME_PAK_LINUX = 298680599

DEFAULT_PURE_PAKS: list[tuple[int, str]] = [
    (1312362220, "q4base/pak022.pk4"),
    (732358412, "q4base/pak021.pk4"),
    (-221525608, "q4base/pak001.pk4"),
]

DEFAULT_GAME_PAKS_BY_OS: dict[int, list[int]] = {
    0: [RETAIL_Q4MP_GAME_PAK_WIN],
    1: [RETAIL_Q4MP_GAME_PAK_MAC],
    2: [RETAIL_Q4MP_GAME_PAK_LINUX],
}


@dataclass
class ChallengeRecord:
    address: tuple[str, int]
    client_id: int
    challenge: int
    created_at: float
    os_id: int = 0
    pure_sent: bool = False
    pure_ok: bool = False
    connected: bool = False


@dataclass
class ClientSession:
    client_num: int
    address: tuple[str, int]
    client_id: int
    decoder: RetailChannelDecoder
    game_init_id: int = 344449
    tick_msec: int = 11
    outgoing_sequence: int = 1
    reliable_seq_out: int = 1
    snapshot_seq: int = 1
    last_sent_snapshot: int = 0
    last_applied_snapshot: int = 0
    gamestate_baseline_acked: bool = False
    pvs_baseline_acked: bool = False
    player_baseline_acked: bool = False
    player_sent_seqs: set[int] = field(default_factory=set)
    q4max_extras_sent: bool = False
    spawn_id: int = 1
    game_frame: int = 100
    game_time: int = 1100
    base_frame: int = 100
    started_at: float = 0.0
    last_snapshot_at: float = 0.0
    entered: bool = False
    awaiting_pure_map_change: bool = False
    map_change_sent: bool = False
    map_change_completed: bool = False
    reload_sent: bool = False
    pending_death_stage: int = 0
    death_sent: bool = False
    respawn_sent: bool = False
    received_clientinfos: int = 0
    received_usercmds: int = 0
    received_usercmds_post_map_change: int = 0
    received_move_usercmds: int = 0
    received_fire_usercmds: int = 0
    received_c2s_fragmented: bool = False
    received_disconnect: bool = False
    resend_userinfo_sent: bool = False
    synced_fps_switched: bool = False
    usercmd_samples: list[tuple[float, int, int]] = field(default_factory=list)
    received_game_reliables: list[dict[str, Any]] = field(default_factory=list)
    received_userinfo_dicts: list[dict[str, str]] = field(default_factory=list)


def _id_random_next(seed: int) -> tuple[int, int]:
    nxt = (69069 * (seed & 0xFFFFFFFF) + 1) & 0xFFFFFFFF
    return nxt, nxt & 0x7FFF


def build_game_reliable_spawn_player(client_num: int, spawn_id: int) -> bytes:
    w = BitWriter()
    w.write_byte(0)
    w.write_byte(client_num)
    w.write_long(spawn_id)
    return w.to_bytes()


def build_q4max_reliable_spawn_player(client_num: int, spawn_id: int) -> bytes:
    w = BitWriter()
    w.write_byte(0)
    w.write_bits(client_num, 5)
    w.write_long(spawn_id)
    return w.to_bytes()


def build_game_reliable_gamestate(
    game_type: int = 1,
    current_state: int = 3,
    next_state: int = 0,
    next_state_time: int = 0,
) -> bytes:
    w = BitWriter()
    w.write_byte(21)
    w.write_byte(game_type)
    w.write_byte(current_state)
    w.write_byte(next_state)
    w.write_long(next_state_time)
    return w.to_bytes()


def build_q4max_reliable_gamestate(
    current_state: int = 3,
    next_state: int = 0,
    next_state_frame: int = 0,
    flags: int = 0x28,
) -> bytes:
    w = BitWriter()
    w.write_byte(21)
    w.write_byte((current_state & 0x07) | ((next_state & 0x07) << 3))
    if next_state != 0:
        w.write_long(next_state_frame)
    w.write_byte(flags & 0xFF)
    return w.to_bytes()


def build_q4max_reliable_42(value: int = 0) -> bytes:
    return bytes([42, value & 0xFF])


def build_q4max_reliable_47(game_frame: int) -> bytes:
    return struct.pack("<Bi", 47, game_frame)


def build_q4max_reliable_unknown(rel_id: int = 55) -> bytes:
    return bytes([rel_id & 0xFF, 0xDE, 0xAD])


def build_q4max_unreliable_hitscan(hitscan_def_index: int, owner: int = 0) -> bytes:
    w = BitWriter()
    w.write_byte(2)
    w.write_long(hitscan_def_index)
    w.write_bits(owner, 6)
    w.write_float(0.0)
    w.write_float(0.0)
    w.write_float(64.0)
    w.write_bits(0, 24)
    return w.to_bytes()


def build_q4max_unreliable_vec3(x: float = 10.0, y: float = 20.0, z: float = 30.0) -> bytes:
    return bytes([5]) + struct.pack("<fff", x, y, z)


def build_q4max_unreliable_effect(decl_index: int = -1) -> bytes:
    return bytes([6]) + struct.pack("<iffffff", decl_index, 0.0, 0.0, 64.0, 0.0, 0.0, 0.0)


def build_q4max_unreliable_unknown(unrel_id: int = 9) -> bytes:
    return bytes([unrel_id & 0xFF, 0xAA, 0xBB, 0xCC])


def build_game_reliable_event_spectate(spawn_id_high: int, entity_num: int, event_time: int, spectate: bool) -> bytes:
    w = BitWriter()
    w.write_byte(18)
    w.write_bits(((spawn_id_high & 0xFFFFF) << 12) | (entity_num & 0xFFF), 32)
    w.write_byte(9)
    w.write_long(event_time)
    w.write_bits(1, 8)
    w.write_data(bytes([1 if spectate else 0]))
    return w.to_bytes()


def build_game_reliable_death(
    attacker: int,
    attacker_score: int,
    victim: int,
    victim_score: int,
    method_of_death: int = 0,
    quad_kill: bool = False,
) -> bytes:
    w = BitWriter()
    w.write_byte(20)
    w.write_byte(attacker & 0xFF)
    if 0 <= attacker < MAX_CLIENTS:
        w.write_bits(attacker_score, -11)
    w.write_byte(victim & 0xFF)
    if 0 <= victim < MAX_CLIENTS:
        w.write_bits(victim_score, -11)
    w.write_byte(method_of_death & 0xFF)
    w.write_bits(1 if quad_kill else 0, 1)
    return w.to_bytes()


def build_game_reliable_chat(name: str, text: str, parm: str = "", team: bool = False) -> bytes:
    w = BitWriter()
    w.write_byte(3 if team else 2)
    w.write_string(name)
    w.write_string(text)
    w.write_string(parm)
    return w.to_bytes()


def build_game_reliable_print(text: str) -> bytes:
    w = BitWriter()
    w.write_byte(31)
    w.write_string(text)
    return w.to_bytes()


def build_server_reliable_pure(
    game_init_id: int,
    paks: list[tuple[int, str]],
    game_paks: list[int],
) -> bytes:
    w = BitWriter()
    w.write_byte(0)
    w.write_long(game_init_id)
    for cksum, path in paks:
        w.write_long(cksum)
        w.write_string(path)
    w.write_long(0)
    for gp in game_paks:
        w.write_long(gp)
    w.write_long(0)
    return w.to_bytes()


def build_server_reliable_reload() -> bytes:
    return bytes([1])


def build_retail_snapshot_body(
    snapshot_seq: int,
    gamestate_has_baseline: bool,
    pvs_has_baseline: bool,
    include_player_entity: bool = False,
    player_spawn_id: int = 1,
    player_def_index: int = 0,
    entity_def_bits: int = 12,
    player_origin: tuple[float, float, float] = (0.0, 0.0, 64.0),
    player_health: int = 100,
    player_armor: int = 50,
    player_movement_type: int = 0,
    player_has_baseline: bool = False,
    prev_player_health: int = 100,
    prev_player_movement_type: int = 0,
    player_weapons_mask: int = 1,
    last_damage_def_index: int = 0,
) -> bytes:
    w = BitWriter()
    tag_seed = (0x13572468 + snapshot_seq) & 0xFFFFFFFF
    w.write_long(tag_seed)
    w.write_ushort(0)
    tag_seed, tag = _id_random_next(tag_seed)
    w.write_long(tag)

    def d_bits(val: int, prev: int, nbits: int) -> None:
        if not player_has_baseline:
            w.write_bits(val, nbits)
        elif val == prev:
            w.write_bits(0, 1)
        else:
            w.write_bits(1, 1)
            w.write_bits(val, nbits)

    def d_float(val: float, prev: float) -> None:
        cur_i = struct.unpack("<i", struct.pack("<f", val))[0]
        prev_i = struct.unpack("<i", struct.pack("<f", prev))[0]
        d_bits(cur_i, prev_i, 32)

    if include_player_entity:
        w.write_bits(0, 12)
        d_bits(player_spawn_id, player_spawn_id, 20)
        d_bits(player_def_index, player_def_index, entity_def_bits)
        ox, oy, oz = player_origin
        d_float(ox, ox)
        d_float(oy, oy)
        d_float(oz, oz)
        w.write_delta_float(0.0, 0.0)
        w.write_delta_float(0.0, 0.0)
        w.write_delta_float(0.0, 0.0)
        w.write_delta_float(ox, ox)
        w.write_delta_float(oy, oy)
        w.write_delta_float(oz, oz)
        w.write_delta_float(0.0, 0.0)
        w.write_delta_float(0.0, 0.0)
        w.write_delta_float(0.0, 0.0)
        w.write_delta_float(0.0, 0.0)
        d_bits(player_movement_type, prev_player_movement_type, 3)
        d_bits(0, 0, 8)
        w.write_delta_long(0, 0)
        w.write_delta_long(0, 0)
        d_bits(4095, 4095, 12 + 3 + 9)
        w.write_delta_float(0.0, 0.0)
        w.write_delta_float(0.0, 0.0)
        w.write_delta_float(0.0, 0.0)
        d_bits(player_health, prev_player_health, -16)
        d_bits(player_armor, player_armor, 8)
        d_bits(last_damage_def_index, last_damage_def_index, entity_def_bits)
        d_bits(0, 0, 9)
        d_bits(0, 0, -16)
        d_bits(0, 0, -5)
        d_bits(player_weapons_mask, player_weapons_mask, 16)
        d_bits(0, 0, 32)
        d_bits(0, 0, 32)
        d_bits(0, 0, 6)
        d_bits(0, 0, 1)
        d_bits(0, 0, 1)
        d_bits(0, 0, 1)
        d_bits(0, 0, 32)
        d_bits(255, 255, 8)
        d_bits(0, 0, 1)
        d_bits(0, 0, 1)
        d_bits(0, 0, 32)
        d_bits(1, 1, 1)
        d_bits(0, 0, 1)
        d_bits(0, 0, 1)
        w.write_delta_byte(0, 0)
        w.write_delta_long(0, 0)
        w.write_delta_float(0.0, 0.0)
        d_bits(player_weapons_mask, player_weapons_mask, -16)
        d_bits(player_armor, player_armor, 8)
        d_bits(0, 0, 16)
        for _ in range(16):
            d_bits(0, 0, 9)
        for _ in range(16):
            d_bits(0, 0, 32)
        tag_seed, ent_tag = _id_random_next(tag_seed)
        w.write_long(ent_tag)

    w.write_bits(4095, 12)

    if pvs_has_baseline:
        for _ in range(128):
            w.write_bits(0, 1)
    else:
        w.write_delta_long(0, 1)
        for _ in range(127):
            w.write_bits(0, 1)

    if gamestate_has_baseline:
        for _ in range(26):
            w.write_bits(0, 1)
    else:
        for _ in range(12):
            w.write_float(0.0)
        w.write_bits(0, 1)
        w.write_short(0)
        w.write_float(0.0)
        w.write_float(0.0)
        for _ in range(2):
            w.write_short(0)
            w.write_long(0)
        w.write_data(b"\x01\x00\x00\x00")
        w.write_bits(0, -11)
        w.write_bits(0, -11)
        w.write_long(0)
        w.write_bits(0, 7)
        w.write_bits(15, 10)

    w.write_byte(MAX_CLIENTS)
    return w.to_bytes()


def build_q4max_snapshot_body(
    gamestate_has_baseline: bool,
    pvs_has_baseline: bool,
    include_player_entity: bool = False,
    player_spawn_id: int = 1,
    player_def_index: int = 0,
    entity_def_bits: int = 12,
    player_origin: tuple[float, float, float] = (0.0, 0.0, 64.0),
    player_health: int = 100,
    player_armor: int = 50,
    player_movement_type: int = 0,
    player_has_baseline: bool = False,
    prev_player_health: int = 100,
    prev_player_movement_type: int = 0,
    player_weapons_mask: int = 1,
    last_damage_def_index: int = 0,
    player_powerups: int = 1,
    prev_player_powerups: int = 1,
    player_powerup_end_time: int = 20000,
    include_remote_player: bool = False,
    remote_spawn_id: int = 11,
    include_projectile: bool = False,
    projectile_spawn_id: int = 21,
    projectile_def_index: int = 0,
    game_time: int = 1000,
    unreliable_records: Optional[list[bytes]] = None,
) -> bytes:
    w = BitWriter()
    q_buf = bytearray()
    for rec in unreliable_records or []:
        q_buf.extend(struct.pack("<H", len(rec)))
        q_buf.extend(rec)
    w.write_ushort(len(q_buf))
    if q_buf:
        w.write_data(bytes(q_buf))

    def write_player_entity(
        ent_num: int,
        spawn_id: int,
        origin: tuple[float, float, float],
        health: int,
        prev_health: int,
        movement_type: int,
        prev_movement_type: int,
        has_baseline: bool,
        is_local: bool,
    ) -> None:
        def d_bits(val: int, prev: int, nbits: int) -> None:
            if not has_baseline:
                w.write_bits(val, nbits)
            elif val == prev:
                w.write_bits(0, 1)
            else:
                w.write_bits(1, 1)
                w.write_bits(val, nbits)

        def d_float(val: float, prev: float) -> None:
            cur_i = struct.unpack("<i", struct.pack("<f", val))[0]
            prev_i = struct.unpack("<i", struct.pack("<f", prev))[0]
            d_bits(cur_i, prev_i, 32)

        w.write_bits(ent_num, 12)
        d_bits(spawn_id, spawn_id, 20)
        d_bits(player_def_index, player_def_index, entity_def_bits)
        ox, oy, oz = origin
        d_float(ox, ox)
        d_float(oy, oy)
        d_float(oz, oz)
        w.write_delta_float(0.0, 0.0)
        w.write_delta_float(0.0, 0.0)
        w.write_delta_float(0.0, 0.0)
        w.write_delta_float(ox, ox)
        w.write_delta_float(oy, oy)
        w.write_delta_float(oz, oz)
        w.write_delta_float(0.0, 0.0)
        w.write_delta_float(0.0, 0.0)
        w.write_delta_float(0.0, 0.0)
        w.write_delta_float(0.0, 0.0)
        d_bits(movement_type, prev_movement_type, 3)
        d_bits(0, 0, 8)
        w.write_delta_long(0, 0)
        w.write_delta_long(0, 0)
        d_bits(4095, 4095, 12 + 3 + 9)
        w.write_delta_float(0.0, 0.0)
        w.write_delta_float(0.0, 0.0)
        w.write_delta_float(0.0, 0.0)
        d_bits(health, prev_health, -16)
        d_bits(player_armor, player_armor, 8)
        d_bits(0, 0, 32)
        d_bits(last_damage_def_index, last_damage_def_index, entity_def_bits)
        d_bits(0, 0, 9)
        d_bits(0, 0, -16)
        d_bits(0, 0, -5)
        d_bits(player_weapons_mask, player_weapons_mask, 16)
        d_bits(0, 0, 32)
        d_bits(0, 0, 32)
        d_bits(0, 0, 6)
        d_bits(0, 0, 1)
        d_bits(0, 0, 1)
        d_bits(0, 0, 1)
        d_bits(255, 255, 8)
        d_bits(1, 1, 1)
        d_bits(0, 0, 2)
        d_bits(0, 0, 1)
        d_bits(0, 0, 1)
        d_bits(0, 0, 32)
        if is_local:
            d_bits(1, 1, 1)
            d_bits(0, 0, 1)
            d_bits(0, 0, 1)
            w.write_delta_byte(0, 0)
            w.write_delta_long(0, 0)
            w.write_delta_float(0.0, 0.0)
            d_bits(player_weapons_mask, player_weapons_mask, -16)
            d_bits(player_armor, player_armor, 8)
            d_bits(player_powerups, prev_player_powerups, 16)
            for slot in range(16):
                ammo_val = 1023 if slot == 0 else (600 if slot == 1 else 0)
                d_bits(ammo_val, ammo_val, 10)
            d_bits(0, 0, 2)
            for slot in range(16):
                if player_powerups & (1 << slot):
                    d_bits(player_powerup_end_time, player_powerup_end_time, 32)
        else:
            d_bits(0, 0, 1)
            for _ in range(16):
                d_bits(0, 0, 1)

    if include_player_entity:
        write_player_entity(
            ent_num=0,
            spawn_id=player_spawn_id,
            origin=player_origin,
            health=player_health,
            prev_health=prev_player_health,
            movement_type=player_movement_type,
            prev_movement_type=prev_player_movement_type,
            has_baseline=player_has_baseline,
            is_local=True,
        )
    if include_remote_player:
        write_player_entity(
            ent_num=1,
            spawn_id=remote_spawn_id,
            origin=(player_origin[0] + 128.0, player_origin[1], player_origin[2]),
            health=100,
            prev_health=100,
            movement_type=0,
            prev_movement_type=0,
            has_baseline=False,
            is_local=False,
        )
    if include_projectile:
        w.write_bits(40, 12)
        w.write_bits(projectile_spawn_id, 20)
        w.write_bits(projectile_def_index, entity_def_bits)
        w.write_bits(3, 3)
        w.write_long(game_time)
        proj_x = player_origin[0] + (128.0 if include_remote_player else 64.0)
        proj_z = player_origin[2] + (68.0 if include_remote_player else 16.0)
        w.write_float(proj_x)
        w.write_float(player_origin[1])
        w.write_float(proj_z)
        w.write_bits(0, 24)

    w.write_bits(4095, 12)

    pvs0 = 1
    if include_remote_player:
        pvs0 |= 1 << 1
    pvs1 = (1 << (40 - 32)) if include_projectile else 0
    if pvs_has_baseline:
        for _ in range(128):
            w.write_bits(0, 1)
    else:
        w.write_delta_long(0, pvs0)
        if pvs1:
            w.write_delta_long(0, pvs1)
        else:
            w.write_bits(0, 1)
        for _ in range(126):
            w.write_bits(0, 1)

    if gamestate_has_baseline:
        for _ in range(26):
            w.write_bits(0, 1)
        w.write_bits(1, 1)
        w.write_bits(15 + ((game_time // 4) & 7), 10)
    else:
        for _ in range(12):
            w.write_float(0.0)
        w.write_bits(0, 1)
        w.write_short(0)
        w.write_float(0.0)
        w.write_float(0.0)
        for _ in range(2):
            w.write_short(0)
            w.write_long(0)
        w.write_data(b"\x01\x00\x00\x00")
        w.write_bits(0, -11)
        w.write_bits(0, -11)
        w.write_long(0)
        w.write_bits(0, 7)
        w.write_bits(0, 1)
        w.write_bits(15, 10)

    w.write_byte(MAX_CLIENTS)
    return w.to_bytes()


def build_info_response(
    challenge: int,
    server_info: dict[str, str],
    players: Optional[list[dict[str, Any]]] = None,
    os_mask: int = 7,
    q4_gametype: str = "dm",
    q4_flags: bytes = b"\x00\x01",
) -> bytes:
    w = BitWriter()
    w.write_short(CONNECTIONLESS_ID)
    w.write_string("infoResponse")
    w.write_long(challenge)
    w.write_long(PROTOCOL_285)
    w.write_delta_dict(server_info)
    for pl in players or []:
        w.write_byte(pl["slot"])
        w.write_short(pl.get("ping", 15))
        w.write_long(pl.get("rate", 25000))
        w.write_string(pl.get("name", "Player"))
        w.write_string(pl.get("clan", ""))
    w.write_byte(MAX_CLIENTS)
    w.write_long(os_mask)
    w.write_string(q4_gametype)
    w.write_data(q4_flags)
    return w.to_bytes()


def build_server_reliable_clientinfo(client_num: int, is_delta: bool, checksum: int, info: dict[str, str]) -> bytes:
    w = BitWriter()
    w.write_byte(2)
    w.write_byte(client_num)
    w.write_bits(1 if is_delta else 0, 1)
    w.write_long(checksum)
    w.write_delta_dict(info)
    return w.to_bytes()


def build_server_reliable_syncedcvars(cvars: dict[str, str]) -> bytes:
    w = BitWriter()
    w.write_byte(3)
    w.write_delta_dict(cvars)
    return w.to_bytes()


def build_server_reliable_applysnapshot(snapshot_seq: int) -> bytes:
    w = BitWriter()
    w.write_byte(5)
    w.write_long(snapshot_seq)
    return w.to_bytes()


def build_server_reliable_entergame() -> bytes:
    return bytes([7])


def build_server_reliable_client_tags(tags: Optional[list[tuple[int, str]]] = None) -> bytes:
    w = BitWriter()
    w.write_byte(8)
    for slot, tag in tags or [(0, "Q4TEST")]:
        w.write_byte(slot)
        w.write_string(tag[:11])
    return w.to_bytes()


def build_server_reliable_resend_userinfo() -> bytes:
    return bytes([9])


def build_server_reliable_game(payload: bytes = b"\x00") -> bytes:
    return bytes([6]) + payload


def build_server_reliable_disconnect(client_num: int, reason: str = "disconnected") -> bytes:
    w = BitWriter()
    w.write_byte(4)
    w.write_long(client_num)
    if reason:
        w.write_string(reason)
    return w.to_bytes()


def build_server_unreliable_ping(game_init_id: int, ping_time: int) -> bytes:
    return struct.pack("<iBi", game_init_id, 1, ping_time)


def build_server_unreliable_gameinit(
    game_init_id: int,
    game_frame: int,
    game_time: int,
    server_info: dict[str, str],
) -> bytes:
    w = BitWriter()
    w.write_long(game_init_id)
    w.write_byte(2)
    w.write_long(game_frame)
    w.write_long(game_time)
    w.write_delta_dict(server_info)
    return w.to_bytes()


def build_server_unreliable_snapshot(
    game_init_id: int,
    snapshot_seq: int,
    snapshot_frame: int,
    snapshot_time: int,
    num_dup_usercmds: int = 0,
    ahead_of_server: int = 0,
    body: bytes = b"\x00\x00\x00\x00",
) -> bytes:
    return struct.pack("<iBiiiBh", game_init_id, 3, snapshot_seq, snapshot_frame, snapshot_time, num_dup_usercmds, ahead_of_server) + body


class MockServer285:
    """Loopback protocol 2.85 server implementing OOB handshake, pure, and channel traffic."""

    def __init__(
        self,
        host: str = "127.0.0.1",
        port: int = 0,
        fs_game_base: str = "",
        fs_game: str = "q4mp",
        pure: bool = True,
        si_fps: int = 90,
        auth_delay_ms: int = 0,
        expected_decl_checksum: int = RETAIL_CLIENT_DATA_CHECKSUM,
        pure_paks: Optional[list[tuple[int, str]]] = None,
        game_paks_by_os: Optional[dict[int, list[int]]] = None,
        fragment_test_pad: int = 0,
        os_mask: int = 7,
        info_players: Optional[list[dict[str, Any]]] = None,
        si_name: str = "q4proto mock 2.85",
        si_map: str = "mp/q4dm1",
        si_gameType: str = "DM",
        si_mode: Optional[str] = None,
        gamename: str = "Q4MP 1.4.2",
        q4max_mode: Optional[bool] = None,
        send_client_tags: bool = False,
        send_resend_userinfo: bool = False,
        allow_cheats: bool = False,
        synced_cvars: Optional[dict[str, str]] = None,
        realtime_clock: bool = False,
        snapshot_interval_ms: float = 33.0,
        synced_si_fps_switch: Optional[tuple[int, int]] = None,
        player_def_index: Optional[int] = None,
        include_remote_player: bool = False,
        projectile_def_index: Optional[int] = None,
        effect_def_index: int = -1,
        entity_def_bits: int = 12,
        player_origin: tuple[float, float, float] = (0.0, 0.0, 64.0),
        map_change_after_usercmds: Optional[tuple[int, str]] = None,
        reload_after_map_change_usercmds: Optional[int] = None,
        download_mode: str = "none",
        download_redirect_url: str = "",
        download_table: Optional[dict[int, tuple[str, str, int]]] = None,
        download_max_url_bytes: Optional[int] = None,
        download_unsolicited_game_pak: Optional[tuple[str, str, int]] = None,
        download_spoof_url: Optional[str] = None,
    ) -> None:
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.bind((host, port))
        self.address = self.sock.getsockname()
        self.server_id = 0x110F
        self.game_init_id = 344449
        self.fs_game_base = fs_game_base
        self.fs_game = fs_game
        self.q4max_mode = (
            (fs_game.lower() == "q4max" or gamename.upper().startswith("Q4MAX"))
            if q4max_mode is None
            else q4max_mode
        )
        self.pure = pure
        self.si_fps = si_fps
        self.tick_msec = max(1, 1000 // max(30, min(250, si_fps)))
        self.auth_delay_ms = auth_delay_ms
        self.expected_decl_checksum = to_i32(expected_decl_checksum)
        self.pure_paks = list(DEFAULT_PURE_PAKS if pure_paks is None else pure_paks)
        self.game_paks_by_os = dict(DEFAULT_GAME_PAKS_BY_OS if game_paks_by_os is None else game_paks_by_os)
        self.fragment_test_pad = fragment_test_pad
        self.os_mask = os_mask
        self.info_players = list(info_players) if info_players is not None else []
        self.send_client_tags = send_client_tags
        self.send_resend_userinfo = send_resend_userinfo
        self.realtime_clock = realtime_clock
        self.snapshot_interval_ms = snapshot_interval_ms
        self.synced_si_fps_switch = synced_si_fps_switch
        self.player_def_index = player_def_index
        self.include_remote_player = include_remote_player
        self.projectile_def_index = projectile_def_index
        self.effect_def_index = effect_def_index
        self.entity_def_bits = entity_def_bits
        self.player_origin = player_origin
        self.map_change_after_usercmds = map_change_after_usercmds
        self.reload_after_map_change_usercmds = reload_after_map_change_usercmds
        self.download_mode = download_mode
        self.download_redirect_url = download_redirect_url
        self.download_table: dict[int, tuple[str, str, int]] = (
            {to_i32(k): v for k, v in download_table.items()} if download_table else {}
        )
        self.download_max_url_bytes = download_max_url_bytes
        self.download_unsolicited_game_pak = download_unsolicited_game_pak
        self.download_spoof_url = download_spoof_url
        self._download_spoof_sent = False
        self.download_requests: list[dict[str, Any]] = []
        self.synced_cvars = (
            dict(synced_cvars)
            if synced_cvars is not None
            else {"si_fps": str(si_fps), "g_knockback": "1000"}
        )
        self.server_info: dict[str, str] = {
            "si_name": si_name,
            "si_version": "Quake4  V1.4.2 mock-285",
            "si_map": si_map,
            "si_gameType": si_gameType,
            "si_pure": "1" if pure else "0",
            "si_fps": str(si_fps),
            "si_maxPlayers": "8",
            "fs_game": fs_game,
            "gamename": gamename,
            "sv_punkbuster": "0",
        }
        if si_mode is not None:
            self.server_info["si_mode"] = si_mode
        if allow_cheats:
            self.server_info["net_allowCheats"] = "1"
            self.synced_cvars["net_allowCheats"] = "1"
        self.challenges: dict[tuple[str, int], ChallengeRecord] = {}
        self.sessions: dict[tuple[str, int], ClientSession] = {}
        self.completed_sessions: list[ClientSession] = []
        self.received_events: list[dict[str, Any]] = []
        self._stop = False

    def stop(self) -> None:
        self._stop = True

    def close(self) -> None:
        self.sock.close()

    def _send_channel(
        self,
        session: ClientSession,
        reliables: list[bytes],
        unreliable: bytes,
    ) -> None:
        rel_pairs: list[tuple[int, bytes]] = []
        for body in reliables:
            rel_pairs.append((session.reliable_seq_out, body))
            session.reliable_seq_out += 1
        datagrams = pack_retail_channel_message(
            channel_id=self.server_id,
            sequence=session.outgoing_sequence,
            reliable_ack=session.decoder.reliable_last,
            reliables=rel_pairs,
            unreliable_payload=unreliable,
        )
        session.outgoing_sequence += 1
        for dgram in datagrams:
            self.sock.sendto(dgram, session.address)

    def _handle_oob(self, data: bytes, addr: tuple[str, int]) -> None:
        rec = decode_oob(data, sanitize=True)
        self.received_events.append(rec)
        cmd = rec["command"].lower()

        if cmd == "getinfo":
            ch = int(rec.get("challenge", "0x0"), 16)
            reply = build_info_response(ch, self.server_info, players=self.info_players, os_mask=self.os_mask)
            self.sock.sendto(reply, addr)
            return

        if cmd == "challenge":
            client_id = rec["client_id"]
            chal_val = to_i32(secrets.randbits(31) | 1)
            self.challenges[addr] = ChallengeRecord(
                address=addr,
                client_id=client_id,
                challenge=chal_val,
                created_at=time.monotonic(),
            )
            self.sock.sendto(
                build_challenge_response(chal_val, self.server_id, self.fs_game_base, self.fs_game),
                addr,
            )
            return

        if cmd == "connect":
            stored = self.challenges.get(addr)
            chal_in = to_i32(int(rec["challenge"], 16))
            if stored is None or stored.challenge != chal_in or (stored.client_id & 0xFFFF) != (rec["client_id"] & 0xFFFF):
                self.sock.sendto(build_print(4, "#str_104840"), addr)
                return
            if rec["protocol_raw"] != PROTOCOL_285:
                self.sock.sendto(build_print(1, "server uses protocol 2.85\n"), addr)
                return
            elapsed_ms = (time.monotonic() - stored.created_at) * 1000.0
            if self.auth_delay_ms > 0 and elapsed_ms < self.auth_delay_ms:
                self.sock.sendto(build_oob("authrequired"), addr)
                self.sock.sendto(build_print(0, "#str_107204"), addr)
                return
            os_id = rec["os"]
            if os_id not in self.game_paks_by_os:
                self.sock.sendto(build_print(0, "#str_104337"), addr)
                return
            stored.os_id = os_id
            if self.pure and not stored.pure_ok:
                stored.pure_sent = True
                self.sock.sendto(
                    build_retail_pure_server(self.pure_paks, self.game_paks_by_os[os_id]),
                    addr,
                )
                return
            if to_i32(rec["client_data_checksum"]) != self.expected_decl_checksum:
                err_str = "#str_104844" if self.pure else "#str_104842"
                self.sock.sendto(build_print(0, err_str), addr)
                return

            stored.connected = True
            now_mono = time.monotonic()
            session = ClientSession(
                client_num=0,
                address=addr,
                client_id=rec["client_id"] & 0xFFFF,
                decoder=RetailChannelDecoder(direction="c2s", expected_id=rec["client_id"] & 0xFFFF, sanitize=False),
                game_init_id=self.game_init_id,
                tick_msec=self.tick_msec,
                game_frame=100,
                game_time=100 * self.tick_msec,
                base_frame=100,
                started_at=now_mono,
                last_snapshot_at=now_mono,
            )
            self.sessions[addr] = session
            self.sock.sendto(
                build_connect_response(
                    client_num=session.client_num,
                    game_init_id=session.game_init_id,
                    game_frame=session.game_frame,
                    game_time=session.game_time,
                    server_info=self.server_info,
                ),
                addr,
            )
            self._send_enter_game_bundle(session)
            return

        if cmd == "pureclient":
            stored = self.challenges.get(addr)
            chal_in = to_i32(int(rec["challenge"], 16))
            if stored is None or stored.challenge != chal_in or (stored.client_id & 0xFFFF) != (rec["client_id"] & 0xFFFF):
                self.sock.sendto(build_print(4, "#str_104840"), addr)
                return
            expected_paks = [to_i32(c) for c, _ in self.pure_paks]
            got_paks = [to_i32(p["checksum"]) for p in rec["paks"]]
            expected_gps = [to_i32(gp) for gp in self.game_paks_by_os.get(stored.os_id, [0])]
            got_gp = to_i32(rec["game_pak"]) if rec["game_pak"] is not None else 0
            if got_gp not in expected_gps:
                self.sock.sendto(build_print(0, "#str_07145"), addr)
                return
            if got_paks != expected_paks:
                self.sock.sendto(build_print(0, "#str_07144"), addr)
                return
            stored.pure_ok = True
            return

        if cmd == "downloadrequest":
            stored = self.challenges.get(addr)
            chal_in = to_i32(int(rec["challenge"], 16))
            if stored is None or stored.challenge != chal_in or (stored.client_id & 0xFFFF) != (rec["client_id"] & 0xFFFF):
                self.sock.sendto(build_print(4, "#str_104840"), addr)
                return
            self.download_requests.append(dict(rec))
            dl_req = int(rec["dl_request"])
            if self.download_mode == "none":
                self.sock.sendto(build_download_info_none(dl_req), addr)
                return
            if self.download_mode == "redirect":
                self.sock.sendto(build_download_info_redirect(dl_req, self.download_redirect_url), addr)
                return
            entries: list[tuple[int, str, str, int]] = []
            if self.download_unsolicited_game_pak is not None:
                g_name, g_url, g_size = self.download_unsolicited_game_pak
                entries.append((SERVER_PAK_YES, g_name, g_url, g_size))
            else:
                entries.append((SERVER_PAK_NO, "", "", 0))
            url_budget = self.download_max_url_bytes
            used_url_bytes = 0
            for pak_entry in rec.get("paks", []):
                ck = to_i32(int(pak_entry["checksum"]))
                hit = self.download_table.get(ck)
                if hit is None:
                    entries.append((SERVER_PAK_NO, "", "", 0))
                    continue
                fname, url, fsize = hit
                if url_budget is not None and used_url_bytes + len(url) + 1 > url_budget:
                    rem = max(0, url_budget - used_url_bytes - 1)
                    if rem > 0:
                        entries.append((SERVER_PAK_YES, fname, url[:rem], fsize))
                    break
                used_url_bytes += len(url) + 1
                entries.append((SERVER_PAK_YES, fname, url, fsize))
            if self.download_spoof_url is not None and not self._download_spoof_sent:
                self._download_spoof_sent = True
                spoof_entries: list[tuple[int, str, str, int]] = []
                for status_b, fname, url, fsize in entries:
                    if status_b == SERVER_PAK_YES:
                        spoof_entries.append((SERVER_PAK_YES, fname, self.download_spoof_url, fsize))
                    else:
                        spoof_entries.append((status_b, fname, url, fsize))
                rogue = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
                try:
                    rogue.bind(("127.0.0.1", 0))
                    rogue.sendto(build_download_info_list(dl_req, spoof_entries), addr)
                finally:
                    rogue.close()
                time.sleep(0.15)
            self.sock.sendto(build_download_info_list(dl_req, entries), addr)
            return

    def _send_enter_game_bundle(self, session: ClientSession) -> None:
        spawn_fn = build_q4max_reliable_spawn_player if self.q4max_mode else build_game_reliable_spawn_player
        reliables = [
            build_server_reliable_clientinfo(
                0,
                False,
                0x12345678,
                {"ui_name": "MockPlayer", "ui_model": "model_player_marine"},
            ),
            build_server_reliable_syncedcvars(self.synced_cvars),
            build_server_reliable_entergame(),
            build_server_reliable_game(spawn_fn(session.client_num, session.spawn_id)),
        ]
        if self.q4max_mode:
            if self.include_remote_player:
                reliables.append(
                    build_server_reliable_clientinfo(
                        1,
                        False,
                        0x12345679,
                        {"ui_name": "MockOpponent", "ui_model": "model_player_marine"},
                    )
                )
                reliables.append(
                    build_server_reliable_game(spawn_fn(1, session.spawn_id + 10))
                )
            reliables.extend([
                build_server_reliable_game(build_q4max_reliable_gamestate(1, 0, 0, 0x28)),
                build_server_reliable_game(build_q4max_reliable_gamestate(2, 3, session.game_frame + 5, 0x28)),
                build_server_reliable_game(build_q4max_reliable_gamestate(3, 0, 0, 0x28)),
                build_server_reliable_game(build_q4max_reliable_42(0)),
                build_server_reliable_game(build_q4max_reliable_47(session.game_frame)),
                build_server_reliable_game(build_q4max_reliable_unknown(55)),
            ])
        else:
            reliables.append(build_server_reliable_game(build_game_reliable_gamestate(1, 3, 0, 0)))
        reliables.append(
            build_server_reliable_game(
                build_game_reliable_event_spectate(session.spawn_id, session.client_num, session.game_time, False)
            )
        )
        if self.send_client_tags:
            reliables.append(build_server_reliable_client_tags([(0, "Q4M285")]))
        session.entered = True
        unrel = build_server_unreliable_ping(session.game_init_id, session.game_time)
        self._send_channel(session, reliables, unrel)

    def _build_snapshot_for_session(self, session: ClientSession, ahead_ms: int = 0) -> bytes:
        include_player = self.player_def_index is not None and not session.player_baseline_acked
        player_health = 100
        player_movement_type = 0
        prev_health = 100
        prev_movement_type = 0
        if self.player_def_index is not None and session.pending_death_stage == 2:
            include_player = True
            player_health = 0
            player_movement_type = 1
            prev_health = 100
            prev_movement_type = 0
            session.pending_death_stage = 1
        elif self.player_def_index is not None and session.pending_death_stage == 1:
            include_player = True
            player_health = 100
            player_movement_type = 0
            prev_health = 0
            prev_movement_type = 1
            session.pending_death_stage = 0
            session.respawn_sent = True
        if include_player:
            session.player_sent_seqs.add(session.snapshot_seq)
        if self.q4max_mode:
            send_extras = include_player and not session.player_baseline_acked and not session.q4max_extras_sent
            unrel_recs: list[bytes] = []
            if send_extras:
                session.q4max_extras_sent = True
                if self.player_def_index is not None:
                    unrel_recs.append(build_q4max_unreliable_hitscan(self.player_def_index, 0))
                unrel_recs.append(build_q4max_unreliable_vec3(10.0, 20.0, 30.0))
                unrel_recs.append(build_q4max_unreliable_effect(self.effect_def_index))
                unrel_recs.append(build_q4max_unreliable_unknown(9))
            body = build_q4max_snapshot_body(
                gamestate_has_baseline=session.gamestate_baseline_acked,
                pvs_has_baseline=session.pvs_baseline_acked,
                include_player_entity=include_player,
                player_spawn_id=session.spawn_id,
                player_def_index=self.player_def_index or 0,
                entity_def_bits=self.entity_def_bits,
                player_origin=self.player_origin,
                player_health=player_health,
                player_movement_type=player_movement_type,
                player_has_baseline=session.player_baseline_acked,
                prev_player_health=prev_health,
                prev_player_movement_type=prev_movement_type,
                include_remote_player=send_extras and self.include_remote_player,
                remote_spawn_id=session.spawn_id + 10,
                include_projectile=send_extras and self.projectile_def_index is not None,
                projectile_spawn_id=session.spawn_id + 20,
                projectile_def_index=self.projectile_def_index or 0,
                game_time=session.game_time,
                unreliable_records=unrel_recs,
            )
        else:
            body = build_retail_snapshot_body(
                snapshot_seq=session.snapshot_seq,
                gamestate_has_baseline=session.gamestate_baseline_acked,
                pvs_has_baseline=session.pvs_baseline_acked,
                include_player_entity=include_player,
                player_spawn_id=session.spawn_id,
                player_def_index=self.player_def_index or 0,
                entity_def_bits=self.entity_def_bits,
                player_origin=self.player_origin,
                player_health=player_health,
                player_movement_type=player_movement_type,
                player_has_baseline=session.player_baseline_acked,
                prev_player_health=prev_health,
                prev_player_movement_type=prev_movement_type,
            )
        snap = build_server_unreliable_snapshot(
            game_init_id=session.game_init_id,
            snapshot_seq=session.snapshot_seq,
            snapshot_frame=session.game_frame,
            snapshot_time=session.game_time,
            ahead_of_server=ahead_ms,
            body=body,
        )
        session.last_sent_snapshot = session.snapshot_seq
        session.snapshot_seq += 1
        return snap

    def _handle_channel(self, data: bytes, addr: tuple[str, int]) -> None:
        session = self.sessions.get(addr)
        if session is None:
            return
        rec = session.decoder.feed(data)
        self.received_events.append(rec)
        if rec.get("status") != "decoded":
            return
        if rec.get("fragmented"):
            session.received_c2s_fragmented = True
        echo_reliables: list[bytes] = []
        for rel in rec["reliables"]:
            if not rel["delivered"]:
                continue
            if rel["id"] == 0 and session.awaiting_pure_map_change:
                if rel.get("game_init_id") == session.game_init_id:
                    session.awaiting_pure_map_change = False
                    self._send_enter_game_bundle(session)
                    return
            elif rel["id"] == 1:
                session.received_clientinfos += 1
                if isinstance(rel.get("user_info"), dict):
                    session.received_userinfo_dicts.append(dict(rel["user_info"]))
            elif rel["id"] == 3:
                session.received_disconnect = True
                self.completed_sessions.append(session)
                self.sessions.pop(addr, None)
                return
            elif rel["id"] == 4:
                session.received_game_reliables.append(dict(rel))
                gid = rel.get("game_reliable_id")
                if gid in (2, 3):
                    echo_reliables.append(
                        build_server_reliable_game(
                            build_game_reliable_chat(
                                rel.get("chat_name", "MockPlayer"),
                                rel.get("chat_text", ""),
                                rel.get("chat_parm", ""),
                                team=(gid == 3),
                            )
                        )
                    )
                elif gid == 5:
                    session.death_sent = True
                    if self.player_def_index is not None:
                        session.pending_death_stage = 2
                    echo_reliables.append(
                        build_server_reliable_game(
                            build_game_reliable_death(
                                session.client_num,
                                -1,
                                session.client_num,
                                -1,
                                0,
                                False,
                            )
                        )
                    )
        unrel = rec["unreliable"]
        if not unrel.get("present"):
            if echo_reliables:
                self._send_channel(session, echo_reliables, struct.pack("<iB", session.game_init_id, 0))
            return
        uid = unrel.get("id")
        if uid == 1:
            if session.awaiting_pure_map_change:
                return
            session.game_frame += 1
            session.game_time = session.game_frame * session.tick_msec
            snap = self._build_snapshot_for_session(session, ahead_ms=0)
            out_rels = list(echo_reliables)
            if self.fragment_test_pad > 0:
                pad_chunks = max(1, (self.fragment_test_pad + 11) // 12)
                tags = [(i & 31, f"PAD{i:07d}") for i in range(pad_chunks)]
                out_rels.append(build_server_reliable_client_tags(tags))
            if self.send_resend_userinfo and not session.resend_userinfo_sent:
                session.resend_userinfo_sent = True
                out_rels.append(build_server_reliable_game(build_game_reliable_print("mock server hello")))
                out_rels.append(build_server_reliable_resend_userinfo())
            session.last_snapshot_at = time.monotonic()
            self._send_channel(session, out_rels, snap)
        elif uid == 2:
            if session.awaiting_pure_map_change:
                return
            if unrel.get("game_init_id") != session.game_init_id:
                return
            now_mono = time.monotonic()
            session.received_usercmds += 1
            if session.map_change_sent:
                session.received_usercmds_post_map_change += 1
                session.map_change_completed = True
            for ucmd in unrel.get("usercmds", []):
                if ucmd.get("forwardmove", 0) or ucmd.get("rightmove", 0) or ucmd.get("upmove", 0):
                    session.received_move_usercmds += 1
                if int(ucmd.get("buttons", 0)) & 1:
                    session.received_fire_usercmds += 1
            client_frame = unrel.get("game_frame", session.game_frame)
            client_pred = unrel.get("client_prediction", 0)
            session.usercmd_samples.append((now_mono, int(client_frame), int(client_pred)))
            out_rels = list(echo_reliables)
            acked_seq = int(unrel.get("snapshot_sequence", 0))
            if acked_seq > session.last_applied_snapshot and acked_seq <= session.last_sent_snapshot:
                session.last_applied_snapshot = acked_seq
                session.gamestate_baseline_acked = True
                session.pvs_baseline_acked = True
                if acked_seq in session.player_sent_seqs:
                    session.player_baseline_acked = True
                out_rels.append(build_server_reliable_applysnapshot(acked_seq))
            if (
                self.map_change_after_usercmds is not None
                and not session.map_change_sent
                and session.received_usercmds >= self.map_change_after_usercmds[0]
            ):
                session.map_change_sent = True
                new_map = self.map_change_after_usercmds[1]
                session.game_init_id += 1
                session.snapshot_seq = 1
                session.last_sent_snapshot = 0
                session.last_applied_snapshot = 0
                session.gamestate_baseline_acked = False
                session.pvs_baseline_acked = False
                session.player_baseline_acked = False
                session.player_sent_seqs.clear()
                session.spawn_id += 1
                session.entered = False
                new_si = dict(self.server_info)
                new_si["si_map"] = new_map
                gameinit = build_server_unreliable_gameinit(
                    session.game_init_id, session.game_frame, session.game_time, new_si
                )
                if self.pure:
                    session.awaiting_pure_map_change = True
                    self._send_channel(session, out_rels, gameinit)
                    self._send_channel(
                        session,
                        [
                            build_server_reliable_pure(
                                session.game_init_id, self.pure_paks, self.game_paks_by_os.get(0, [])
                            )
                        ],
                        struct.pack("<iB", session.game_init_id, 0),
                    )
                else:
                    self._send_channel(session, out_rels, gameinit)
                    self._send_enter_game_bundle(session)
                return
            if (
                self.reload_after_map_change_usercmds is not None
                and session.map_change_completed
                and not session.reload_sent
                and session.received_usercmds_post_map_change >= self.reload_after_map_change_usercmds
            ):
                session.reload_sent = True
                out_rels.append(build_server_reliable_reload())
            if (
                self.synced_si_fps_switch is not None
                and not session.synced_fps_switched
                and session.received_usercmds >= self.synced_si_fps_switch[0]
            ):
                session.synced_fps_switched = True
                new_fps = self.synced_si_fps_switch[1]
                new_msec = max(1, 1000 // max(30, min(250, new_fps)))
                session.base_frame = session.game_frame
                session.started_at = now_mono
                session.tick_msec = new_msec
                session.game_time = session.game_frame * new_msec
                out_rels.append(build_server_reliable_syncedcvars({"si_fps": str(new_fps)}))
            if self.realtime_clock:
                elapsed_ms = max(0.0, (now_mono - session.started_at) * 1000.0)
                target_frame = session.base_frame + int(elapsed_ms // session.tick_msec)
                if target_frame > session.game_frame:
                    session.game_frame = target_frame
                    session.game_time = session.game_frame * session.tick_msec
                due_snap = (
                    session.last_sent_snapshot == 0
                    or (now_mono - session.last_snapshot_at) * 1000.0 >= self.snapshot_interval_ms
                )
                if due_snap:
                    ahead_ms = max(-32768, min(32767, (int(client_frame) - session.game_frame) * session.tick_msec))
                    snap = self._build_snapshot_for_session(session, ahead_ms=ahead_ms)
                    session.last_snapshot_at = now_mono
                    self._send_channel(session, out_rels, snap)
                elif out_rels:
                    self._send_channel(session, out_rels, struct.pack("<iB", session.game_init_id, 0))
            else:
                session.game_frame += 1
                session.game_time = session.game_frame * session.tick_msec
                ahead_ms = max(
                    -32768,
                    min(32767, max(session.tick_msec, (int(client_frame) - session.game_frame) * session.tick_msec)),
                )
                snap = self._build_snapshot_for_session(session, ahead_ms=ahead_ms)
                self._send_channel(session, out_rels, snap)

    def serve(self, max_packets: Optional[int] = None, idle_timeout: Optional[float] = None) -> int:
        processed = 0
        last_activity = time.monotonic()
        while not self._stop:
            if max_packets is not None and processed >= max_packets:
                break
            timeout = 0.1
            if idle_timeout is not None:
                rem = idle_timeout - (time.monotonic() - last_activity)
                if rem <= 0:
                    break
                timeout = min(timeout, rem)
            ready, _, _ = select.select([self.sock], [], [], timeout)
            if not ready:
                continue
            data, addr = self.sock.recvfrom(65536)
            last_activity = time.monotonic()
            processed += 1
            try:
                if len(data) >= 2 and struct.unpack_from("<h", data, 0)[0] == CONNECTIONLESS_ID:
                    self._handle_oob(data, addr)
                else:
                    self._handle_channel(data, addr)
            except ProtocolError:
                pass
        return processed


def main(argv: Optional[list[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="Mock Quake 4 1.4.2 (protocol 2.85) loopback server")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=28004)
    parser.add_argument("--fs-game", default="q4mp")
    parser.add_argument("--si-fps", type=int, default=90)
    parser.add_argument("--no-pure", action="store_true")
    parser.add_argument("--auth-delay-ms", type=int, default=0)
    parser.add_argument("--fragment-pad", type=int, default=0)
    parser.add_argument("--idle-timeout", type=float, default=None)
    parser.add_argument("--quiet", action="store_true")
    args = parser.parse_args(argv)

    server = MockServer285(
        host=args.host,
        port=args.port,
        fs_game=args.fs_game,
        pure=not args.no_pure,
        si_fps=args.si_fps,
        auth_delay_ms=args.auth_delay_ms,
        fragment_test_pad=args.fragment_pad,
    )

    def handle_sig(_signum: int, _frame: Any) -> None:
        server.stop()

    signal.signal(signal.SIGINT, handle_sig)
    signal.signal(signal.SIGTERM, handle_sig)
    if not args.quiet:
        print(
            json.dumps({
                "event": "mock_server_listening",
                "address": f"{server.address[0]}:{server.address[1]}",
                "fs_game": args.fs_game,
                "pure": not args.no_pure,
                "si_fps": args.si_fps,
                "expected_decl_checksum": u32_hex(server.expected_decl_checksum),
            }),
            flush=True,
        )
    try:
        server.serve(idle_timeout=args.idle_timeout)
    finally:
        server.close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
