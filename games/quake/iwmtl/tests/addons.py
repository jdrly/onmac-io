from hashlib import sha256
from http.server import BaseHTTPRequestHandler
import json
import os
from pathlib import Path
import ssl
from struct import pack
import subprocess
import sys
import tempfile
from threading import Event, Thread

from fixture import assets, pak
from loopback import LoopbackServer
from music import wav


build = Path(sys.argv[1]).resolve()
good = pak({"addon.cfg": b"echo add-on content\n", "filler": bytes(100000)})
picture = pack("<ii", 8, 8) + bytes(64)
menu = {f"gfx/{name}.lmp": picture for name in (
    "qplaque", "ttl_main", "mainmenu", *(f"menudot{index}" for index in range(1, 7)),
    *(f"box_{part}" for part in ("tl", "ml", "bl", "tm", "mm", "mm2", "bm", "tr", "mr", "br")))}
menu |= {f"sound/misc/menu{index}.wav": wav(700, count=64) for index in range(1, 4)}
unsafe = ["../escape", "..", ".", "", ".hidden", "/abs", "a/b", "a\\b", "c:d", "semi;quit", 'quote"quit', "new\nline",
          "-flag", "x" * 64]
names = ["good", "moved", "cut", "short", "junk", "empty", "gone", "local", "link", "stall"]
requests = []
quitting = Event()


class Server(BaseHTTPRequestHandler):
    def do_GET(self):
        requests.append(self.path)
        name = self.path.strip("/").removesuffix(".pak")
        if name == "content.json":
            entries = [{"gamedir": entry, "download": f"{entry}.pak", "name": entry, "size": len(good)}
                       for entry in names + ["ID1"]]
            entries += [{"gamedir": entry, "download": "good.pak", "name": "unsafe"} for entry in unsafe]
            return self.reply(json.dumps({"addons": entries}).encode())
        if name in ("moved", "local"):
            self.send_response(302)
            self.send_header("Location", "/good.pak" if name == "moved" else (tree / "good.pak").as_uri())
            return self.end_headers()
        if name == "gone":
            return self.send_error(404)
        if name == "short":
            return self.reply(good[:-64], None)
        if name in ("cut", "stall"):
            self.reply(good[:len(good) // 2], len(good))
            return name == "cut" or quitting.wait(20)
        return self.reply({"junk": b"<html>" * 100, "empty": pak({})}.get(name, good))

    def reply(self, content, length=0):
        self.send_response(200)
        if length is not None:
            self.send_header("Content-Length", str(length or len(content)))
        self.end_headers()
        self.wfile.write(content)

    def log_message(self, *args):
        pass


def serve(context=None):
    server = LoopbackServer(("127.0.0.1", 0), Server)
    server.handle_error = lambda *args: None
    if context:
        server.socket = context.wrap_socket(server.socket, server_side=True)
    Thread(target=server.serve_forever, daemon=True).start()
    return f"{'https' if context else 'http'}://127.0.0.1:{server.server_port}"


def snapshot():
    return {str(path.relative_to(tree)): path.is_file() and sha256(path.read_bytes()).hexdigest()
            for path in tree.rglob("*")}


def expect(condition, message, output=""):
    if not condition:
        sys.exit(f"{output[-6000:]}\n{message}")


def run(profile, url, *steps, mods=True):
    requests.clear()
    (tree / profile).mkdir(exist_ok=True)
    roots = ["-basedir", tree / "data", *(["-basedir", tree / "mods"] if mods else []), "-profile", tree / profile]
    env = {name: value for name, value in os.environ.items() if not name.lower().endswith("_proxy")}
    result = subprocess.run([build / "addons-test", *roots, "-noudp", "-addons", url], cwd=tree,
                            env=env | {"SDL_VIDEODRIVER": "dummy", "SDL_AUDIODRIVER": "dummy", "HOME": str(tree)},
                            input="\n".join(steps).encode(), stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            timeout=60)
    output = result.stdout.decode(errors="replace")
    expect(result.returncode == 0 and "clean exit" in output, f"add-on client exited with {result.returncode}", output)
    return output


with tempfile.TemporaryDirectory(dir=build) as temp:
    tree = Path(temp).resolve() / "Quake Native"
    for name in ("data/id1", "mods", "outside"):
        (tree / name).mkdir(parents=True)
    (tree / "data/id1/pak0.pak").write_bytes(pak(assets() | menu | {"quake.rc": b"\n"}))
    (tree / "good.pak").write_bytes(good)
    (tree / "mods/link").symlink_to(tree / "outside")
    before = snapshot()
    plain = serve()

    output = run("profile", plain, *(f"install {name}" for name in names[1:-1]), "browse good", "list",
                 ">exec addon.cfg", "start stall")
    quitting.set()
    after = snapshot()
    changed = {name for name in before.keys() | after.keys() if before.get(name) != after.get(name)}
    content = {name for name in changed if name != "profile" and not name.startswith("profile/")}
    installed = {f"mods/{name}{part}" for name in ("good", "moved") for part in ("", "/pak0.pak")}
    expect(content == installed, f"unexpected content writes: {sorted(content ^ installed)}", output)
    expect(all((tree / f"mods/{name}/pak0.pak").read_bytes() == good for name in ("good", "moved")), "damaged add-on")
    offered = dict(line.split()[1:] for line in output.splitlines() if line.startswith("addon "))
    expect(offered == {"id1": "2", "good": "2", "moved": "2"} | dict.fromkeys(names[2:], "0"),
           f"unexpected add-on list: {offered}", output)
    expect(output.count("Ignored add-on with an unsafe game directory") == len(unsafe), "accepted an unsafe name", output)
    expect("add-on content" in output, "the installed add-on did not mount", output)
    expect("status stall 1" in output, "the stalled download was not running at exit", output)
    for message, count in (("not a complete pack file", 3), ("HTTP status 404", 1),
                           ("create temporary file for add-on", 1), ("Couldn't download add-on (", 6),
                           ("Unsupported protocol", 1), ("Transferred a partial file", 1)):
        expect(output.count(message) == count, f"expected {count} of {message!r}", output)

    output = run("profile", plain, "list")
    expect(not requests and "addon good 2" in output, "the cached list was not used", output)
    output = run("single", plain, "list", mods=False)
    expect(not requests and "Add-on server disabled" in output, "downloaded without a mods root", output)

    pem = tree / "server.pem"
    subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2", "-subj", "/CN=127.0.0.1",
                    "-keyout", pem, "-out", tree / "cert.pem"], check=True, stderr=subprocess.DEVNULL)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(tree / "cert.pem", pem)
    output = run("secure", serve(context), *["list"] * 6)
    expect(not requests and "Failed to download add-on list (SSL" in output, "accepted an untrusted certificate", output)
    print("loopback add-ons installed under the mods root; unsafe names, broken downloads and untrusted TLS rejected")
