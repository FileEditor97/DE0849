# Project 1 - Scenario B: Advanced Software-Based 5G Telecommunications Network

Plan: [PLAN.md](PLAN.md). Current state: deployment files written, **not yet run on the VM**.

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
