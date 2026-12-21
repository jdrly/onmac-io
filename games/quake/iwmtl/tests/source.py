import os
from pathlib import Path
from hashlib import sha256
import shutil
import subprocess
import sys
import tempfile


root = Path(__file__).resolve().parents[2]
cache = Path(sys.argv[1])
pin = "1eabd0df21130e55d94496c7af177e2dcbed75df"
mirror = f"ironwail-{pin}.git"


def fetch(error=None):
    result = subprocess.run(["zsh", box / "scripts/iw-metal.zsh", "fetch"], env=env,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if error:
        if not result.returncode or error not in result.stdout:
            sys.exit(f"expected {error}, got {result.stdout}")
    elif result.returncode or f"v0.8.2 {pin} + 0001-zone.patch 0002-renderer.patch 0003-profile.patch" not in result.stdout:
        sys.exit(f"checkout failed: {result.stdout}")


with tempfile.TemporaryDirectory() as temp:
    box = Path(temp)
    env = dict(os.environ, IW_CACHE=str(box), IW_WORK=str(box / "work"))
    (box / "scripts").mkdir()
    shutil.copy(root / "scripts/iw-metal.zsh", box / "scripts")
    patches = box / "patches/ironwail"
    shutil.copytree(root / "patches/ironwail", patches)
    (box / "downloads").mkdir()
    archive = "SDL2-2.32.10.tar.gz"
    (box / "downloads" / archive).symlink_to(cache / "downloads" / archive)
    subprocess.run(["git", "clone", "-q", "--bare", cache / mirror, box / mirror], check=True)
    fetch()
    quake = box / "work/src/Quake"
    host = quake / "host.c"
    stamp = host.stat().st_mtime_ns
    fetch()
    if host.stat().st_mtime_ns != stamp:
        sys.exit("cached checkout rewrote sources")
    manifest = (root / "iwmtl/sources.txt").read_bytes()
    if sha256(manifest).hexdigest() != "7c35be0a0d3427438c6401ccd4c498d7a0d7b38aee0e3cdaf81a1fc98262ffcc":
        sys.exit("engine source manifest drift")
    sources = manifest.decode().splitlines()
    for name in sources:
        if not (quake / name).is_file():
            sys.exit(f"missing engine source {name}")
    extra = quake / "unexpected.c"
    extra.touch()
    fetch("unexpected source")
    extra.unlink()
    host.write_bytes(b"drift")
    fetch("source drift")
    host.unlink()
    fetch("source drift")
    patch = patches / "0002-renderer.patch"
    moved = patch.rename(patches / "0000-renderer.patch")
    fetch("unexpected patch order")
    moved.rename(patch)
    patch.write_bytes(patch.read_bytes().replace(b"IW_DrawQuads", b"glDrawArrays"))
    fetch("patch checksum mismatch")
    shutil.copy(root / "patches/ironwail" / patch.name, patch)
    subprocess.run(["git", "-C", box / mirror, "tag", "-d", "v0.8.2"], check=True)
    fetch("pin mismatch")
    upstream = (box / mirror).rename(box / "upstream.git")
    wrong = subprocess.check_output(["git", "-C", upstream, "-c", "user.name=test", "-c", "user.email=test@example.org",
                                     "commit-tree", f"{pin}^{{tree}}", "-m", "wrong"], text=True).strip()
    subprocess.run(["git", "-C", upstream, "tag", "v0.8.2", wrong], check=True)
    env.update(GIT_CONFIG_COUNT="1", GIT_CONFIG_KEY_0=f"url.{upstream}.insteadOf",
               GIT_CONFIG_VALUE_0="https://github.com/andrei-drexler/ironwail.git")
    fetch("pin mismatch")
    if (box / mirror).exists():
        sys.exit("cached a mirror with the wrong pin")
    print(f"clean and cached checkout, drift checks and {len(sources)} engine sources passed")
