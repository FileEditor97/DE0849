#!/usr/bin/env python3
"""Compare Scenario B Step 2 captures across observation points (standard library only).

Usage: python3 analysis/step2_pcap.py results/step2_<time>

Finds the UE's inner IPv4 packet inside any capture (plain, GTP-U or the UERANSIM radio link),
so the same packet can be followed from uesimtun0 to the server.
"""
import statistics
import struct
import sys
from collections import Counter
from pathlib import Path

UE = bytes([10, 45, 0, 2])
POINTS = ["ue-tun", "p1_ran", "p3_n3", "p5_n6", "server"]


def read_pcap(path):
    data = path.read_bytes()
    magic = data[:4]
    end = "<" if magic in (b"\xd4\xc3\xb2\xa1", b"\x4d\x3c\xb2\xa1") else ">"
    div = 1e9 if magic in (b"\x4d\x3c\xb2\xa1", b"\xa1\xb2\x3c\x4d") else 1e6
    pos = 24
    while pos + 16 <= len(data):
        sec, frac, incl, _orig = struct.unpack(end + "IIII", data[pos:pos + 16])
        pos += 16
        yield sec + frac / div, data[pos:pos + incl]
        pos += incl


def inner_ip(frame):
    """Return the IPv4 packet that has the UE as source or destination, or None."""
    i = frame.find(UE)
    while i != -1:
        for start in (i - 12, i - 16):  # UE is the source or the destination
            if start >= 0 and frame[start] == 0x45 and UE in (frame[start + 12:start + 16], frame[start + 16:start + 20]):
                return frame[start:]
        i = frame.find(UE, i + 1)
    return None


def packets(path):
    """Yield (time, direction, key, info) for every UE packet in a capture."""
    for ts, frame in read_pcap(path):
        ip = inner_ip(frame)
        if ip is None or len(ip) < 28:
            continue
        total, ident = struct.unpack("!HH", ip[2:6])
        proto, l4 = ip[9], ip[20:]
        up = ip[12:16] == UE
        if proto == 1:
            key = ("icmp", l4[0], l4[4:8])
        elif proto == 6 and len(l4) >= 20:
            sport, dport, seq, ack, off, flags = struct.unpack("!HHIIBB", l4[:14])
            payload = total - 20 - (off >> 4) * 4
            key = ("tcp", sport, dport, seq, ack, flags, payload, ident)
        elif proto == 17:
            key = ("udp", l4[:4], ident, total)
        else:
            continue
        yield ts, "up" if up else "down", key, ip


def load(traffic, name):
    out = {}
    for point in POINTS:
        pattern = f"{name}_p[67]_*.pcap" if point == "server" else f"{name}_{point}.pcap"
        files = sorted(traffic.glob(pattern))
        if files:
            out[point] = list(packets(files[0]))
    return out


def icmp_timing(traffic, name):
    caps = load(traffic, name)
    print(f"\n== {name}: median request-to-reply time seen at each point (ms)")
    for point, pk in caps.items():
        sent = {k[2]: t for t, _d, k, _ in pk if k[0] == "icmp" and k[1] == 8}
        rtts = [(t - sent[k[2]]) * 1000 for t, _d, k, _ in pk if k[0] == "icmp" and k[1] == 0 and k[2] in sent]
        if rtts:
            print(f"  {point:8s} n={len(rtts):3d}  median={statistics.median(rtts):.3f}  "
                  f"min={min(rtts):.3f}  max={max(rtts):.3f}")


def delivery(traffic, name):
    caps = load(traffic, name)
    print(f"\n== {name}: UE packets per point, and uplink packets missing at the next point")
    for point, pk in caps.items():
        c = Counter(d for _t, d, _k, _i in pk)
        print(f"  {point:8s} up={c['up']:6d}  down={c['down']:6d}")
    names = list(caps)
    for a, b in zip(names, names[1:]):
        missing = Counter(k for _t, d, k, _ in caps[a] if d == "up") - Counter(k for _t, d, k, _ in caps[b] if d == "up")
        print(f"  {a} -> {b}: {sum(missing.values())} missing")
    if name == "tcp":
        print("  uplink data segments sent again (same ports and sequence number):")
        for point, pk in caps.items():
            c = Counter((k[1], k[2], k[3]) for _t, d, k, _ in pk if d == "up" and k[0] == "tcp" and k[6] > 0)
            print(f"    {point:8s} {sum(n - 1 for n in c.values() if n > 1)}")


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    traffic = Path(sys.argv[1]) / "traffic"
    for name in ("icmp", "icmp-1000"):
        icmp_timing(traffic, name)
    for name in ("icmp", "http", "tcp", "udp"):
        delivery(traffic, name)


if __name__ == "__main__":
    main()
