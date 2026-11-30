#!/usr/bin/env python3
"""End-to-end test for ADR-011 ring pairing against a throwaway service.

The script launches the debug app binary on alternate ports with an isolated
data directory, then plays a fake ESP32 ring:

    unpaired hello -> reject (window closed)
    open window -> knock -> candidate -> accept -> pair -> paired -> ok
    paired hello -> ok -> 24 LED frames
    /health and /rings reflect the ring; rename/unpair work
    reconnect after unpair -> revoke
    legacy v1 hello -> frames, no text reply

Usage:  python3 scripts/pairing_e2e.py [--keep-data]
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.request

HTTP_PORT = int(os.environ.get("AGENTRING_E2E_HTTP_PORT", "1801"))
STREAM_PORT = int(os.environ.get("AGENTRING_E2E_STREAM_PORT", "1802"))
RING_ID = "a1b2c3d4"
PIXELS = 24
SECRET_LEN = 32


def lan_ip() -> str:
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        sock.connect(("8.8.8.8", 80))
        return sock.getsockname()[0]
    finally:
        sock.close()


def http(path: str, method: str = "GET", body=None, timeout: float = 6):
    data = json.dumps(body).encode() if body is not None else None
    request = urllib.request.Request(
        f"http://127.0.0.1:{HTTP_PORT}{path}",
        data=data,
        method=method,
        headers={"Content-Type": "application/json"},
    )
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            return response.status, json.loads(response.read() or b"{}")
    except urllib.error.HTTPError as error:
        return error.code, json.loads(error.read() or b"{}")


class FakeRing:
    def __init__(self, host: str):
        self.sock = socket.create_connection((host, STREAM_PORT), timeout=5)
        self.buffer = b""

    def send_line(self, line: str) -> None:
        self.sock.sendall((line + "\n").encode())

    def read_line(self, timeout: float = 5.0) -> str:
        self.sock.settimeout(timeout)
        while b"\n" not in self.buffer:
            chunk = self.sock.recv(4096)
            if not chunk:
                raise ConnectionError("server closed the connection")
            self.buffer += chunk
        line, self.buffer = self.buffer.split(b"\n", 1)
        return line.decode()

    def read_exact(self, size: int, timeout: float = 5.0) -> bytes:
        self.sock.settimeout(timeout)
        while len(self.buffer) < size:
            chunk = self.sock.recv(4096)
            if not chunk:
                raise ConnectionError("server closed the connection")
            self.buffer += chunk
        data, self.buffer = self.buffer[:size], self.buffer[size:]
        return data

    def close(self) -> None:
        try:
            self.sock.close()
        except OSError:
            pass


def wait_for_service(deadline: float = 20.0) -> None:
    end = time.time() + deadline
    while time.time() < end:
        try:
            status, _ = http("/health", timeout=1)
            if status == 200:
                return
        except OSError:
            pass
        time.sleep(0.2)
    raise SystemExit("service did not start")


def check(name: str, condition: bool, detail: str = "") -> None:
    if not condition:
        raise AssertionError(f"{name}: {detail}")
    print(f"  ok  {name}")


def hello(state: str, secret: str | None = None, pixels: int = PIXELS) -> str:
    parts = [
        "AGENTRING hello 2",
        f"id={RING_ID}",
        f"pixels={pixels}",
        "shape=ring",
        "fw=0.10.0-e2e",
        f"state={state}",
    ]
    if secret:
        parts.append(f"secret={secret}")
    return " ".join(parts)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--keep-data", action="store_true")
    args = parser.parse_args()

    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    binary = os.path.join(root, "macos", ".build", "debug", "AgentRing")
    if not os.path.exists(binary):
        raise SystemExit(f"missing {binary}; run `swift build --package-path macos` first")

    data_dir = tempfile.mkdtemp(prefix="agentring-pairing-e2e-")
    env = dict(os.environ)
    env.update(
        {
            "AGENTRING_DATA_DIR": data_dir,
            "AGENTRING_HTTP_PORT": str(HTTP_PORT),
            "AGENTRING_STREAM_PORT": str(STREAM_PORT),
            "AGENTRING_LANGUAGE": "zh",
            "NSUnbufferedIO": "YES",
        }
    )
    log = open(os.path.join(data_dir, "app.log"), "wb")
    process = subprocess.Popen([binary], env=env, stdout=log, stderr=subprocess.STDOUT)
    host = lan_ip()
    print(f"service on 127.0.0.1:{HTTP_PORT}, fake ring from {host}:{STREAM_PORT}")

    try:
        wait_for_service()

        # 1. A closed pairing window must not let an unknown ring in.
        ring = FakeRing(host)
        ring.send_line(hello("unpaired"))
        check("unpaired hello rejected when window closed", ring.read_line() == "AGENTRING reject")
        ring.close()

        # 2. Open the window, knock again and pair.
        status, window = http("/pairing/open", "POST", {"seconds": 60})
        check("pairing window opens", status == 200 and window["open"], str(window))

        ring = FakeRing(host)
        ring.send_line(hello("unpaired"))
        check("candidate is parked with wait", ring.read_line() == "AGENTRING wait")
        candidate = None
        deadline = time.time() + 10
        while time.time() < deadline and candidate is None:
            _, state = http("/pairing")
            candidate = next((item for item in state.get("candidates", []) if item["id"] == RING_ID), None)
            if candidate is None:
                time.sleep(0.2)
        check("ring shows up as a candidate", candidate is not None, "no candidate in /pairing")

        reply: dict = {}

        def accept() -> None:
            reply["value"] = http("/pairing/accept", "POST", {"id": RING_ID, "name": "端到端测试灯环"}, timeout=15)

        worker = threading.Thread(target=accept)
        worker.start()
        pair_line = ring.read_line(timeout=10)
        check("Mac sends the pair line", pair_line.startswith("AGENTRING pair host="), pair_line)
        tokens = dict(token.split("=", 1) for token in pair_line.split(" ")[2:])
        check("secret is 32 hex chars", len(tokens.get("secret", "")) == SECRET_LEN, pair_line)
        # The ring acks immediately: the Mac only waits ~8s for this line.
        ring.send_line("AGENTRING paired")
        ack = ring.read_line()
        check("Mac acknowledges the pairing", ack == "AGENTRING ok", ack)
        worker.join(timeout=15)
        http_status, accepted = reply["value"]
        check("accept endpoint succeeds", http_status == 200 and accepted.get("ok"), str(accepted))
        ring.close()

        # 3. Reconnect as a paired ring and receive frames.
        ring = FakeRing(host)
        ring.send_line(hello("paired", tokens["secret"]))
        check("paired hello accepted", ring.read_line() == "AGENTRING ok")
        frame = ring.read_exact(PIXELS * 3)
        check("frame has pixels*3 bytes", len(frame) == PIXELS * 3, str(len(frame)))

        _, health = http("/health")
        bound = next((item for item in health.get("rings", []) if item["id"] == RING_ID), None)
        check("health lists the bound ring", bound is not None, str(health.get("rings")))
        check("bound ring is connected", bool(bound and bound.get("connected")), str(bound))
        check("ring name came from pairing", bound.get("name") == "端到端测试灯环", str(bound))
        check("host id is advertised", bool(health.get("hostId")), str(health))

        _, rings = http("/rings")
        check("/rings reports the ring", any(item["id"] == RING_ID for item in rings.get("rings", [])))

        status, renamed = http("/rings/rename", "POST", {"id": RING_ID, "name": "改名后的灯环"})
        check("rename endpoint", status == 200 and renamed["ring"]["name"] == "改名后的灯环", str(renamed))

        # 4. Identify reaches for the ring's HTTP port; the fake ring has none.
        status, identified = http("/rings/identify", "POST", {"id": RING_ID})
        check("identify reports offline ring", status == 400 and identified.get("ok") is False, str(identified))

        # 5. Unpair while offline -> revoked on the next hello.
        status, unpaired = http("/rings/unpair", "POST", {"id": RING_ID})
        check("unpair removes the ring", status == 200 and unpaired.get("ok") and not unpaired.get("ringReachable"), str(unpaired))
        ring.close()
        time.sleep(0.4)
        ring = FakeRing(host)
        ring.send_line(hello("paired", tokens["secret"]))
        check("revoked ring is refused", ring.read_line() == "AGENTRING revoke")
        ring.close()

        # 6. Version 1 firmware still streams frames and never reads text.
        ring = FakeRing(host)
        ring.send_line("AGENTRING hello 1 pixels=24 shape=ring")
        check("legacy hello still receives frames", len(ring.read_exact(PIXELS * 3)) == PIXELS * 3)
        ring.close()

        print("pairing e2e: PASS")
        return 0
    finally:
        process.send_signal(signal.SIGTERM)
        try:
            process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            process.kill()
        log.close()
        if args.keep_data:
            print(f"data kept at {data_dir}")
        else:
            shutil.rmtree(data_dir, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
