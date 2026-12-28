#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later

from __future__ import annotations

import argparse
import json
import select
import signal
import socket
import struct
import sys
import time
import zipfile
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Callable, Optional

PROTOCOL_MAJOR = 2
PROTOCOL_MINOR = 85
PROTOCOL_285 = (PROTOCOL_MAJOR << 16) | PROTOCOL_MINOR
SERVER_DL_REDIRECT = 1
SERVER_DL_LIST = 2
SERVER_DL_NONE = 3
SERVER_PAK_NO = 0
SERVER_PAK_YES = 1
SERVER_PAK_END = 2

CONNECTIONLESS_ID = -1
FRAGMENT_BIT = 1 << 31
FRAGMENT_SIZE = 1300
MAX_MESSAGE_SIZE = 16384
MAX_QUEUE_SIZE = 16384
MAX_GAME_MESSAGE_SIZE = 8192
MAX_STATE_BYTES = 512
MAX_SNAPSHOTS = 64
MAX_PURE_PAKS = 128
MAX_CLIENTS = 32
MAX_ENTITIES = 1 << 12
PVS_WORDS = (MAX_ENTITIES + 31) >> 5
USERCMD_BACKUP = 256
GAME_PAK_SLOTS = 60
MAX_DICT_KEYS = 4096
MAX_STRING_LEN = 1023

NDMO_IDENT = 0x4F4D444E
NDMO_VERSION = 12

RETAIL_SERVER_RELIABLE = {
    0: "PURE",
    1: "RELOAD",
    2: "CLIENTINFO",
    3: "SYNCEDCVARS",
    4: "DISCONNECT",
    5: "APPLYSNAPSHOT",
    6: "GAME",
    7: "ENTERGAME",
    8: "CLIENT_TAGS",
    9: "RESEND_USERINFO",
}

RETAIL_SERVER_UNRELIABLE = {
    0: "EMPTY",
    1: "PING",
    2: "GAMEINIT",
    3: "SNAPSHOT",
}

RETAIL_CLIENT_RELIABLE = {
    0: "PURE",
    1: "CLIENTINFO",
    2: "PRINT",
    3: "DISCONNECT",
    4: "GAME",
}

RETAIL_CLIENT_UNRELIABLE = {
    0: "EMPTY",
    1: "PINGRESPONSE",
    2: "USERCMD",
}

RETAIL_MAX_GAME_RELIABLE_ID = 38

RETAIL_GAME_RELIABLE = {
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

SERVER_PRINT_OPCODES = {
    0: "MISC",
    1: "BADPROTOCOL",
    2: "RCON",
    3: "GAMEDENY",
    4: "BADCHALLENGE",
}

REDACTED = "<REDACTED>"


class ProtocolError(ValueError):
    pass


def u32_hex(value: int) -> str:
    return f"0x{value & 0xFFFFFFFF:08x}"


def to_i32(value: int) -> int:
    value &= 0xFFFFFFFF
    return value - 0x100000000 if value >= 0x80000000 else value


class BitWriter:

    def __init__(self) -> None:
        self._buf = bytearray()
        self._bit = 0

    def write_bits(self, value: int, num_bits: int) -> None:
        if num_bits == 0 or num_bits < -31 or num_bits > 32:
            raise ValueError(f"invalid bit count {num_bits}")
        width = -num_bits if num_bits < 0 else num_bits
        raw = value & ((1 << width) - 1)
        for i in range(width):
            byte_idx = self._bit >> 3
            bit_idx = self._bit & 7
            if byte_idx >= len(self._buf):
                self._buf.append(0)
            if (raw >> i) & 1:
                self._buf[byte_idx] |= 1 << bit_idx
            self._bit += 1

    def write_byte_align(self) -> None:
        rem = self._bit & 7
        if rem:
            self._bit += 8 - rem
            while len(self._buf) < (self._bit >> 3):
                self._buf.append(0)

    def write_byte(self, value: int) -> None:
        self.write_bits(value & 0xFF, 8)

    def write_short(self, value: int) -> None:
        self.write_bits(value, -16)

    def write_ushort(self, value: int) -> None:
        self.write_bits(value & 0xFFFF, 16)

    def write_long(self, value: int) -> None:
        self.write_bits(value & 0xFFFFFFFF, 32)

    def write_float(self, value: float) -> None:
        raw = struct.unpack("<I", struct.pack("<f", float(value)))[0]
        self.write_bits(raw, 32)

    def write_delta_byte(self, base: int, value: int) -> None:
        if (base & 0xFF) == (value & 0xFF):
            self.write_bits(0, 1)
        else:
            self.write_bits(1, 1)
            self.write_byte(value)

    def write_delta_short(self, base: int, value: int) -> None:
        if (base & 0xFFFF) == (value & 0xFFFF):
            self.write_bits(0, 1)
        else:
            self.write_bits(1, 1)
            self.write_short(value)

    def write_delta_long(self, base: int, value: int) -> None:
        if (base & 0xFFFFFFFF) == (value & 0xFFFFFFFF):
            self.write_bits(0, 1)
        else:
            self.write_bits(1, 1)
            self.write_long(value)

    def write_delta_float(self, base: float, value: float) -> None:
        raw_base = struct.unpack("<I", struct.pack("<f", float(base)))[0]
        raw_val = struct.unpack("<I", struct.pack("<f", float(value)))[0]
        if raw_base == raw_val:
            self.write_bits(0, 1)
        else:
            self.write_bits(1, 1)
            self.write_bits(raw_val, 32)

    def write_data(self, payload: bytes) -> None:
        self.write_byte_align()
        self._buf.extend(payload)
        self._bit = len(self._buf) * 8

    def write_string(self, text: str) -> None:
        self.write_byte_align()
        encoded = text.encode("latin-1", errors="replace").replace(b"\x00", b"")
        self._buf.extend(encoded)
        self._buf.append(0)
        self._bit = len(self._buf) * 8

    def write_delta_dict(self, mapping: dict[str, str], base: Optional[dict[str, str]] = None) -> None:
        if base is None:
            for key, val in mapping.items():
                self.write_string(key)
                self.write_string(val)
            self.write_string("")
            self.write_string("")
            return
        for key, val in mapping.items():
            if base.get(key) != val:
                self.write_string(key)
                self.write_string(val)
        self.write_string("")
        for key in base:
            if key not in mapping:
                self.write_string(key)
        self.write_string("")

    def to_bytes(self) -> bytes:
        return bytes(self._buf)


class BitReader:

    def __init__(self, data: bytes, offset: int = 0) -> None:
        self._data = data
        self._bit = offset * 8
        self._total_bits = len(data) * 8

    @property
    def remaining_bits(self) -> int:
        return self._total_bits - self._bit

    @property
    def remaining_bytes(self) -> int:
        byte_pos = (self._bit + 7) >> 3
        return max(0, len(self._data) - byte_pos)

    @property
    def byte_pos(self) -> int:
        return (self._bit + 7) >> 3

    def read_bits(self, num_bits: int) -> int:
        if num_bits == 0 or num_bits < -31 or num_bits > 32:
            raise ValueError(f"invalid bit count {num_bits}")
        signed = num_bits < 0
        width = -num_bits if signed else num_bits
        if self._bit + width > self._total_bits:
            raise ProtocolError(f"truncated reading {width} bits at bit {self._bit}/{self._total_bits}")
        val = 0
        for i in range(width):
            byte_idx = self._bit >> 3
            bit_idx = self._bit & 7
            if (self._data[byte_idx] >> bit_idx) & 1:
                val |= 1 << i
            self._bit += 1
        if signed and (val & (1 << (width - 1))):
            val -= 1 << width
        return val

    def read_byte_align(self) -> None:
        rem = self._bit & 7
        if rem:
            self._bit += 8 - rem

    def read_byte(self) -> int:
        return self.read_bits(8)

    def read_short(self) -> int:
        return self.read_bits(-16)

    def read_ushort(self) -> int:
        return self.read_bits(16)

    def read_long(self) -> int:
        return to_i32(self.read_bits(32))

    def read_ulong(self) -> int:
        return self.read_bits(32) & 0xFFFFFFFF

    def read_data(self, length: int) -> bytes:
        self.read_byte_align()
        pos = self._bit >> 3
        if length < 0 or pos + length > len(self._data):
            raise ProtocolError(f"truncated reading {length} bytes at {pos}/{len(self._data)}")
        out = self._data[pos : pos + length]
        self._bit = (pos + length) * 8
        return out

    def read_remaining(self) -> bytes:
        self.read_byte_align()
        pos = self._bit >> 3
        out = self._data[pos:]
        self._bit = self._total_bits
        return out

    def read_string(self, max_len: int = MAX_STRING_LEN * 2) -> str:
        self.read_byte_align()
        chars = bytearray()
        while self.remaining_bits >= 8:
            c = self.read_byte()
            if c == 0:
                return chars.decode("latin-1", errors="replace")
            if len(chars) < max_len:
                chars.append(c)
        raise ProtocolError("unterminated string")

    def read_delta_dict(self, base: Optional[dict[str, str]] = None) -> tuple[dict[str, str], list[str]]:
        result = dict(base) if base else {}
        deleted: list[str] = []
        count = 0
        while True:
            key = self.read_string()
            if not key:
                break
            val = self.read_string()
            result[key] = val
            count += 1
            if count > MAX_DICT_KEYS:
                raise ProtocolError("delta dict exceeds key limit")
        del_count = 0
        while True:
            key = self.read_string()
            if not key:
                break
            deleted.append(key)
            result.pop(key, None)
            del_count += 1
            if del_count > MAX_DICT_KEYS:
                raise ProtocolError("delta dict deletion list exceeds key limit")
        return result, deleted


def encode_zero_run(data: bytes) -> bytes:
    total_bits = len(data) * 8
    words: list[int] = []
    bit = 0
    while bit < total_bits:
        w = 0
        for i in range(3):
            if bit < total_bits:
                w |= ((data[bit >> 3] >> (bit & 7)) & 1) << i
            bit += 1
        words.append(w)

    out = bytearray()
    out_bit = 0

    def emit(word: int) -> None:
        nonlocal out_bit
        for i in range(3):
            bidx = out_bit >> 3
            if bidx >= len(out):
                out.append(0)
            if (word >> i) & 1:
                out[bidx] |= 1 << (out_bit & 7)
            out_bit += 1

    idx = 0
    n = len(words)
    while idx < n:
        if words[idx] == 0:
            run = 1
            while idx + run < n and words[idx + run] == 0 and run < 8:
                run += 1
            emit(0)
            emit(run - 1)
            idx += run
        else:
            emit(words[idx])
            idx += 1
    return bytes(out)


def decode_zero_run(data: bytes, out_size: int) -> bytes:
    if out_size < 0 or out_size > MAX_MESSAGE_SIZE:
        raise ProtocolError(f"invalid zero-run output size {out_size}")
    in_bits = len(data) * 8
    out_bits = out_size * 8
    read_bit = 0
    write_bit = 0
    out = bytearray(out_size)

    def read_word() -> int:
        nonlocal read_bit
        if read_bit + 3 > in_bits:
            raise ProtocolError("zero-run input truncated")
        value = 0
        for i in range(3):
            value |= ((data[read_bit >> 3] >> (read_bit & 7)) & 1) << i
            read_bit += 1
        return value

    def write_word(word: int) -> None:
        nonlocal write_bit
        for i in range(3):
            if write_bit < out_bits:
                if (word >> i) & 1:
                    out[write_bit >> 3] |= 1 << (write_bit & 7)
            write_bit += 1

    while write_bit < out_bits:
        word = read_word()
        if word == 0:
            count = read_word()
            for _ in range(count + 1):
                write_word(0)
        else:
            write_word(word)
    return bytes(out)


def md4_digest(data: bytes) -> bytes:
    def lrot(x: int, n: int) -> int:
        return ((x << n) | (x >> (32 - n))) & 0xFFFFFFFF

    ml = len(data) * 8
    padded = data + b"\x80" + b"\x00" * ((56 - (len(data) + 1) % 64) % 64) + struct.pack("<Q", ml)
    a, b, c, d = 0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476
    for off in range(0, len(padded), 64):
        x = struct.unpack_from("<16I", padded, off)
        aa, bb, cc, dd = a, b, c, d
        for i in range(16):
            s = (3, 7, 11, 19)[i & 3]
            a = lrot((a + ((b & c) | (~b & d)) + x[i]) & 0xFFFFFFFF, s)
            a, b, c, d = d, a, b, c
        for i in range(16):
            k = (i & 3) * 4 + (i >> 2)
            s = (3, 5, 9, 13)[i & 3]
            a = lrot((a + ((b & c) | (b & d) | (c & d)) + x[k] + 0x5A827999) & 0xFFFFFFFF, s)
            a, b, c, d = d, a, b, c
        for i in range(16):
            k = (0, 8, 4, 12, 2, 10, 6, 14, 1, 9, 5, 13, 3, 11, 7, 15)[i]
            s = (3, 9, 11, 15)[i & 3]
            a = lrot((a + (b ^ c ^ d) + x[k] + 0x6ED9EBA1) & 0xFFFFFFFF, s)
            a, b, c, d = d, a, b, c
        a = (a + aa) & 0xFFFFFFFF
        b = (b + bb) & 0xFFFFFFFF
        c = (c + cc) & 0xFFFFFFFF
        d = (d + dd) & 0xFFFFFFFF
    return struct.pack("<4I", a, b, c, d)


def md4_block_checksum(data: bytes) -> int:
    w0, w1, w2, w3 = struct.unpack("<4I", md4_digest(data))
    return to_i32(w0 ^ w1 ^ w2 ^ w3)


def pk4_checksum(path: Path) -> int:
    with zipfile.ZipFile(path) as zf:
        crcs = [info.CRC for info in zf.infolist() if info.file_size > 0]
    buf = struct.pack(f"<{len(crcs)}I", *crcs)
    return md4_block_checksum(buf)


def build_oob(command: str, body: bytes = b"") -> bytes:
    w = BitWriter()
    w.write_short(CONNECTIONLESS_ID)
    w.write_string(command)
    if body:
        w.write_data(body)
    return w.to_bytes()


def build_get_servers(protocol: int = PROTOCOL_285, fs_game: str = "", filters: tuple[int, int, int] = (0, 0, 0)) -> bytes:
    w = BitWriter()
    w.write_short(CONNECTIONLESS_ID)
    w.write_string("getServers")
    w.write_long(protocol)
    w.write_string(fs_game)
    w.write_bits(filters[0], 2)
    w.write_bits(filters[1], 2)
    w.write_bits(filters[2], 2)
    return w.to_bytes()


def build_get_info(challenge: int) -> bytes:
    w = BitWriter()
    w.write_short(CONNECTIONLESS_ID)
    w.write_string("getInfo")
    w.write_long(challenge)
    return w.to_bytes()


def build_retail_challenge(client_id: int, is_dedicated: int = 0) -> bytes:
    w = BitWriter()
    w.write_short(CONNECTIONLESS_ID)
    w.write_string("challenge")
    w.write_long(client_id)
    w.write_byte(is_dedicated)
    return w.to_bytes()


def build_challenge_response(challenge: int, server_id: int, fs_game_base: str, fs_game: str) -> bytes:
    w = BitWriter()
    w.write_short(CONNECTIONLESS_ID)
    w.write_string("challengeResponse")
    w.write_long(challenge)
    w.write_short(server_id)
    w.write_string(fs_game_base)
    w.write_string(fs_game)
    return w.to_bytes()


def build_connect(
    protocol: int,
    os_id: int,
    client_data_checksum: int,
    challenge: int,
    client_id: int,
    rate: int = 25000,
    guid: str = "",
    password: str = "",
    pb_flag: int = 0,
) -> bytes:
    w = BitWriter()
    w.write_short(CONNECTIONLESS_ID)
    w.write_string("connect")
    w.write_long(protocol)
    w.write_short(os_id)
    w.write_long(client_data_checksum)
    w.write_long(challenge)
    w.write_short(client_id)
    w.write_long(rate)
    w.write_string(guid)
    w.write_string(password)
    w.write_short(pb_flag)
    return w.to_bytes()


def build_retail_pure_server(paks: list[tuple[int, str]], game_paks: list[int]) -> bytes:
    w = BitWriter()
    w.write_short(CONNECTIONLESS_ID)
    w.write_string("pureServer")
    for cksum, path in paks:
        w.write_long(cksum)
        w.write_string(path)
    w.write_long(0)
    for gp in game_paks:
        w.write_long(gp)
    w.write_long(0)
    return w.to_bytes()


def build_pure_client(challenge: int, client_id: int, pak_checksums: list[int], game_pak_checksum: int) -> bytes:
    w = BitWriter()
    w.write_short(CONNECTIONLESS_ID)
    w.write_string("pureClient")
    w.write_long(challenge)
    w.write_short(client_id)
    for cksum in pak_checksums:
        w.write_long(cksum)
    w.write_long(0)
    w.write_long(game_pak_checksum)
    return w.to_bytes()


def build_connect_response(
    client_num: int,
    game_init_id: int,
    game_frame: int,
    game_time: int,
    server_info: dict[str, str],
) -> bytes:
    w = BitWriter()
    w.write_short(CONNECTIONLESS_ID)
    w.write_string("connectResponse")
    w.write_long(client_num)
    w.write_long(game_init_id)
    w.write_long(game_frame)
    w.write_long(game_time)
    w.write_delta_dict(server_info)
    return w.to_bytes()


def build_print(opcode: int, text: str, game_deny_reply: Optional[int] = None) -> bytes:
    w = BitWriter()
    w.write_short(CONNECTIONLESS_ID)
    w.write_string("print")
    w.write_long(opcode)
    if opcode == 3 and game_deny_reply is not None:
        w.write_long(game_deny_reply)
    w.write_string(text)
    return w.to_bytes()


def build_download_request(
    challenge: int,
    client_id: int,
    dl_request: int,
    pak_checksums: list[int],
    game_pak_checksum: int = 0,
) -> bytes:
    w = BitWriter()
    w.write_short(CONNECTIONLESS_ID)
    w.write_string("downloadRequest")
    w.write_long(challenge)
    w.write_short(client_id)
    w.write_long(dl_request)
    w.write_long(game_pak_checksum)
    for cksum in pak_checksums:
        w.write_long(cksum)
    w.write_long(0)
    return w.to_bytes()


def build_download_info_none(dl_request: int) -> bytes:
    w = BitWriter()
    w.write_short(CONNECTIONLESS_ID)
    w.write_string("downloadInfo")
    w.write_long(dl_request)
    w.write_byte(SERVER_DL_NONE)
    return w.to_bytes()


def build_download_info_redirect(dl_request: int, url: str) -> bytes:
    w = BitWriter()
    w.write_short(CONNECTIONLESS_ID)
    w.write_string("downloadInfo")
    w.write_long(dl_request)
    w.write_byte(SERVER_DL_REDIRECT)
    w.write_string(url)
    return w.to_bytes()


def build_download_info_list(
    dl_request: int,
    entries: list[tuple[int, str, str, int]],
    emit_end: bool = True,
) -> bytes:
    w = BitWriter()
    w.write_short(CONNECTIONLESS_ID)
    w.write_string("downloadInfo")
    w.write_long(dl_request)
    w.write_byte(SERVER_DL_LIST)
    for kind, filename, url, size in entries:
        w.write_byte(kind)
        if kind == SERVER_PAK_YES:
            w.write_string(filename)
            w.write_string(url)
            w.write_long(size)
        elif kind == SERVER_PAK_NO:
            w.write_string(filename)
    if emit_end:
        w.write_byte(SERVER_PAK_END)
    return w.to_bytes()


def _parse_pure_list(data: bytes, offset: int) -> dict[str, Any]:
    try:
        r = BitReader(data, offset)
        retail_paks: list[dict[str, Any]] = []
        while r.remaining_bytes >= 4:
            cksum = r.read_long()
            if cksum == 0:
                break
            name = r.read_string()
            if not name or "/" not in name and not name.lower().endswith(".pk4"):
                raise ProtocolError("not retail path format")
            retail_paks.append({"name": name, "checksum": cksum, "checksum_hex": u32_hex(cksum)})
        else:
            raise ProtocolError("missing terminator")
        game_paks: list[dict[str, Any]] = []
        while r.remaining_bytes >= 4:
            gp = r.read_long()
            if gp == 0:
                break
            game_paks.append({"checksum": gp, "checksum_hex": u32_hex(gp)})
        if retail_paks or r.remaining_bytes == 0:
            return {
                "format": "retail_285",
                "paks": retail_paks,
                "game_paks": game_paks,
                "trailing_bytes": r.remaining_bytes,
            }
    except ProtocolError:
        pass

    r = BitReader(data, offset)
    paks: list[dict[str, Any]] = []
    while r.remaining_bytes >= 4:
        cksum = r.read_long()
        if cksum == 0:
            break
        paks.append({"checksum": cksum, "checksum_hex": u32_hex(cksum)})
    game_paks = []
    while r.remaining_bytes >= 4:
        gp = r.read_long()
        if gp == 0 and game_paks:
            break
        game_paks.append({"checksum": gp, "checksum_hex": u32_hex(gp)})
    return {
        "format": "checksum_only",
        "paks": paks,
        "game_paks": game_paks,
        "trailing_bytes": r.remaining_bytes,
    }


def decode_oob(packet: bytes, sanitize: bool = True) -> dict[str, Any]:
    if len(packet) < 3:
        raise ProtocolError("OOB packet too short")
    pkt_id = struct.unpack_from("<h", packet, 0)[0]
    if pkt_id != CONNECTIONLESS_ID:
        raise ProtocolError(f"not an OOB packet (id={pkt_id})")
    r = BitReader(packet, 2)
    command = r.read_string()
    out: dict[str, Any] = {"kind": "oob", "command": command, "size": len(packet)}
    cmd_lower = command.lower()

    if cmd_lower == "getinfo":
        if r.remaining_bytes >= 4:
            out["challenge"] = u32_hex(r.read_long())
        out["trailing_bytes"] = r.remaining_bytes
    elif cmd_lower == "inforesponse":
        challenge = r.read_long()
        protocol = r.read_ulong()
        is_retail_285 = protocol == PROTOCOL_285
        server_info, _ = r.read_delta_dict()
        players: list[dict[str, Any]] = []
        while r.remaining_bytes >= 1:
            slot = r.read_byte()
            if slot >= MAX_CLIENTS:
                break
            ping = r.read_short()
            rate = r.read_long()
            name = r.read_string()
            player_entry: dict[str, Any] = {
                "slot": slot,
                "ping": ping,
                "rate": rate,
                "name": REDACTED if sanitize else name,
            }
            if is_retail_285:
                clan = r.read_string()
                player_entry["clan"] = REDACTED if (sanitize and clan) else clan
            players.append(player_entry)
        os_mask = r.read_long() if r.remaining_bytes >= 4 else None
        q4_gametype: Optional[str] = None
        q4_flags: list[int] = []
        if r.remaining_bytes > 0:
            saved_pos = r.byte_pos
            try:
                q4_gametype = r.read_string()
                q4_flags = list(r.read_remaining())
            except ProtocolError:
                q4_flags = list(packet[saved_pos:])
        out.update({
            "challenge": u32_hex(challenge),
            "protocol": f"{protocol >> 16}.{protocol & 0xFFFF}",
            "protocol_raw": protocol,
            "server_info": server_info,
            "player_count": len(players),
            "players": players,
            "os_mask": os_mask,
            "q4_gametype": q4_gametype,
            "q4_flags": q4_flags,
        })
    elif cmd_lower in ("getservers", "getserversext"):
        protocol = r.read_ulong()
        fs_game = r.read_string()
        filters = [r.read_bits(2), r.read_bits(2), r.read_bits(2)] if r.remaining_bits >= 6 else []
        out.update({
            "protocol": f"{protocol >> 16}.{protocol & 0xFFFF}",
            "protocol_raw": protocol,
            "fs_game": fs_game,
            "filters": filters,
        })
    elif cmd_lower == "servers":
        servers: list[str] = []
        while r.remaining_bytes >= 6:
            a, b, c, d = r.read_byte(), r.read_byte(), r.read_byte(), r.read_byte()
            port = r.read_ushort()
            servers.append(f"{a}.{b}.{c}.{d}:{port}")
        out["server_count"] = len(servers)
        out["servers"] = servers
        out["trailing_bytes"] = r.remaining_bytes
    elif cmd_lower == "challenge":
        client_id = r.read_long()
        is_ded = r.read_byte() if r.remaining_bytes >= 1 else None
        out.update({
            "client_id": client_id,
            "retail_5byte": is_ded is not None,
            "is_dedicated": is_ded,
            "trailing_bytes": r.remaining_bytes,
        })
    elif cmd_lower == "challengeresponse":
        challenge = r.read_long()
        server_id = r.read_short()
        fs_game_base = r.read_string()
        fs_game = r.read_string()
        out.update({
            "challenge": u32_hex(challenge),
            "server_id": server_id,
            "fs_game_base": fs_game_base,
            "fs_game": fs_game,
            "trailing_bytes": r.remaining_bytes,
        })
    elif cmd_lower == "connect":
        protocol = r.read_ulong()
        os_id = r.read_short()
        decl_cksum = r.read_long()
        challenge = r.read_long()
        client_id = r.read_short()
        rate = r.read_long()
        guid = r.read_string()
        password = r.read_string()
        pb_flag = r.read_short() if r.remaining_bytes >= 2 else None
        out.update({
            "protocol": f"{protocol >> 16}.{protocol & 0xFFFF}",
            "protocol_raw": protocol,
            "os": os_id,
            "client_data_checksum": decl_cksum,
            "client_data_checksum_hex": u32_hex(decl_cksum),
            "challenge": u32_hex(challenge),
            "client_id": client_id,
            "rate": rate,
            "guid_present": bool(guid),
            "guid_len": len(guid),
            "guid": REDACTED if sanitize and guid else guid,
            "password_present": bool(password),
            "password": REDACTED if sanitize and password else password,
            "pb_flag": pb_flag,
            "trailing_bytes": r.remaining_bytes,
        })
    elif cmd_lower == "pureserver":
        out.update(_parse_pure_list(packet, r.byte_pos))
    elif cmd_lower == "pureclient":
        challenge = r.read_long()
        client_id = r.read_short()
        paks: list[dict[str, Any]] = []
        while r.remaining_bytes >= 4:
            v = r.read_long()
            if v == 0:
                break
            paks.append({"checksum": v, "checksum_hex": u32_hex(v)})
        game_pak = r.read_long() if r.remaining_bytes >= 4 else None
        out.update({
            "challenge": u32_hex(challenge),
            "client_id": client_id,
            "paks": paks,
            "game_pak": game_pak,
            "game_pak_hex": u32_hex(game_pak) if game_pak is not None else None,
            "trailing_bytes": r.remaining_bytes,
        })
    elif cmd_lower == "downloadrequest":
        challenge = r.read_long()
        client_id = r.read_short()
        dl_request = r.read_long()
        game_pak = r.read_long()
        paks = []
        while r.remaining_bytes >= 4:
            v = r.read_long()
            if v == 0:
                break
            paks.append({"checksum": v, "checksum_hex": u32_hex(v)})
        out.update({
            "challenge": u32_hex(challenge),
            "client_id": client_id,
            "dl_request": dl_request,
            "dl_request_hex": u32_hex(dl_request),
            "game_pak": game_pak,
            "game_pak_hex": u32_hex(game_pak),
            "paks": paks,
            "trailing_bytes": r.remaining_bytes,
        })
    elif cmd_lower == "downloadinfo":
        dl_request = r.read_long()
        info_type = r.read_byte()
        type_names = {
            SERVER_DL_REDIRECT: "SERVER_DL_REDIRECT",
            SERVER_DL_LIST: "SERVER_DL_LIST",
            SERVER_DL_NONE: "SERVER_DL_NONE",
        }
        out.update({
            "dl_request": dl_request,
            "dl_request_hex": u32_hex(dl_request),
            "info_type": info_type,
            "info_type_name": type_names.get(info_type, f"UNKNOWN_{info_type}"),
        })
        if info_type == SERVER_DL_REDIRECT:
            out["url"] = r.read_string()
        elif info_type == SERVER_DL_LIST:
            dl_entries: list[dict[str, Any]] = []
            saw_end = False
            while r.remaining_bytes >= 1:
                kind = r.read_byte()
                if kind == SERVER_PAK_END:
                    saw_end = True
                    break
                if kind == SERVER_PAK_YES:
                    fname = r.read_string()
                    url = r.read_string()
                    size = r.read_long()
                    dl_entries.append({"yes": 1, "file": fname, "url": url, "size": size})
                elif kind == SERVER_PAK_NO:
                    fname = r.read_string()
                    dl_entries.append({"yes": 0, "file": fname})
                else:
                    raise ProtocolError(f"invalid downloadInfo entry kind {kind}")
            out["entries"] = dl_entries
            out["saw_end"] = saw_end
        out["trailing_bytes"] = r.remaining_bytes
    elif cmd_lower == "connectresponse":
        client_num = r.read_long()
        game_init_id = r.read_long()
        game_frame = r.read_long()
        game_time = r.read_long()
        server_info, _ = r.read_delta_dict()
        out.update({
            "client_num": client_num,
            "game_init_id": game_init_id,
            "game_frame": game_frame,
            "game_time": game_time,
            "server_info": server_info,
            "trailing_bytes": r.remaining_bytes,
        })
    elif cmd_lower == "authrequired":
        out["trailing_bytes"] = r.remaining_bytes
    elif cmd_lower == "gameauth":
        protocol = r.read_ulong()
        has_cdkey = r.read_byte()
        cdkey = r.read_string()
        has_xpkey = r.read_byte() if r.remaining_bytes >= 1 else 0
        xpkey = r.read_string() if r.remaining_bytes >= 1 else ""
        out.update({
            "protocol": f"{protocol >> 16}.{protocol & 0xFFFF}",
            "protocol_raw": protocol,
            "cdkey_flag": has_cdkey,
            "cdkey_present": bool(cdkey),
            "cdkey": REDACTED if sanitize and cdkey else cdkey,
            "xpkey_flag": has_xpkey,
            "xpkey_present": bool(xpkey),
            "xpkey": REDACTED if sanitize and xpkey else xpkey,
        })
    elif cmd_lower == "srvauth":
        protocol = r.read_ulong()
        ip_bytes = r.read_data(4) if r.remaining_bytes >= 4 else b""
        port = r.read_ushort() if r.remaining_bytes >= 2 else 0
        client_id = r.read_long() if r.remaining_bytes >= 4 else 0
        guid = r.read_string() if r.remaining_bytes >= 1 and client_id != -1 else ""
        out.update({
            "protocol": f"{protocol >> 16}.{protocol & 0xFFFF}",
            "protocol_raw": protocol,
            "client_addr": REDACTED if sanitize else (
                f"{ip_bytes[0]}.{ip_bytes[1]}.{ip_bytes[2]}.{ip_bytes[3]}:{port}" if len(ip_bytes) == 4 else ""
            ),
            "client_id": client_id,
            "phase": "challenge" if client_id == -1 else "connect",
            "guid_present": bool(guid),
            "guid": REDACTED if sanitize and guid else guid,
            "trailing_bytes": r.remaining_bytes,
        })
    elif cmd_lower == "authkey":
        auth_ok = r.read_byte() if r.remaining_bytes >= 1 else None
        out["auth_ok"] = auth_ok
        if auth_ok == 1 and r.remaining_bytes >= 1:
            guid = r.read_string()
            out["guid_present"] = bool(guid)
            out["guid"] = REDACTED if sanitize and guid else guid
        elif auth_ok == 0 and r.remaining_bytes >= 1:
            out["deny_code"] = r.read_byte()
        out["trailing_bytes"] = r.remaining_bytes
    elif cmd_lower == "print":
        opcode = r.read_long()
        deny_reply = r.read_long() if opcode == 3 and r.remaining_bytes >= 4 else None
        text = r.read_string()
        out.update({
            "opcode": opcode,
            "opcode_name": SERVER_PRINT_OPCODES.get(opcode, f"UNKNOWN_{opcode}"),
            "text": text,
            "trailing_bytes": r.remaining_bytes,
        })
        if deny_reply is not None:
            out["game_deny_reply"] = deny_reply
    elif cmd_lower == "rcon":
        password = r.read_string()
        rcon_cmd = r.read_string()
        out.update({
            "password_present": bool(password),
            "password": REDACTED if sanitize and password else password,
            "rcon_command_present": bool(rcon_cmd),
            "rcon_command": REDACTED if sanitize and rcon_cmd else rcon_cmd,
        })
    elif cmd_lower == "disconnect":
        out["trailing_bytes"] = r.remaining_bytes
    else:
        out["body_bytes"] = r.remaining_bytes
    return out


def pack_retail_channel_message(
    channel_id: int,
    sequence: int,
    reliable_ack: int,
    reliables: list[tuple[int, bytes]],
    unreliable_payload: bytes,
) -> list[bytes]:
    if sequence <= 0 or sequence >= FRAGMENT_BIT:
        raise ValueError(f"invalid channel sequence {sequence}")

    inner = bytearray()
    inner.extend(struct.pack("<i", reliable_ack))
    for rel_seq, rel_body in reliables:
        inner.extend(struct.pack("<hi", len(rel_body), rel_seq))
        inner.extend(rel_body)
    inner.extend(struct.pack("<h", 0))
    inner.extend(unreliable_payload)
    if len(inner) > MAX_MESSAGE_SIZE:
        raise ProtocolError(f"message exceeds MAX_MESSAGE_SIZE ({len(inner)})")

    compressed = encode_zero_run(bytes(inner))
    payload = struct.pack("<h", len(inner)) + compressed
    chan_id_u16 = channel_id & 0xFFFF

    if len(payload) <= FRAGMENT_SIZE:
        return [struct.pack("<HI", chan_id_u16, sequence) + payload]

    packets: list[bytes] = []
    offset = 0
    total = len(payload)
    while offset < total:
        chunk = payload[offset : offset + FRAGMENT_SIZE]
        packets.append(
            struct.pack("<HIhh", chan_id_u16, sequence | FRAGMENT_BIT, offset, len(chunk)) + chunk
        )
        offset += len(chunk)
    if total % FRAGMENT_SIZE == 0:
        packets.append(struct.pack("<HIhh", chan_id_u16, sequence | FRAGMENT_BIT, total, 0))
    return packets


def decode_reliable_body(
    direction: str,
    body: bytes,
    user_info_cache: dict[int, dict[str, str]],
    sanitize: bool = True,
    strict_retail_c2s: bool = True,
) -> dict[str, Any]:
    if not body:
        raise ProtocolError("empty reliable body")
    r = BitReader(body)
    rel_id = r.read_byte()
    if direction == "s2c":
        name = RETAIL_SERVER_RELIABLE.get(rel_id, f"UNKNOWN_{rel_id}")
        rec: dict[str, Any] = {"id": rel_id, "name": name, "size": len(body)}
        if rel_id == 0:
            rec["game_init_id"] = r.read_long()
            rec.update(_parse_pure_list(body, r.byte_pos))
        elif rel_id == 2:
            client_num = r.read_byte()
            is_delta = r.read_bits(1) != 0
            checksum = r.read_long()
            base = user_info_cache.get(client_num) if is_delta else None
            info, deleted = r.read_delta_dict(base)
            user_info_cache[client_num] = dict(info)
            rec.update({
                "client_num": client_num,
                "delta": is_delta,
                "checksum": u32_hex(checksum),
                "keys": sorted(info.keys()),
                "deleted_keys": deleted,
            })
            if not sanitize:
                rec["user_info"] = info
        elif rel_id == 3:
            cvars, deleted = r.read_delta_dict()
            rec["cvars"] = cvars
            rec["deleted_keys"] = deleted
        elif rel_id == 4:
            rec["client_num"] = r.read_long()
            if r.remaining_bytes > 0:
                try:
                    rec["reason"] = r.read_string()
                except ProtocolError:
                    rec["trailing_bytes"] = r.remaining_bytes
        elif rel_id == 5:
            rec["snapshot_sequence"] = r.read_long()
        elif rel_id == 6:
            game_id = r.read_byte() if r.remaining_bytes >= 1 else None
            rec["game_reliable_id"] = game_id
            if game_id is not None:
                rec["game_reliable_name"] = RETAIL_GAME_RELIABLE.get(game_id, f"UNKNOWN_{game_id}")
            rec["game_bytes"] = len(body) - 1
        elif rel_id == 8:
            rec["tag_bytes"] = r.remaining_bytes
        return rec

    name = RETAIL_CLIENT_RELIABLE.get(rel_id, f"UNKNOWN_{rel_id}")
    rec = {"id": rel_id, "name": name, "size": len(body)}
    if rel_id == 0:
        rec["game_init_id"] = r.read_long()
        paks: list[str] = []
        while r.remaining_bytes >= 4:
            v = r.read_long()
            if v == 0:
                break
            paks.append(u32_hex(v))
        rec["paks"] = paks
        if r.remaining_bytes >= 4:
            rec["game_pak"] = u32_hex(r.read_long())
    elif rel_id == 1:
        info, deleted = r.read_delta_dict()
        rec["keys"] = sorted(info.keys())
        rec["deleted_keys"] = deleted
        if not sanitize:
            rec["user_info"] = info
    elif rel_id == 2:
        rec["text"] = r.read_string()
    elif rel_id == 4:
        if r.remaining_bytes < 1:
            raise ProtocolError("empty c2s GAME reliable payload")
        game_id = r.read_byte()
        if strict_retail_c2s and game_id > RETAIL_MAX_GAME_RELIABLE_ID:
            raise ProtocolError(f"c2s openQ4-only game reliable id {game_id} on retail 2.85 wire")
        rec["game_reliable_id"] = game_id
        rec["game_reliable_name"] = RETAIL_GAME_RELIABLE.get(game_id, f"UNKNOWN_{game_id}")
        rec["game_bytes"] = len(body) - 1
        if game_id in (2, 3):
            sender = r.read_string()
            text = r.read_string()
            parm = r.read_string()
            rec["chat_name"] = REDACTED if sanitize else sender
            rec["chat_text"] = text
            rec["chat_parm"] = parm
        elif game_id == 9:
            vote_index = r.read_byte()
            vote_value = r.read_string()
            if r.remaining_bytes != 0:
                raise ProtocolError(f"c2s CALLVOTE has {r.remaining_bytes} unexpected trailing bytes")
            rec["vote_index"] = vote_index
            rec["vote_value"] = vote_value
        elif game_id == 10:
            rec["cast_vote"] = r.read_byte()
        elif game_id == 15:
            rec["vchat_index"] = r.read_long()
            rec["vchat_team"] = r.read_bits(1) != 0
        elif game_id == 18:
            rec["event_spawn_id"] = r.read_bits(32)
            rec["event_id"] = r.read_byte()
            rec["event_time"] = r.read_long()
            params_size = r.read_bits(8)
            rec["event_params_size"] = params_size
            if params_size > 0:
                r.read_data(params_size)
        elif game_id == 22:
            rec["stat_client"] = r.read_byte()
        elif game_id == 28:
            flags = r.read_short()
            if flags <= 0 or (flags & ~0x0FFF) != 0:
                raise ProtocolError(f"c2s CALLPACKEDVOTE has non-retail flags 0x{flags & 0xFFFF:04x}")
            rec["vote_flags"] = flags
            if flags & 0x0010:
                rec["vote_kick"] = r.read_byte()
            if flags & 0x0020:
                rec["vote_map"] = r.read_string()
            if flags & 0x0040:
                rec["vote_gametype"] = r.read_byte()
            if flags & 0x0080:
                rec["vote_timelimit"] = r.read_byte()
            if flags & 0x0100:
                rec["vote_tourneylimit"] = r.read_short()
            if flags & 0x0200:
                rec["vote_capturelimit"] = r.read_short()
            if flags & 0x0400:
                rec["vote_fraglimit"] = r.read_short()
            if flags & 0x0002:
                rec["vote_buying"] = r.read_byte()
            if flags & 0x0004:
                rec["vote_teambalance"] = r.read_byte()
            if flags & 0x0800:
                rec["vote_controltime"] = r.read_short()
            if r.remaining_bytes != 0:
                raise ProtocolError(f"c2s CALLPACKEDVOTE has {r.remaining_bytes} unexpected trailing bytes")
    return rec


def encode_retail_usercmd_delta(w: BitWriter, cmd: dict[str, Any], base: Optional[dict[str, Any]] = None) -> None:
    def write_delta_short(old_val: int, new_val: int) -> None:
        if old_val == new_val:
            w.write_bits(0, 1)
        else:
            w.write_bits(1, 1)
            w.write_bits(new_val, -16)

    def write_move(val: int) -> None:
        if val == 0:
            w.write_bits(0, 2)
        elif val == 127:
            w.write_bits(1, 2)
        elif val == -127:
            w.write_bits(2, 2)
        else:
            w.write_bits(3, 2)
            w.write_bits(val, -8)

    buttons = int(cmd.get("buttons", 0)) & 0x01FF
    fmove = int(cmd.get("forwardmove", 0))
    rmove = int(cmd.get("rightmove", 0))
    umove = int(cmd.get("upmove", 0))
    angles = cmd.get("angles", [0, 0, 0])
    a0, a1, a2 = int(angles[0]), int(angles[1]), int(angles[2])

    if base is not None:
        base_buttons = int(base.get("buttons", 0)) & 0x01FF
        base_angles = base.get("angles", [0, 0, 0])
        write_delta_short(base_buttons, buttons)
        write_move(fmove)
        write_move(rmove)
        write_move(umove)
        write_delta_short(int(base_angles[0]), a0)
        write_delta_short(int(base_angles[1]), a1)
        write_delta_short(int(base_angles[2]), a2)
    else:
        write_delta_short(0x12, buttons)
        write_move(fmove)
        write_move(rmove)
        write_move(umove)
        w.write_bits(a0, -16)
        w.write_bits(a1, -16)
        write_delta_short(0, a2)


def decode_retail_usercmd_delta(r: BitReader, base: Optional[dict[str, Any]] = None) -> dict[str, Any]:
    def read_delta_short(old_val: int) -> int:
        return r.read_bits(-16) if r.read_bits(1) else old_val

    def read_move() -> int:
        code = r.read_bits(2)
        if code == 1:
            return 127
        if code == 2:
            return -127
        if code == 3:
            return r.read_bits(-8)
        return 0

    if base is not None:
        buttons = read_delta_short(int(base["buttons"]))
        fmove = read_move()
        rmove = read_move()
        umove = read_move()
        a0 = read_delta_short(int(base["angles"][0]))
        a1 = read_delta_short(int(base["angles"][1]))
        a2 = read_delta_short(int(base["angles"][2]))
    else:
        buttons = read_delta_short(0x12)
        fmove = read_move()
        rmove = read_move()
        umove = read_move()
        a0 = r.read_bits(-16)
        a1 = r.read_bits(-16)
        a2 = read_delta_short(0)
    return {
        "buttons": buttons,
        "forwardmove": fmove,
        "rightmove": rmove,
        "upmove": umove,
        "angles": [a0, a1, a2],
    }


def decode_unreliable_body(direction: str, payload: bytes) -> dict[str, Any]:
    if not payload:
        return {"present": False}
    r = BitReader(payload)
    if direction == "s2c":
        if r.remaining_bytes < 5:
            return {"present": True, "truncated": True, "bytes": len(payload)}
        game_init_id = r.read_long()
        unrel_id = r.read_byte()
        name = RETAIL_SERVER_UNRELIABLE.get(unrel_id, f"UNKNOWN_{unrel_id}")
        out: dict[str, Any] = {
            "present": True,
            "game_init_id": game_init_id,
            "id": unrel_id,
            "name": name,
        }
        if unrel_id == 1:
            out["ping_time"] = r.read_long()
        elif unrel_id == 2:
            out["game_frame"] = r.read_long()
            out["game_time"] = r.read_long()
            si, _ = r.read_delta_dict()
            out["server_info"] = si
        elif unrel_id == 3:
            out["snapshot_sequence"] = r.read_long()
            out["snapshot_frame"] = r.read_long()
            out["snapshot_time"] = r.read_long()
            out["num_duplicated_usercmds"] = r.read_byte()
            out["ahead_of_server"] = r.read_short()
            out["snapshot_payload_bytes"] = r.remaining_bytes
        else:
            out["payload_bytes"] = r.remaining_bytes
        return out

    if r.remaining_bytes < 13:
        return {"present": True, "truncated": True, "bytes": len(payload)}
    server_msg_seq = r.read_long()
    game_init_id = r.read_long()
    snapshot_seq = r.read_long()
    unrel_id = r.read_byte()
    name = RETAIL_CLIENT_UNRELIABLE.get(unrel_id, f"UNKNOWN_{unrel_id}")
    out = {
        "present": True,
        "server_message_sequence": server_msg_seq,
        "game_init_id": game_init_id,
        "snapshot_sequence": snapshot_seq,
        "id": unrel_id,
        "name": name,
    }
    if unrel_id == 1:
        out["ping_time"] = r.read_long()
    elif unrel_id == 2:
        out["client_prediction"] = r.read_short()
        out["game_frame"] = r.read_long()
        num_usercmds = r.read_byte()
        out["num_usercmds"] = num_usercmds
        out["usercmd_delta_bytes"] = r.remaining_bytes
        if num_usercmds < 1 or num_usercmds > 11:
            raise ProtocolError(f"invalid retail USERCMD count {num_usercmds}")
        decoded_cmds: list[dict[str, Any]] = []
        prev: Optional[dict[str, Any]] = None
        for _ in range(num_usercmds):
            cmd = decode_retail_usercmd_delta(r, prev)
            decoded_cmds.append(cmd)
            prev = cmd
        if r.remaining_bits >= 8:
            raise ProtocolError(f"trailing {r.remaining_bits} bits after retail USERCMD stream")
        out["usercmds"] = decoded_cmds
        out["usercmd_decode_ok"] = True
    else:
        out["payload_bytes"] = r.remaining_bytes
    return out


@dataclass
class RetailChannelDecoder:

    direction: str
    expected_id: Optional[int] = None
    incoming_sequence: int = 0
    fragment_sequence: int = 0
    fragment_buffer: bytearray = field(default_factory=bytearray)
    reliable_last: int = 0
    user_info_cache: dict[int, dict[str, str]] = field(default_factory=dict)
    dropped_packets: int = 0
    sanitize: bool = True
    strict_retail_c2s: bool = True

    def feed(self, packet: bytes, *, raw: bool = False) -> dict[str, Any]:
        if not raw and len(packet) >= 3 and packet.startswith(b"\xff\xff"):
            return decode_oob(packet, sanitize=self.sanitize)
        if len(packet) < 6:
            self.dropped_packets += 1
            return {"kind": "channel", "direction": self.direction, "status": "too_short", "size": len(packet)}
        pkt_id_signed = struct.unpack_from("<h", packet, 0)[0]
        pkt_id = pkt_id_signed & 0xFFFF
        if self.expected_id is not None and pkt_id != (self.expected_id & 0xFFFF):
            self.dropped_packets += 1
            return {
                "kind": "channel",
                "direction": self.direction,
                "status": "id_mismatch",
                "channel_id": pkt_id,
                "expected_id": self.expected_id & 0xFFFF,
                "size": len(packet),
            }
        seq_bits = struct.unpack_from("<I", packet, 2)[0]
        fragmented = bool(seq_bits & FRAGMENT_BIT)
        sequence = seq_bits & 0x7FFFFFFF
        cursor = 6
        frag_start = 0
        frag_len = 0
        if fragmented:
            if len(packet) < 10:
                self.dropped_packets += 1
                return {"kind": "channel", "direction": self.direction, "status": "truncated_fragment_header", "sequence": sequence}
            frag_start, frag_len = struct.unpack_from("<hh", packet, 6)
            cursor = 10
        if sequence <= self.incoming_sequence:
            return {
                "kind": "channel",
                "direction": self.direction,
                "status": "duplicate_or_old",
                "channel_id": pkt_id,
                "sequence": sequence,
                "incoming_sequence": self.incoming_sequence,
            }
        if fragmented:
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
                return {
                    "kind": "channel",
                    "direction": self.direction,
                    "status": "bad_fragment",
                    "channel_id": pkt_id,
                    "sequence": sequence,
                    "frag_start": frag_start,
                    "frag_len": frag_len,
                }
            self.fragment_buffer.extend(packet[cursor : cursor + frag_len])
            if frag_len == FRAGMENT_SIZE:
                return {
                    "kind": "channel",
                    "direction": self.direction,
                    "status": "fragment_buffered",
                    "channel_id": pkt_id,
                    "sequence": sequence,
                    "frag_start": frag_start,
                    "frag_len": frag_len,
                    "buffered_bytes": len(self.fragment_buffer),
                }
            payload = bytes(self.fragment_buffer)
            self.fragment_buffer = bytearray()
        else:
            payload = packet[cursor:]

        if len(payload) < 2:
            self.dropped_packets += 1
            return {"kind": "channel", "direction": self.direction, "status": "short_payload", "sequence": sequence}
        message_size = struct.unpack_from("<h", payload, 0)[0]
        if (
            message_size < 6
            or message_size > MAX_MESSAGE_SIZE
            or message_size > 4 * (len(payload) - 2) + 8
        ):
            raise ProtocolError(f"invalid channel message size {message_size} from {len(payload) - 2} coded bytes")
        message = decode_zero_run(payload[2:], message_size)
        reliable_ack = struct.unpack_from("<i", message, 0)[0]
        at = 4
        reliables = []
        reliable_last = self.reliable_last
        user_info = self.user_info_cache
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
            is_new = rel_seq == reliable_last + 1
            if is_new:
                reliable_last = rel_seq
            if raw:
                reliables.append((rel_seq, is_new, rel_body))
                continue
            cache = user_info
            if self.direction == "s2c" and rel_body[0] == 2:
                if not is_new:
                    cache = user_info.copy()
                elif user_info is self.user_info_cache:
                    cache = user_info = self.user_info_cache.copy()
            decoded_rel = decode_reliable_body(
                self.direction, rel_body, cache,
                sanitize=self.sanitize, strict_retail_c2s=self.strict_retail_c2s,
            )
            decoded_rel["sequence"] = rel_seq
            decoded_rel["delivered"] = is_new
            reliables.append(decoded_rel)

        unreliable = message[at:] if raw else decode_unreliable_body(self.direction, message[at:])
        self.incoming_sequence = sequence
        self.reliable_last = reliable_last
        self.user_info_cache = user_info
        if raw:
            return {"sequence": sequence, "reliables": reliables, "unreliable_raw": unreliable}
        return {
            "kind": "channel",
            "direction": self.direction,
            "status": "decoded",
            "channel_id": pkt_id,
            "sequence": sequence,
            "fragmented": fragmented,
            "compressed_bytes": len(payload) - 2,
            "message_bytes": message_size,
            "reliable_ack": reliable_ack,
            "reliables": reliables,
            "unreliable": unreliable,
        }


class DemoReader:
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


def parse_ndmo85(data: bytes, decode_packets: bool = True, sanitize: bool = True) -> dict[str, Any]:
    r = DemoReader(data)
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
        if record_os < 0 or record_os >= 6:
            raise ProtocolError(f"invalid recording OS {record_os}")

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
    snapshot_frame = rest[4]
    snapshot_time = rest[5]
    game_init_id = rest[6]
    game_frame = rest[7]
    game_time = rest[8]
    if (client_num != MAX_CLIENTS) if server_demo else not (0 <= client_num < MAX_CLIENTS):
        raise ProtocolError(f"invalid recording client {client_num}")
    if min(game_frame, game_time, snapshot_frame, snapshot_time) < 0 or snapshot_frame > game_frame or not (0 <= server_id <= 0xFFFF):
        raise ProtocolError("invalid client clock or server_id")

    if not server_demo:
        for _ in range(MAX_CLIENTS * USERCMD_BACKUP):
            r.usercmd()

    incoming_seq = r.i32()
    fragment_seq = r.i32()
    frag_len = r.i32()
    if frag_len < 0 or frag_len > MAX_MESSAGE_SIZE:
        raise ProtocolError(f"invalid fragment length {frag_len}")
    r.need(frag_len)
    initial_fragment = data[r.pos : r.pos + frag_len]
    r.skip(frag_len)
    r.i32()
    reliable_last = r.i32()
    q_start, q_end = r.i32(), r.i32()
    if q_start < 0 or q_end < q_start or q_end > MAX_QUEUE_SIZE or q_end != q_start:
        raise ProtocolError("invalid reliable queue state")

    users = [r.dict() for _ in range(MAX_CLIENTS)]
    server_info = r.dict()
    synced_cvars = r.dict()

    if not server_demo:
        for number in range(MAX_ENTITIES):
            valid = r.u8()
            if valid > 1:
                raise ProtocolError("invalid entity flag")
            if valid:
                if r.i32() != number:
                    raise ProtocolError("entity number mismatch")
                size = r.i32()
                if size < 1 or size > MAX_STATE_BYTES:
                    raise ProtocolError(f"invalid entity state size {size}")
                r.skip(size)
        r.skip(MAX_CLIENTS * PVS_WORDS * 4)

    player_count = r.i32()
    if player_count < 0 or player_count > MAX_CLIENTS:
        raise ProtocolError("invalid player count")
    players: list[int] = []
    prev_slot = -1
    for _ in range(player_count):
        slot = r.i32()
        r.i32()
        if slot <= prev_slot or slot >= MAX_CLIENTS:
            raise ProtocolError("invalid player slot list")
        players.append(slot)
        prev_slot = slot
    if not server_demo and client_num not in players:
        raise ProtocolError("recording player missing from player list")

    if not server_demo:
        pending_snaps = r.i32()
        if pending_snaps < 0 or pending_snaps > MAX_SNAPSHOTS:
            raise ProtocolError("invalid pending snapshots")
        for _ in range(pending_snaps):
            r.i32()
            states = r.i32()
            if states < 0 or states > MAX_ENTITIES:
                raise ProtocolError("invalid pending snapshot state count")
            for _ in range(states):
                num = r.i32()
                size = r.i32()
                if not (0 <= num < MAX_ENTITIES) or size < 1 or size > MAX_STATE_BYTES:
                    raise ProtocolError("invalid pending snapshot entity state")
                r.skip(size)
            r.skip(PVS_WORDS * 4)

    for _ in range(2):
        size = r.i32()
        if size < 1 or size > MAX_GAME_MESSAGE_SIZE:
            raise ProtocolError("invalid game state message size")
        r.skip(size)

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

    usercmds = 0
    prev_frame: Optional[int] = None
    while True:
        cmd = r.usercmd()
        if cmd is None:
            break
        if server_demo:
            raise ProtocolError("invalid demo usercmd stream")
        if prev_frame is not None and cmd[0] <= prev_frame:
            if cmd[0] >= 0 and prev_frame - cmd[0] <= 256:
                continue
            raise ProtocolError("invalid demo usercmd stream")
        prev_frame = cmd[0]
        usercmds += 1
    if r.pos != len(data):
        raise ProtocolError("trailing bytes after usercmd stream")

    summary: dict[str, Any] = {
        "version": version,
        "protocol": f"{protocol[0]}.{protocol[1]}",
        "protocol_raw": proto_raw,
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
        "pak_count": pak_count,
        "paks": paks,
        "game_paks": game_paks,
        "server_info": server_info,
        "synced_cvar_count": len(synced_cvars),
        "player_count": player_count,
        "packets": len(packets),
        "usercmds": usercmds,
        "duration_ms": packets[-1][0] - packets[0][0],
    }

    if decode_packets:
        decoder = RetailChannelDecoder(
            direction="s2c",
            expected_id=server_id,
            incoming_sequence=incoming_seq,
            fragment_sequence=fragment_seq,
            fragment_buffer=bytearray(initial_fragment),
            reliable_last=reliable_last,
            user_info_cache={i: dict(u) for i, u in enumerate(users) if u},
            sanitize=sanitize,
        )
        snapshots = 0
        reliables_delivered = 0
        reliable_counts: dict[str, int] = {}
        unreliable_counts: dict[str, int] = {}
        last_snap = 0 if server_demo else snapshot_seq
        for _, offset, size in packets:
            rec = decoder.feed(data[offset : offset + size])
            if rec.get("status") != "decoded":
                continue
            for rel in rec["reliables"]:
                if rel["delivered"]:
                    reliable_counts[rel["name"]] = reliable_counts.get(rel["name"], 0) + 1
                    if rel["id"] == 6 or (rel["id"] == 5 and not server_demo):
                        reliables_delivered += 1
            unrel = rec["unreliable"]
            if unrel.get("present") and "name" in unrel:
                unreliable_counts[unrel["name"]] = unreliable_counts.get(unrel["name"], 0) + 1
                if (
                    unrel["id"] == 3
                    and unrel["game_init_id"] == game_init_id
                    and unrel["snapshot_sequence"] > last_snap
                ):
                    last_snap = unrel["snapshot_sequence"]
                    snapshots += 1
        summary["decoded"] = {
            "snapshots": snapshots,
            "reliables": reliables_delivered,
            "dropped_packets": decoder.dropped_packets,
            "reliable_counts": reliable_counts,
            "unreliable_counts": unreliable_counts,
        }
    return summary


class Q4ProtoSessionDecoder:

    def __init__(self, sanitize: bool = True, strict_retail_c2s: bool = True) -> None:
        self.sanitize = sanitize
        self.strict_retail_c2s = strict_retail_c2s
        self.c2s = RetailChannelDecoder(direction="c2s", sanitize=sanitize, strict_retail_c2s=strict_retail_c2s)
        self.s2c = RetailChannelDecoder(direction="s2c", sanitize=sanitize)
        self.server_id: Optional[int] = None
        self.client_id: Optional[int] = None

    def decode(self, direction: str, packet: bytes, timestamp: Optional[float] = None) -> dict[str, Any]:
        ts = time.time() if timestamp is None else timestamp
        if len(packet) >= 2 and struct.unpack_from("<h", packet, 0)[0] == CONNECTIONLESS_ID:
            rec = decode_oob(packet, sanitize=self.sanitize)
            rec["direction"] = direction
            rec["ts"] = round(ts, 6)
            cmd = rec["command"].lower()
            if direction == "s2c" and cmd == "challengeresponse":
                self.server_id = rec["server_id"] & 0xFFFF
                self.s2c.expected_id = self.server_id
            elif direction == "c2s" and cmd == "connect":
                self.client_id = rec["client_id"] & 0xFFFF
                self.c2s.expected_id = self.client_id
            elif direction == "s2c" and cmd == "connectresponse":
                self.c2s = RetailChannelDecoder(
                    direction="c2s",
                    expected_id=self.client_id,
                    sanitize=self.sanitize,
                    strict_retail_c2s=self.strict_retail_c2s,
                )
                self.s2c = RetailChannelDecoder(direction="s2c", expected_id=self.server_id, sanitize=self.sanitize)
            return rec

        decoder = self.c2s if direction == "c2s" else self.s2c
        rec = decoder.feed(packet)
        rec["ts"] = round(ts, 6)
        return rec


class Q4ProtoUDPProxy:

    def __init__(
        self,
        listen_host: str,
        listen_port: int,
        target_host: str,
        target_port: int,
        capture_path: Optional[Path] = None,
        sanitize: bool = True,
        on_record: Optional[Callable[[dict[str, Any]], None]] = None,
        *,
        keep_records: bool = True,
        strict_retail_c2s: bool = True,
    ) -> None:
        self.keep_records = keep_records
        self.target = (socket.gethostbyname(target_host), target_port)
        self.capture_path = capture_path
        self.sanitize = sanitize
        self.on_record = on_record
        self.decoder = Q4ProtoSessionDecoder(sanitize=sanitize, strict_retail_c2s=strict_retail_c2s)
        self.client_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.client_sock.bind((listen_host, listen_port))
        self.listen_addr = self.client_sock.getsockname()
        self.server_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.server_sock.bind(("0.0.0.0", 0))
        self.peer_client: Optional[tuple[str, int]] = None
        self.records: list[dict[str, Any]] = []
        self._stop = False
        self._capture_fp = None
        if capture_path is not None:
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

    def _accept_client(self, addr: tuple[str, int], packet: bytes) -> bool:
        return True

    def _decode_record(self, direction: str, packet: bytes) -> dict[str, Any]:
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
        return rec

    def _emit(self, direction: str, packet: bytes) -> None:
        rec = self._decode_record(direction, packet)
        if self.keep_records:
            self.records.append(rec)
        if self._capture_fp is not None:
            self._capture_fp.write(json.dumps(rec, sort_keys=True) + "\n")
            self._capture_fp.flush()
        if self.on_record is not None:
            self.on_record(rec)

    def serve(self, max_packets: Optional[int] = None, idle_timeout: Optional[float] = None) -> int:
        processed = 0
        last_activity = time.monotonic()
        while True:
            stopping = self._stop
            if max_packets is not None and processed >= max_packets:
                break
            timeout = 0.0 if stopping else 0.2
            if idle_timeout is not None:
                rem = idle_timeout - (time.monotonic() - last_activity)
                if rem <= 0:
                    break
                timeout = min(timeout, rem)
            ready, _, _ = select.select([self.client_sock, self.server_sock], [], [], timeout)
            if stopping and not ready:
                break
            for sock in ready:
                data, addr = sock.recvfrom(65536)
                if sock is self.client_sock:
                    if not self._accept_client(addr, data):
                        continue
                    self.peer_client = addr
                    self._emit("c2s", data)
                    self.server_sock.sendto(data, self.target)
                else:
                    if addr != self.target:
                        continue
                    self._emit("s2c", data)
                    if self.peer_client is not None:
                        self.client_sock.sendto(data, self.peer_client)
                processed += 1
                last_activity = time.monotonic()
                if max_packets is not None and processed >= max_packets:
                    return processed
        return processed


def summarize_q4pcap(path: Path) -> dict[str, Any]:
    total = 0
    by_direction: dict[str, int] = {}
    oob_commands: dict[str, int] = {}
    channel_decoded = 0
    reliables: dict[str, int] = {}
    unreliables: dict[str, int] = {}
    errors = 0
    with path.open("r", encoding="utf-8") as fp:
        for line in fp:
            text = line.strip()
            if not text:
                continue
            rec = json.loads(text)
            total += 1
            d = rec.get("direction", "unknown")
            by_direction[d] = by_direction.get(d, 0) + 1
            kind = rec.get("kind")
            if kind == "oob":
                cmd = rec.get("command", "unknown")
                oob_commands[cmd] = oob_commands.get(cmd, 0) + 1
            elif kind == "channel" and rec.get("status") == "decoded":
                channel_decoded += 1
                for rel in rec.get("reliables", []):
                    key = f"{d}:{rel.get('name')}"
                    reliables[key] = reliables.get(key, 0) + 1
                unrel = rec.get("unreliable", {})
                if unrel.get("present") and "name" in unrel:
                    key = f"{d}:{unrel['name']}"
                    unreliables[key] = unreliables.get(key, 0) + 1
            elif kind == "error":
                errors += 1
    return {
        "file": str(path),
        "total_packets": total,
        "by_direction": by_direction,
        "oob_commands": oob_commands,
        "channel_decoded": channel_decoded,
        "reliables": reliables,
        "unreliables": unreliables,
        "errors": errors,
    }


def _cmd_proxy(args: argparse.Namespace) -> int:
    capture = Path(args.capture) if args.capture else None

    def printer(rec: dict[str, Any]) -> None:
        if not args.quiet:
            print(json.dumps(rec, sort_keys=True), flush=True)

    proxy = Q4ProtoUDPProxy(
        listen_host=args.listen_host,
        listen_port=args.listen_port,
        target_host=args.target_host,
        target_port=args.target_port,
        capture_path=capture,
        sanitize=not args.unsafe_no_sanitize,
        on_record=printer,
        keep_records=False,
    )

    def handle_sig(_signum: int, _frame: Any) -> None:
        proxy.stop()

    signal.signal(signal.SIGINT, handle_sig)
    signal.signal(signal.SIGTERM, handle_sig)
    if not args.quiet:
        print(
            json.dumps({
                "event": "proxy_listening",
                "listen": f"{proxy.listen_addr[0]}:{proxy.listen_addr[1]}",
                "target": f"{args.target_host}:{args.target_port}",
                "capture": str(capture) if capture else None,
                "sanitize": not args.unsafe_no_sanitize,
            }),
            flush=True,
        )
    try:
        proxy.serve(max_packets=args.max_packets, idle_timeout=args.idle_timeout)
    finally:
        proxy.close()
    return 0


def _cmd_inspect_demo(args: argparse.Namespace) -> int:
    data = Path(args.path).read_bytes()
    summary = parse_ndmo85(data, decode_packets=not args.header_only, sanitize=True)
    print(json.dumps(summary, indent=2))
    return 0


def _cmd_inspect_capture(args: argparse.Namespace) -> int:
    summary = summarize_q4pcap(Path(args.path))
    print(json.dumps(summary, indent=2))
    return 0


def _cmd_pk4_checksum(args: argparse.Namespace) -> int:
    results = []
    for raw_path in args.paths:
        p = Path(raw_path)
        cksum = pk4_checksum(p)
        results.append({"path": str(p), "checksum": cksum, "checksum_hex": u32_hex(cksum)})
    print(json.dumps(results, indent=2))
    return 0


def main(argv: Optional[list[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="Quake 4 protocol 2.85 UDP proxy and offline inspector")
    sub = parser.add_subparsers(dest="subcommand", required=True)

    p_proxy = sub.add_parser("proxy", help="Run bidirectional UDP decoding proxy")
    p_proxy.add_argument("--listen-host", default="127.0.0.1")
    p_proxy.add_argument("--listen-port", type=int, default=28014)
    p_proxy.add_argument("--target-host", default="127.0.0.1")
    p_proxy.add_argument("--target-port", type=int, default=28004)
    p_proxy.add_argument("--capture", help="Path to write sanitized .q4pcap JSONL log")
    p_proxy.add_argument("--max-packets", type=int, default=None)
    p_proxy.add_argument("--idle-timeout", type=float, default=None)
    p_proxy.add_argument("--quiet", action="store_true")
    p_proxy.add_argument("--unsafe-no-sanitize", action="store_true")
    p_proxy.set_defaults(func=_cmd_proxy)

    p_demo = sub.add_parser("inspect-demo", help="Parse and decode a .ndmo85 network demo")
    p_demo.add_argument("path")
    p_demo.add_argument("--header-only", action="store_true")
    p_demo.set_defaults(func=_cmd_inspect_demo)

    p_cap = sub.add_parser("inspect-capture", help="Summarize a .q4pcap JSONL capture")
    p_cap.add_argument("path")
    p_cap.set_defaults(func=_cmd_inspect_capture)

    p_pk4 = sub.add_parser("pk4-checksum", help="Compute id Tech 4 MD4 pak checksum for .pk4 files")
    p_pk4.add_argument("paths", nargs="+")
    p_pk4.set_defaults(func=_cmd_pk4_checksum)

    args = parser.parse_args(argv)
    return args.func(args)


if __name__ == "__main__":
    raise SystemExit(main())
