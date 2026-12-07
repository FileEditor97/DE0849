# Project 1 - Scenario A: Software-Based Telecommunications Network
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
