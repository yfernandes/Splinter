#!/usr/bin/env python3
"""
Reference zig-shell plugin — demonstrates the out-of-process plugin protocol.

Protocol:
  1. Connect to the daemon's Unix socket (ZIG_SHELL_SOCKET env var).
  2. Send an 'identify' envelope declaring channels and subscriptions.
  3. Publish ext.hello.greeting events periodically.
  4. Each envelope is a single-line JSON followed by a newline character.

To register this plugin in your config.yaml:
  plugins:
    - name: hello
      binary: python3
      args: ["/path/to/plugins/hello/hello.py"]
      channels:
        events: ["ext.hello.greeting"]
      subscribe: []
      min_core_version: 1
"""

import json
import os
import socket
import sys
import time

SOCKET_PATH = os.environ.get("ZIG_SHELL_SOCKET", "/tmp/zig-shell/ipc.sock")
PLUGIN_NAME = "hello"


def send(sock, msg):
    sock.sendall((json.dumps(msg, separators=(",", ":")) + "\n").encode())


def main():
    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    try:
        sock.connect(SOCKET_PATH)
    except Exception as e:
        print(f"[hello] connect to {SOCKET_PATH} failed: {e}", file=sys.stderr)
        sys.exit(1)

    # Handshake: identify this plugin
    send(sock, {
        "v": 1,
        "type": "identify",
        "payload": {
            "name": PLUGIN_NAME,
            "min_core_version": 1,
            "channels": {
                "events": ["ext.hello.greeting"],
                "commands": [],
            },
            "subscribe": [],
        },
    })

    print(f"[hello] identified on {SOCKET_PATH}, publishing every 10s", flush=True)

    count = 0
    while True:
        time.sleep(10)
        count += 1
        send(sock, {
            "v": 1,
            "type": "event",
            "channel": "ext.hello.greeting",
            "payload": {
                "message": f"Hello from Python! (#{count})",
                "count": count,
            },
        })
        print(f"[hello] published greeting #{count}", flush=True)


if __name__ == "__main__":
    main()
