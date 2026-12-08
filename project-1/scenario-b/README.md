# Project 1 - Scenario B: Advanced Software-Based 5G Telecommunications Network

Deployment, traffic analysis, monitoring and measurements of a 5G standalone lab (Open5GS, UERANSIM).

## Topology

![Scenario B topology](docs/scenario-b-topology.drawio.png)

## Results
- [Step 1 verification](docs/step1_verification.txt)
- [Step 2: traffic and protocol analysis](docs/step2_analysis.md)
- [Step 3: baseline and degraded conditions](docs/step3_analysis.md)
- [Monitoring check and dashboard](docs/phase3_monitoring.md)

## Requirements
Linux VM with SCTP and TUN support, Docker, Compose, tcpdump.

## One-time host preparation
On the VM (containers cannot do this):
```
sudo bash scripts/preflight.sh
```

## Deploy
```
docker compose up -d
docker compose down        # add -v to delete the subscriber database
```

## Verify
Run on the VM from your own checkout of this repository
```
sudo bash scripts/verify.sh
```
Output is saved to `results/`, or to `$RESULTS_DIR` if set.

## Capture (Step 2)
```
sudo bash scripts/capture.sh            # startup procedures + user traffic
sudo bash scripts/capture.sh startup    # registration and PDU session only
sudo bash scripts/capture.sh traffic    # ICMP, HTTP, TCP, UDP only
```
`startup` and the default mode restart the UE, gNB and core functions, so the stack is briefly unavailable.
Output goes to `results/step2_<time>/`: pcaps, container logs, `summary.txt`, and `decoded.txt` if `tshark` is installed.

| Point | Location |
|---|---|
| ue-tun | `uesimtun0` in the UE (before encapsulation) |
| P1 | br-ran (UE - gNB) |
| P2 | br-n2 (NGAP/SCTP) |
| P3 | br-n3 (GTP-U) |
| P4 | br-n4 (PFCP) |
| P5 | br-n6 (data network) |
| P6 | nginx interface |
| P7 | iperf3 interface |
| sbi | br-sbi (HTTP/2, port 7777) |

In Wireshark: use "Decode As" HTTP2 for TCP port 7777, and enable the NAS-5GS option to decode 5G-EA0 messages.

## Monitoring (Phase 3)

| Service | Runs | Provides |
|---|---|---|
| prometheus | own container, published on port 9090 | stores all metrics for 30 days |
| pushgateway | own container | values pushed by scripts |
| ue-probe | inside the UE namespace | ping and HTTP probes through the 5G user plane |
| ue-node | inside the UE namespace | TCP retransmissions, interface counters |
| gnb-node | inside the gNB namespace | link rates, UDP receive-buffer errors |
| upf-node | inside the UPF namespace | n3/n6 throughput, UDP receive-buffer errors, VM CPU |

Check on the VM: `sudo bash scripts/monitoring-check.sh restart` (writes `results/metrics_sample.txt`).

Setup in Grafana:
1. Add a Prometheus data source: `http://<VM address>:9090` (check the address with `hostname -I`). Save & test.
2. Dashboards > New > Import, upload [grafana/scenario-b.json](grafana/scenario-b.json) and select that data source.
3. Import [grafana/scenario-b-topology.json](grafana/scenario-b-topology.json) the same way: a live topology
   (canvas panel) plus tunnel overhead, buffer drops, packet rates and control-plane counters.

Check that every dashboard query returns data: `python3 analysis/check_dashboard.py grafana/*.json` (on the VM).

Notes:
- The dashboard shows UTC, like the logs and captures. Throughput and retransmission panels show the rate between the last two samples (5 s).
- Prometheus has no authentication; keep port 9090 on the lab network only.
- The probes add one ping and one HTTP request every 5 s of background traffic on the user plane.
- After editing `prometheus/*.yml`, restart the service that mounts it.
- Impairment markers use the metric `lab_impairment{location,kind}`. The Pushgateway never expires values, so any script that sets one must delete it again, also when interrupted.

## Measurements (Step 3)

```bash
sudo bash scripts/measure.sh quick     # short check of the mechanics, about 3-4 min
sudo bash scripts/measure.sh           # 3 repetitions x 7 conditions, about 15-20 min
python3 analysis/step3_analyze.py results/step3_<time>     # needs numpy, pandas, matplotlib
```

For the analysis on Debian: `sudo apt install python3-pandas python3-matplotlib`. Elsewhere: `pip install -r analysis/requirements.txt`.

| Condition | Applied to (uplink only) | tc setting |
|---|---|---|
| baseline | - | none |
| delay, N3 or N6 | gNB `n3` egress, or UPF `n6` egress | `netem delay 50ms limit 100000` |
| loss, N3 or N6 | same | `netem loss 1% limit 100000` |
| rate, N3 or N6 | same | `tbf rate 20mbit burst 32kbit latency 50ms` |

- Each run: ping (20 echoes, 0.2 s apart), HTTP (20 requests), TCP iperf3 (10 s), UDP iperf3 (10 s, offered 30 Mbit/s).
- During the UDP test, ping and HTTP also run, to show the effect on an application while the link is loaded.
- Saved per run: raw tool output, tc and socket-buffer drop counters, and (first repetition) captures of ping and HTTP at `uesimtun0`, `br-n3`, `br-n6`.
- `scripts/impair.sh` applies or clears one condition by hand, and marks it on the Grafana dashboard.
- Do not use the stack for other things during a run. The monitoring probes stay on.

## Networks

| Network | Bridge | Subnet | Members (last octet) |
|---|---|---|---|
| ran | br-ran | 10.20.1.0/24 | gNB .10, UE .20 |
| n2 | br-n2 | 10.20.2.0/24 | gNB .10, AMF .12 |
| n3 | br-n3 | 10.20.3.0/24 | gNB .10, UPF .14 |
| sbi | br-sbi | 10.20.4.0/24 | NRF .10, SCP .11, AMF .12, SMF .13, UDR .14, UDM .15, AUSF .16, PCF .17, NSSF .18, BSF .19, MongoDB .20, provision .21 |
| n4 | br-n4 | 10.20.5.0/24 | SMF .13, UPF .14 |
| n6 | br-n6 | 10.20.6.0/24 | UPF .14, nginx .20 (80), iperf3 .21 (5201) |

UE pool 10.45.0.0/16. All networks except `n6` are Docker `internal`; only Prometheus publishes a port; UE traffic is not NATed.
The `obs` network (br-obs, 10.20.7.0/24: Prometheus .30, Pushgateway .31) is not internal; Prometheus also has address .30 on `ran`, `sbi` and `n4`.

PLMN 999/70, TAC 1 and slice SST 1 are set in `configs/`; subscriber IMSI and keys in `.env`.
