# Scenario B, Step 3: baseline and degraded network conditions

Run `step3_20261208_144835` (2026-12-08, 14:48 to 15:03 UTC): 7 conditions x 3 repetitions, interleaved, no test had to be repeated.

- Dataset and generated tables: [step3_runs.csv](step3_runs.csv), [step3_summary.md](step3_summary.md), [step3_transit.csv](step3_transit.csv); raw output and captures: [step3_raw.zip](step3_raw.zip)
- Reproduce: unzip `step3_raw.zip` into an empty directory and run `python3 analysis/step3_analyze.py <directory>`; new data: `sudo bash scripts/measure.sh`

## 1. Method

| Condition | Applied to (uplink only) | Setting |
|---|---|---|
| delay | gNB egress on N3, or UPF egress on N6 | `netem delay 50ms limit 100000` |
| loss | same | `netem loss 1% limit 100000` |
| rate | same | `tbf rate 20mbit burst 32kbit latency 50ms` |

Each run: 20 pings (0.2 s apart), 20 HTTP requests (896 B page), 10 s TCP and 10 s UDP (30 Mbit/s offered) with iperf3 3.16.
Ping and HTTP were also sent during the UDP test ("under load"). The monitoring probes stayed on.
Replies travel downlink and were not impaired. N2, N4 and SBI were not impaired.

## 2. Results (mean of 3)

| Condition | RTT ms | TCP Mbit/s | TCP retr. | UDP delivered Mbit/s | UDP loss % | UDP jitter ms | HTTP total ms (median) |
|---|---|---|---|---|---|---|---|
| baseline | 1.08 | 405 | 542 | 30.0 | 0.00 | 0.18 | 1.41 |
| delay N3 | 51.2 | 39.1 | 172 | 29.8 | 0.00 | 0.27 | 102 |
| delay N6 | 51.4 | 38.7 | 103 | 29.8 | 0.00 | 0.26 | 102 |
| loss N3 | 1.12 | 175 | 1704 | 29.7 | 0.99 | 0.20 | 1.51 |
| loss N6 | 1.05 | 170 | 1608 | 29.7 | 1.03 | 0.40 | 1.53 |
| rate N3 | 1.04 | 18.4 | 9 | 18.6 | 37.0 | 0.67 | 1.55 |
| rate N6 | 1.13 | 19.0 | 8 | 19.4 | 35.0 | 0.51 | 1.46 |

All HTTP requests succeeded (status 200, 896 B). Spread per condition is in `step3_summary.md`.

![Measurements per condition](step3_plots.png)

## 3. N3 compared with N6

- **Delay and loss:** no meaningful difference. RTT, TCP and UDP results agree closely.
- **Rate limit:** N3 delivers less, because the limit also counts the tunnel headers (44 B per packet).

| | Frame on N6 / N3 | Expected N6 / N3 Mbit/s | Measured N6 / N3 |
|---|---|---|---|
| UDP (1348 B payload) | 1390 / 1434 B | 19.40 / 18.80 | 19.4 / 18.6 |
| TCP (1348 B payload) | 1414 / 1458 B | 19.07 / 18.49 | 19.0 / 18.4 |

## 4. Effect on the application

| Impairment | Network effect | Application effect |
|---|---|---|
| 50 ms delay | RTT +50 ms; TCP 405 -> 39 Mbit/s | HTTP 1.4 -> 102 ms: handshake and request each cross the delayed uplink once (connect 51 ms) |
| 1 % loss | UDP loses 1 %; TCP 405 -> about 172 Mbit/s | HTTP median unchanged; 2 of 168 requests took about 1.0 s, spent connecting (a lost SYN waits for the 1 s retransmission timeout) |
| 20 Mbit/s limit, link idle | none visible | none: ping and the small page need little bandwidth |
| 20 Mbit/s limit, link loaded | queue full: RTT about 51 ms (the queue's `latency 50ms` bound, unrelated to the delay condition), UDP loses 35 to 37 % | HTTP 2 -> 103 ms |

Under load, the two locations differed:

| Rate limit, under load | N3 | N6 |
|---|---|---|
| Pings lost | 42 of 120 | 0 of 120 |
| HTTP requests over 0.5 s | 8 of 24 | 0 of 24 |

On N3, `tc` dropped 27 to 34 packets more per run than the UDP test lost; on N6, 0 to 4 more. So the extra pings and
HTTP packets were dropped by the N3 queue itself.

The cause is how the queue's byte limit relates to the packet size, not a property of N3 as such. The limit is
129096 B (`tc -raw -d qdisc show`: `limit 129096b`):

| | UDP frame | Frames that fill the queue | Space left | Ping frame | Fits in a full queue |
|---|---|---|---|---|---|
| N3 | 1434 B | 90 (129060 B) | 36 B | 142 B | no |
| N6 | 1390 B | 92 (127880 B) | 1216 B | 98 B | yes |

On N3 a small packet gets in only if it arrives just after a frame has left and before the next one fills the gap.
This calculation agrees with the measurements; it was not tested with another datagram size or queue limit, which
could change or reverse the result.

## 5. Where packets were lost

TCP test, mean per run. Buffer drops are `Udp: RcvbufErrors`, counted inside each network namespace.

| Condition | TCP retr. | Dropped by tc | gNB buffer drops | UPF buffer drops |
|---|---|---|---|---|
| baseline | 542 | - | 216 | 325 |
| delay N3 | 172 | 0 | 30 | 130 |
| delay N6 | 103 | 0 | 56 | 47 |
| loss N3 / N6 | 1704 / 1608 | 1702 / 1609 | 0 | 2 / 0 |
| rate N3 / N6 | 9 / 8 | 9 / 8 | 0 | 0 |

- In 20 of 21 runs, retransmissions equal the counted drops to within one packet. The exception (delay N3, repetition 2:
  115 retransmissions, 78 drops) is unexplained.
- Baseline TCP already loses packets: at about 400 Mbit/s the UDP receive buffers of the gNB and UPF overflow. This
  completes the Step 2 diagnosis and the Phase 3 observation, where the gNB was not yet counted.
- The configured 1 % loss measured 0.99 to 1.04 % in the `tc` counters.
- Larger socket buffers are a possible correction; not tested.

### TCP under delay
After the first second, the congestion window stayed between about 160 and 340 KB, which at 51 ms RTT matches the
39 Mbit/s measured. The receive window was 2.4 to 3.6 MB, so the receiver was not the limit. Slow recovery from the
losses in the first second is the likely cause; the congestion-control behaviour was not examined further.

## 6. Packet-capture correlation

Uplink echo requests of repetition 1, followed through `uesimtun0`, `br-n3` and `br-n6` (median transit time).

| Condition | UE to N3 ms | N3 to N6 ms |
|---|---|---|
| baseline | 0.60 | 0.08 |
| delay on N3 | **50.54** | 0.08 |
| delay on N6 | 0.55 | **50.13** |

The added 50 ms appears in exactly the hop where it was applied.

All uplink packets of the same captures (ping, HTTP and probes), counted at each point:

| Condition | at UE | missing UE to N3 | missing N3 to N6 |
|---|---|---|---|
| baseline | 168 | 0 | 0 |
| loss on N3 | 176 | 2 | 0 |
| loss on N6 | 174 | 0 | 0 |

With loss on N3 the two missing packets disappear at the impaired hop. With loss on N6 none was dropped in this short
sample (about 2 expected). Captures are in `runs/r1_*/` (in `step3_raw.zip`).

## 7. Dashboard and temporal relationship

![Grafana during the run](grafana_20261208_144835.png)

- The impairment timeline shows the 6 conditions in each of the 3 repetitions.
- RTT and HTTP response time rise during the delay conditions; retransmissions rise during the loss conditions.
- A failed HTTP probe (about 14:52:45), a lost ICMP probe (about 14:58) and a 1.1 s HTTP response (about 15:02:45)
  each fall inside a "rate on N3" run (14:52:28, 14:57:27 and 15:02:19 start), matching section 4.
- UE and PDU-session state stayed at 1 throughout: impairing the user plane did not affect the session.
- The RTT panel also rises during some rate-limit runs: the probe then meets the full queue of the UDP test.

## 8. Limitations

- One VM carries all functions and traffic, so results include CPU and buffer limits of this host.
- Uplink only; downlink impairment was not measured.
- 60 pings per condition are too few to measure 1 % loss (ping showed 0 % at idle); UDP and `tc` counters were used.
- UDP jitter is below 1 ms everywhere. It is higher under the rate limit than in any baseline run; other differences
  are within the spread.
- Three repetitions per condition give only a rough measure of spread.
