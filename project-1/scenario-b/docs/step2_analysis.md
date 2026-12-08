# Scenario B - Step 2: traffic observation and 5G protocol behaviour

Capture `step2_20261208_001721`, taken with `scripts/capture.sh` (Open5GS 2.8.0, UERANSIM 3.3.0). Included here: [packet captures](step2_captures.zip), [command output](step2_traffic_output.txt), function logs (step2_logs).
Times in section 2 are seconds within 00:17 UTC (for example 52.375 is 00:17:52.375). Decoded message lists are in [step2_decoded.txt](step2_decoded.txt); cross-point figures come from `analysis/step2_pcap.py`.

## 1. Observation points

| Point | Interface | Endpoints | Protocols |
|---|---|---|---|
| ue-tun | `uesimtun0` in the UE | 10.45.0.2 | inner IP, before encapsulation |
| P1 | br-ran | gNB 10.20.1.10, UE 10.20.1.20 | UERANSIM radio simulation over UDP |
| P2 | br-n2 | gNB 10.20.2.10, AMF 10.20.2.12 | NGAP / SCTP 38412 |
| P3 | br-n3 | gNB 10.20.3.10, UPF 10.20.3.14 | GTP-U / UDP 2152 |
| P4 | br-n4 | SMF 10.20.5.13, UPF 10.20.5.14 | PFCP / UDP 8805 |
| P5 | br-n6 | UPF 10.20.6.14, services | plain IP |
| P6 | nginx `n6` | 10.20.6.20:80 | HTTP / TCP |
| P7 | iperf3 `n6` | 10.20.6.21:5201 | TCP, UDP |
| SBI | br-sbi | core functions .10-.19, MongoDB .20 | HTTP/2 / TCP 7777, MongoDB 27017 |

`tcpdump` reported 0 packets dropped by the kernel in all files. veth offloads were left on.

The UE container's Docker address (10.20.1.20, on `ran`) is not its PDU-session address (10.45.0.2, on `uesimtun0`). The first only carries the simulated radio link; user traffic uses the second.

P1 carries UERANSIM's own radio-link simulation: `10.20.1.20:56360 <-> 10.20.1.10:4997` over UDP. It is not a 3GPP air interface.

Bridge and veth mapping, from [step2_interfaces.txt](step2_interfaces.txt) (collected after the run; the container start times show the core, gNB and UE instances are those started for this capture). Each container interface name equals its network name. MTU is 1500 on all links except `uesimtun0` (1400). 

| Bridge | Container and its host-side veth |
|---|---|
| br-ran | ue `vethb1c9b52`, gnb `veth371eae6` |
| br-n2 | gnb `veth0d77c7e`, amf `veth152e00a` |
| br-n3 | gnb `vethece2d97`, upf `veth46bcc07` |
| br-n4 | smf `veth0d4ae7b`, upf `veth8b2d710` |
| br-n6 | upf `vethedf5e6c`, nginx `veth5e368c3`, iperf3 `veth13acb80` |
| br-sbi | amf `veth0fad1f0`, smf `vethc98fbc0`, nrf `vethc9df427`, scp `veth85265e2`, ausf `vethdc9a7dc`, udm `veth59fc5eb`, udr `vethcbd7038`, pcf `vethedaa7fd`, nssf `vethb6d276f`, bsf `vethb8ded16`, mongodb `veth62583d7` |

## 2. Registration and PDU session

### 2.1 Preconditions
| Time | Event | Evidence |
|---|---|---|
| 29.309 - 34.312 | SMF sends PFCP Association Setup three times; answered by ICMP port unreachable (UPF not yet listening) | P4 |
| 40.310 - 40.311 | PFCP association request and response | P4; UPF log `PFCP associated` |
| 44.092 | SCTP INIT, INIT-ACK, COOKIE-ECHO, COOKIE-ACK | P2 |
| 44.094 | NG Setup Request and Response | P2; gNB log `NG Setup procedure is successful` |

![PFCP on N4](ws_n4_pfcp.png)

*Wireshark, N4: three association requests answered by "port unreachable", then the association, heartbeats, and the session establishment and modification of section 2.3.*

### 2.2 Registration
| Time | From -> to | Message / request | Interface | Evidence |
|---|---|---|---|---|
| 52.369 - 52.370 | UE | PLMN 999/70 selected, cell TAC 1 suitable | radio (simulated) | UE log; gNB log `new signal detected` |
| 52.374 | UE -> gNB | RRC Setup | radio (simulated) | UE and gNB logs |
| 52.375 | gNB -> AMF | InitialUEMessage: Registration request | N2 | P2 |
| 52.376 | AMF -> AUSF | `POST /nausf-auth/v1/ue-authentications` | SBI via SCP | SBI |
| 52.378 | AUSF -> UDM -> UDR | `generate-auth-data`, `authentication-subscription` | SBI | SBI |
| 52.379 | UDR -> MongoDB | subscriber query and reply | TCP 27017 | SBI capture |
| 52.381 | AMF -> UE | Authentication request | N2 / NAS | P2; UE log |
| 52.383 | UE -> AMF | Authentication response | N2 / NAS | P2 |
| 52.383 | AMF -> AUSF -> UDM -> UDR | `5g-aka-confirmation`, `auth-events` | SBI | SBI |
| 52.387 | AMF -> UE | Security mode command | N2 / NAS | P2; UE log `integrity[2] ciphering[0]` |
| 52.388 | UE -> AMF | Security mode complete | N2 / NAS | P2 |
| 52.389 - 52.396 | AMF -> UDM, PCF; UDM, PCF -> UDR | `nudm-uecm` registration, `nudm-sdm` data, `npcf-am-policy-control` | SBI | SBI |
| 52.398 | AMF -> gNB -> UE | InitialContextSetupRequest: Registration accept | N2 | P2; UE log |
| 52.602 | UE -> AMF | Registration complete | N2 / NAS | P2; AMF log |

Request to accept: **22.4 ms**. NAS is readable in the capture because ciphering is 5G-EA0 (none), a lab setting; integrity is protected (algorithm 2). No SQN resynchronisation occurred here: the network sent SQN `0x61`, above the UE's stored `0`, so it was accepted. In Step 1 the network sent SQN `0` against a UE value of `0`, which is not fresh, and a resynchronisation followed.

![NGAP and NAS messages on N2](ws_n2_registration.png)

*Wireshark, N2: NG Setup, registration and PDU session messages. The expanded registration request carries the test subscriber identity with the null protection scheme, so it is readable.*

### 2.3 PDU session: from request to forwarding state
| Time | From -> to | Message / request | Interface | Evidence |
|---|---|---|---|---|
| 52.602 | UE -> AMF | PDU session establishment request | N2 / NAS | P2; UE log |
| 52.603 | AMF -> SMF | `POST /nsmf-pdusession/v1/sm-contexts` | SBI | SBI; SMF log session added |
| 52.603 - 52.607 | SMF -> UDM, PCF; PCF -> BSF | subscription data, session policy, PCF binding | SBI | SBI |
| 52.608 | SMF | assigns UE address 10.45.0.2 | - | SMF log |
| 52.609 | SMF -> UPF, UPF -> SMF | PFCP Session Establishment request / response | N4 | P4; UPF log 52.608: session added, F-SEID, IPv4 10.45.0.2 |
| 52.610 | SMF -> AMF | `namf-comm ... n1-n2-messages` | SBI | SBI |
| 52.610 | AMF -> gNB -> UE | PDUSessionResourceSetupRequest: establishment accept | N2 / NAS | P2; UE log 52.611 accept received |
| 52.611 | gNB -> AMF | PDUSessionResourceSetupResponse | N2 | P2; gNB log `PDU session resource(s) setup` |
| 52.612 | AMF -> SMF -> UPF | `sm-contexts/1/modify`, then PFCP Session Modification | SBI, N4 | SBI; P4; UPF log `gtp_connect() [10.20.3.10]:2152` |
| 52.613 | UE | PDU session establishment successful | - | UE log |
| 52.620 | UE | `uesimtun0` up with 10.45.0.2 | - | UE log |

Request to accept: **8.4 ms**. The chain is: NAS request, SMF decision (data and policy), PFCP rules installed in the UPF, tunnel endpoints exchanged over N2, PFCP modification with the gNB side, TUN interface in the UE. The two PFCP steps match the two directions: the UPF's uplink tunnel is known first; the gNB's downlink tunnel is known only after the gNB replies.

The tunnel identifiers then seen on N3 are TEID `0x00007b00` (uplink, to the UPF) and `0x00000001` (downlink, to the gNB).

## 3. Interfaces

### N2 (NGAP / SCTP)
One SCTP association, 10.20.2.10:59492 - 10.20.2.12:38412, NGAP with payload protocol identifier 60. Besides the 4-way setup it carries DATA, SACK and HEARTBEAT chunks. It is control plane: it carries NGAP and NAS signalling, and no UE IP packets.

### N3 (GTP-U)
Each user packet is carried as `outer IP (gNB <-> UPF) / UDP 2152 / GTP-U + PDU session container / inner IP / TCP, UDP or ICMP`.
Overhead is 44 bytes: 20 IP + 8 UDP + 16 GTP-U (8 base, 4 optional fields, 4 PDU session container). A ping is 142 bytes on N3 and 98 bytes on N6.
The inner packet is only payload to the outer network, so the UE keeps address 10.45.0.2 while transport between gNB and UPF uses 10.20.3.x.

![Ping inside GTP-U on N3](ws_gtpu_n3.png)

*N3: 142 bytes, outer addresses 10.20.3.10 to 10.20.3.14, UDP 2152, TEID 0x00007b00, inner packet from 10.45.0.2.*

![The same ping on N6](ws_ping_n6.png)

*N6: the same packet (identification 0xcd9d) without the tunnel, 98 bytes, TTL one lower.*

### N4 (PFCP)
Association setup, session establishment and session modification (section 2). PFCP programs the UPF's forwarding rules and carries none of the UE's HTTP, TCP or UDP data.

### SBI
| Group | Example | Purpose |
|---|---|---|
| NF discovery and registration | `PUT /nnrf-nfm/v1/nf-instances/{id}`, subscriptions, `nf-status-notify` | functions register with the NRF and are notified of others; requests pass through the SCP |
| Authentication | `nausf-auth`, `nudm-ueau` | verify the subscriber |
| Subscriber data | `nudm-sdm`, `nudr-dr` | read access and session subscription |
| Session and policy | `nsmf-pdusession`, `npcf-am-policy-control`, `npcf-smpolicycontrol`, `nbsf-management` | create the session and apply policy |

No `nnrf-disc` requests appear in the decoded list: discovery is delegated to the SCP.

SBI traffic is signalling between core functions. It carries no UE application payload.

![Service requests between core functions](ws_sbi.png)

*Wireshark, SBI decoded as HTTP/2: authentication and subscriber-data requests. Each appears twice, to the SCP (10.20.4.11) and from the SCP to the destination function.*

## 4. User traffic

Common to all: source 10.45.0.2, protocol hierarchy on N3 `eth / ip / udp / gtp / ip / <protocol>`, on N6 `eth / ip / <protocol>`. Inner TTL falls by 1 across the UPF (the only routed hop).

### 4.1 ICMP (to 10.20.6.20)
| Test | Inner IP size | Sent / received | RTT min / avg / max (ms) | Loss |
|---|---|---|---|---|
| default | 84 B | 10 / 10 | 0.729 / 0.964 / 1.231 | 0 % |
| `-s 1000` | 1028 B | 5 / 5 | 0.839 / 1.047 / 1.224 | 0 % |

Request type 8 and reply type 0 pair by identifier and sequence number.

Median request-to-reply time at each point (default size, 10 samples):

| Point | ms | Difference to next point |
|---|---|---|
| ue-tun | 0.924 | about 0.45 ms in the UE |
| P1 | 0.475 | about 0.33 ms in the gNB |
| P3 | 0.141 | about 0.12 ms in the UPF |
| P5 | 0.020 | about 0.006 ms on the bridge |
| P6 | 0.014 | server reply time |

### 4.2 HTTP (application)
`10.45.0.2:36326 -> 10.20.6.20:80`, `GET /?step2-...`, response `200 OK`, 896-byte body, 12 packets.

| Order | Direction | Segment (relative numbers) |
|---|---|---|
| 1-3 | up, down, up | SYN (MSS 1360), SYN/ACK (MSS 1460), ACK |
| 4 | up | PSH/ACK `GET`, seq 1, 95 B |
| 5 | down | ACK 96 |
| 6-7 | down | `200 OK` headers (239 B), then body (896 B) |
| 8-9 | up | ACK 240, ACK 1136 |
| 10-12 | up, down, up | FIN/ACK, FIN/ACK, ACK 1137 |

Timing from `curl`: TCP connect 0.770 ms, first byte 1.408 ms, total 1.531 ms. All 12 packets appear at every point, so the response is supported by IP, TCP and 5G user-plane evidence.

### 4.3 TCP (iperf3, 3 s, limited to 20 Mbit/s)
Control connection from port 40354 and data connection from port 40364, both to 10.20.6.21:5201. Three-way handshake (SYN with MSS 1360, SYN/ACK 0.13 ms later on N3, ACK), then PSH/ACK data acknowledged cumulatively. Window scale 7, SACK permitted, timestamps in use, 1348-byte data segments. Result: 7.25 MB, 20.3 Mbit/s, 5 retransmissions.

### 4.4 UDP (iperf3, 3 s, 10 Mbit/s offered)
`10.45.0.2:34266 -> 10.20.6.21:5201`, 2782 datagrams of 1348 B payload (1376 B inner IP), median spacing 0.99 ms, maximum 7.3 ms. A TCP connection carries the iperf3 control messages. Result: 10.0 Mbit/s, 0 lost, jitter 0.048 ms. All datagrams appear at every point.

UDP has no sequence numbers, acknowledgements or retransmission of its own. iperf3 numbers the datagrams in the payload to count losses; a lost datagram is not sent again.

## 5. Diagnosis: TCP retransmissions without any impairment

**Symptom.** iperf3 reported 5 retransmissions in the first second, although no impairment was configured and the rate was only 20 Mbit/s.

**Location.**
| Point | Uplink TCP-test packets | Segments seen twice |
|---|---|---|
| ue-tun | 5708 | 5 |
| P1 | 5708 | 5 |
| P3 (N3) | 5708 | 5 |
| P5 (N6) | 5703 | 0 |
| P7 | 5703 | 0 |

Five originals arrived on N3 and never left on N6: they were lost inside the UPF.

**Packet evidence.** The five segments are consecutive (relative sequence 2484698 - 2490406) and passed N3 together at 00:18:31.276 UTC, at the end of a burst: 98 uplink packets in the preceding 1 ms.

**System evidence** (UPF network namespace, read after the capture):
```
Udp: InDatagrams NoPorts InErrors OutDatagrams RcvbufErrors SndbufErrors ...
Udp: 8625        3       5        1960         5            0
ogstun RX: 8522 packets, 0 dropped
```
These counters belong to this run's UPF namespace: `NoPorts = 3` matches the three PFCP requests answered with port unreachable in section 2.1. `RcvbufErrors = 5` equals the number of lost segments. `ogstun` received 8522 packets, exactly the number of uplink packets seen on N6 in all traffic tests (10 + 5 + 7 + 5703 + 2797), and dropped none.

**Root cause.** The UPF's UDP receive buffer overflowed during a burst: the user-space UPF did not read GTP-U datagrams from the socket fast enough. The counter is per namespace, not per socket; attributing it to the GTP-U socket (port 2152) rests on the exact match with the missing GTP-U packets.

**Recovery.** TCP repaired the loss by itself. The last of the five segments was resent first, 20.6 ms after the original; its selective acknowledgement (SACK) exposed the gap and the other four followed within about 2 ms. This pattern is consistent with a Linux tail loss probe.

**Impact.** No data was lost to the application; the achieved rate stayed at the 20 Mbit/s limit.

**Not tested.** A larger socket buffer (`net.core.rmem_max` / `rmem_default`) as a correction. This also affects Step 3: some retransmissions belong to the baseline and must not be attributed to an impairment.

![Five segments sent and resent on N3](ws_loss_n3.png)

*N3: frames 2546-2550 are the five originals; they are resent as frames 2554, 2556, 2558, 2559 and 2562. The first resend follows its original by 18.1 ms here (20.6 ms measured at the UE, which sent the original earlier).*

![The segments arriving once on N6](ws_loss_n6.png)

*N6: the segments arrive only once. Wireshark flags four as retransmissions; the fifth (frame 2551, sequence 2490090) arrived first and is not flagged.*

## 6. How the evidence shows working or failed communication

| Question | Working | Failed (observed examples) |
|---|---|---|
| Is the peer listening? | request answered | PFCP answered by ICMP port unreachable (2.1) |
| Can the core serve a UE? | accept messages, SBI requests answered | HTTP 504 and Registration reject |
| Was a packet forwarded? | present at both sides of a function | present on N3, absent on N6 (section 5) |
| Does traffic really use the 5G path? | request inside GTP-U on N3 and plain on N6 | with the UPF paused, the UE cannot reach nginx ([Step 1](step1_verification.txt)) |

## 7. Limitations
- Limited amount of runs performed; tests must be made for several hours and with multiple subscribers utilizing the services.
- The radio interface is simulated, so P1 says nothing about real radio behaviour.
- The 20 Mbit/s TCP test and 128-byte snap length are for protocol observation, not performance measurement.
- Capture points on one host share a same CPU clock; each capture itself adds some load.
