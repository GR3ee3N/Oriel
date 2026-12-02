"""The app's link to the add-on: a Unix socket carrying one JSON object per
line in each direction.

The add-on sends:

    {"state": {…}}                     the whole state, on connecting and on each change
    {"time": 12}                       the playback position, when only that moved
    {"key": "left", "sent": 1234.5}    a remote key, with Kodi's monotonic timestamp
    {"reply": 3, "result": …}          a command's result
    {"reply": 3, "error": "…", "code": "invalid"}
                                       a refusal (invalid or unavailable) or a failure (failed)

The app sends commands: {"cmd": "play", "id": 3, …fields}. Commands run in
the order they arrive. Every connected client gets the state and keys, so
tools can send commands beside the app. A client that stops reading for
SEND_TIMEOUT seconds is dropped, so it can't hold up the controller.
"""
import json
import math
import os
import socket
import struct
import threading

from log import log

SEND_TIMEOUT = 2


def finite(text):
    # Reject valid JSON numbers such as 1e309 that overflow Python floats.
    value = float(text)
    if not math.isfinite(value):
        raise ValueError(f"{text} is too large")
    return value


def not_json(constant):
    # Reject NaN and Infinity, which Python accepts but JSON forbids.
    raise ValueError(f"{constant} is not JSON")


class Link:
    def __init__(self, path, on_command):
        """on_command(command, reply) runs on a client's thread; reply(message) answers it."""
        self.path = path
        self.on_command = on_command
        self.lock = threading.Lock()
        self.clients = set()
        self.state = {}
        os.makedirs(os.path.dirname(path), exist_ok=True)
        if os.path.exists(path):
            os.unlink(path)
        self.socket = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.socket.bind(path)
        os.chmod(path, 0o600)
        self.socket.listen()

    def start(self):
        threading.Thread(target=self.accept, name="oriel-link", daemon=True).start()

    def accept(self):
        while True:
            try:
                client, _ = self.socket.accept()
            except OSError:
                return
            tv = client.getsockopt(socket.SOL_SOCKET, socket.SO_SNDTIMEO, 16)
            fmt = "qq" if len(tv) == 16 else "ii"
            client.setsockopt(socket.SOL_SOCKET, socket.SO_SNDTIMEO, struct.pack(fmt, SEND_TIMEOUT, 0))
            with self.lock:
                self.clients.add(client)
                self.write(client, {"state": self.state})
            threading.Thread(target=self.read, args=(client,), name="oriel-link-client", daemon=True).start()

    def read(self, client):
        try:
            for line in client.makefile("rb"):
                try:
                    command = json.loads(line, parse_float=finite, parse_constant=not_json)
                    if not isinstance(command, dict) or not isinstance(command.get("cmd"), str):
                        raise ValueError("not a command")
                except ValueError as e:
                    log("link: refused a line:", e)
                    continue
                ident = command.pop("id", None)
                self.on_command(command, lambda message, ident=ident: self.send_to(client, {"reply": ident, **message}))
        except OSError:
            pass
        finally:
            self.drop(client)

    def write(self, client, message):
        """Send to one client; the caller holds the lock."""
        try:
            client.sendall(json.dumps(message).encode() + b"\n")
        except OSError as e:
            self.clients.discard(client)
            # A client that has closed can still have commands waiting, which
            # its reader runs before closing the socket. One that stopped
            # reading gets cut off.
            if not isinstance(e, (BrokenPipeError, ConnectionResetError)):
                try:
                    client.shutdown(socket.SHUT_RDWR)
                except OSError:
                    pass

    def send_to(self, client, message):
        with self.lock:
            if client in self.clients:
                self.write(client, message)

    def send(self, message):
        with self.lock:
            for client in list(self.clients):
                self.write(client, message)

    def publish(self, state):
        with self.lock:
            self.state = state
            for client in list(self.clients):
                self.write(client, {"state": state})

    def publish_time(self, time):
        with self.lock:
            player = self.state.get("player")
            if player is not None:
                self.state = {**self.state, "player": {**player, "time": time}}
            for client in list(self.clients):
                self.write(client, {"time": time})

    def drop(self, client):
        with self.lock:
            self.clients.discard(client)
        try:
            client.close()
        except OSError:
            pass

    def stop(self):
        with self.lock:
            clients, self.clients = self.clients, set()
        for client in clients:
            try:
                client.shutdown(socket.SHUT_RDWR)
                client.close()
            except OSError:
                pass
        self.socket.close()
        try:
            os.unlink(self.path)
        except FileNotFoundError:
            pass
