# Scenario B - setup

Perquisite:
Needs the Project 1 stack and the Scenario A gateway running, with a `BASELINE: PASS` result.

1. deploy docker containers `sudo bash project-2/scenario-b/scripts/up.sh`
2. Open `http://<vm-address>:8080`. Retrieve the first password: `docker exec p2-scenario-b-jenkins cat /var/jenkins_home/secrets/initialAdminPassword`
3. In the setup wizard choose "Select plugins to install" and select none (they are pinned in the image), then create the admin user. Do not update plugins: Preflight compares them with the Release Manifest.
4. New item `p2-scenario-b` -> Pipeline -> "Pipeline script from SCM" -> Git, this repository, branch `master`, script path `project-2/scenario-b/Jenkinsfile`.
5. "Build now". Preflight can also be run without Jenkins: `sudo bash project-2/scenario-b/scripts/preflight.sh`

Negative test: `docker stop p2-scenario-b-juice-shop`, run Preflight (must FAIL), then `docker start p2-scenario-b-juice-shop`.
