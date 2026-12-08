# Project 1 - Scenario A: Software-Based Telecommunications Network
## Results
- [Step 1 verification](docs/step1_verification.txt)
- [Step 2: traffic and protocol analysis, failure diagnosis](docs/step2_analysis.md)
- [Step 3: baseline and degraded conditions](docs/step3_analysis.md)
- Step 2 evidence: [bulk TCP analysis](docs/step2_bulk_tcp_analysis.txt), [packets per hop](docs/step2_hops.txt),
  [decoded traffic](docs/step2_decoded.txt), [command output](docs/step2_traffic_output.txt),
  [interfaces](docs/step2_interfaces.txt), [packet captures](docs/step2_captures.zip)

## Run order
```
git clone https://github.com/FileEditor97/DE0849.git
cd DE0849/project-1/scenario-a
docker compose -f docker-compose.yaml up -d
chmod +x scripts/*.sh
sudo scripts/setup.sh
```
### Verify setup
```
sudo scripts/verify.sh
```
All results are placed in `verify/` directory.
### Teardown setup
```
sudo scripts/teardown.sh
```
## Traffic capture (Step 2)
```
sudo bash scripts/capture.sh
python3 analysis/step2_hops.py results/step2_<time>
```
ICMP (three sizes), HTTP, TCP and UDP, plus two unsuccessful cases, captured at:
P1 `ue-eth0`, P2 `core-acc`, P3 `host-core`, P4 `br-dn`, P5 server `eth0`.
The case `fail-no-reply` drops all replies in the core for a few seconds and then removes the rule.

## Measurements (Step 3)
```
sudo bash scripts/measure.sh quick      # short check, about 4 min
sudo bash scripts/measure.sh            # 3 repetitions x 7 conditions, about 20 min
python3 ../scenario-b/analysis/step3_analyze.py results/step3_<time>   # numpy, pandas, matplotlib
```
Conditions are the same as in Scenario B, applied to the uplink on `access-core` (access egress) or `core-host`
(core egress): +50 ms delay, 1 % loss, 20 Mbit/s limit. `scripts/impair.sh` applies or clears one condition by hand.
`setup.sh` disables segmentation offloads on the veth links (Scenario B does not), so compare absolute throughput
between the scenarios with care.

## Networking
### Topology

![Scenario A topology](images/scenario-a-topology.drawio.png)

### Links

| Link          | Subnet      | Endpoint           |
|---------------|-------------|--------------------|
| ue-access     | 10.0.1.0/24 | ue .10, access .1  |
| access-core   | 10.0.2.0/24 | access .1, core .2 |
| core-host     | 10.0.3.0/24 | core .1, host .2   |
| Docker bridge | 10.0.4.0/24 | gateway .1 (host)  |

### Namespaces
- ue - UE/Client
- access - Access Router
- core - Core/Gateway
- (Docker) host - Data network / Host

### Forwarding enabled
- access (down to UE and up to Core)
- core (down to Access Router and up to Host)

## Docker
Docker Compose builds nginx and iperf3 services.  
nginx - 10.0.4.10/24, 80 TCP  
iperf3 - 10.0.4.20/24, 5201 TCP/UDP
