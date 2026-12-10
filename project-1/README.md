# Project 1: Network Deployment, Measurement, and Observability - technical report

Overview: Two software networks were deployed, verified, observed, measured under impairments and diagnosed.
This report summarises them; each section links to the detailed report and its evidence.
LLM assistance was used in script creation and raw data and logs analysis. All provided information was verified.

| | Scenario A | Scenario B |
|---|---|---|
| Network | UE - access router - core router - host - application | 5G standalone: UE - gNB - N3 - UPF - N6 - application |
| Built with | Linux namespaces, veth pairs, Docker (nginx, iperf3) | Docker Compose: Open5GS 2.8.0, UERANSIM 3.3.0, MongoDB, nginx, iperf3 |
| Details | [Scenario A](scenario-a/README.md) | [Scenario B](scenario-b/README.md) |

Both run on one virtual machine (3 CPUs, 6 GB, Debian 13, kernel 6.12, Docker 29).  
Tools: `tcpdump`, `tshark`, `iperf3`, `tc`, Prometheus, Grafana, Python (NumPy, pandas, Matplotlib).

## Deliverables

| Kind | Scenario A | Scenario B |
|---|---|---|
| Deployment | [compose file](scenario-a/docker-compose.yaml), [setup](scenario-a/scripts/setup.sh), [teardown](scenario-a/scripts/teardown.sh), [Komodo stack](scenario-a/komodo_stack.toml) | [compose file](scenario-b/docker-compose.yaml), [environment](scenario-b/.env), [configurations](scenario-b/configs), [Prometheus](scenario-b/prometheus), [Komodo stack](scenario-b/komodo_stack.toml) |
| Test scripts (verify, capture, impair, measure) | [scripts](scenario-a/scripts) | [scripts](scenario-b/scripts), also preflight and monitoring check |
| Analysis code | [per-hop analysis](scenario-a/analysis/step2_hops.py) | [capture reader](scenario-b/analysis/step2_pcap.py), [measurement analysis](scenario-b/analysis/step3_analyze.py), [dashboard check](scenario-b/analysis/check_dashboard.py) |
| Diagrams | [image](scenario-a/docs/scenario-a-topology.drawio.png) | [image](scenario-b/docs/scenario-b-topology.drawio.png) |
| Reports | [Step 2](scenario-a/docs/step2_analysis.md), [Step 3](scenario-a/docs/step3_analysis.md), [bulk TCP](scenario-a/docs/step2_bulk_tcp_analysis.txt) | [Step 2](scenario-b/docs/step2_analysis.md), [Step 3](scenario-b/docs/step3_analysis.md), [monitoring](scenario-b/docs/monitoring.md) |
| Verification output (Step 1) | [output](scenario-a/docs/step1_verification.txt) | [output](scenario-b/docs/step1_verification.txt) |
| Captures and logs | [captures](scenario-a/docs/step2_captures.zip) | [captures](scenario-b/docs/step2_captures.zip), [function logs](scenario-b/docs/step2_logs) |
| Datasets | [runs](scenario-a/docs/step3_runs.csv), [raw data](scenario-a/docs/step3_raw.zip) | [runs](scenario-b/docs/step3_runs.csv), [raw data](scenario-b/docs/step3_raw.zip) |
| Dashboards | - | [measurements](scenario-b/grafana/scenario-b.json), [topology](scenario-b/grafana/scenario-b-topology.json) |

## Key findings

1. **Both paths work end to end**, shown by routes, listening ports, application requests and captures at every hop.
2. **A 20 Mbit/s limit delivers what header overhead predicts.** In Scenario B the 44-byte GTP-U overhead makes N3 deliver less than N6.
3. **The cost of 1 % loss differs strongly:** TCP throughput fell about 20 % in A (round trip below 0.1 ms) and 57 % in B (about 1 ms). The longer round trip is the likely reason; the two setups also differ in other ways.
4. **A retransmission is not proof of a network fault.** Retransmissions came from configured loss, from queue limits, from socket or kernel buffers overflowing on the host, and from data resent that had already arrived.
5. **A loaded rate limit hurts small requests too:** about 50 ms of queueing, and in B packet loss that depended on how the queue's byte limit fits the packet size.

## 1. Scenario A

![Scenario A topology](scenario-a/docs/scenario-a-topology.drawio.png)

### 1.1 Deployment and end-to-end operation
- Subnets 10.0.1.0/24 (UE - access), 10.0.2.0/24 (access - core), 10.0.3.0/24 (core - host), 10.0.4.0/24 (Docker network). Static routes, IP forwarding on both routers, no NAT.
- nginx at 10.0.4.10 (TCP 80), iperf3 at 10.0.4.20 (TCP and UDP 5201).
- `traceroute` shows the three routers before nginx; HTTP returns 200; nginx logs the UE address 10.0.1.10.

Evidence: [verification output](scenario-a/docs/step1_verification.txt).

### 1.2 Traffic and protocol behaviour
- Captures at five points. TTL falls 64, 63, 62, 61 and MAC addresses change at each router; IP addresses and ports do not.
- ICMP: 0 % loss, RTT about 0.08 ms; a 2000-byte ping is sent as two fragments.
- HTTP: handshake, request, 239 B headers and 896 B body, FIN exchange, within 0.43 ms.
- TCP at 20 Mbit/s: no retransmissions. UDP at 10 Mbit/s: 0 of 2591 datagrams lost, jitter 0.017 ms.
- Unsuccessful cases: a closed port answers with RST; a blocked reply direction is located by comparing hops (section 3).

Details: [Step 2 report](scenario-a/docs/step2_analysis.md).

### 1.3 Performance and degradation
7 conditions x 3 repetitions; impairments on the uplink of the access-core or core-host link (mean values).

| Condition | RTT ms | TCP Mbit/s | TCP retr. | UDP loss % (30 Mbit/s offered) | UDP jitter ms | HTTP total ms |
|---|---|---|---|---|---|---|
| baseline | 0.07 | 3011 | 3436 | 0.00 | 0.01 | 0.37 |
| 50 ms delay (access-core / core-host) | 50.2 / 50.2 | 259 / 457 | 1198 / 783 | 0.00 / 0.00 | 0.03 / 0.03 | 101 / 101 |
| 1 % loss | 0.07 / 0.07 | 2366 / 2410 | 20762 / 21194 | 0.94 / 0.96 | 0.03 / 0.01 | 0.35 / 0.35 |
| 20 Mbit/s limit | 0.07 / 0.08 | 19.1 / 19.1 | 9 / 9 | 34.9 / 34.9 | 0.19 / 0.18 | 0.35 / 0.33 |

![Scenario A measurements](scenario-a/docs/step3_plots.png)

- **Delay:** HTTP needs two round trips (101 ms). TCP throughput follows its congestion window; why the window is smaller with the delay on access-core was not established. Retransmissions matched drops in the kernel's receive backlog, not in the delay rule.
- **Loss:** UDP loses the configured share; TCP resends what the rule dropped. One HTTP request in 60 took 1 s (core-host).
- **Rate:** TCP 19.1 and UDP 19.4 Mbit/s equal the limit minus headers. Under load, round trips rose to 51 ms.
- **Location:** matters little on this single path, except for TCP throughput under delay.

Details: [Step 3 report](scenario-a/docs/step3_analysis.md), [dataset](scenario-a/docs/step3_runs.csv).

## 2. Scenario B

![Scenario B topology](scenario-b/docs/scenario-b-topology.drawio.png)

### 2.1 Deployment and end-to-end operation
- Separate Docker networks for radio simulation, N2, N3, N4, SBI, N6 and monitoring ([addresses](scenario-b/README.md#networks)). PLMN 999/70, TAC 1, slice SST 1.
- The UE gets 10.45.0.x on `uesimtun0` and routes the data network through it; this is not its Docker address.
- `verify.sh`: 14 of 14 checks passed, including NG Setup, PFCP association, registration, PDU session, ICMP, HTTP, TCP, UDP, the same request seen inside GTP-U on N3 and plain on N6, and **no reachability with the UPF paused**.

Evidence: [verification output](scenario-b/docs/step1_verification.txt).

### 2.2 Traffic and 5G protocol behaviour
- **Registration** (22.4 ms): cell selection, RRC, registration request, 5G-AKA authentication through AUSF, UDM, UDR and MongoDB, security mode, accept, complete.
- **PDU session** (8.4 ms): NAS request, SMF reads data and policy, PFCP installs the rules in the UPF, tunnel endpoints are exchanged over N2, `uesimtun0` comes up.
- **Interfaces:** N2 (NGAP/SCTP) and N4 (PFCP) carry signalling only; N3 carries user packets inside GTP-U (44 B overhead); N6 carries them as plain IP; the SBI carries HTTP/2 requests between core functions, no user data.
- **User traffic:** ICMP RTT about 1 ms, 0 % loss; HTTP 200 in 1.5 ms; TCP 20.3 Mbit/s with 5 retransmissions (section 3); UDP 10 Mbit/s, 0 lost.

Details: [Step 2 report](scenario-b/docs/step2_analysis.md).

![Ping inside GTP-U on N3](scenario-b/docs/ws_gtpu_n3.png)

*Wireshark, N3: a ping carried inside GTP-U.*

### 2.3 Performance and degradation
7 conditions x 3 repetitions; uplink impaired at the gNB's N3 output or the UPF's N6 output (mean values).

| Condition (N3 / N6) | RTT ms | TCP Mbit/s | TCP retr. | UDP loss % (30 Mbit/s offered) | UDP jitter ms | HTTP total ms (median) |
|---|---|---|---|---|---|---|
| baseline | 1.08 | 405 | 542 | 0.00 | 0.18 | 1.41 |
| 50 ms delay | 51.2 / 51.4 | 39.1 / 38.7 | 172 / 103 | 0.00 / 0.00 | 0.27 / 0.26 | 102 / 102 |
| 1 % loss | 1.12 / 1.05 | 175 / 170 | 1704 / 1608 | 0.99 / 1.03 | 0.20 / 0.40 | 1.51 / 1.53 |
| 20 Mbit/s limit | 1.04 / 1.13 | 18.4 / 19.0 | 9 / 8 | 37.0 / 35.0 | 0.67 / 0.51 | 1.55 / 1.46 |

![Scenario B measurements](scenario-b/docs/step3_plots.png)

**N3 compared with N6**
- Delay and loss: no meaningful difference. Captures show the 50 ms exactly in the impaired section.
- Rate limit: N3 delivers less because the limit counts the tunnel headers (expected 18.8 and 19.4 Mbit/s for UDP, measured 18.6 and 19.4).
- Under load at the limit, 42 of 120 pings were lost on N3 and none on N6. A full queue leaves 36 B free on N3 and 1216 B on N6. In Scenario A, with more free space than a ping needs, no loaded ping was lost either.

**Effect on the application:** delay raises HTTP time from 1.4 to 102 ms; 1 % loss leaves the median unchanged but 2 of 168 requests took about 1 s; a loaded rate limit raises it to about 103 ms. UE and PDU-session state stayed up.

Details: [Step 3 report](scenario-b/docs/step3_analysis.md), [dataset](scenario-b/docs/step3_runs.csv).

### 2.4 Monitoring with Prometheus and Grafana
Prometheus collects from the 5G functions, from exporters inside the UE, gNB and UPF, and from probes sent by the UE through the user plane. Grafana only reads from Prometheus and is not on the traffic path. One dashboard ([JSON](scenario-b/grafana/scenario-b.json)) shows throughput, RTT, probe loss, retransmissions, UE and PDU-session state and application response time, with the active impairment marked; a second ([JSON](scenario-b/grafana/scenario-b-topology.json)) shows the live topology.

![Dashboard during the measurement run](scenario-b/docs/grafana_full_test.png)

![Topology dashboard with a delay on N3](scenario-b/docs/grafana_topology.png)

Details: [monitoring report](scenario-b/docs/monitoring.md).

## 3. Failure diagnosis

### 3.1 Packet loss inside the UPF (found, not introduced; Scenario B)

| Step | Finding |
|---|---|
| Symptom | 5 TCP retransmissions at 20 Mbit/s with no impairment |
| Affected part | the 5 segments appear on N3 and never leave on N6: lost in the UPF |
| Evidence | the segments arrived at the end of a burst; the UPF's `Udp: RcvbufErrors` is 5; `ogstun` dropped none |
| Impact | no data lost to the application; rate unchanged. At full rate (10 s tests), buffer drops at the gNB and UPF were about 540 per run, matching the retransmissions |
| Root cause | the UPF's UDP receive buffer overflowed during bursts (the counter covers the whole namespace; the match with the missing packets ties it to GTP-U) |
| Recovery | TCP resent the segments within about 23 ms. A larger socket buffer is a possible correction, **not tested** |

[Full analysis](scenario-b/docs/step2_analysis.md#5-diagnosis-tcp-retransmissions-without-any-impairment)

![Five segments resent on N3](scenario-b/docs/ws_loss_n3.png)

*Wireshark, N3: five segments (frames 2546-2550) and their retransmissions.*

### 3.2 Replies lost on the return path (introduced on purpose; Scenario A)

| Step | Finding |
|---|---|
| Symptom | 0 of 3 ping replies |
| Affected part | requests reach the server and replies leave it; replies are seen up to the core router and no further |
| Evidence | captures at five points |
| Impact | 100 % loss while present |
| Root cause | `netem loss 100%` on the core router's interface towards the access router |
| Recovery | rule removed; 2 of 2 pings answered |

[Full analysis](scenario-a/docs/step2_analysis.md#3-unsuccessful-communication)

![Requests without replies](scenario-a/docs/ws_noreply_access.png)

*Wireshark, access side of the core router: requests with no replies.*

## 4. What each observation method can and cannot show

| Method | Shows | Does not show |
|---|---|---|
| Packet capture | headers, timing, where a packet was last seen | why a node dropped it |
| `tc`, kernel and socket counters | how many packets were dropped and where | which packets, or when within the test |
| Function and application logs | procedures, decisions, errors | packet loss or timing on the path |
| Container state and health | a process is running | that any interface works |
| Prometheus and Grafana | change over time, relation between signals | short events between 5 s samples; exact throughput |

## 5. Reproducing the work

| Step | Scenario A (`scenario-a/`) | Scenario B (`scenario-b/`) |
|---|---|---|
| Deploy | `docker compose up -d`, `sudo scripts/setup.sh` | `sudo bash scripts/preflight.sh`, `docker compose up -d` |
| Verify | `sudo scripts/verify.sh` | `sudo bash scripts/verify.sh` |
| Capture | `sudo bash scripts/capture.sh` | `sudo bash scripts/capture.sh` |
| Measure | `sudo bash scripts/measure.sh` | `sudo bash scripts/measure.sh` |
| Analyse | `python3 ../scenario-b/analysis/step3_analyze.py results/step3_<time>` | `python3 analysis/step3_analyze.py results/step3_<time>` |

Python packages: [requirements.txt](scenario-b/analysis/requirements.txt). Impairments are applied and removed by each scenario's `scripts/impair.sh`. Scripts write to `results/`, which is not in git; the selected evidence is in eac `docs/` folder, and `step3_raw.zip` there reproduces the dataset.

## 6. Limitations

- One virtual machine carries all functions and traffic: throughput reflects CPU and buffer limits of this host.
- The radio interface is simulated.
- Impairments act on the uplink only; N2, N4 and SBI were not impaired.
- Three repetitions give only a rough measure of spread.
- Scenario A disables segmentation offloads and Scenario B does not, so absolute values are not directly comparable.
- Scenario B's Step 3 captures cover ping and HTTP, not the TCP transfers; its TCP explanations rest on `iperf3` and counters. TCP packet evidence under impairment is from Scenario A.
- Additional effects from kernel backlog bursts and round-trip effect on loss could impact traffic flow.
