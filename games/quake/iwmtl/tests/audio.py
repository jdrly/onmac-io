import os
from pathlib import Path
from random import Random
import subprocess
import sys
import tempfile

from fixture import assets, pak
from music import mod, mp3, umx, wav


build = Path(sys.argv[1]).resolve()
line, clock = 30, 3546895 / 428 / 16
with tempfile.TemporaryDirectory(dir=build) as temp:
    base = Path(temp)
    music, override = base / "id1/music", base / "mod/music"
    music.mkdir(parents=True)
    override.mkdir(parents=True)

    def encode(kind, hz):
        subprocess.run([build / "encode-test", kind, str(hz), base / "tone"], check=True)
        return (base / "tone").read_bytes()

    tracks = {
        "wav": (700, wav(700)),
        "ogg": (900, encode("ogg", 900)),
        "mp3": ((line + 0.5) * 44100 / 1152, mp3(line)),
        "flac": (1500, encode("flac", 1500)),
        "opus": (1800, encode("opus", 1800)),
        "mod": (clock, mod()),
        "umx": (clock, umx(b"MOD", mod())),
    }
    steps = [">bgmvolume 1"]
    for kind, (hz, content) in tracks.items():
        (music / f"tone.{kind}").write_bytes(content)
        steps += [f">music tone.{kind}", f"hear {hz}", "wait 800", f"hear {hz}", ">music_stop", "idle"]
    steps += [">music_loop off"]
    for kind in ("wav", "ogg", "mp3", "flac", "opus"):
        steps += [f">music tone.{kind}", f"hear {tracks[kind][0]}", "idle"]
    steps += [">music_loop on"]

    (music / "track02.ogg").write_bytes(tracks["ogg"][1])
    (music / "track03.wav").write_bytes(wav(1100))
    (override / "track02.mp3").write_bytes(tracks["mp3"][1])
    steps += ["track 2", "hear 900", ">game mod", "idle", "track 2", f"hear {tracks['mp3'][0]}",
              "track 3", "hear 1100", ">game id1", "idle", "track 2", "hear 900"]

    (base / "id1/sound").mkdir()
    (base / "id1/sound/effect.wav").write_bytes(wav(2500, count=22050))
    steps += [">play effect", "hear 900 2500", "hear 900", ">play effect", ">music_stop", "hear 2500", "idle"]

    bad = {
        "low.wav": wav(700, rate=-22050),
        "high.wav": wav(700, rate=2000000000),
        "blocksize.flac": tracks["flac"][1][:8] + bytes([0, 16, 0, 16]) + tracks["flac"][1][12:],
    }
    channels = bytearray(tracks["flac"][1])
    channels[20] |= 2
    bad["channels.flac"] = bytes(channels)
    for kind in tracks:
        bad[f"noise.{kind}"] = Random(kind).randbytes(4096)
        bad[f"empty.{kind}"] = b""
        bad[f"header.{kind}"] = tracks[kind][1][:24]
    steps += [">music missing", "idle", "track 99", "idle"]
    for name, content in bad.items():
        (music / name).write_bytes(content)
        steps += [f">music {name}", "idle"]
    for kind, (hz, content) in tracks.items():
        broken = bytearray(content)
        for position in range(len(content) // 3, len(content), 97):
            broken[position] ^= 0x55
        for name, damaged in (("cut", content[:len(content) // 2]), ("broken", broken)):
            (music / f"{name}.{kind}").write_bytes(damaged)
            steps += [f">music {name}.{kind}", "wait 300", ">music tone.wav", "hear 700"]
    steps += [">music_stop", "idle"]

    (base / "id1/pak0.pak").write_bytes(pak(assets() | {"quake.rc": b"\n"}))
    env = dict(os.environ, HOME=temp, SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy")
    result = subprocess.run([build / "audio-test", "-basedir", temp, "-nolan", "-nosteam", "-noaddons"], cwd=temp,
                            env=env, input="\n".join(steps).encode(), stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, timeout=120)
    if result.returncode or b"every audio step passed" not in result.stdout:
        sys.exit(result.stdout[-4000:].decode(errors="replace") + f"\naudio failed ({result.returncode})")
    print(f"{len(tracks)} formats looped, ended, mixed and followed game switches; {len(bad)} malformed tracks rejected")
