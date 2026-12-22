#!/usr/bin/env python3
"""Project 2, Scenario B, Phase 2B - application security stages. Runs inside the Jenkins container.

Usage: stages.py zap-baseline | selenium | capture-start | sqli-request | zap-sqli | capture-stop

Each stage works in the evidence directory of the run Preflight just passed, and writes
<stage>.json there (result, commands, exit codes, times).
"""
import base64, json, os, secrets, shutil, subprocess, sys, time, urllib.error, urllib.request
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SELF = "p2-scenario-b-jenkins"
TARGET = "http://10.20.10.20:3000"
GRID = "http://10.20.10.30:4444"
SQLI_PATH = "/rest/products/search?q=%27%28"
M = json.loads((ROOT / "release-manifest.json").read_text())
IMG = {**M["images"], **M["built_images"]}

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


STAGES = {"zap-baseline": zap_baseline, "selenium": selenium, "capture-start": capture_start,
          "sqli-request": sqli_request, "zap-sqli": zap_sqli, "capture-stop": capture_stop}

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
