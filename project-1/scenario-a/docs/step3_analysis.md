# Scenario A - Step 3: baseline and degraded conditions

Full run of 2026-12-08 (18:30-18:46 UTC), `scripts/measure.sh`: 7 conditions x 3 repetitions, interleaved.
Ping 20 probes, HTTP 20 requests, TCP and UDP 10 s each, UDP offered at 30 Mbit/s.

- Dataset and tables: [step3_runs.csv](step3_runs.csv), [step3_summary.md](step3_summary.md),
  [step3_transit.csv](step3_transit.csv), [step3_tcp_evidence.csv](step3_tcp_evidence.csv);
  raw output and captures: [step3_raw.zip](step3_raw.zip)
- Reproduce: unzip `step3_raw.zip` into an empty directory and run
  `python3 ../scenario-b/analysis/step3_analyze.py <directory>`

## Conditions
Applied to the uplink only, either on the access-core link (`acc-core` in the access namespace) or on the core-host
link (`core-host` in the core namespace).

| Condition | Command (`tc qdisc add dev <device> root ...`) |
|---|---|
| baseline | none |
| delay | `netem delay 50ms limit 100000` |
| loss | `netem loss 1% limit 100000` |
| rate | `tbf rate 20mbit burst 32kbit latency 50ms` |

## Results (mean of 3)

| Condition | RTT ms | TCP Mbit/s | TCP retr. | UDP delivered Mbit/s | UDP loss % | UDP jitter ms | HTTP connect ms | HTTP total ms |
|---|---|---|---|---|---|---|---|---|
| baseline | 0.07 | 3011 | 3436 | 30.0 | 0.00 | 0.01 | 0.16 | 0.37 |
| delay, access-core | 50.2 | 259 | 1198 | 29.8 | 0.00 | 0.03 | 50.3 | 101 |
| delay, core-host | 50.2 | 457 | 783 | 29.8 | 0.00 | 0.03 | 50.3 | 101 |
| loss, access-core | 0.07 | 2366 | 20762 | 29.7 | 0.94 | 0.03 | 0.14 | 0.35 |
| loss, core-host | 0.07 | 2410 | 21194 | 29.7 | 0.96 | 0.01 | 0.15 | 0.35 |
| rate, access-core | 0.07 | 19.1 | 9 | 19.4 | 34.9 | 0.19 | 0.14 | 0.35 |
| rate, core-host | 0.08 | 19.1 | 9 | 19.4 | 34.9 | 0.18 | 0.13 | 0.33 |

All HTTP requests succeeded with 896 B. Standard deviations are in [step3_summary.md](step3_summary.md).

![Measurements per condition](step3_plots.png)

## Explanation

### Delay
- RTT rises by the added 50 ms. HTTP takes about two round trips (101 ms): one for the TCP handshake, one for
  request and response. The server delay is unchanged.
- The captures place the delay on the impaired link: UE to core 50.09 ms (access-core case), core to host 50.05 ms
  (core-host case), the other section about 0.013 ms.
- TCP throughput follows the congestion window divided by the RTT. The window was about 1.6-2.0 MB at access-core and
  3.2-3.3 MB at core-host; the receive window (about 3.8 MB) was larger in both. Why the sender settles at a smaller
  window with the delay at access-core was **not established**.
- UDP at 30 Mbit/s is unaffected apart from arriving later.

### Loss
- About 1 % of packets are discarded by the rule, and UDP loses the same share.
- TCP throughput falls by about 21 %. With a round trip below 0.1 ms, lost segments are repaired quickly.
- One HTTP request of 60 in the core-host case took 1.009 s, all of it in connection setup: consistent with a lost
  SYN resent after the initial 1 s timeout.

### Rate limit
- Delivered rates match the limit after header overhead (rate counted on Ethernet frames):
  TCP 20 x 1448/1514 = 19.13 Mbit/s (measured 19.1); UDP 20 x 1448/1490 = 19.44 Mbit/s (measured 19.4).
- UDP offered at 30 Mbit/s therefore loses about 35 %.
- Idle RTT and HTTP time are unchanged: the queue only fills under load.
- Under UDP load, RTT rises to about 51 ms, the time to drain a full queue. The queue limit for these settings is
  129096 B (rate x latency + burst; computed here). It holds 86 frames of 1490 B (128140 B, 51.3 ms at 20 Mbit/s) and
  leaves 956 B free, so a small ping frame (98 B) still fits: 0 of 240 loaded pings were lost.
  This agrees with the queue explanation in [Scenario B](../../scenario-b/docs/step3_analysis.md), where the free
  space on N3 was smaller than a ping and pings were lost.

### Location
Loss and rate limiting give practically the same results at either link, as expected on a single path. Delay differs
in TCP throughput only (see above).

## Why TCP retransmitted

A retransmission does not always mean the network lost a packet. Counters recorded during each TCP test show four
different cases:

| Condition | Retransmissions per run | Matching evidence | Conclusion |
|---|---|---|---|
| baseline | 2517-4903 | no `tc` drops, no kernel backlog drops; duplicate-SACKs equal to 44-73 % of them; reordering detected | many were unnecessary (data arrived twice) |
| delay | 184-1534 | kernel backlog drops (`/proc/net/softnet_stat`) within 0-23 of the count in all six runs | lost in the kernel's receive backlog, not in the `tc` rule |
| loss | 20168-21280 | `tc` drops plus lost retransmissions, within 36 in all six runs | caused by the rule |
| rate | 9 | `tc` drops: 9 in all six runs | caused by the queue limit |

The UDP test under delay showed no backlog drops. A likely reason for the TCP drops is that the delayed TCP segments
are released in bursts larger than the backlog (`net.core.netdev_max_backlog`) can hold. This is an inference: the
setting was not changed to test it.

At 20 Mbit/s, the separate capture shows no missing segments under delay, and under loss every missing segment sent
again (57 of 57 and 42 of 42): [step3_tcp_evidence.csv](step3_tcp_evidence.csv).

## Limitations
- Everything runs on one 3-CPU virtual machine; baseline TCP throughput reflects this host, not a network link.
- Scenario B containers were running, idle, during the run.
- `setup.sh` disables segmentation offloads here; Scenario B does not, and its RTT is about 1 ms. Absolute values of the
  two scenarios are not directly comparable.
- Impairments act on the uplink only. Packet captures come from the first repetition.
- iperf3 versions differ between client (3.18) and server (3.22.1).
