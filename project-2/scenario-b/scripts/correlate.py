#!/usr/bin/env python3
"""Correlate one run's evidence. Usage: correlate.py EVIDENCE_DIR

Only links what the artifacts themselves show: every link states the attributes it matched on and
whether it holds. Also writes the input files for the two LLM cross-validation tasks into llm/.
"""
import csv, hashlib, json, sys
from datetime import datetime
from pathlib import Path
from urllib.parse import unquote_plus

E = Path(sys.argv[1])
SQLI = "/rest/products/search?q=%27%28"


def load(name):
    return json.loads((E / name).read_text(encoding="utf-8"))


def ts(iso):
    return datetime.fromisoformat(iso).timestamp()


def body(value):
    """TShark prints http.file_data as hex in recent versions."""
    try:
        return bytes.fromhex(value.replace(":", "")).decode(errors="replace")
    except ValueError:
        return value


run_id = load("preflight.json")["run_id"]
stages = {p.stem[6:]: json.loads(p.read_text(encoding="utf-8")) for p in E.glob("stage-*.json")}
with open(E / "http-requests.tsv", newline="", encoding="utf-8") as f:
    csv.field_size_limit(10**8)
    requests = list(csv.DictReader(f, delimiter="\t", quoting=csv.QUOTE_NONE))
alerts = [json.loads(line) for line in (E / "suricata/jq-sid-1000001.jsonl").read_text().splitlines()]
zap = [a for s in load("zap-sqli/zap-sqli.json")["site"] for a in s["alerts"] if a["pluginid"] == "40018"]
links = []


def link(ident, claim, holds, matched_on, evidence, note=""):
    links.append({"id": ident, "claim": claim, "holds": bool(holds), "matched_on": matched_on,
                  "evidence": evidence, "note": note})


# 1. the request the pipeline sent is the one in the capture
sent = stages["sqli-request"]
wire = [r for r in requests if r["http.request.uri"] == SQLI and r["ip.dst"] == "10.20.10.20"
        and ts(sent["started"]) - 1 <= float(r["frame.time_epoch"]) <= ts(sent["finished"]) + 1]
link("request-in-pcap", "The controlled SQLi request is in this run's capture", len(wire) == 1,
     ["run_id", "stage time window", "target 10.20.10.20:3000", "method and URI"],
     {"sent": sent["result"]["request"], "http_status": sent["result"]["http_status"],
      "packets": [{k: r[k] for k in ("frame.time_epoch", "ip.src", "tcp.srcport")} for r in wire]})

# 2. Suricata alerted on that same request
pairs = [(a, r) for a in alerts for r in wire
         if (a["src_ip"], str(a["src_port"])) == (r["ip.src"], r["tcp.srcport"])
         and a["dest_ip"] == r["ip.dst"] and str(a["dest_port"]) == r["tcp.dstport"]
         and abs(ts(a["timestamp"]) - float(r["frame.time_epoch"])) < 1]
link("pcap-to-suricata", "Suricata SID 1000001 fired on that request", pairs,
     ["source address and port", "destination address and port", "time within 1 s"],
     [{"sid": a["alert"]["signature_id"], "time": a["timestamp"], "source_port": a["src_port"]} for a, _ in pairs])

# 3. ZAP's finding has matching traffic (a different request from the one above)
window = stages["zap-sqli"]
found = []
for alert in zap:
    for i in alert["instances"]:
        path = "/" + i["uri"].split("/", 3)[3]
        attack = i.get("attack", "")
        seen = [r for r in requests if r["http.request.uri"] == path and r["http.request.method"] == i["method"]
                and ts(window["started"]) - 1 <= float(r["frame.time_epoch"]) <= ts(window["finished"]) + 1]
        with_attack = []
        for r in seen:
            text = body(r.get("http.file_data", ""))
            try:
                decoded = [str(v) for v in json.loads(text).values()]
            except (ValueError, AttributeError):
                decoded = [unquote_plus(text)]
            if attack and any(attack in v for v in decoded):
                with_attack.append(r)
        found.append({"uri": i["uri"], "method": i["method"], "param": i.get("param"), "attack": attack,
                      "requests_in_window": len(seen), "requests_carrying_attack": len(with_attack)})
link("zap-to-pcap", "ZAP alert 40018 attack traffic is in this run's capture",
     found and all(f["requests_carrying_attack"] for f in found),
     ["run_id", "ZAP stage time window", "method and URI", "attack string in the request body"], found)

# 4. negative link, so the two detections are not merged into one story
zap_paths = {("/" + f["uri"].split("/", 3)[3]) for f in found}
link("same-transaction", "ZAP 40018 and Suricata 1000001 describe the same HTTP transaction",
     zap_paths & {r["http.request.uri"] for r in wire}, ["request URI"],
     {"zap": sorted(zap_paths), "suricata": [SQLI]},
     "Expected not to hold: the local rule matches only the product-search request.")

# 5. Trivy and Syft looked at the same images, and agree on the vulnerable packages
for target, entry in stages["sbom"]["result"].items():
    report = load(f"trivy/image-{target}.json")
    bom = load(f"sbom/{entry['file']}")
    packages = {(c["name"], c.get("version")) for c in bom["components"]}
    high = [v for r in report.get("Results") or [] for v in r.get("Vulnerabilities") or []
            if v["Severity"] in ("HIGH", "CRITICAL")]
    missing = sorted({(v["PkgName"], v["InstalledVersion"]) for v in high
                      if (v["PkgName"], v["InstalledVersion"]) not in packages})
    same = stages["trivy"]["result"][f"image-{target}"]["image_id"] == entry["image_id"]
    link(f"sbom-trivy-{target}", f"Every HIGH/CRITICAL package in {target} is listed in its SBOM",
         same and not missing, ["image ID", "package name", "installed version"],
         {"same_image": same, "high_critical_findings": len(high), "not_in_sbom": missing})

artifacts = [{"file": p.relative_to(E).as_posix(), "bytes": p.stat().st_size,
              "sha256": hashlib.sha256(p.read_bytes()).hexdigest()}
             for p in sorted(E.rglob("*")) if p.is_file()]
report = {"run_id": run_id, "links": links, "artifacts": artifacts,
          "analytics": {k: load("traffic-anomaly.json")[k] for k in ("label", "flows", "anomalous_flows")}}
(E / "security-event-correlation.json").write_text(json.dumps(report, indent=2))
md = [f"# Security event correlation", "", f"Run `{run_id}`", "", "| Claim | Holds | Matched on |", "|---|---|---|"]
md += [f"| {l['claim']} | {'yes' if l['holds'] else 'no'} | {', '.join(l['matched_on'])} |" for l in links]
for l in links:
    md += ["", f"## {l['id']}", "", "```json", json.dumps(l["evidence"], indent=2), "```"]
    md += ["", l["note"]] if l["note"] else []
md += ["", "Traffic analytics is supplementary and experimental, and is not part of any link.",
       f"SHA256 of {len(artifacts)} artifacts is in security-event-correlation.json."]
(E / "security-event-correlation.md").write_text("\n".join(md) + "\n", encoding="utf-8")

# --- LLM inputs: raw excerpts only. The answers computed above are deliberately left out.
L = E / "llm"
L.mkdir(exist_ok=True)
task1 = ["You are checking security evidence. Use only the data below; say so when it is not enough.",
         "Questions: (1) Which HIGH or CRITICAL findings are supported by a component in the SBOM, and which are not?",
         "(2) Which findings can be fixed by upgrading, and which should be fixed first? (3) What can neither file tell us?"]
for target in ("django", "nginx"):
    rows = sorted({(v["VulnerabilityID"], v["Severity"], v["PkgName"], v["InstalledVersion"],
                    v.get("FixedVersion") or "none") for r in load(f"trivy/image-{target}.json").get("Results") or []
                   for v in r.get("Vulnerabilities") or [] if v["Severity"] in ("HIGH", "CRITICAL")})
    libs = sorted({f"{c['name']} {c.get('version', '')}" for c in load(f"sbom/{target}.cdx.json")["components"]
                   if c.get("type") == "library"})
    task1 += ["", f"## {target}: Trivy HIGH/CRITICAL (id, severity, package, installed, fixed)",
              *[", ".join(r) for r in rows], "", f"## {target}: SBOM libraries (name version)", "; ".join(libs)]
(L / "task1-sbom-vs-trivy.md").write_text("\n".join(task1) + "\n", encoding="utf-8")

interesting = {SQLI} | zap_paths
sample = [r for r in requests if r["http.request.uri"] in interesting]
sample = [dict(r, **{"http.file_data": body(r.get("http.file_data", ""))[:200]}) for r in sample][:12]
task2 = ["You are checking security evidence. Use only the data below; say so when it is not enough.",
         "Questions: (1) Do ZAP alert 40018 and Suricata SID 1000001 describe the same HTTP transaction?",
         "(2) What exactly does each one prove? (3) Which claims about an actual compromise are NOT supported?",
         "", "## Request sent by the pipeline", json.dumps(sent["result"] | {"started": sent["started"]})[:600],
         "", "## Suricata alerts", *[json.dumps({k: a.get(k) for k in ("timestamp", "src_ip", "src_port", "dest_ip",
                                                                     "dest_port", "alert", "http")}) for a in alerts],
         "", "## ZAP alert 40018", json.dumps([{"name": a["name"], "instances": a["instances"]} for a in zap])[:2000],
         "", "## Captured requests to those URIs (first 12)", *[json.dumps(r) for r in sample]]
(L / "task2-correlation.md").write_text("\n".join(task2) + "\n", encoding="utf-8")
for l in links:
    print(f"  [{'holds' if l['holds'] else 'does not hold'}] {l['claim']}")
