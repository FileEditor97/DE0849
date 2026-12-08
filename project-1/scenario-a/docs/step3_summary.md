# Step 3 results: step3_20261208_183054

UDP offered rate: 30M. Impairments act on the uplink only. Values are mean ± standard deviation over the repetitions.

Conditions:

- uplink on access-core (access egress, acc-core): netem delay 50ms limit 100000
- uplink on core-host (core egress, core-host): netem delay 50ms limit 100000
- uplink on access-core (access egress, acc-core): netem loss 1% limit 100000
- uplink on core-host (core egress, core-host): netem loss 1% limit 100000
- uplink on access-core (access egress, acc-core): tbf rate 20mbit burst 32kbit latency 50ms
- uplink on core-host (core egress, core-host): tbf rate 20mbit burst 32kbit latency 50ms

## Measurements

| Condition | n | Ping loss % | RTT ms | TCP Mbit/s | TCP retr. | UDP delivered Mbit/s | UDP loss % | UDP jitter ms | HTTP ok % | HTTP connect ms | HTTP total ms | HTTP worst ms | HTTP size B |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| baseline | 3 | 0.00 ± 0.00 | 0.07 ± 0.01 | 3011 ± 34.1 | 3436 ± 1284 | 30.0 ± 0.00 | 0.00 ± 0.00 | 0.01 ± 0.00 | 100 ± 0.00 | 0.16 ± 0.02 | 0.37 ± 0.05 | 0.67 ± 0.24 | 896 ± 0.00 |
| delay on access-core | 3 | 0.00 ± 0.00 | 50.2 ± 0.02 | 259 ± 38.3 | 1198 ± 334 | 29.8 ± 0.00 | 0.00 ± 0.00 | 0.03 ± 0.01 | 100 ± 0.00 | 50.3 ± 0.04 | 101 ± 0.05 | 101 ± 0.02 | 896 ± 0.00 |
| delay on core-host | 3 | 0.00 ± 0.00 | 50.2 ± 0.01 | 457 ± 13.3 | 783 ± 549 | 29.8 ± 0.00 | 0.00 ± 0.00 | 0.03 ± 0.01 | 100 ± 0.00 | 50.3 ± 0.02 | 101 ± 0.04 | 101 ± 0.23 | 896 ± 0.00 |
| loss on access-core | 3 | 1.67 ± 2.89 | 0.07 ± 0.01 | 2366 ± 59.8 | 20762 ± 544 | 29.7 ± 0.02 | 0.94 ± 0.08 | 0.03 ± 0.04 | 100 ± 0.00 | 0.14 ± 0.00 | 0.35 ± 0.02 | 0.46 ± 0.13 | 896 ± 0.00 |
| loss on core-host | 3 | 1.67 ± 2.89 | 0.07 ± 0.01 | 2410 ± 8.34 | 21194 ± 121 | 29.7 ± 0.01 | 0.96 ± 0.04 | 0.01 ± 0.00 | 100 ± 0.00 | 0.15 ± 0.03 | 0.35 ± 0.03 | 338 ± 582 | 896 ± 0.00 |
| rate on access-core | 3 | 0.00 ± 0.00 | 0.07 ± 0.00 | 19.1 ± 0.00 | 9.00 ± 0.00 | 19.4 ± 0.00 | 34.9 ± 0.01 | 0.19 ± 0.00 | 100 ± 0.00 | 0.14 ± 0.00 | 0.35 ± 0.02 | 0.56 ± 0.19 | 896 ± 0.00 |
| rate on core-host | 3 | 0.00 ± 0.00 | 0.08 ± 0.01 | 19.1 ± 0.00 | 9.00 ± 0.00 | 19.4 ± 0.00 | 34.9 ± 0.00 | 0.18 ± 0.02 | 100 ± 0.00 | 0.13 ± 0.00 | 0.33 ± 0.00 | 0.57 ± 0.20 | 896 ± 0.00 |

## Where packets were dropped

Buffer drops are `Udp: RcvbufErrors` counted inside each network namespace, separate from the tc impairment.

TCP test:

| Condition | n | TCP retr. | dropped by tc | server buffer drops | dropped by tc % |
|---|---|---|---|---|---|
| baseline | 3 | 3436 ± 1284 | - | 0.00 ± 0.00 | - |
| delay on access-core | 3 | 1198 ± 334 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 |
| delay on core-host | 3 | 783 ± 549 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 |
| loss on access-core | 3 | 20762 ± 544 | 20557 ± 558 | 0.00 ± 0.00 | 1.00 ± 0.00 |
| loss on core-host | 3 | 21194 ± 121 | 20959 ± 112 | 0.00 ± 0.00 | 1.00 ± 0.00 |
| rate on access-core | 3 | 9.00 ± 0.00 | 9.00 ± 0.00 | 0.00 ± 0.00 | 0.05 ± 0.00 |
| rate on core-host | 3 | 9.00 ± 0.00 | 9.00 ± 0.00 | 0.00 ± 0.00 | 0.05 ± 0.00 |

UDP test:

| Condition | n | UDP loss % | dropped by tc % | server buffer drops |
|---|---|---|---|---|
| baseline | 3 | 0.00 ± 0.00 | - | 0.00 ± 0.00 |
| delay on access-core | 3 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 |
| delay on core-host | 3 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 |
| loss on access-core | 3 | 0.94 ± 0.08 | 0.94 ± 0.08 | 0.00 ± 0.00 |
| loss on core-host | 3 | 0.96 ± 0.04 | 0.96 ± 0.04 | 0.00 ± 0.00 |
| rate on access-core | 3 | 34.9 ± 0.01 | 34.8 ± 0.01 | 0.00 ± 0.00 |
| rate on core-host | 3 | 34.9 ± 0.00 | 34.7 ± 0.00 | 0.00 ± 0.00 |

Kernel TCP counters during the TCP test:

| Condition | n | TCP retr. | kernel backlog drops | server backlog drops | server receive-queue drops | server out-of-order drops | server buffer pruning | duplicate-SACKs received | out-of-order duplicate-SACKs | reordering detected | lost retransmissions | spurious timeouts |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| baseline | 3 | 3436 ± 1284 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 1957 ± 309 | 0.00 ± 0.00 | 2519 ± 1431 | 19.0 ± 32.9 | 0.00 ± 0.00 |
| delay on access-core | 3 | 1198 ± 334 | 1200 ± 333 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 1113 ± 69.6 | 0.00 ± 0.00 | 0.00 ± 0.00 |
| delay on core-host | 3 | 783 ± 549 | 791 ± 559 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 2.00 ± 3.46 | 0.00 ± 0.00 | 5500 ± 1796 | 0.00 ± 0.00 | 0.00 ± 0.00 |
| loss on access-core | 3 | 20762 ± 544 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 102 ± 14.6 | 0.67 ± 1.15 | 53.0 ± 12.1 | 209 ± 16.3 | 0.00 ± 0.00 |
| loss on core-host | 3 | 21194 ± 121 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 91.7 ± 9.29 | 0.00 ± 0.00 | 41.0 ± 9.64 | 217 ± 8.33 | 0.00 ± 0.00 |
| rate on access-core | 3 | 9.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 1.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 |
| rate on core-host | 3 | 9.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 1.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 |

## Under load

Ping and HTTP sent while the UDP test was running.

| Condition | n | RTT ms | ping loss % | HTTP ok % | HTTP total ms | HTTP worst ms |
|---|---|---|---|---|---|---|
| baseline | 3 | 0.05 ± 0.01 | 0.00 ± 0.00 | 100 ± 0.00 | 0.35 ± 0.01 | 0.52 ± 0.15 |
| delay on access-core | 3 | 50.1 ± 0.00 | 0.00 ± 0.00 | 100 ± 0.00 | 100 ± 0.04 | 101 ± 0.52 |
| delay on core-host | 3 | 50.1 ± 0.00 | 0.00 ± 0.00 | 100 ± 0.00 | 100 ± 0.02 | 101 ± 0.04 |
| loss on access-core | 3 | 0.04 ± 0.00 | 1.67 ± 2.89 | 100 ± 0.00 | 0.35 ± 0.01 | 0.61 ± 0.05 |
| loss on core-host | 3 | 0.04 ± 0.00 | 1.67 ± 1.44 | 100 ± 0.00 | 0.36 ± 0.01 | 0.60 ± 0.15 |
| rate on access-core | 3 | 51.0 ± 0.04 | 0.00 ± 0.00 | 100 ± 0.00 | 102 ± 0.10 | 103 ± 0.13 |
| rate on core-host | 3 | 50.9 ± 0.02 | 0.00 ± 0.00 | 100 ± 0.00 | 102 ± 0.05 | 103 ± 0.05 |

## Packet-capture correlation (first repetition)

Uplink echo requests followed through the capture points `ue`, `core`, `host`.

| Condition | at UE | at core | at host | UE to core median ms | core to host median ms |
|---|---|---|---|---|---|
| baseline | 20 | 20 | 20 | 0.013 | 0.004 |
| delay on access-core | 20 | 20 | 20 | 50.093 | 0.013 |
| delay on core-host | 20 | 20 | 20 | 0.013 | 50.053 |
| loss on access-core | 20 | 20 | 20 | 0.014 | 0.004 |
| loss on core-host | 20 | 20 | 20 | 0.013 | 0.006 |
| rate on access-core | 20 | 20 | 20 | 0.014 | 0.004 |
| rate on core-host | 20 | 20 | 20 | 0.013 | 0.005 |

## TCP packet evidence (first repetition)

3 s transfer at 20 Mbit/s, uplink data segments at the first and last capture point.

| Condition | sent | arrived | missing | sent again | duplicate ACKs at the UE |
|---|---|---|---|---|---|
| baseline | 5286 | 5286 | 0 | 0 | 0 |
| delay on access-core | 5285 | 5285 | 0 | 0 | 2 |
| delay on core-host | 5284 | 5284 | 0 | 0 | 6 |
| loss on access-core | 5343 | 5286 | 57 | 57 | 143 |
| loss on core-host | 5328 | 5286 | 42 | 42 | 142 |
| rate on access-core | 5105 | 5099 | 6 | 7 | 227 |
| rate on core-host | 5106 | 5100 | 6 | 7 | 227 |

![Plots](step3_plots.png)
