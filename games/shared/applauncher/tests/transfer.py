from os import environ
from hashlib import sha256
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from socketserver import TCPServer
from subprocess import Popen, run
from tempfile import TemporaryDirectory
from threading import Event, Thread
from time import monotonic, sleep

data = bytes(range(256)) * 4096
digest = sha256(data).hexdigest()
script = str(Path(__file__).resolve().parents[1] / "transfer.zsh")
release = Event()
offsets = []


class Download(BaseHTTPRequestHandler):
    def do_GET(self):
        offset = int(self.headers.get("Range", "bytes=0-")[6:-1])
        offsets.append(offset)
        if self.path == "/unsupported":
            offset = 0
        self.send_response(206 if offset else 200)
        if offset:
            self.send_header("Content-Range", f"bytes {offset}-{len(data)-1}/{len(data)}")
        self.send_header("Content-Length", str(len(data) - offset))
        self.end_headers()
        if offset == 0:
            self.wfile.write(data[:len(data)//2])
            release.wait(10)
        else:
            self.wfile.write(data[offset:])


class FastHTTPServer(HTTPServer):
    def server_bind(self):
        TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address


with TemporaryDirectory() as tmp, FastHTTPServer(("127.0.0.1", 0), Download) as server:
    Thread(target=server.serve_forever, daemon=True).start()
    url = f"http://127.0.0.1:{server.server_port}"
    part = Path(tmp, digest + ".part")
    result = Path(tmp, digest)

    def transfer(action, *args):
        return run(["zsh", "-f", script, action, digest, *args], cwd=tmp, timeout=10).returncode

    environ.pop("APPLAUNCHER_ALLOW_LOOPBACK_HTTP", None)
    assert transfer("fetch", url + "/data") != 0 and not offsets
    environ["APPLAUNCHER_ALLOW_LOOPBACK_HTTP"] = "1"
    with Popen(["zsh", "-f", script, "fetch", digest, url + "/data"], cwd=tmp) as fetch:
        try:
            deadline = monotonic() + 10
            while not part.exists() or part.stat().st_size == 0:
                assert monotonic() < deadline and fetch.poll() is None
                sleep(0.01)
        finally:
            fetch.terminate()
            fetch.wait(timeout=5)
            release.set()
    offset = part.stat().st_size
    assert 0 < offset < len(data)
    assert transfer("verify") == 66 and not result.exists()
    assert transfer("fetch", url + "/unsupported") != 0
    assert part.stat().st_size == offset
    assert transfer("fetch", url + "/data") == 0 and offsets[-1] == offset
    assert transfer("verify") == 0 and result.read_bytes() == data
    result.unlink()
    part.write_bytes(b"corrupt")
    assert transfer("verify") == 66 and not result.exists()
    assert transfer("discard") == 0 and not part.exists()
    part.symlink_to("config.cfg")
    assert transfer("fetch", url + "/data") == 65 and not part.exists()
    server.shutdown()
    print("Interrupted download, Range resume, verification and cancellation passed")
