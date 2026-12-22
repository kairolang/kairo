#!/usr/bin/env python3
"""Boot a UEFI image on a QEMU user-mode network with peers on the host, and print what it writes.

    uefi_net_run.py <arch> <image.efi> [--timeout SECONDS]

The guest sees QEMU's slirp network: itself at 10.0.2.15, the host at 10.0.2.2, a DNS server at
10.0.2.3. The host side runs a TCP echo server and a UDP echo server on loopback ports of its own
choosing, and the guest is told the ports in /net.cfg on its boot volume (`tcp=N udp=N`). The guest's
port 7000 is forwarded to a host port; once it answers a connect there, the host sends "ping" and
prints what comes back as `host: TEXT` after the guest's own output. Where the host has IPv6 loopback
the same two echo servers also run on ::1, which the guest reaches as fec0::2 (`tcp6=N udp6=N`).
The machine gets a virtio RNG: EDK2's network drivers are not dispatched without an RNG protocol.
"""

import argparse
import os
import socket
import subprocess
import sys
import tempfile
import threading
import time

import qemu_limit

HERE = os.path.dirname(os.path.abspath(__file__))


def free_port(kind):
    with socket.socket(socket.AF_INET, kind) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def tcp_echo(srv):
    while True:
        try:
            c, _ = srv.accept()
        except OSError:
            return
        threading.Thread(target=lambda c=c: echo_stream(c), daemon=True).start()


def echo_stream(c):
    with c:
        while True:
            data = c.recv(4096)
            if not data:
                return
            c.sendall(data)


def udp_echo(srv):
    while True:
        try:
            data, who = srv.recvfrom(4096)
        except OSError:
            return
        srv.sendto(data, who)


def knock(port, said, until):
    """Connects to the guest's forwarded listener, retrying until it answers."""
    while time.time() < until:
        try:
            with socket.create_connection(("127.0.0.1", port), timeout=2) as c:
                c.settimeout(5)
                c.sendall(b"ping")
                said.append(c.recv(16).decode("ascii", "replace"))
                return
        except OSError:
            time.sleep(0.5)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("arch")
    ap.add_argument("image")
    ap.add_argument("--timeout", type=float, default=240)
    a = ap.parse_args()
    tcp = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    tcp.bind(("127.0.0.1", 0))
    tcp.listen(8)
    udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    udp.bind(("127.0.0.1", 0))
    threading.Thread(target=tcp_echo, args=(tcp,), daemon=True).start()
    threading.Thread(target=udp_echo, args=(udp,), daemon=True).start()
    cfg = f"tcp={tcp.getsockname()[1]} udp={udp.getsockname()[1]}"
    try:
        tcp6 = socket.socket(socket.AF_INET6, socket.SOCK_STREAM)
        tcp6.bind(("::1", 0))
        tcp6.listen(8)
        udp6 = socket.socket(socket.AF_INET6, socket.SOCK_DGRAM)
        udp6.bind(("::1", 0))
        threading.Thread(target=tcp_echo, args=(tcp6,), daemon=True).start()
        threading.Thread(target=udp_echo, args=(udp6,), daemon=True).start()
        cfg += f" tcp6={tcp6.getsockname()[1]} udp6={udp6.getsockname()[1]}"
    except OSError:
        pass
    fwd = free_port(socket.SOCK_STREAM)
    said = []
    with tempfile.TemporaryDirectory(prefix="kairo-net-") as td:
        with open(os.path.join(td, "net.cfg"), "w") as f:
            f.write(cfg + "\n")
        until = time.time() + qemu_limit.clock(a.timeout)
        threading.Thread(target=knock, args=(fwd, said, until), daemon=True).start()
        r = subprocess.run([sys.executable, os.path.join(HERE, "uefi_run.py"), a.arch, a.image, "--files", td,
                            "--netdev", f"user,hostfwd=tcp:127.0.0.1:{fwd}-:7000", "--timeout", str(a.timeout),
                            # EDK2's network drivers link DxeNetLib, whose depex is the RNG protocol: with no
                            # RNG source (the default CPU has no RDRAND) none of them is dispatched
                            "--qemu=-device virtio-rng-pci"])
    for line in said:
        print(f"host: {line}")
    return r.returncode


if __name__ == "__main__":
    sys.exit(main())
