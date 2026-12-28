"""Bridge Herdr metadata to the desktop bar over stdin/stdout."""

import hashlib
import json
import os
from pathlib import Path
import re
import select
import socket
import struct
import subprocess
import sys
import time

ROOT = Path.home() / ".config/herdr"
POLL_SECONDS = 1.5
STATUSES = {"idle", "working", "blocked", "done", "unknown"}
ERRORS = (ValueError, KeyError, TypeError, OSError, subprocess.SubprocessError)


def connect(path):
    client = socket.socket(socket.AF_UNIX)
    client.settimeout(0.6)
    try:
        client.connect(str(path))
        pid, uid, _ = struct.unpack("3i", client.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, 12))
        if uid != os.getuid() or Path(f"/proc/{pid}/exe").resolve().name != "herdr":
            raise ValueError("Unexpected Herdr socket owner")
        return client, pid
    except Exception:
        client.close()
        raise


def request(path, method, params=None):
    client, _ = connect(path)
    with client, client.makefile("rb") as stream:
        message = {"id": "bar", "method": method, "params": params or {}}
        client.sendall(json.dumps(message).encode() + b"\n")
        response = json.loads(stream.readline(2 ** 21))
        return response["result"]


def project(path, item, numbers):
    if item.get("agent") not in ("codex", "claude"):
        return None
    workspace = item["workspace_id"]
    if not re.fullmatch(r"w[a-zA-Z0-9]+", workspace):
        return None
    if not re.fullmatch(workspace + r":p[a-zA-Z0-9]+", item["pane_id"]):
        return None
    identity = [str(path), item["terminal_id"], item["pane_id"]]
    status = item.get("agent_status")
    return {
        "id": hashlib.blake2s(json.dumps(identity).encode(), digest_size=16).hexdigest(),
        "tool": item["agent"],
        "session": "default" if path.parent == ROOT else path.parent.name[:64],
        "workspace": numbers.get(workspace) or workspace,
        "project": Path(item.get("cwd") or "").name[:64] or "Terminal",
        "status": status if status in STATUSES else "unknown",
        "seq": item.get("state_change_seq") or 0,
    }


def snapshot():
    rows, targets = [], {}
    for path in [ROOT / "herdr.sock", *sorted(ROOT.glob("sessions/*/herdr.sock"))]:
        if not path.is_socket():
            continue
        try:
            items = request(path, "agent.list")["agents"]
            if not items:
                continue
            spaces = request(path, "workspace.list")["workspaces"]
            numbers = {w["workspace_id"]: (w.get("tokens") or {}).get("num") for w in spaces}
            for item in items:
                row = project(path, item, numbers)
                if row:
                    rows.append(row)
                    targets[row["id"]] = (path, item)
        except ERRORS:
            print("Herdr session unavailable", file=sys.stderr)
    return rows, targets


# Resolve only the Windows ancestors of this specific WSL client.
WINDOW_QUERY = """
$ErrorActionPreference = 'Stop'
$parent = $PID
for ($i = 0; $i -lt 6; $i++) {
  $process = Get-Process -Id $parent
  if ($process.ProcessName -eq 'wezterm-gui') {
    $process.MainWindowHandle.ToInt64()
    break
  }
  $parent = (Get-CimInstance Win32_Process -Filter "ProcessId = $parent").ParentProcessId
}
"""


def window_handle(path):
    client, pid = connect(path)
    client.close()
    # A detached server may retain the environment of an old terminal.
    parent = Path(f"/proc/{pid}/stat").read_text().split()[3]
    if Path(f"/proc/{parent}/comm").read_text().strip() != "herdr":
        return 0
    variables = Path(f"/proc/{parent}/environ").read_bytes().split(b"\0")
    interop = next((v.split(b"=", 1)[1] for v in variables if v.startswith(b"WSL_INTEROP=")), b"")
    if not re.fullmatch(rb"/run/WSL/[0-9]+_interop", interop):
        return 0
    result = subprocess.run(
        ["/mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe",
         "-NoProfile", "-NonInteractive", "-Command", WINDOW_QUERY],
        env={**os.environ, "WSL_INTEROP": interop.decode()}, stdin=subprocess.DEVNULL,
        capture_output=True, timeout=5, check=True,
    )
    return int(result.stdout.strip() or 0)


def focus(path, target):
    current = request(path, "agent.list")["agents"]
    if not any(all(a.get(k) == target[k] for k in ("terminal_id", "pane_id", "agent"))
               for a in current):
        raise ValueError("Stale target")
    result = request(path, "agent.focus", {"target": target["pane_id"]})
    if result["type"] != "agent_info":
        raise ValueError("Focus rejected")
    try:
        return window_handle(path)
    except ERRORS:
        return 0


def main():
    deadline = 0
    targets = {}
    last_ping = time.monotonic()
    while time.monotonic() - last_ping < 45:
        if time.monotonic() >= deadline:
            rows, targets = snapshot()
            print(json.dumps(rows), flush=True)
            deadline = time.monotonic() + POLL_SECONDS
        if select.select([sys.stdin], [], [], max(0, deadline - time.monotonic()))[0]:
            line = sys.stdin.readline(128)
            if not line or line.strip() == "quit":
                return
            if line.strip() == "ping":
                last_ping = time.monotonic()
                continue
            try:
                handle = focus(*targets[line.strip()])
                print(json.dumps({"handle": handle}), flush=True)
            except ERRORS:
                print('{"handle":-1}', flush=True)


if __name__ == "__main__":
    main()
