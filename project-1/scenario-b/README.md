# Project 1 - Scenario B: Advanced Software-Based 5G Telecommunications Network

Plan: [PLAN.md](PLAN.md). Current state: deployed and verified on the VM (see `results/`); Step 2 captures next.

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

## Networks

| Network | Bridge | Subnet | Members (last octet) |
|---|---|---|---|
| ran | br-ran | 10.20.1.0/24 | gNB .10, UE .20 |
| n2 | br-n2 | 10.20.2.0/24 | gNB .10, AMF .12 |
| n3 | br-n3 | 10.20.3.0/24 | gNB .10, UPF .14 |
| sbi | br-sbi | 10.20.4.0/24 | NRF .10, SCP .11, AMF .12, SMF .13, UDR .14, UDM .15, AUSF .16, PCF .17, NSSF .18, BSF .19, MongoDB .20, provision .21 |
| n4 | br-n4 | 10.20.5.0/24 | SMF .13, UPF .14 |
| n6 | br-n6 | 10.20.6.0/24 | UPF .14, nginx .20 (80), iperf3 .21 (5201) |

UE pool 10.45.0.0/16. All networks except `n6` are Docker `internal`; no ports are published and UE traffic is not NATed.

PLMN 999/70, TAC 1 and slice SST 1 are set in `configs/`; subscriber IMSI and keys in `.env`.
