#!/usr/bin/env python3
"""Project 2, Scenario B, Phases 2B to 2E - security stages. Runs inside the Jenkins container.

Usage: stages.py zap-baseline | selenium | capture-start | sqli-request | zap-sqli | capture-stop
       stages.py pcap-validate | suricata | traffic-analytics | trivy | sbom | correlate | gate

Each stage works in the evidence directory of the run Preflight just passed, and writes
<stage>.json there (result, commands, exit codes, times).
"""
import base64, csv, hashlib, json, os, secrets, statistics, subprocess, sys, time, urllib.error, urllib.request
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SELF = "p2-scenario-b-jenkins"
TARGET = "http://10.20.10.20:3000"
GRID = "http://10.20.10.30:4444"
SQLI_PATH = "/rest/products/search?q=%27%28"
SID = 1000001
M = json.loads((ROOT / "release-manifest.json").read_text())
IMG = {**M["images"], **M["built_images"]}
# images that are scanned and get an SBOM: what Scenario A deploys, and the Scenario B target
SCANNED = {"django": "telecom-lab-django:p2", "nginx": "telecom-lab-nginx:p2", "juice-shop": IMG["juice_shop"]}

EVIDENCE_ROOT = Path(os.environ.get("EVIDENCE_ROOT", "/var/jenkins_home/evidence")).resolve()
RUN_ID = (EVIDENCE_ROOT / "latest-run-id").read_text().strip()
EVIDENCE = EVIDENCE_ROOT / RUN_ID
CAPTURE = f"p2-capture-{RUN_ID}"
PCAP = EVIDENCE / "juice-shop-ci-sqli.pcapng"
commands = []


def now():
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def need(cond, message):
    if not cond:
        raise RuntimeError(message)


def docker(*args, ok=(0,), timeout=900):
    p = subprocess.run(("docker",) + args, capture_output=True, text=True, timeout=timeout)
    commands.append({"command": " ".join(("docker",) + args), "exit_code": p.returncode})
    out = p.stdout + p.stderr
    need(p.returncode in ok, f"docker {args[0]} exit {p.returncode}: {out.strip()[-1500:]}")
    return p.returncode, out.strip()


def http(url, data=None, method=None, headers=None, timeout=60):
    """Return (status, body). HTTP error statuses are results here, not exceptions."""
    req = urllib.request.Request(url, data=json.dumps(data).encode() if data is not None else None,
                                 method=method, headers={"Content-Type": "application/json", **(headers or {})})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.status, r.read().decode(errors="replace")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode(errors="replace")


def zap(name, args, inputs=(), ok=(0,)):
    """Run one ZAP job with its own /zap/wrk, then copy the results into the evidence directory."""
    container = f"p2-{name}-{RUN_ID}"
    out = EVIDENCE / name
    out.mkdir(exist_ok=True)
    volume = container + "-wrk"
    try:
        # a new volume belongs to root, but ZAP runs as user zap and writes its reports there
        docker("run", "--rm", "--user", "root", "--network", "none", "-v", f"{volume}:/zap/wrk",
               IMG["zap"], "chown", "zap:zap", "/zap/wrk")
        docker("create", "--name", container, "--network", "p2-security", "-v", f"{volume}:/zap/wrk",
               IMG["zap"], *args)
        for f in inputs:
            docker("cp", str(f), f"{container}:/zap/wrk/{f.name}")
        code, log = docker("start", "-a", container, ok=tuple(range(256)), timeout=1800)
        (out / "console.log").write_text(log)
        print(log[-4000:])
        docker("cp", f"{container}:/zap/wrk/.", str(out))
        need(code in ok, f"ZAP exit code {code}")
        return code, out
    finally:
        subprocess.run(["docker", "rm", "-f", container], capture_output=True)
        subprocess.run(["docker", "volume", "rm", "-f", volume], capture_output=True)


def zap_baseline():
    # 0 = clean, 1 = FAIL rules, 2 = warnings. Findings are observations, not a stage failure; 3 is an error.
    code, out = zap("zap-baseline", ["zap-baseline.py", "-t", TARGET, "-m", "1", "-r", "baseline.html",
                                     "-w", "baseline.md", "-J", "baseline.json", "-z", "-silent"], ok=(0, 1, 2))
    for f in ("baseline.html", "baseline.md", "baseline.json"):
        need((out / f).is_file() and (out / f).stat().st_size, f"report {f} missing")
    alerts = [a for s in json.loads((out / "baseline.json").read_text())["site"] for a in s["alerts"]]
    return {"zap_exit_code": code, "findings": [{"id": a["pluginid"], "name": a["name"], "risk": a["riskdesc"],
                                                 "instances": len(a["instances"])} for a in alerts]}


def zap_sqli():
    code, out = zap("zap-sqli", ["zap.sh", "-cmd", "-silent", "-autorun", "/zap/wrk/plan.yaml"],
                    inputs=[ROOT / "security/zap/plan.yaml"])
    report = json.loads((out / "zap-sqli.json").read_text())  # plan.yaml here is the executed copy
    found = [a for s in report["site"] for a in s["alerts"] if a["pluginid"] == "40018"]
    need(found, "ZAP alert 40018 (SQL Injection) was not found - positive control failed")
    return {"positive_control": "PASS", "alert_40018_findings": len(found),
            "uris": sorted({i["uri"] for a in found for i in a["instances"]})}


def selenium():
    email = f"p2-{secrets.token_hex(4)}@lab.local"
    password = "Lab-" + secrets.token_urlsafe(12)
    code, body = http(f"{TARGET}/api/Users/", {"email": email, "password": password, "passwordRepeat": password})
    need(code == 201, f"could not register the test user: HTTP {code} {body[:200]}")

    def wd(method, path, data=None):
        code, body = http(GRID + path, data, method, timeout=90)
        need(code == 200, f"WebDriver {method} {path}: {code} {body[:300]}")
        return json.loads(body)["value"]

    browser = wd("GET", "/status")["nodes"][0]["slots"][0]["stereotype"]["browserName"]
    sid = wd("POST", "/session", {"capabilities": {"alwaysMatch": {"browserName": browser}}})["sessionId"]
    s = f"/session/{sid}"
    try:
        def find(css):
            return next(iter(wd("POST", f"{s}/element", {"using": "css selector", "value": css}).values()))

        def js(script):
            return wd("POST", f"{s}/execute/sync", {"script": script, "args": []})

        wd("POST", f"{s}/timeouts", {"implicit": 20000})
        wd("POST", f"{s}/window/rect", {"width": 1400, "height": 900})
        wd("POST", f"{s}/url", {"url": TARGET})
        for name in ("welcomebanner_status", "cookieconsent_status"):  # overlays that block clicks
            wd("POST", f"{s}/cookie", {"cookie": {"name": name, "value": "dismiss"}})
        wd("POST", f"{s}/url", {"url": f"{TARGET}/#/login"})
        wd("POST", f"{s}/refresh", {})
        before = js("return localStorage.getItem('token')")
        wd("POST", f"{s}/element/{find('#email')}/value", {"text": email})
        wd("POST", f"{s}/element/{find('#password')}/value", {"text": password})
        wd("POST", f"{s}/element/{find('#loginButton')}/click", {})
        for _ in range(20):
            token = js("return localStorage.getItem('token')")
            if token:
                break
            time.sleep(1)
        need(token, "no token in localStorage after login")
        whoami = js("return fetch('/rest/user/whoami',{credentials:'include',headers:{Authorization:'Bearer '"
                    "+localStorage.getItem('token')}}).then(r=>r.json())")
        cookies = wd("GET", f"{s}/cookie")
        local = js("return Object.keys(localStorage)")
        session = js("return Object.assign({}, sessionStorage)")
        wd("POST", f"{s}/element/{find('#navbarAccount')}/click", {})
        time.sleep(2)
        (EVIDENCE / "selenium-authenticated.png").write_bytes(base64.b64decode(wd("GET", f"{s}/screenshot")))
    finally:
        http(GRID + s, method="DELETE")

    cookie = next((c for c in cookies if c["name"] == "token"), None)
    assertions = {
        "no token before login": before is None,
        "JWT stored in localStorage": token.count(".") == 2,
        "token cookie set": bool(cookie),
        "cookie matches stored token": bool(cookie) and cookie["value"] == token,
        "basket id in sessionStorage": "bid" in session,
        "server reports the logged-in user": whoami.get("user", {}).get("email") == email,
    }
    result = {"user": email, "assertions": assertions, "local_storage_keys": local,
              "session_storage_keys": sorted(session), "token_length": len(token),
              # values are never written; the flags are the security observation
              "cookies": [{k: c.get(k) for k in ("name", "path", "httpOnly", "secure", "sameSite")} for c in cookies]}
    (EVIDENCE / "selenium.json").write_text(json.dumps(result, indent=2))
    failed = [k for k, v in assertions.items() if not v]
    need(not failed, f"assertions failed: {failed}")
    return result


def capture_start():
    subprocess.run(["docker", "rm", "-f", CAPTURE], capture_output=True)
    docker("run", "-d", "--init", "--name", CAPTURE, "--network", "host", "--cap-add", "NET_ADMIN",
           "--cap-add", "NET_RAW", "--volumes-from", SELF, IMG["capture"],
           "dumpcap", "-i", "br-sec", "-f", "tcp port 3000", "-w", str(PCAP))
    for _ in range(20):
        if "Capturing on" in docker("logs", CAPTURE)[1] and PCAP.exists():
            time.sleep(1)
            return {"interface": "br-sec", "filter": "tcp port 3000", "file": PCAP.name}
        time.sleep(1)
    raise RuntimeError("capture did not start: " + docker("logs", CAPTURE)[1])


def sqli_request():
    need(docker("inspect", "-f", "{{.State.Running}}", CAPTURE)[1] == "true", "capture is not running")
    code, body = http(TARGET + SQLI_PATH)
    return {"request": "GET " + SQLI_PATH, "target": TARGET, "http_status": code, "response_start": body[:300]}


def capture_stop():
    docker("stop", CAPTURE)
    _, log = docker("logs", CAPTURE)
    (EVIDENCE / "capture.log").write_text(log)
    docker("rm", CAPTURE)
    # dumpcap creates the file readable by root only; Jenkins (another user) has to archive it
    docker("run", "--rm", "--volumes-from", SELF, IMG["capture"], "chmod", "644", str(PCAP))
    need(PCAP.is_file() and PCAP.stat().st_size, "capture file is missing or empty")
    _, uris = docker("run", "--rm", "--volumes-from", SELF, IMG["capture"], "tshark", "-r", str(PCAP),
                     "-d", "tcp.port==3000,http", "-Y", "http.request", "-T", "fields", "-e", "http.request.uri")
    need(SQLI_PATH in uris.splitlines(), "the controlled SQLi request is not in the capture")
    return {"file": PCAP.name, "bytes": PCAP.stat().st_size,
            "http_requests": sum(u.startswith("/") for u in uris.splitlines())}


def capture_job(*args):
    """Run a tool from the capture image on the evidence files; return its standard output only."""
    cmd = ("docker", "run", "--rm", "--volumes-from", SELF, IMG["capture"]) + args
    p = subprocess.run(cmd, capture_output=True, text=True, timeout=600)
    commands.append({"command": " ".join(cmd), "exit_code": p.returncode})
    need(p.returncode == 0, f"{args[0]} exit {p.returncode}: {p.stderr.strip()[-500:]}")
    return p.stdout


def packets():
    fields = ["frame.time_epoch", "tcp.stream", "ip.src", "tcp.srcport", "ip.dst", "tcp.dstport", "frame.len",
              "http.request.method", "http.request.uri", "http.response.code"]
    out = capture_job("tshark", "-r", str(PCAP), "-d", "tcp.port==3000,http", "-T", "fields",
                      *[a for f in fields for a in ("-e", f)])
    rows = [dict(zip(fields, line.split("\t"))) for line in out.splitlines()]
    return [r for r in rows if r["tcp.stream"]]


def pcap_validate():
    stage = lambda n: json.loads((EVIDENCE / f"stage-{n}.json").read_text())
    start, stop = stage("capture-start"), stage("capture-stop")
    need(start["run_id"] == stop["run_id"] == RUN_ID, "capture stages belong to another run")
    need(PCAP.is_file() and PCAP.stat().st_size, "capture file is missing or empty")
    epoch = lambda s: datetime.fromisoformat(s).timestamp()
    rows = packets()
    need(rows, "no TCP packets in the capture")
    first, last = float(rows[0]["frame.time_epoch"]), float(rows[-1]["frame.time_epoch"])
    # stage times are whole seconds, hence the one second of slack
    need(epoch(start["started"]) - 1 <= first and last <= epoch(stop["finished"]) + 1,
         "packets fall outside this run's capture window")
    hits = [r for r in rows if r["http.request.uri"] == SQLI_PATH and r["ip.dst"] == "10.20.10.20"
            and r["tcp.dstport"] == "3000" and r["http.request.method"] == "GET"]
    need(hits, "the expected request to 10.20.10.20:3000 is not in the capture")
    lines = ["time_epoch\tsource\tsource_port\tdestination\tmethod\turi"]
    lines += ["\t".join(r[f] for f in ("frame.time_epoch", "ip.src", "tcp.srcport", "ip.dst",
                                      "http.request.method", "http.request.uri")) for r in hits]
    (EVIDENCE / "tshark-verification.txt").write_text("\n".join(lines) + "\n")
    return {"file": PCAP.name, "sha256": hashlib.sha256(PCAP.read_bytes()).hexdigest(),
            "bytes": PCAP.stat().st_size, "tcp_packets": len(rows), "first_packet": first, "last_packet": last,
            "expected_request_count": len(hits), "source_ports": [int(r["tcp.srcport"]) for r in hits]}


def suricata():
    rules = ROOT / "security/ids/rules/scenario-b-local.rules"
    out = EVIDENCE / "suricata"
    out.mkdir()
    out.chmod(0o777)
    (out / rules.name).write_text(rules.read_text())
    docker("run", "--rm", "--volumes-from", SELF, "--entrypoint", "cp", IMG["suricata"],
           "/etc/suricata/suricata.yaml", str(out / "suricata.yaml"))
    # -k none: packets captured on a bridge can carry unfinished (offloaded) checksums
    docker("run", "--rm", "--volumes-from", SELF, "--network", "none", "--entrypoint", "suricata",
           IMG["suricata"], "-r", str(PCAP), "-c", "/etc/suricata/suricata.yaml", "-S", str(rules),
           "-l", str(out), "-k", "none")
    capture_job("chmod", "-R", "a+rX", str(out))
    for f in ("eve.json", "fast.log", "stats.log", "suricata.log"):
        need((out / f).is_file(), f"{f} missing")
    matched = capture_job("jq", "-c", f"select(.event_type == \"alert\" and .alert.signature_id == {SID})",
                          str(out / "eve.json"))
    (out / f"jq-sid-{SID}.jsonl").write_text(matched)
    alerts = [json.loads(line) for line in matched.splitlines()]
    need(alerts, f"SID {SID} not found in eve.json - positive control failed")
    return {"positive_control": "PASS", "sid": SID, "alerts": len(alerts),
            "signature": alerts[0]["alert"]["signature"],
            "flows": [{"source": f"{a['src_ip']}:{a['src_port']}", "destination": f"{a['dest_ip']}:{a['dest_port']}",
                       "time": a["timestamp"]} for a in alerts]}


def flow_features(rows, alert_ports):
    flows = {}
    for r in rows:
        flows.setdefault(r["tcp.stream"], []).append(r)
    table = []
    for stream, pkts in flows.items():
        client = next((p for p in pkts if p["tcp.dstport"] == "3000"), pkts[0])
        up = [p for p in pkts if p["tcp.dstport"] == "3000"]
        duration = float(pkts[-1]["frame.time_epoch"]) - float(pkts[0]["frame.time_epoch"])
        total = sum(int(p["frame.len"]) for p in pkts)
        # TShark also fills http.request.uri on responses, so count packets that carry a method
        uris = [p["http.request.uri"] for p in pkts if p["http.request.method"]]
        codes = [int(p["http.response.code"]) for p in pkts if p["http.response.code"].isdigit()]
        table.append({
            "stream": int(stream), "source": f"{client['ip.src']}:{client['tcp.srcport']}",
            "packets": len(pkts), "bytes": total, "bytes_to_server": sum(int(p["frame.len"]) for p in up),
            "duration_s": round(duration, 6), "packets_per_s": round(len(pkts) / max(duration, 0.001), 2),
            "http_requests": len(uris), "distinct_uris": len(set(uris)),
            "server_errors": sum(c >= 500 for c in codes), "client_errors": sum(400 <= c < 500 for c in codes),
            "max_uri_length": max(map(len, uris), default=0),
            "encoded_quotes": sum(u.lower().count("%27") + u.count("'") for u in uris),
            "suricata_alert": int(client["tcp.srcport"] in alert_ports),
        })
    return table


def anomalies(table, threshold=3.5):
    """Modified z-score (median / MAD, Iglewicz and Hoaglin) of each flow against the other flows."""
    skip = {"stream", "source", "suricata_alert"}
    flagged = {}
    for feature in [k for k in table[0] if k not in skip]:
        values = [row[feature] for row in table]
        med = statistics.median(values)
        dev = [abs(v - med) for v in values]
        mad = statistics.median(dev)
        scale = mad / 0.6745 if mad else 1.253314 * statistics.fmean(dev)  # fallback when MAD is 0
        if not scale:
            continue  # the feature is constant
        for row in table:
            z = (row[feature] - med) / scale
            if abs(z) > threshold:
                flagged.setdefault(row["stream"], {})[feature] = round(z, 2)
    return flagged


def traffic_analytics():
    stage = json.loads((EVIDENCE / "stage-suricata.json").read_text())
    ports = {f["source"].rsplit(":", 1)[1] for f in stage["result"]["flows"]}
    table = flow_features(packets(), ports)
    need(table, "no flows to analyse")
    with open(EVIDENCE / "traffic-features.csv", "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(table[0]))
        w.writeheader()
        w.writerows(table)
    flagged = anomalies(table)
    alerted = [r["stream"] for r in table if r["suricata_alert"]]
    result = {"label": "supplementary and experimental - not a gate condition",
              "method": "modified z-score per flow feature, |z| > 3.5, baseline = all flows of this capture",
              "limits": "one short capture of mostly scanner traffic; there is no separate normal baseline",
              "flows": len(table), "anomalous_flows": len(flagged),
              "suricata_alerted_streams": alerted,
              "alerted_and_anomalous": [s for s in alerted if s in flagged],
              "anomalies": {str(k): v for k, v in sorted(flagged.items())}}
    (EVIDENCE / "traffic-anomaly.json").write_text(json.dumps(result, indent=2))
    return {k: v for k, v in result.items() if k != "anomalies"}


def image_id(image):
    return docker("image", "inspect", "-f", "{{.Id}}", image)[1]


def trivy():
    """Scan and report only. Whether findings fail the build is the Security Gate's decision (2E)."""
    source = ROOT.parent
    need((source / "scenario-a").is_dir(), "project-2 sources not found - run this stage from the pipeline")
    out = EVIDENCE / "trivy"
    out.mkdir()
    out.chmod(0o777)
    run = ("run", "--rm", "--volumes-from", SELF, "-v", "p2-trivy-cache:/root/.cache/trivy", IMG["trivy"])
    skip = ("--skip-dirs", "**/results", "--skip-dirs", "**/_*", "--skip-files", "**/_*")
    scans = {"filesystem": ("fs", "--scanners", "vuln,secret", "--skip-db-update", *skip, str(source)),
             "iac-config": ("config", *skip, str(source))}
    for name, image in SCANNED.items():
        scans[f"image-{name}"] = ("image", "--scanners", "vuln,secret", "--skip-db-update", image)
    summary = {}
    for name, (command, *args) in scans.items():
        report = out / f"{name}.json"
        docker(*run, command, "--timeout", "20m", "--quiet", "--format", "json", "--output", str(report),
               *args, timeout=1500)
        capture_job("chmod", "a+r", str(report))
        count = {"target": args[-1], "vulnerabilities": {}, "misconfigurations": {}, "secrets": {}}
        if command == "image":
            count["image_id"] = image_id(args[-1])
        for res in json.loads(report.read_text()).get("Results") or []:
            for key, field in (("vulnerabilities", "Vulnerabilities"), ("misconfigurations", "Misconfigurations"),
                               ("secrets", "Secrets")):
                for item in res.get(field) or []:
                    count[key][item["Severity"]] = count[key].get(item["Severity"], 0) + 1
        summary[name] = count
    (out / "summary.json").write_text(json.dumps(summary, indent=2))
    return summary


def sbom():
    out = EVIDENCE / "sbom"
    out.mkdir()
    out.chmod(0o777)
    result = {}
    for name, image in SCANNED.items():
        report = out / f"{name}.cdx.json"
        docker("run", "--rm", "--volumes-from", SELF, IMG["syft"], "scan", f"docker:{image}",
               "-o", f"cyclonedx-json={report}", timeout=1500)
        capture_job("chmod", "a+r", str(report))
        bom = json.loads(report.read_text())
        need(bom.get("bomFormat") == "CycloneDX" and bom.get("components"), f"{report.name} is not a usable SBOM")
        result[name] = {"image": image, "image_id": image_id(image), "file": report.name,
                        "spec_version": bom["specVersion"], "components": len(bom["components"]),
                        "libraries": sum(c.get("type") == "library" for c in bom["components"])}
    return result


def correlate():
    fields = ["frame.time_epoch", "ip.src", "tcp.srcport", "ip.dst", "tcp.dstport", "http.request.method",
              "http.request.uri", "http.file_data"]
    out = capture_job("tshark", "-r", str(PCAP), "-d", "tcp.port==3000,http", "-Y", "http.request", "-T", "fields",
                      *[a for f in fields for a in ("-e", f)])
    (EVIDENCE / "http-requests.tsv").write_text("\t".join(fields) + "\n" + out)
    # the guidebook's correlation container: Python standard library only, no network
    # run as the Jenkins user: what root creates here, the next build could not delete
    docker("run", "--rm", "--user", f"{os.getuid()}:{os.getgid()}", "--volumes-from", SELF, "--network", "none",
           IMG["correlation"], "python",
           str(ROOT / "scripts/correlate.py"), str(EVIDENCE))
    report = json.loads((EVIDENCE / "security-event-correlation.json").read_text())
    return {"links": {l["id"]: l["holds"] for l in report["links"]}, "artifacts_hashed": len(report["artifacts"])}


def gate():
    """Policy decision only: it reads earlier results and never scans anything itself."""
    mode = os.environ.get("GATE_MODE", "REPORT_ONLY")
    need(mode in ("REPORT_ONLY", "ENFORCE"), f"unknown GATE_MODE {mode!r}")

    def stage(name):
        f = EVIDENCE / f"stage-{name}.json"
        return json.loads(f.read_text()) if f.is_file() else {"status": "MISSING", "result": {}}

    zap_hit = stage("zap-sqli").get("result", {}).get("alert_40018_findings", 0)
    ids = stage("suricata").get("result", {}).get("alerts", 0)
    preflight = json.loads((EVIDENCE / "preflight.json").read_text())["status"]
    required = [
        ("Preflight", preflight == "PASS", preflight),
        ("ZAP alert 40018 detected (positive control)", stage("zap-sqli")["status"] == "PASS" and zap_hit >= 1,
         f"{zap_hit} finding(s)"),
        (f"Suricata SID {SID} detected (positive control)", stage("suricata")["status"] == "PASS" and ids >= 1,
         f"{ids} alert(s)"),
        ("Fresh PCAP validated", stage("pcap-validate")["status"] == "PASS", stage("pcap-validate")["status"]),
        ("Selenium assertions", stage("selenium")["status"] == "PASS", stage("selenium")["status"]),
        ("Trivy and SBOM stages ran", stage("trivy")["status"] == stage("sbom")["status"] == "PASS",
         f"{stage('trivy')['status']} / {stage('sbom')['status']}"),
    ]
    findings = {}
    for target, data in stage("trivy").get("result", {}).items():
        counts = {s: sum(data[k].get(s, 0) for k in ("vulnerabilities", "misconfigurations", "secrets"))
                  for s in ("CRITICAL", "HIGH")}
        findings[target] = counts
    total = sum(sum(c.values()) for c in findings.values())
    violated = total > 0
    failed = [n for n, ok, _ in required if not ok]
    if mode == "ENFORCE" and violated:
        failed.append("Trivy HIGH/CRITICAL threshold")
    decision = "FAIL" if failed else "PASS"
    result = {"mode": mode, "decision": decision, "failed_conditions": failed,
              "required": [{"condition": n, "met": ok, "observed": d} for n, ok, d in required],
              "policy_condition": {"condition": "no Trivy HIGH or CRITICAL finding in any target",
                                   "violated": violated, "total": total, "by_target": findings,
                                   "blocks_in_this_mode": mode == "ENFORCE"},
              "informational": ["ZAP baseline findings", "traffic analytics", "correlation report", "LLM analysis"]}
    (EVIDENCE / "security-gate.json").write_text(json.dumps(result, indent=2))
    lines = [f"# Security gate: {decision} ({mode})", "", f"Run `{RUN_ID}`", "",
             "| Required condition | Met | Observed |", "|---|---|---|"]
    lines += [f"| {n} | {'yes' if ok else 'NO'} | {d} |" for n, ok, d in required]
    lines += ["", "| Trivy target | CRITICAL | HIGH |", "|---|---:|---:|"]
    lines += [f"| {t} | {c['CRITICAL']} | {c['HIGH']} |" for t, c in findings.items()]
    effect = "blocks the build" if mode == "ENFORCE" else "is recorded, and the build continues"
    lines += ["", f"A HIGH or CRITICAL finding {effect} in {mode} mode.",
              "Informational only: " + ", ".join(result["informational"]) + "."]
    (EVIDENCE / "security-gate.md").write_text("\n".join(lines) + "\n")
    print("\n".join(lines))
    need(decision == "PASS", "gate rejected the build: " + "; ".join(failed))
    return result


STAGES = {"zap-baseline": zap_baseline, "selenium": selenium, "capture-start": capture_start,
          "sqli-request": sqli_request, "zap-sqli": zap_sqli, "capture-stop": capture_stop,
          "pcap-validate": pcap_validate, "suricata": suricata, "traffic-analytics": traffic_analytics,
          "trivy": trivy, "sbom": sbom,
          "correlate": correlate, "gate": gate}

name = sys.argv[1]
if name == "capture-stop" and "--if-running" in sys.argv:
    if subprocess.run(["docker", "inspect", CAPTURE], capture_output=True).returncode:
        sys.exit(0)  # already stopped by its stage
result = {"run_id": RUN_ID, "stage": name, "started": now()}
try:
    need(json.loads((EVIDENCE / "preflight.json").read_text())["status"] == "PASS", "Preflight did not pass")
    result.update(status="PASS", result=STAGES[name]())
except Exception as e:
    result.update(status="FAIL", error=f"{type(e).__name__}: {e}")
result.update(finished=now(), commands=commands)
(EVIDENCE / f"stage-{name}.json").write_text(json.dumps(result, indent=2))
print(json.dumps({k: v for k, v in result.items() if k != "commands"}, indent=2))
sys.exit(0 if result["status"] == "PASS" else 1)
