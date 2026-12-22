"""Proxy media in a separate Python process to prevent Kodi lock deadlocks.

Kodi requests http://127.0.0.1:<port>/<path>. Add source headers at the proxy
so tokens stay out of Kodi URLs, logs and the video database. Reject foreign
Host headers to block DNS rebinding. Each playback's paths start with /@N, and
so do the links in its playlists, so requests for a replaced stream can be
told from the new one's.

Kodi playback threads wait for proxy reads. A controller call can hold
Kodi's Python lock while waiting for those threads, so the proxy runs
under /usr/bin/python3 with only standard-library dependencies.

The app sends JSON lines on stdin:
{"base": "http://<server>:32400", "headers": {…}} sets the source, and
{"current": N} ends every stream numbered below N. Keeping headers off the
command line prevents exposure through `ps`. Stdout replies are `ready <port>`
after startup, then `ok` or `error <why>` for each line.
"""
import json
import os
import re
import select
import subprocess
import sys
import threading
from urllib.parse import urlsplit

HERE = os.path.abspath(__file__)
ANSWER_TIMEOUT = 5
CHUNK = 256 * 1024
# Retry delays in seconds for prematurely ended bodies. Keep recovery within
# Kodi's read timeout, approximately 20 s without data.
RESUME_DELAYS = (0, 1, 2, 4)
# What a request for a replaced stream gets. Kodi opens a new file only once it
# has finished reading from the old one, and skips an HLS segment that fails to
# the next, through to the end of the playlist. Bytes that are neither an MP4
# box nor MPEG-TS make it stop at the first one; TS takes 64 KB to give up.
UNREADABLE = b"\0\0\0\2" + bytes(128 * 1024)


class ProxyProcess:
    """Manage the proxy process.

    set_source raises ValueError for rejected sources and RuntimeError for
    proxy startup, communication or response failures.
    """

    def __init__(self, log, port=0, dev_log=False):
        self.bind_port = port
        self.port = None
        self.url = None
        self.log = log
        self.dev_log = dev_log
        self.process = None
        self.stream = 0

    @staticmethod
    def _close_pipes(process):
        for pipe in (process.stdin, process.stdout, process.stderr):
            if pipe:
                try:
                    pipe.close()
                except OSError:
                    pass

    def _discard(self, process):
        try:
            process.kill()
            process.wait()
        except OSError:
            pass
        self._close_pipes(process)

    def start(self):
        env = {"PATH": "/usr/bin:/bin"}
        if self.dev_log:
            env["ORIEL_DEV_LOG"] = "1"
        process = subprocess.Popen(
            ["/usr/bin/python3", HERE, str(self.bind_port)], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            stderr=subprocess.PIPE, env=env, start_new_session=True)
        # Capture startup tracebacks, including address-in-use failures, in the app log.
        threading.Thread(target=self._stderr, args=(process,), name="proxy-err", daemon=True).start()
        answer = self._answer(process)
        parts = answer.split() if answer else []
        if len(parts) != 2 or parts[0] != "ready" or not parts[1].isdigit():
            self._discard(process)
            raise RuntimeError("the media proxy did not start")
        self.port = int(parts[1])
        self.url = f"http://127.0.0.1:{self.port}"
        self.process = process
        self.log("proxy started, pid", process.pid, "port", self.port)

    @staticmethod
    def _answer(process):
        """Read a proxy response line, or return None on timeout or EOF."""
        if not select.select([process.stdout], [], [], ANSWER_TIMEOUT)[0]:
            return None
        return process.stdout.readline().decode("utf-8", "replace").rstrip("\n") or None

    def _stderr(self, process):
        try:
            for line in process.stderr:
                self.log("proxy:", line.decode("utf-8", "replace").rstrip())
        except (OSError, ValueError):
            pass

    def set_source(self, base, headers):
        if not self.process or self.process.poll() is not None:
            if self.process:
                self._discard(self.process)
                self.process = None
            self.start()
        self._send({"base": base, "headers": headers})

    def stream_url(self, path):
        """Return the URL of a new playback of path."""
        self.stream += 1
        return f"{self.url}/@{self.stream}{path}"

    def end_replaced(self):
        """End every stream before the latest stream_url, so Kodi stops reading them."""
        if self.process:
            self._send({"current": self.stream})

    def _send(self, message):
        try:
            self.process.stdin.write((json.dumps(message) + "\n").encode())
            self.process.stdin.flush()
        except OSError as e:
            self._discard(self.process)
            self.process = None
            raise RuntimeError(f"cannot reach the media proxy: {e}") from e
        answer = self._answer(self.process)
        if answer is None:
            # Kill the process so a late response cannot be mistaken for the next update's reply.
            self._discard(self.process)
            self.process = None
            raise RuntimeError("the media proxy did not answer")
        if answer != "ok":
            raise ValueError(answer.removeprefix("error "))

    def stop(self):
        process = self.process
        self.process = None
        self.port = None
        self.url = None
        if not process:
            return
        try:
            process.stdin.close()  # EOF requests proxy shutdown.
            process.wait(2)
        except (OSError, subprocess.TimeoutExpired):
            self._discard(process)
            return
        self._close_pipes(process)


def merge_headers(*maps):
    """Merge HTTP header dicts case-insensitively, with later dicts taking precedence."""
    merged = {}
    keys = {}
    for mapping in maps:
        for k, v in (mapping or {}).items():
            lower = k.lower()
            prev = keys.get(lower)
            if prev is not None and prev != k:
                merged.pop(prev, None)
            keys[lower] = k
            merged[k] = v
    return merged


def parse_source(s):
    if not isinstance(s, dict) or not isinstance(s.get("base"), str):
        raise ValueError("the media source must be an http or https URL")
    u = urlsplit(s["base"])
    if u.scheme not in ("http", "https") or not u.hostname:
        raise ValueError("the media source must be an http or https URL")
    headers = s.get("headers") or {}
    if not isinstance(headers, dict) or not all(isinstance(k, str) and isinstance(v, str) for k, v in headers.items()):
        raise ValueError("headers must be an object of strings")
    return u.scheme, u.hostname, u.port or (443 if u.scheme == "https" else 80), u.path.rstrip("/"), headers


def split_stream(path):
    """Split /@N/path into N and /path; N is None for other paths."""
    m = re.match(r"/@(\d+)(?=/)", path)
    return (int(m[1]), path[m.end():]) if m else (None, path)


def mark_links(playlist, stream):
    """Put /@N on an HLS playlist's absolute paths; relative links keep it already."""
    return re.sub(rb'(?m)(?:^|(?<=URI="))(?=/(?!/))', b"/@%d" % stream, playlist)


def body_span(status, length, content_range):
    """Return the inclusive file byte range represented by this response body,
    or None when its length or file offset cannot be determined.
    """
    if length is None:
        return None
    if status == 200:
        return 0, length - 1
    m = re.fullmatch(r"bytes (\d+)-(\d+)/(\d+|\*)", content_range or "")
    if status == 206 and m and int(m[2]) - int(m[1]) + 1 == length:
        return int(m[1]), int(m[2])
    return None


def serve(port):
    import http.client
    import socket
    from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

    source = {}
    # Streams numbered below current were replaced; open_requests holds what is being served.
    lock = threading.Lock()
    current = 0
    open_requests = set()
    dev_log = os.environ.get("ORIEL_DEV_LOG") == "1"

    def log(*args):
        print(*args, file=sys.stderr, flush=True)

    class Upstream:
        """Retain source request details across reconnects for one Kodi request."""

        def __init__(self, s, stream, method, url, headers):
            scheme, self.host, self.port, prefix, extra = s
            self.kind = http.client.HTTPSConnection if scheme == "https" else http.client.HTTPConnection
            self.method, self.url = method, prefix + url
            self.headers = merge_headers(headers, extra)
            self.stream = stream
            self.ended = threading.Event()
            self.conn = self.sock = None

        def open(self, more=None):
            self.close()
            self.conn = self.kind(self.host, self.port, timeout=30)
            self.conn.connect()
            # The response takes the socket over from the connection.
            self.sock = self.conn.sock
            if self.ended.is_set():
                raise ConnectionResetError("the stream was replaced")
            self.conn.request(self.method, self.url, headers=merge_headers(self.headers, more))
            return self.conn.getresponse()

        def end(self):
            """Stop this request from another thread, waking a blocked read."""
            self.ended.set()
            if self.sock:
                try:
                    socket.socket.shutdown(self.sock, socket.SHUT_RDWR)
                except OSError:
                    pass

        def close(self):
            if self.conn:
                self.conn.close()

    def read(r, size):
        """Read up to size bytes; return empty bytes on a connection or HTTP failure."""
        try:
            return r.read(size)
        except (OSError, http.client.HTTPException):
            return b""

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            self.forward("GET")

        def do_HEAD(self):
            self.forward("HEAD")

        def forward(self, method):
            listening = self.server.server_address[1]
            own = (f"127.0.0.1:{listening}", f"localhost:{listening}")
            if self.headers.get("Host") not in own:
                return self.send_error(403)
            s = source.get("value")
            if not s:
                return self.send_error(503, "no media source")
            headers = {k.title(): v for k, v in self.headers.items() if k.lower() in ("range", "user-agent", "accept")}
            stream, url = split_stream(self.path)
            upstream = Upstream(s, stream, method, url, headers)
            with lock:
                replaced = stream is not None and stream < current
                if not replaced:
                    open_requests.add(upstream)
            if replaced:
                return self.refuse(method, headers)
            # Log paths without query strings, which can contain tokens.
            path = url.split("?")[0]
            responded = False
            try:
                r = upstream.open()
                if r.status >= 400:
                    log(f"{method} {path}: {r.status} {r.reason}")
                elif dev_log:
                    rng = headers.get("Range")
                    log(f"{method} {path}{f' [{rng}]' if rng else ''} -> {r.status}")
                playlist = None
                dropped = ["connection", "transfer-encoding", "keep-alive"]
                mime = r.getheader("Content-Type", "").partition(";")[0].strip().lower()
                hls = stream is not None and r.status in (200, 206) and (
                    "mpegurl" in mime or (mime in ("", "application/octet-stream", "text/plain") and path.lower().endswith(".m3u8"))
                )
                if hls:
                    # Rewriting changes byte offsets. Serve the whole playlist even
                    # when Kodi requested a range, leaving media ranges untouched.
                    full_range = r.length and r.getheader("Content-Range") == f"bytes 0-{r.length - 1}/{r.length}"
                    if method == "GET" and r.status == 206 and not full_range:
                        r.close()
                        upstream.headers.pop("Range", None)
                        r = upstream.open()
                        if r.status != 200:
                            return self.send_error(502, "cannot read the full playlist")
                    dropped.extend(("content-length", "content-range", "accept-ranges", "etag"))
                    if method == "GET":
                        expected = r.length
                        data = bytearray()
                        self.copy(r, upstream, path, data.extend)
                        if upstream.ended.is_set():
                            return self.refuse(method, headers)
                        if expected is not None and len(data) != expected:
                            return self.send_error(502, "incomplete playlist")
                        playlist = mark_links(data, stream)
                self.send_response(200 if hls else r.status, None if hls else r.reason)
                for k, v in r.getheaders():
                    if k.lower() in dropped:
                        continue
                    if stream is not None and k.lower() == "location" and v.startswith("/") and not v.startswith("//"):
                        v = f"/@{stream}{v}"
                    self.send_header(k, v)
                if playlist is not None:
                    self.send_header("Content-Length", str(len(playlist)))
                self.send_header("Connection", "close")
                self.end_headers()
                responded = True
                if playlist is not None:
                    self.wfile.write(playlist)
                elif method == "GET":
                    self.copy(r, upstream, path, self.wfile.write)
            except (OSError, http.client.HTTPException) as e:
                if upstream.ended.is_set():
                    if not responded:
                        self.refuse(method, headers)
                    return
                # Either endpoint can disconnect during stream replacement.
                if isinstance(e, (BrokenPipeError, ConnectionResetError, http.client.IncompleteRead)):
                    return
                log(f"{method} {path} failed: {e}")
                if not responded:
                    try:
                        self.send_error(504 if isinstance(e, TimeoutError) else 502)
                    except OSError:
                        pass
            finally:
                with lock:
                    open_requests.discard(upstream)
                upstream.close()

        def refuse(self, method, headers):
            """Answer a request for a replaced stream."""
            try:
                # Kodi continues a file it was reading from the middle.
                if method != "GET" or headers.get("Range", "bytes=0-") != "bytes=0-":
                    return self.send_error(410)
                self.send_response(200)
                self.send_header("Content-Type", "application/octet-stream")
                self.send_header("Content-Length", str(len(UNREADABLE)))
                self.send_header("Connection", "close")
                self.end_headers()
                self.wfile.write(UNREADABLE)
            except OSError:
                pass

        def copy(self, r, upstream, path, write):
            """Forward the body and resume premature file responses with range requests.

            A source can drop an active body, including during another
            playback. Kodi can treat a short read after a seek as EOF, so
            recover the remaining bytes before ending its response.
            """
            span = body_span(r.status, r.length, r.getheader("Content-Range"))
            if not span:
                while chunk := r.read(CHUNK):
                    write(chunk)
                return
            at, end = span
            # Use If-Range validation to prevent joining bytes from different file versions.
            validator = r.getheader("ETag") or r.getheader("Last-Modified")
            tries = resumed = 0
            try:
                while at <= end:
                    chunk = read(r, min(CHUNK, end - at + 1)) if r else b""
                    if chunk:
                        write(chunk)
                        at += len(chunk)
                        tries = 0
                        continue
                    if upstream.ended.is_set():
                        return
                    if tries == len(RESUME_DELAYS):
                        log(f"GET {path}: the source ended the body at byte {at} of {end + 1}")
                        return
                    if upstream.ended.wait(RESUME_DELAYS[tries]):
                        return
                    tries += 1
                    more = {"Range": f"bytes={at}-{end}"}
                    if validator:
                        more["If-Range"] = validator
                    try:
                        r = upstream.open(more)
                    except (OSError, http.client.HTTPException):
                        r = None
                        continue
                    if (r.status, body_span(r.status, r.length, r.getheader("Content-Range"))) != (206, (at, end)):
                        log(f"GET {path}: the source did not resume at byte {at} ({r.status} {r.reason})")
                        return
                    resumed += 1
            finally:
                if resumed:
                    log(f"GET {path}: early ends resumed: {resumed}")

        def log_message(self, *args):
            pass

    class Server(ThreadingHTTPServer):
        daemon_threads = True
        allow_reuse_address = True

    server = Server(("127.0.0.1", port), Handler)
    bound = server.server_address[1]
    threading.Thread(target=server.serve_forever, daemon=True).start()
    print(f"ready {bound}", flush=True)
    for line in sys.stdin:
        try:
            message = json.loads(line)
            if isinstance(message, dict) and "current" in message:
                with lock:
                    current = int(message["current"])
                    replaced = [r for r in open_requests if r.stream is not None and r.stream < current]
                for request in replaced:
                    request.end()
            else:
                source["value"] = parse_source(message)
            print("ok", flush=True)
        except (ValueError, KeyError, TypeError) as e:
            print("error", str(e).replace("\n", " "), flush=True)
    server.shutdown()


if __name__ == "__main__":
    serve(int(sys.argv[1]))
