## Run order
```
docker compose -f docker/compose.yaml up -d   # or deployed by container manager
chmod +x scripts/*.sh
sudo scripts/setup.sh
sudo scripts/verify.sh
```
## Networking

### Links

| Link          | Subnet      | Endpoint           |
|---------------|-------------|--------------------|
| ue-access     | 10.0.1.0/24 | ue .10, access .1  |
| access-core   | 10.0.2.0/24 | access .1, core .2 |
| core-host     | 10.0.3.0/24 | host .1, core .2   |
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
