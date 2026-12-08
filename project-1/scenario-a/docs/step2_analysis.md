# Scenario A - Step 2: traffic and protocol analysis

Capture with `scripts/capture.sh`. Evidence: [packet captures](step2_captures.zip),
[packets per hop](step2_hops.txt), [decoded traffic](step2_decoded.txt), [command output](step2_traffic_output.txt),
[interfaces](step2_interfaces.txt).  
A separate unthrottled TCP transfer is covered in the
[bulk TCP analysis](step2_bulk_tcp_analysis.txt).

## 1. Observation points and path

| Point | Interface | Position | TTL uplink | TTL downlink |
|---|---|---|---|---|
| P1 | `ue-eth0` (ue) | UE | 64 | 61 |
| P2 | `core-acc` (core) | after the access router | 63 | 62 |
| P3 | `host-core` (host) | after the core router | 62 | 63 |
| P4 | `br-dn` (host) | after host routing | 61 | 64 |
| P5 | `eth0` (server container) | server | 61 | 64 |

- Each of the three routers (access, core, host) lowers the TTL by one and rewrites both MAC addresses.
- P4 and P5 show the same MAC addresses and TTL: the Docker bridge forwards at layer 2.
- IP addresses and ports are the same at all five points, so no NAT is applied. The nginx log records the UE address `10.0.1.10`.
- Median time between neighbouring points for ping packets: 4-14 us uplink, 0-4 us downlink.

## 2. Protocols

| Test | Command (in the UE) | Protocols at P1 | Result |
|---|---|---|---|
| ICMP | `ping -c 10` | ICMP | 10/10, RTT 0.077 ms average |
| ICMP 1000 B | `ping -c 5 -s 1000` | ICMP | 5/5, RTT 0.069 ms |
| ICMP 2000 B | `ping -c 3 -s 2000` | ICMP, ARP, IP fragments | 3/3, RTT 0.096 ms |
| Application | `curl http://10.0.4.10/?step2` | TCP, HTTP | 200, 896 B, total 0.37 ms |
| TCP | `iperf3 -t 3 -b 20M` | TCP | 20.3 Mbit/s, 0 retransmissions |
| UDP | `iperf3 -u -t 3 -b 10M` | UDP (data), TCP (control) | 10.0 Mbit/s, 0/2591 lost, jitter 0.017 ms |

No packet was missing between any two points in these six tests.

### ICMP
Source `10.0.1.10`, destination `10.0.4.10`; echo request (type 8) and reply (type 0) share an identifier, and the sequence number counts 1-10 at one-second intervals. At P1 a reply follows its request after about 50-70 us; at the server the reply leaves about 10 us after the request arrives, so most of the RTT is spent on the path.

With 2000 B of data the packet exceeds the 1500 B MTU and is sent as two fragments: 1500 B, then 548 Bytes at offset 1480 (shown as 185, in units of 8 B). Fragments are forwarded unchanged to the server.

![Fragmented pings in Wireshark](ws_fragments.png)

*Wireshark, P1: each 2000-byte request and reply is split in two; the second fragment has offset 1480. The selected reply arrives with TTL 61.*

### Application traffic (HTTP over TCP, port 34056 to 80), times at P1

| Time us | Direction | Flags | Seq / Ack | Payload B | Meaning |
|---|---|---|---|---|---|
| 0 | UE to server | SYN | 0 / 0 | 0 | connection request |
| 58 | server to UE | SYN, ACK | 0 / 1 | 0 | accepted |
| 66 | UE to server | ACK | 1 / 1 | 0 | handshake complete |
| 124 | UE to server | PSH, ACK | 1 / 1 | 79 | `GET /?step2` |
| 139 | server to UE | ACK | 1 / 80 | 0 | request acknowledged |
| 232 | server to UE | PSH, ACK | 1 / 80 | 239 | response headers |
| 280 | server to UE | PSH, ACK | 240 / 80 | 896 | body, HTTP 200 |
| 360 | UE to server | FIN, ACK | 80 / 1136 | 0 | client closes |
| 419 | server to UE | FIN, ACK | 1136 / 81 | 0 | server closes |
| 423 | UE to server | ACK | 81 / 1137 | 0 | closed |

The server's log line for the same request ([command output](step2_traffic_output.txt)) confirms it at application level.

![HTTP exchange in Wireshark](ws_http.png)

*Wireshark, P1: the 12 packets of the table above. Frame 8 is the 200 OK, reassembled from the 239-byte and 896-byte segments, 156 us after the request.*

### iperf3 TCP (port 5201)
iperf3 opens a control connection (client port 56170) and then a data connection (56180). Data segments carry 1448 B and the acknowledgement number advances in matching 1448 Bytes steps. At 20 Mbit/s there were no retransmissions. The unthrottled case behaves differently (reordering and retransmissions without loss): see the [bulk TCP analysis](step2_bulk_tcp_analysis.txt).

### iperf3 UDP (port 37520 to 5201)
4 B datagram each way opens the stream, then 2591 datagrams with 1448 Bytes of data (UDP length 1456) follow, about 1.2 ms apart. UDP has no acknowledgements: delivery, loss and jitter are measured by the iperf3 server and returned over the TCP control connection.

![Protocol hierarchy of the UDP test](ws_udp_hierarchy.png)

*Wireshark protocol hierarchy, P1: 2593 UDP datagrams and 27 TCP packets of the control connection.*

## 3. Unsuccessful communication

### Closed port
`curl http://10.0.4.10:81/`: the SYN is answered by RST, ACK after 56 us, and curl exits with code 7. The path works and the host answers; no process listens on the port.

![Connection to a closed port](ws_closed_port.png)

*Wireshark, P1: SYN answered by RST, ACK.*

### Failure diagnosis: requests arrive but replies do not
The fault was introduced on purpose by `capture.sh`.

| Step | Finding |
|---|---|
| Symptom | `ping -c 3`: 0 of 3 replies, 100 % loss, exit code 1 |
| Request direction | 3 requests seen at P1, P2, P3, P4 and P5: the uplink works |
| Server | 3 replies leave the server (P5): the server is up and answering |
| Affected part | replies seen at P5, P4 and P3, none at P2 or P1: lost at the core router's output towards the access router |
| Impact | no round trip possible for this traffic while the fault was present |
| Root cause | `tc qdisc add dev core-acc root netem loss 100%` in the core namespace |
| Recovery | rule removed; 2 of 2 pings answered, RTT 0.062 ms |

P2 is on `core-acc` itself. It shows no replies because an outgoing capture happens after the queueing rule has already discarded the packet. The captures therefore place the fault between P3 and the wire at `core-acc`; they cannot by themselves name the rule. The rule's drop counter (`tc -s qdisc show`) confirmed this observation.

![Requests and replies on the host side of the core router](ws_noreply_core.png)

*P3 (`host-core`): each request has a reply.*

![Requests without replies on the access side of the core router](ws_noreply_access.png)

*P2 (`core-acc`): the same requests, "no response found".*

## 4. What each source can show
- **Captures:** where a packet was last seen, headers, flags and timing.
- **Application logs and tool output:** whether the request succeeded from the application's point of view.
- **Neither** shows why a packet was dropped inside a node; that needs `tc` or kernel counters (used in Step 3).
