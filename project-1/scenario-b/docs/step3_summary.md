# Step 3 results: step3_20261208_144835

UDP offered rate: 30M. Impairments act on the uplink only. Values are mean ± standard deviation over the repetitions.

Conditions:

- uplink on n3 (gnb egress): netem delay 50ms limit 100000
- uplink on n6 (upf egress): netem delay 50ms limit 100000
- uplink on n3 (gnb egress): netem loss 1% limit 100000
- uplink on n6 (upf egress): netem loss 1% limit 100000
- uplink on n3 (gnb egress): tbf rate 20mbit burst 32kbit latency 50ms
- uplink on n6 (upf egress): tbf rate 20mbit burst 32kbit latency 50ms

## Measurements

| Condition | n | Ping loss % | RTT ms | TCP Mbit/s | TCP retr. | UDP delivered Mbit/s | UDP loss % | UDP jitter ms | HTTP ok % | HTTP connect ms | HTTP total ms | HTTP worst ms | HTTP size B |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| baseline | 3 | 0.00 ± 0.00 | 1.08 ± 0.03 | 405 ± 15.2 | 542 ± 97.1 | 30.0 ± 0.00 | 0.00 ± 0.00 | 0.18 ± 0.20 | 100 ± 0.00 | 0.76 ± 0.10 | 1.41 ± 0.05 | 3.83 ± 2.58 | 896 ± 0.00 |
| delay on N3 | 3 | 0.00 ± 0.00 | 51.2 ± 0.07 | 39.1 ± 5.81 | 172 ± 49.4 | 29.8 ± 0.00 | 0.00 ± 0.00 | 0.27 ± 0.14 | 100 ± 0.00 | 51.1 ± 0.02 | 102 ± 0.03 | 106 ± 2.36 | 896 ± 0.00 |
| delay on N6 | 3 | 0.00 ± 0.00 | 51.4 ± 0.05 | 38.7 ± 1.99 | 103 ± 44.4 | 29.8 ± 0.00 | 0.00 ± 0.00 | 0.26 ± 0.26 | 100 ± 0.00 | 51.3 ± 0.02 | 102 ± 0.10 | 105 ± 1.79 | 896 ± 0.00 |
| loss on N3 | 3 | 0.00 ± 0.00 | 1.12 ± 0.25 | 175 ± 4.70 | 1704 ± 29.6 | 29.7 ± 0.01 | 0.99 ± 0.04 | 0.20 ± 0.19 | 100 ± 0.00 | 0.79 ± 0.10 | 1.51 ± 0.11 | 335 ± 577 | 896 ± 0.00 |
| loss on N6 | 3 | 0.00 ± 0.00 | 1.05 ± 0.11 | 170 ± 6.34 | 1608 ± 65.4 | 29.7 ± 0.01 | 1.03 ± 0.03 | 0.40 ± 0.05 | 100 ± 0.00 | 0.72 ± 0.06 | 1.53 ± 0.23 | 3.31 ± 1.89 | 896 ± 0.00 |
| rate on N3 | 3 | 0.00 ± 0.00 | 1.04 ± 0.05 | 18.4 ± 0.06 | 9.00 ± 0.00 | 18.6 ± 0.17 | 37.0 ± 0.01 | 0.67 ± 0.07 | 100 ± 0.00 | 0.74 ± 0.15 | 1.55 ± 0.09 | 2.93 ± 1.80 | 896 ± 0.00 |
| rate on N6 | 3 | 0.00 ± 0.00 | 1.13 ± 0.12 | 19.0 ± 0.00 | 8.00 ± 0.00 | 19.4 ± 0.00 | 35.0 ± 0.00 | 0.51 ± 0.01 | 100 ± 0.00 | 0.74 ± 0.13 | 1.46 ± 0.07 | 4.35 ± 4.17 | 896 ± 0.00 |

## Where packets were dropped

Buffer drops are `Udp: RcvbufErrors` counted inside each network namespace, separate from the tc impairment.

TCP test:

| Condition | n | TCP retr. | dropped by tc | gNB buffer drops | UPF buffer drops | dropped by tc % |
|---|---|---|---|---|---|---|
| baseline | 3 | 542 ± 97.1 | - | 216 ± 63.3 | 325 ± 124 | - |
| delay on N3 | 3 | 172 ± 49.4 | 0.00 ± 0.00 | 29.7 ± 28.1 | 130 ± 46.6 | 0.00 ± 0.00 |
| delay on N6 | 3 | 103 ± 44.4 | 0.00 ± 0.00 | 55.7 ± 55.7 | 46.7 ± 22.3 | 0.00 ± 0.00 |
| loss on N3 | 3 | 1704 ± 29.6 | 1702 ± 25.5 | 0.00 ± 0.00 | 2.33 ± 4.04 | 1.04 ± 0.01 |
| loss on N6 | 3 | 1608 ± 65.4 | 1609 ± 65.6 | 0.00 ± 0.00 | 0.00 ± 0.00 | 1.01 ± 0.01 |
| rate on N3 | 3 | 9.00 ± 0.00 | 9.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.05 ± 0.00 |
| rate on N6 | 3 | 8.00 ± 0.00 | 8.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.04 ± 0.00 |

UDP test:

| Condition | n | UDP loss % | dropped by tc % | gNB buffer drops | UPF buffer drops |
|---|---|---|---|---|---|
| baseline | 3 | 0.00 ± 0.00 | - | 0.00 ± 0.00 | 0.00 ± 0.00 |
| delay on N3 | 3 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 |
| delay on N6 | 3 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 | 0.00 ± 0.00 |
| loss on N3 | 3 | 0.99 ± 0.04 | 0.99 ± 0.05 | 0.00 ± 0.00 | 0.00 ± 0.00 |
| loss on N6 | 3 | 1.03 ± 0.03 | 1.03 ± 0.03 | 0.00 ± 0.00 | 0.00 ± 0.00 |
| rate on N3 | 3 | 37.0 ± 0.01 | 37.0 ± 0.01 | 0.00 ± 0.00 | 0.00 ± 0.00 |
| rate on N6 | 3 | 35.0 ± 0.00 | 34.9 ± 0.01 | 0.00 ± 0.00 | 1.67 ± 2.89 |

## Under load

Ping and HTTP sent while the UDP test was running.

| Condition | n | RTT ms | ping loss % | HTTP ok % | HTTP total ms | HTTP worst ms |
|---|---|---|---|---|---|---|
| baseline | 3 | 1.05 ± 0.20 | 0.00 ± 0.00 | 100 ± 0.00 | 2.10 ± 0.33 | 21.3 ± 18.1 |
| delay on N3 | 3 | 51.2 ± 0.39 | 0.00 ± 0.00 | 100 ± 0.00 | 102 ± 0.30 | 106 ± 1.41 |
| delay on N6 | 3 | 50.9 ± 0.09 | 0.00 ± 0.00 | 100 ± 0.00 | 102 ± 0.33 | 107 ± 1.21 |
| loss on N3 | 3 | 0.84 ± 0.17 | 1.67 ± 2.89 | 100 ± 0.00 | 1.86 ± 0.72 | 6.97 ± 5.80 |
| loss on N6 | 3 | 1.15 ± 0.27 | 0.83 ± 1.44 | 100 ± 0.00 | 2.22 ± 0.68 | 348 ± 586 |
| rate on N3 | 3 | 51.5 ± 0.39 | 35.0 ± 7.50 | 100 ± 0.00 | 103 ± 0.60 | 1806 ± 580 |
| rate on N6 | 3 | 51.1 ± 0.14 | 0.00 ± 0.00 | 100 ± 0.00 | 103 ± 0.40 | 105 ± 1.86 |

## Packet-capture correlation (first repetition)

Uplink echo requests followed through the capture points `ue-tun`, `n3`, `n6`.

| Condition | at UE | at N3 | at N6 | UE to N3 median ms | N3 to N6 median ms |
|---|---|---|---|---|---|
| baseline | 20 | 20 | 20 | 0.602 | 0.083 |
| delay on N3 | 20 | 20 | 20 | 50.541 | 0.077 |
| delay on N6 | 20 | 20 | 20 | 0.551 | 50.130 |
| loss on N3 | 20 | 20 | 20 | 0.540 | 0.077 |
| loss on N6 | 20 | 20 | 20 | 0.601 | 0.097 |
| rate on N3 | 20 | 20 | 20 | 0.567 | 0.092 |
| rate on N6 | 20 | 20 | 20 | 0.509 | 0.088 |

![Plots](step3_plots.png)
