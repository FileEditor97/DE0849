# Phase 3: monitoring check

Run on 2026-12-08 on the lab VM. Raw output: [monitoring_metrics_sample.txt](monitoring_metrics_sample.txt), [step1_verification.txt](step1_verification.txt).

## Result
- All 9 Prometheus targets up; ICMP and HTTP probes successful.
- `verify.sh`: 14 PASS, 0 FAIL, including the paused-UPF test, so adding Prometheus opened no path around the 5G user plane.

## Recovery after a UE restart
`monitoring-check.sh restart`: about one minute after restarting the UE, `ue-probe` and `ue-node` had restarted into
the new namespace, all four UE and UPF exporter and probe targets were up, and both probes succeeded.

## Dashboard evidence
![Grafana dashboard during verify.sh](grafana_light_usage_test.png)

Corrected dashboard (5 s rates, UTC) during `verify.sh` at 13:25:

| Panel | Observed | Reference |
|---|---|---|
| Uplink throughput, N3 and N6 | peak about 360 Mbit/s | iperf3: 427 Mbit/s over 5 s, 311 retransmissions |
| TCP retransmissions and UPF buffer errors | both rise during the TCP test | |
| HTTP probes failed | 8 % for 1 min after the paused-UPF test | one failed probe of 12 |
| UE / PDU-session state, scrape targets | all 1 | |

The panels sample every 5 s, so use iperf3 output, not the panel, for throughput figures.

## Loss inside the UPF and TCP retransmissions
From 13:04 to 13:20 UTC (Prometheus `increase()`):

| Counter | Increase |
|---|---|
| UE TCP retransmitted segments | 410 |
| UPF UDP receive-buffer errors | about 172 (counter 5 -> 177) |

UPF buffer overflow is a source of loss at full TCP rate, matching the Step 2 diagnosis. The drops equal about 40 %
of the retransmissions; the rest is not explained. The gNB, which also receives the user traffic over UDP, is not
monitored, and TCP can retransmit segments that were not lost.

## Probe failure
One HTTP probe failed between 13:04 and 13:20: at 13:08:35, with `context deadline exceeded` in the `ue-probe` log at
13:08:33.7, during the paused-UPF test of that `verify.sh` run. No ICMP probe failed.

## Values read from the first dashboard version
These panels averaged over 30 s, so peaks of short tests are lower than the real rates. Not for use as measurements.

| Panel | Observed |
|---|---|
| Uplink throughput, N3 and N6 | peak 125 Mbit/s (iperf3 reported 404 Mbit/s over 5 s) |
| RTT | average 1.2 ms, peak 3.88 ms |
| Probe loss | 4 points at 8 % (one lost probe in a 1 min window) |
| UE TCP retransmissions | peak 13.7 /s |
| UPF UDP receive-buffer errors | peak 6.88 /s |
| VM CPU | peak 45.5 %, average 9 % |

## Topology dashboard
`grafana/scenario-b-topology.json`, taken with a delay impairment active on N3:

![Topology dashboard](grafana_topology.png)

- The N3 link is marked as impaired; ping RTT reads 50.6 ms and the HTTP probe 102 ms, as in Step 3.
- Average uplink packet size is about 1.45 kB on N3 and 1.40 kB on N6: the GTP-U overhead (44 B) seen in Step 2 and Step 3.
- UDP receive-buffer drops appear mainly at the UPF, with a small number at the gNB.
- 3 registrations with 5 authentication requests and 2 failures. Earlier checks showed one such failure as cause 21
  (sequence-number resynchronisation) with a matching UE log entry.

## Metric and log correlation
AMF `fivegs_amffunction_amf_authfail{cause="21"}` = 1 and 3 authentication requests for 2 registrations match the
`SQN out of range` resynchronisation in the UE log (cause 21 is synch failure).

## Open5GS counters not used
`fivegs_ep_n3_gtp_indatapktn3upf` and `...outdatapktn3upf` stayed 0 while traffic passed, and the SMF session
counters are inconsistent (4 successful creations for 2 requests). Throughput therefore comes from interface counters.
