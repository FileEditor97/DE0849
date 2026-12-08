#!/usr/bin/env python3
"""Follow Scenario A packets across the capture points (standard library only).

Usage: python3 analysis/step2_hops.py results/step2_<time>        (writes hops.txt there)

No NAT is used, so a packet keeps its addresses, IP identification and fragment offset at every
point. Per test: packets seen per point, TTL values, and the median time from one point to the next.
"""
import statistics
import struct
import sys
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scenario-b" / "analysis"))
from step2_pcap import read_pcap  # noqa: E402

UE = bytes([10, 0, 1, 10])
POINTS = {"p1": "UE", "p2": "after access", "p3": "after core", "p4": "br-dn", "p5": "server"}
PROTO = {1: "ICMP", 6: "TCP", 17: "UDP"}


def packets(path):
    """Yield (key, time, direction, ttl, source MAC, destination MAC) for each IPv4 packet of the UE."""
    for ts, frame in read_pcap(path):
        if len(frame) < 34 or frame[12:14] != b"\x08\x00":
            continue
        ip = frame[14:]
        src, dst = ip[12:16], ip[16:20]
        if UE not in (src, dst):
            continue
        total, ident, frag = struct.unpack("!HHH", ip[2:8])
        key = (src, dst, ip[9], ident, frag, total, ip[20:28])
        yield key, ts, "up" if src == UE else "down", ip[8], frame[6:12].hex(":"), frame[0:6].hex(":")


def report(directory, test):
    files = {p: directory / "pcap" / f"{test}_{p}.pcap" for p in POINTS}
    seen = {p: list(packets(f)) for p, f in files.items() if f.exists()}
    if not seen:
        return []
    out = [f"\n== {test}",
           f"  {'point':22s} {'up':>6s} {'down':>6s}  {'TTL up':8s} {'TTL down':9s} first uplink frame: source MAC > destination MAC"]
    for point, pk in seen.items():
        up = [p for p in pk if p[2] == "up"]
        down = [p for p in pk if p[2] == "down"]
        ttl = lambda rows: ",".join(str(t) for t in sorted({r[3] for r in rows})) or "-"
        macs = f"{up[0][4]} > {up[0][5]}" if up else "-"
        out.append(f"  {point + ' ' + POINTS[point]:22s} {len(up):6d} {len(down):6d}  {ttl(up):8s} {ttl(down):9s} {macs}")
    names = list(seen)
    for direction, order in (("up", names), ("down", names[::-1])):
        for a, b in zip(order, order[1:]):
            first = {p[0]: p[1] for p in seen[a] if p[2] == direction}
            later = {p[0]: p[1] for p in seen[b] if p[2] == direction}
            both = [1e6 * (later[k] - t) for k, t in first.items() if k in later]
            if not first:
                out.append(f"  {direction:4s} {a} -> {b}: nothing to follow")
                continue
            median = f"median {statistics.median(both):7.1f} us" if both else "no packet arrived"
            out.append(f"  {direction:4s} {a} -> {b}: {median}, {len(first) - len(both)} of {len(first)} missing")
    protos = sorted({PROTO.get(p[0][2], str(p[0][2])) for p in seen[names[0]]})
    fragments = sum(1 for p in seen[names[0]] if p[0][4] & 0x3FFF)
    out.append(f"  protocols at {names[0]}: {', '.join(protos) or '-'}; IP fragments: {fragments}")
    return out


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    directory = Path(sys.argv[1])
    lines = [f"Scenario A packets across capture points: {directory.name}"]
    for test in ("icmp", "icmp-1000", "icmp-2000", "http", "tcp", "udp", "fail-closed-port", "fail-no-reply"):
        lines += report(directory, test)
    text = "\n".join(lines) + "\n"
    (directory / "hops.txt").write_text(text, encoding="utf-8")
    print(text)


if __name__ == "__main__":
    main()
