#!/usr/bin/env python3
"""win-bridge: TCP forwarder for WSL2 mirrored networking (Windows laptop).

In mirrored mode, containers on the Docker bridge cannot reach Windows services through
host.docker.internal (172.17.0.1 refuses), and mirrored mode reserves the Windows port numbers
on every address, so the bridge listens on offset ports on the docker0 address instead:

    172.17.0.1:19182 -> 127.0.0.1:9182   windows_exporter
    172.17.0.1:19835 -> 127.0.0.1:9835   nvidia_gpu_exporter
    172.17.0.1:21434 -> 127.0.0.1:11434  Ollama

Runs with network_mode: host from the ollama-exporter image (standard library only).
Environment:
    WIN_BRIDGE_BIND      listen address (default: the docker0 IPv4 address, else 172.17.0.1)
    WIN_BRIDGE_TARGET    target host (default 127.0.0.1)
    WIN_BRIDGE_FORWARDS  comma-separated listen:target ports
                         (default 19182:9182,19835:9835,21434:11434)
"""

from __future__ import annotations

import asyncio
import fcntl
import logging
import os
import socket
import struct

LOG = logging.getLogger("win-bridge")
SIOCGIFADDR = 0x8915
DEFAULT_FORWARDS = "19182:9182,19835:9835,21434:11434"


def docker0_ip() -> str:
    """IPv4 address of docker0, or 172.17.0.1 if it cannot be read."""
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
            packed = fcntl.ioctl(sock.fileno(), SIOCGIFADDR, struct.pack("256s", b"docker0"))
        return socket.inet_ntoa(packed[20:24])
    except OSError:
        return "172.17.0.1"


def parse_forwards(spec: str) -> list[tuple[int, int]]:
    forwards = []
    for item in spec.split(","):
        item = item.strip()
        if not item:
            continue
        listen, target = item.split(":", 1)
        forwards.append((int(listen), int(target)))
    return forwards


async def pipe(reader: asyncio.StreamReader, writer: asyncio.StreamWriter) -> None:
    try:
        while True:
            data = await reader.read(65536)
            if not data:
                break
            writer.write(data)
            await writer.drain()
    except (ConnectionError, asyncio.IncompleteReadError):
        pass
    finally:
        try:
            writer.close()
        except Exception:  # noqa: BLE001
            pass


def make_handler(target_host: str, target_port: int):
    async def handle(reader: asyncio.StreamReader, writer: asyncio.StreamWriter) -> None:
        try:
            up_reader, up_writer = await asyncio.open_connection(target_host, target_port)
        except OSError as exc:
            LOG.warning("cannot reach %s:%s: %s", target_host, target_port, exc)
            writer.close()
            return
        await asyncio.gather(pipe(reader, up_writer), pipe(up_reader, writer))

    return handle


async def serve_forward(bind: str, listen_port: int, target_host: str, target_port: int) -> None:
    # Retry binding: docker0 may not have its address yet when the container starts.
    while True:
        try:
            server = await asyncio.start_server(make_handler(target_host, target_port), bind, listen_port)
            break
        except OSError as exc:
            LOG.warning("bind %s:%s failed (%s); retrying in 5s", bind, listen_port, exc)
            await asyncio.sleep(5)
    LOG.info("forwarding %s:%s -> %s:%s", bind, listen_port, target_host, target_port)
    async with server:
        await server.serve_forever()


async def main() -> None:
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    bind = os.environ.get("WIN_BRIDGE_BIND", "").strip() or docker0_ip()
    target_host = os.environ.get("WIN_BRIDGE_TARGET", "127.0.0.1").strip() or "127.0.0.1"
    forwards = parse_forwards(os.environ.get("WIN_BRIDGE_FORWARDS", DEFAULT_FORWARDS))
    await asyncio.gather(*(serve_forward(bind, lp, target_host, tp) for lp, tp in forwards))


if __name__ == "__main__":
    asyncio.run(main())
