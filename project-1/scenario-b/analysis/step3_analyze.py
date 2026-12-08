#!/usr/bin/env python3
"""Turn the raw output of scripts/measure.sh into a dataset, summary tables and plots.

Usage: python3 analysis/step3_analyze.py results/step3_<time>
Needs: numpy, pandas, matplotlib (analysis/requirements.txt)

Writes into the same directory: runs.csv, summary.csv, transit.csv, summary.md, plots.png
"""
import json
import re
import sys
from collections import Counter
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np
import pandas as pd

sys.path.insert(0, str(Path(__file__).parent))
sys.dont_write_bytecode = True
import step2_pcap  # capture reader that follows the UE packet through RLS / GTP-U

KINDS = ["baseline", "delay", "loss", "rate"]
LOCATIONS = ["none", "n3", "n6"]
# colour and marker follow the impairment location (palette checked for colour-blind separation)
STYLE = {"none": ("#6b6b6b", "D", "baseline"), "n3": ("#2a78d6", "o", "on N3"), "n6": ("#eb6834", "s", "on N6")}
METRICS = [  # column, title, unit
    ("rtt_avg_ms", "Ping RTT (average)", "ms"),
    ("tcp_mbps", "TCP throughput (received)", "Mbit/s"),
    ("tcp_retransmits", "TCP retransmissions per test", "segments"),
    ("udp_loss_pct", "UDP loss", "%"),
    ("udp_jitter_ms", "UDP jitter", "ms"),
    ("http_total_ms", "HTTP response time (median)", "ms"),
]
TABLE = [("ping_loss_pct", "Ping loss %"), ("rtt_avg_ms", "RTT ms"), ("tcp_mbps", "TCP Mbit/s"),
         ("tcp_retransmits", "TCP retr."), ("udp_mbps", "UDP delivered Mbit/s"), ("udp_loss_pct", "UDP loss %"),
         ("udp_jitter_ms", "UDP jitter ms"), ("http_success_pct", "HTTP ok %"), ("http_connect_ms", "HTTP connect ms"),
         ("http_total_ms", "HTTP total ms"), ("http_total_max_ms", "HTTP worst ms"),
         ("http_size_bytes", "HTTP size B")]
DROPS = [("tcp_retransmits", "TCP retr."), ("tcp_netem_drops", "dropped by tc"), ("tcp_gnb_rcvbuf", "gNB buffer drops"),
         ("tcp_upf_rcvbuf", "UPF buffer drops"), ("tcp_netem_drop_pct", "dropped by tc %")]
UDP_DROPS = [("udp_loss_pct", "UDP loss %"), ("udp_netem_drop_pct", "dropped by tc %"),
             ("udp_gnb_rcvbuf", "gNB buffer drops"), ("udp_upf_rcvbuf", "UPF buffer drops")]
LOADED = [("load_rtt_avg_ms", "RTT ms"), ("load_ping_loss_pct", "ping loss %"), ("load_http_success_pct", "HTTP ok %"),
          ("load_http_total_ms", "HTTP total ms"), ("load_http_total_max_ms", "HTTP worst ms")]


def read_kv(path):
    return dict(line.split("=", 1) for line in path.read_text().splitlines() if "=" in line)


def parse_ping(path):
    text = path.read_text(errors="replace")
    out = {}
    m = re.search(r"(\d+) packets transmitted, (\d+) (?:packets )?received", text)
    if m:
        tx, rx = int(m[1]), int(m[2])
        out.update(ping_tx=tx, ping_rx=rx, ping_loss_pct=100 * (tx - rx) / tx)
    m = re.search(r"= ([\d.]+)/([\d.]+)/([\d.]+)/([\d.]+) ms", text)
    if m:
        out.update(rtt_min_ms=float(m[1]), rtt_avg_ms=float(m[2]), rtt_max_ms=float(m[3]), rtt_mdev_ms=float(m[4]))
    return out


def load_iperf(path):
    text = path.read_text(errors="replace")
    try:
        data = json.loads(text[text.index("{"):text.rindex("}") + 1])
    except ValueError:
        return None, "no JSON"
    return data, data.get("error")


def parse_tcp(path):
    data, error = load_iperf(path)
    if error or not data:
        return {"tcp_error": error}
    end = data["end"]
    return {"tcp_mbps": end["sum_received"]["bits_per_second"] / 1e6,
            "tcp_retransmits": end["sum_sent"].get("retransmits")}


def parse_udp(path):
    data, error = load_iperf(path)
    if error or not data:
        return {"udp_error": error}
    s = data["end"]["sum"]
    delivered = (s["packets"] - s["lost_packets"]) * data["start"]["test_start"]["blksize"] * 8 / s["seconds"]
    return {"udp_datagrams": s["packets"], "udp_loss_pct": s["lost_percent"], "udp_jitter_ms": s["jitter_ms"],
            "udp_mbps": delivered / 1e6}


def parse_http(path):
    rows = [line.split(",") for line in path.read_text().splitlines() if line.count(",") == 5]
    if not rows:
        return {}
    df = pd.DataFrame(rows, columns=["code", "connect", "ttfb", "total", "size", "exit"]).astype(float)
    ok = df[(df.code == 200) & (df.exit == 0)]
    out = {"http_requests": len(df), "http_success_pct": 100 * len(ok) / len(df)}
    if len(ok):
        out.update(http_connect_ms=1000 * ok.connect.median(), http_ttfb_ms=1000 * ok.ttfb.median(),
                   http_total_ms=1000 * ok.total.median(), http_total_max_ms=1000 * ok.total.max(),
                   http_size_bytes=ok["size"].median())
    return out


def parse_counters(path, location):
    df = pd.read_csv(path, names=["test", "when", "where", "name", "value"])
    if df.empty:
        return {}
    wide = df.pivot_table(index=["test", "where", "name"], columns="when", values="value", aggfunc="first")
    delta = (wide["after"] - wide["before"]).to_dict()
    out = {}
    for test in ("tcp", "udp"):
        for where in ("ue", "gnb", "upf"):
            if (test, where, "RcvbufErrors") in delta:
                out[f"{test}_{where}_rcvbuf"] = delta[(test, where, "RcvbufErrors")]
        sent = delta.get((test, location, "qdisc_sent"))
        dropped = delta.get((test, location, "qdisc_dropped"))
        if sent is not None and dropped is not None and sent + dropped > 0:
            out[f"{test}_netem_drop_pct"] = 100 * dropped / (sent + dropped)
            out[f"{test}_netem_drops"] = dropped
    return out


def transit(run_dir, meta):
    """Follow each uplink echo request through ue-tun -> br-n3 -> br-n6 (same host clock)."""
    step2_pcap.UE = bytes(int(x) for x in meta["ue_ip"].split("."))
    seen = {}
    for point in ("ue-tun", "n3", "n6"):
        path = run_dir / f"cap_{point}.pcap"
        if not path.exists():
            return None
        seen[point] = {}
        for ts, direction, key, _ip in step2_pcap.packets(path):
            if direction == "up" and key[0] == "icmp" and key[1] == 8:
                seen[point].setdefault(key, ts)
    # the monitoring probe pings the same server: keep only the test ping (the most frequent ICMP id)
    if seen["ue-tun"]:
        ident = Counter(k[2][:2] for k in seen["ue-tun"]).most_common(1)[0][0]
        seen = {point: {k: t for k, t in v.items() if k[2][:2] == ident} for point, v in seen.items()}
    row = {"requests_ue": len(seen["ue-tun"]), "requests_n3": len(seen["n3"]), "requests_n6": len(seen["n6"])}
    for name, a, b in (("ue_to_n3_ms", "ue-tun", "n3"), ("n3_to_n6_ms", "n3", "n6")):
        times = [1000 * (seen[b][k] - t) for k, t in seen[a].items() if k in seen[b]]
        row[name] = float(np.median(times)) if times else np.nan
    return row


def load(out_dir):
    runs, paths = [], []
    for run_dir in sorted((out_dir / "runs").iterdir()):
        meta = read_kv(run_dir / "meta.txt")
        row = {"rep": int(meta["rep"]), "location": meta["location"], "kind": meta["kind"],
               "udp_offered": meta["udp_rate"], "direction": meta["direction"], "condition": meta["condition"],
               "start_utc": meta.get("start_utc"), "end_utc": meta.get("end_utc")}
        if "end_utc" not in meta:
            print(f"skipped incomplete run: {run_dir.name}")
            continue
        row.update(parse_ping(run_dir / "ping.txt"))
        row.update(parse_http(run_dir / "http.csv"))
        row.update(parse_tcp(run_dir / "tcp.json"))
        row.update(parse_udp(run_dir / "udp.json"))
        row.update(tcp_attempts=int(meta.get("tcp_attempts", 1)), udp_attempts=int(meta.get("udp_attempts", 1)))
        if (run_dir / "ping_load.txt").exists():     # probes sent while the UDP test loaded the link
            row.update({f"load_{k}": v for k, v in parse_ping(run_dir / "ping_load.txt").items()})
            row.update({f"load_{k}": v for k, v in parse_http(run_dir / "http_load.csv").items()})
        row.update(parse_counters(run_dir / "counters.csv", meta["location"]))
        runs.append(row)
        t = transit(run_dir, meta)
        if t:
            paths.append({"location": meta["location"], "kind": meta["kind"], **t})
    return order(pd.DataFrame(runs)), order(pd.DataFrame(paths))


def order(df):
    if df.empty:
        return df
    key = df.kind.map(KINDS.index) * 10 + df.location.map(LOCATIONS.index)
    return df.iloc[np.lexsort((df.get("rep", key), key))].reset_index(drop=True)


def number(x):
    if pd.isna(x):
        return "-"
    return f"{x:.0f}" if abs(x) >= 100 else f"{x:.1f}" if abs(x) >= 10 else f"{x:.2f}"


def md_table(runs, columns):
    columns = [(c, t) for c, t in columns if c in runs]
    lines = ["| Condition | n | " + " | ".join(t for _, t in columns) + " |",
             "|---|---|" + "---|" * len(columns)]
    for (kind, location), g in runs.groupby(["kind", "location"], sort=False):
        cells = []
        for column, _ in columns:
            v = g[column].dropna()
            cells.append("-" if v.empty else number(v.mean()) + (f" ± {number(v.std())}" if len(v) > 1 else ""))
        name = "baseline" if kind == "baseline" else f"{kind} on {location.upper()}"
        lines.append(f"| {name} | {len(g)} | " + " | ".join(cells) + " |")
    return "\n".join(lines)


def plot(runs, path):
    fig, axes = plt.subplots(3, 2, figsize=(11, 11), facecolor="white")
    offset = {"none": 0.0, "n3": -0.17, "n6": 0.17}
    for ax, (column, title, unit) in zip(axes.flat, METRICS):
        ax.set_title(title, loc="left", fontsize=11, color="#191919")
        ax.set_ylabel(unit, color="#555555")
        ax.set_xticks(range(len(KINDS)), KINDS)
        ax.set_xlim(-0.5, len(KINDS) - 0.5)
        ax.spines[["top", "right"]].set_visible(False)
        ax.grid(axis="y", color="#e5e5e5", linewidth=0.8)
        ax.set_axisbelow(True)
        if column not in runs or runs[column].dropna().empty:
            continue
        base = runs.loc[runs.kind == "baseline", column].mean()
        if not pd.isna(base):
            ax.axhline(base, color="#9a9a9a", linewidth=1, linestyle="--")
        for (kind, location), g in runs.groupby(["kind", "location"], sort=False):
            values = g[column].dropna()
            if values.empty:
                continue
            colour, marker, _ = STYLE[location]
            x = KINDS.index(kind) + offset[location]
            jitter = np.linspace(-0.04, 0.04, len(values)) if len(values) > 1 else [0]
            ax.plot(x + np.asarray(jitter), values, marker, color=colour, markersize=6, alpha=0.65, linestyle="none")
            ax.hlines(values.mean(), x - 0.11, x + 0.11, color=colour, linewidth=2.5)
            ax.annotate(number(values.mean()), (x, values.max()), textcoords="offset points", xytext=(0, 7),
                        ha="center", fontsize=8, color="#333333")
        low, high = ax.get_ylim()
        ax.set_ylim(min(0, low), max(high, runs[column].max() * 1.15) or 1)
    handles = [plt.Line2D([], [], color=c, marker=m, linestyle="none", label=label) for c, m, label in STYLE.values()]
    handles.append(plt.Line2D([], [], color="#9a9a9a", linestyle="--", label="baseline mean"))
    fig.legend(handles=handles, loc="upper center", ncol=4, frameon=False, bbox_to_anchor=(0.5, 0.965))
    fig.suptitle("Scenario B: uplink impairments (points: repetitions; bar and number: mean)", fontsize=12, y=0.99)
    fig.tight_layout(rect=(0, 0, 1, 0.945))
    fig.savefig(path, dpi=130)
    plt.close(fig)


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    out = Path(sys.argv[1])
    runs, paths = load(out)
    if runs.empty:
        sys.exit("no complete runs found")
    runs.to_csv(out / "runs.csv", index=False)
    numeric = runs.drop(columns=["rep"]).select_dtypes("number").columns
    runs.groupby(["kind", "location"], sort=False)[list(numeric)].agg(["count", "mean", "std", "min", "max"]) \
        .to_csv(out / "summary.csv")

    errors = [f"- rep {r.rep}, {r.kind} {r.location}: {c} = {getattr(r, c)}"
              for r in runs.itertuples() for c in ("tcp_error", "udp_error")
              if isinstance(getattr(r, c, None), str)]
    text = [f"# Step 3 results: {out.name}", "",
            f"UDP offered rate: {runs.udp_offered.iloc[0]}. Impairments act on the uplink only. "
            "Values are mean ± standard deviation over the repetitions.", "",
            "Conditions:", ""]
    text += [f"- {c}" for c in runs.loc[runs.kind != "baseline", "condition"].unique()]
    text += ["", "## Measurements", "", md_table(runs, TABLE), "",
             "## Where packets were dropped", "",
             "Buffer drops are `Udp: RcvbufErrors` inside the gNB and UPF, separate from the tc impairment.", "",
             "TCP test:", "", md_table(runs, DROPS), "", "UDP test:", "", md_table(runs, UDP_DROPS), ""]
    if "load_rtt_avg_ms" in runs:
        text += ["## Under load", "", "Ping and HTTP sent while the UDP test was running.", "",
                 md_table(runs, LOADED), ""]
    if not paths.empty:
        paths.to_csv(out / "transit.csv", index=False)
        text += ["## Packet-capture correlation (first repetition)", "",
                 "Uplink echo requests followed through `uesimtun0`, `br-n3` and `br-n6`.", "",
                 "| Condition | at UE | at N3 | at N6 | UE to N3 median ms | N3 to N6 median ms |", "|---|---|---|---|---|---|"]
        for r in paths.itertuples():
            name = "baseline" if r.kind == "baseline" else f"{r.kind} on {r.location.upper()}"
            text.append(f"| {name} | {r.requests_ue} | {r.requests_n3} | {r.requests_n6} | "
                        f"{r.ue_to_n3_ms:.3f} | {r.n3_to_n6_ms:.3f} |")
        text.append("")
    retried = [f"- rep {r.rep}, {r.kind} {r.location}: {t} test needed a second attempt"
               for r in runs.itertuples() for t in ("tcp", "udp") if getattr(r, f"{t}_attempts") > 1]
    if retried:
        text += ["## Repeated tests", ""] + retried + [""]
    if errors:
        text += ["## Failed tests", ""] + errors + [""]
    text += ["![Plots](plots.png)", ""]
    (out / "summary.md").write_text("\n".join(text), encoding="utf-8")
    plot(runs, out / "plots.png")
    print("\n".join(text))


if __name__ == "__main__":
    main()
