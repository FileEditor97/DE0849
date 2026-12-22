ARG JENKINS_BASE
ARG DOCKER_CLI
FROM ${DOCKER_CLI} AS cli
FROM ${JENKINS_BASE}
USER root
COPY --from=cli /usr/local/bin/docker /usr/local/bin/docker
RUN apt-get update && apt-get install -y --no-install-recommends python3 python3-yaml jq && rm -rf /var/lib/apt/lists/*
# plugin versions come from the Release Manifest
COPY release-manifest.json /tmp/release-manifest.json
RUN jq -r '.jenkins_plugins | to_entries[] | "\(.key):\(.value)"' /tmp/release-manifest.json > /tmp/plugins.txt \
 && jenkins-plugin-cli --latest false --plugin-file /tmp/plugins.txt
USER jenkins
