"""The app's link to the add-on: a Unix socket carrying one JSON object per
line in each direction.

The add-on sends:

    {"state": {…}}                     the whole state, on connecting and on each change
    {"time": 12}                       the playback position, when only that moved
    {"key": "left", "t": 12.34}        a remote key with its monotonic timestamp (seconds)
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
        self.clients = {}
        self.state = {}
        self.stopping = False
        self.thread = None
        os.makedirs(os.path.dirname(path), exist_ok=True)
        if os.path.exists(path):
            os.unlink(path)
        self.socket = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.socket.bind(path)
        os.chmod(path, 0o600)
        self.socket.listen()

    def start(self):
        self.thread = threading.Thread(target=self.accept, name="oriel-link", daemon=True)
        self.thread.start()

    def accept(self):
        while True:
            try:
                client, _ = self.socket.accept()
            except OSError:
                return
            tv = client.getsockopt(socket.SOL_SOCKET, socket.SO_SNDTIMEO, 16)
            fmt = "qq" if len(tv) == 16 else "ii"
            client.setsockopt(socket.SOL_SOCKET, socket.SO_SNDTIMEO, struct.pack(fmt, SEND_TIMEOUT, 0))
            client_lock = threading.Lock()
            with client_lock:
                with self.lock:
                    if self.stopping:
                        client.close()
                        return
                    self.clients[client] = client_lock
                    state = self.state
                self._write(client, {"state": state})
            threading.Thread(target=self.read, args=(client,), name="oriel-link-client", daemon=True).start()

    def read(self, client):
        try:
            with client.makefile("rb") as stream:
                for line in stream:
                    try:
                        command = json.loads(line, parse_float=finite, parse_constant=not_json)
                        if not isinstance(command, dict) or not isinstance(command.get("cmd"), str):
                            raise ValueError("not a command")
                    except ValueError as e:
                        log("link: refused a line:", e)
                        continue
                    ident = command.pop("id", None)
                    self.on_command(
                        command, lambda message, ident=ident: self.send_to(client, {"reply": ident, **message}))
        except OSError:
            pass
        finally:
            self.drop(client)

    def _write(self, client, message):
        """Send to one client; the caller holds that client's lock (never self.lock)."""
        try:
            client.sendall(json.dumps(message).encode() + b"\n")
        except OSError as e:
            with self.lock:
                self.clients.pop(client, None)
            # A client that has closed can still have commands waiting, which
            # its reader runs before closing the socket. One that stopped
            # reading gets cut off.
            if not isinstance(e, (BrokenPipeError, ConnectionResetError)):
                try:
                    client.shutdown(socket.SHUT_RDWR)
                except OSError:
                    pass

    def _broadcast(self, targets, message):
        for client, client_lock in targets:
            with client_lock:
                self._write(client, message)

    def send_to(self, client, message):
        with self.lock:
            client_lock = self.clients.get(client)
        if client_lock is not None:
            with client_lock:
                self._write(client, message)

    def send(self, message):
        with self.lock:
            targets = list(self.clients.items())
        self._broadcast(targets, message)

    def publish(self, state):
        with self.lock:
            self.state = state
            targets = list(self.clients.items())
        self._broadcast(targets, {"state": state})

    def publish_time(self, time):
        with self.lock:
            player = self.state.get("player")
            if player is not None:
                self.state = {**self.state, "player": {**player, "time": time}}
            targets = list(self.clients.items())
        self._broadcast(targets, {"time": time})

    def drop(self, client):
        with self.lock:
            self.clients.pop(client, None)
        try:
            client.close()
        except OSError:
            pass

    def stop(self):
        with self.lock:
            self.stopping = True
            clients, self.clients = list(self.clients), {}
        # On Linux, closing a listening socket does not wake a thread blocked
        # in accept(); shut it down first so Kodi does not wait on oriel-link.
        try:
            self.socket.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass
        self.socket.close()
        try:
            os.unlink(self.path)
        except FileNotFoundError:
            pass
        for client in clients:
            try:
                client.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
            try:
                client.close()
            except OSError:
                pass
        if self.thread and self.thread is not threading.current_thread():
            self.thread.join(2)
