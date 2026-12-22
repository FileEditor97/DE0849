ARG CAPTURE_BASE
FROM ${CAPTURE_BASE}
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends tcpdump tshark jq \
 && rm -rf /var/lib/apt/lists/*
