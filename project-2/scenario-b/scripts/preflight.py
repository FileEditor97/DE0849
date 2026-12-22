#!/usr/bin/env python3
"""Project 2, Scenario B, Phase 2A - Preflight. Runs inside the Jenkins container.

Creates a new RUN_ID and evidence directory, checks the environment and writes preflight.json and
preflight.txt there. Exit status 0 only if every check passed. Job containers share this
container's volumes (--volumes-from), so paths are the same on both sides.
"""
import json, os, re, secrets, socket, subprocess, sys, time, urllib.request
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SELF = "p2-scenario-b-jenkins"
TARGET = "http://10.20.10.20:3000"
GRID = "http://10.20.10.30:4444"
NETWORKS = {"p2-security": "10.20.10.0/24", "p2-ci": None}
M = json.loads((ROOT / "release-manifest.json").read_text())
IMG = {**M["images"], **M["built_images"]}

RUN_ID = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ-") + secrets.token_hex(3)
EVIDENCE = Path(os.environ.get("EVIDENCE_ROOT", "/var/jenkins_home/evidence")).resolve() / RUN_ID
results, versions = [], {}


def sh(*cmd, timeout=600):
    p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    if p.returncode:
        raise RuntimeError(f"exit {p.returncode}: {(p.stderr or p.stdout).strip()[-400:]}")
    return (p.stdout + p.stderr).strip()


def job(image, *args, opts=(), timeout=600):
    return sh("docker", "run", "--rm", "--volumes-from", SELF, *opts, IMG[image], *args, timeout=timeout)


def http(url, data=None, method=None, timeout=15):
    req = urllib.request.Request(url, data=json.dumps(data).encode() if data is not None else None,
                                 method=method, headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read().decode()


def need(cond, message):
    if not cond:
        raise RuntimeError(message)


def check(group, name):
    def run(fn):
        start = time.time()
        try:
            ok, detail = True, str(fn() or "")
        except Exception as e:  # any failure is a failed check, never a crash
            ok, detail = False, f"{type(e).__name__}: {e}"
        results.append({"group": group, "check": name, "status": "PASS" if ok else "FAIL",
                        "detail": detail, "seconds": round(time.time() - start, 1)})
        print(f"  [{'PASS' if ok else 'FAIL'}] {group}: {name} - {detail[:200]}", flush=True)
        return fn
    return run


EVIDENCE.mkdir(parents=True, exist_ok=False)
EVIDENCE.chmod(0o777)  # job containers run under other user ids
started = datetime.now(timezone.utc).isoformat(timespec="seconds")
print(f"RUN_ID={RUN_ID}\nevidence: {EVIDENCE}")


@check("evidence", "new, empty run directory")
def _():
    need(not any(EVIDENCE.iterdir()), "directory is not empty")
    return str(EVIDENCE)


@check("baseline", "Scenario A step 1E result is PASS")
def _():
    files = sorted(Path("/opt/baseline").glob("baseline_*/baseline.json"))
    need(files, "no baseline.json - run scenario-a/scripts/verify_scenario_a.sh")
    b = json.loads(files[-1].read_text())
    need(b["status"] == "PASS", f"latest baseline is {b['status']}")
    return f"{files[-1].parent.name}, commit {b['commit'][:8]}"


@check("baseline", "Scenario A answers over the 5G path now")
def _():
    code = sh("docker", "exec", "p1-scenario-b-ue", "curl", "-s", "--max-time", "10", "--cacert",
              "/etc/telecom-lab/ca.crt", "-o", "/dev/null", "-w", "%{http_code}", "https://10.20.6.20/health/")
    need(code == "200", f"HTTP {code}")
    return "UE -> https://10.20.6.20/health/ 200"


@check("jenkins", "Jenkins is running")
def _():
    http("http://localhost:8080/login")
    build = os.environ.get("BUILD_TAG")
    return f"executed by pipeline {build}" if build else "started by hand, not from a pipeline"


@check("jenkins", "plugins match the Release Manifest")
def _():
    bad, found = [], {}
    for name, want in M["jenkins_plugins"].items():
        mf = Path(f"/var/jenkins_home/plugins/{name}/META-INF/MANIFEST.MF")
        m = re.search(r"^Plugin-Version: (\S+)", mf.read_text(), re.M) if mf.exists() else None
        found[name] = m.group(1) if m else None
        if found[name] != want:
            bad.append(f"{name}: {found[name]} != {want}")
    versions["jenkins_plugins"] = found
    need(not bad, "; ".join(bad))
    return f"{len(found)} plugins"


@check("jenkins", "workspace is writable")
def _():
    base = Path(os.environ.get("WORKSPACE", "/var/jenkins_home"))
    probe = base / f".preflight-{RUN_ID}"
    probe.write_text("ok")
    probe.unlink()
    return str(base)


@check("docker", "Docker is reachable")
def _():
    versions["docker"] = sh("docker", "version", "--format", "{{.Server.Version}}")
    return versions["docker"]


@check("docker", "all manifest images available")
def _():
    ids = {}
    for key, image in IMG.items():
        try:
            ids[key] = sh("docker", "image", "inspect", "-f", "{{.Id}}", image)
        except RuntimeError:
            sh("docker", "pull", "-q", image, timeout=1200)
            ids[key] = sh("docker", "image", "inspect", "-f", "{{.Id}}", image)
    versions["image_ids"] = ids
    return f"{len(ids)} images"


@check("docker", "networks exist")
def _():
    for net, subnet in NETWORKS.items():
        got = sh("docker", "network", "inspect", "-f", "{{range .IPAM.Config}}{{.Subnet}}{{end}}", net)
        need(subnet is None or got == subnet, f"{net} has {got}")
    return ", ".join(NETWORKS)


@check("docker", "service names resolve")
def _():
    got = {h: socket.gethostbyname(h) for h in ("juice-shop", "selenium")}
    need(got == {"juice-shop": "10.20.10.20", "selenium": "10.20.10.30"}, str(got))
    return str(got)


@check("application", "target is the lab Juice Shop and healthy")
def _():
    labels = sh("docker", "inspect", "-f",
                "{{.Config.Image}} {{.State.Running}} {{(index .NetworkSettings.Networks \"p2-security\").IPAddress}}",
                "p2-scenario-b-juice-shop")
    need(labels == f"{IMG['juice_shop']} true 10.20.10.20", f"unexpected container: {labels}")
    v = json.loads(http(f"{TARGET}/rest/admin/application-version"))["version"]
    need(IMG["juice_shop"].endswith(":v" + v), f"version {v}")
    return f"{TARGET} version {v}"


@check("selenium", "grid ready and a browser session can be created")
def _():
    for _i in range(30):
        status = json.loads(http(f"{GRID}/status"))["value"]
        if status["ready"]:
            break
        time.sleep(2)
    need(status["ready"], "grid not ready")
    browser = status["nodes"][0]["slots"][0]["stereotype"]["browserName"]
    s = json.loads(http(f"{GRID}/session", {"capabilities": {"alwaysMatch": {"browserName": browser}}},
                        timeout=90))["value"]
    try:
        http(f"{GRID}/session/{s['sessionId']}/url", {"url": TARGET}, timeout=60)
        title = json.loads(http(f"{GRID}/session/{s['sessionId']}/title"))["value"]
        need("Juice Shop" in title, f"page title is {title!r}")
    finally:
        http(f"{GRID}/session/{s['sessionId']}", method="DELETE")
    versions["browser"] = f"{browser} {s['capabilities'].get('browserVersion')}"
    return versions["browser"]


@check("zap", "plan.yaml parses and targets only the lab (rule 40018)")
def _():
    import yaml
    plan = yaml.safe_load((ROOT / "security/zap/plan.yaml").read_text())
    urls = [u for c in plan["env"]["contexts"] for u in c["urls"]]
    urls += [r["url"] for j in plan["jobs"] for r in j.get("requests", [])]
    need(urls and all(u.startswith(TARGET) for u in urls), f"URLs outside the target: {urls}")
    types = [j["type"] for j in plan["jobs"]]
    for t in ("requestor", "activeScan-policy", "activeScan", "report"):
        need(t in types, f"job {t} missing")
    rules = [r for j in plan["jobs"] for r in j.get("policyDefinition", {}).get("rules", [])]
    need([r["id"] for r in rules] == [40018], f"policy rules: {rules}")
    return ", ".join(types)


@check("zap", "ZAP starts and its API answers")
def _():
    name = "p2-preflight-zap"
    subprocess.run(["docker", "rm", "-f", name], capture_output=True)
    sh("docker", "run", "-d", "--name", name, "--network", "p2-security", IMG["zap"], "zap.sh", "-daemon",
       "-host", "0.0.0.0", "-port", "8080", "-config", "api.disablekey=true",
       "-config", "api.addrs.addr.name=.*", "-config", "api.addrs.addr.regex=true")
    try:
        for _i in range(90):
            try:
                versions["zap"] = json.loads(http(f"http://{name}:8080/JSON/core/view/version/", timeout=3))["version"]
                break
            except OSError:
                time.sleep(2)
        need("zap" in versions, "API did not answer in time")
        jobs = http(f"http://{name}:8080/JSON/autoupdate/view/installedAddons/")
        need('"automation"' in jobs, "Automation Framework add-on missing")
        return "ZAP " + versions["zap"]
    finally:
        subprocess.run(["docker", "rm", "-f", name], capture_output=True)


@check("capture", "capture point sees Juice Shop HTTP traffic")
def _():
    name, pcap = "p2-preflight-capture", EVIDENCE / "preflight-probe.pcap"
    subprocess.run(["docker", "rm", "-f", name], capture_output=True)
    sh("docker", "run", "-d", "--name", name, "--network", "host", "--cap-add", "NET_ADMIN", "--cap-add",
       "NET_RAW", "--volumes-from", SELF, IMG["capture"], "tcpdump", "-i", "br-sec", "-U", "-Z", "root",
       "-w", str(pcap), "tcp port 3000")
    try:
        time.sleep(3)
        need(sh("docker", "inspect", "-f", "{{.State.Running}}", name) == "true", sh("docker", "logs", name))
        http(f"{TARGET}/rest/admin/application-version?preflight={RUN_ID}")
        time.sleep(2)
        sh("docker", "stop", name)
    finally:
        subprocess.run(["docker", "rm", "-f", name], capture_output=True)
    uris = job("capture", "tshark", "-r", str(pcap), "-d", "tcp.port==3000,http", "-Y", "http.request",
               "-T", "fields", "-e", "http.request.uri")
    need(RUN_ID in uris, "marker request not found in the capture")
    return f"marker request seen on br-sec ({pcap.name})"


@check("suricata", "local rule loads (SID 1000001)")
def _():
    rules = ROOT / "security/ids/rules/scenario-b-local.rules"
    need("sid:1000001;" in rules.read_text(), "SID 1000001 not in the rule file")
    out = EVIDENCE / "suricata-test"
    out.mkdir()
    out.chmod(0o777)
    log = job("suricata", "-T", "-c", "/etc/suricata/suricata.yaml", "-S", str(rules), "-l", str(out), "-v",
              opts=("--entrypoint", "suricata"))
    need("1 rules successfully loaded, 0 rules failed" in log, log[-300:])
    versions["suricata"] = sh("docker", "run", "--rm", "--entrypoint", "suricata", IMG["suricata"], "-V")
    return versions["suricata"]


@check("tools", "tshark, tcpdump and jq match the manifest")
def _():
    out = job("capture", "sh", "-c", "tshark --version | head -1; tcpdump --version 2>&1 | head -1; jq --version")
    found = {"tshark": re.search(r"TShark.*?(\d[\d.]+)", out), "tcpdump": re.search(r"tcpdump version (\S+)", out),
             "jq": re.search(r"jq-(\S+)", out)}
    for tool, m in found.items():
        need(m and m.group(1).startswith(M["packages"][tool]), f"{tool}: {m and m.group(1)}")
        versions[tool] = m.group(1).rstrip(".")
    return ", ".join(f"{t} {versions[t]}" for t in found)


@check("tools", "Python for correlation")
def _():
    versions["correlation_python"] = job("correlation", "python", "--version")
    return versions["correlation_python"]


@check("supply-chain", "Trivy runs and its database is available")
def _():
    cache = ("-v", "p2-trivy-cache:/root/.cache/trivy")
    job("trivy", "image", "--download-db-only", "--no-progress", opts=cache, timeout=1200)
    versions["trivy"] = job("trivy", "--version", opts=cache)
    return versions["trivy"].replace("\n", "; ")


@check("supply-chain", "Syft runs")
def _():
    versions["syft"] = job("syft", "version")
    return " ".join(versions["syft"].split())[:120]


status = "PASS" if all(r["status"] == "PASS" for r in results) else "FAIL"
report = {"run_id": RUN_ID, "status": status, "started": started,
          "finished": datetime.now(timezone.utc).isoformat(timespec="seconds"),
          "release": M["release"], "versions": versions, "checks": results}
(EVIDENCE / "preflight.json").write_text(json.dumps(report, indent=2))
(EVIDENCE / "preflight.txt").write_text("\n".join(
    [f"Preflight {status}  RUN_ID={RUN_ID}  {started}"]
    + [f"[{r['status']}] {r['group']}: {r['check']} - {r['detail']}" for r in results]) + "\n")
(EVIDENCE.parent / "latest-run-id").write_text(RUN_ID)
print(f"PREFLIGHT: {status} ({sum(r['status'] == 'PASS' for r in results)}/{len(results)})")
sys.exit(0 if status == "PASS" else 1)
