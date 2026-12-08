#!/usr/bin/env python3
"""Run every query of the dashboard files against Prometheus and report errors or empty results.

Usage (on the VM): python3 analysis/check_dashboard.py grafana/dashboards/*.json
The address can be changed with PROM=http://host:port. Standard library only.
Some queries are empty when idle on purpose (packet size, impairment marker).
"""
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request

PROM = os.environ.get("PROM", "http://127.0.0.1:9090")


def run(expr):
    url = f"{PROM}/api/v1/query?" + urllib.parse.urlencode({"query": expr})
    try:
        with urllib.request.urlopen(url, timeout=10) as reply:
            return len(json.load(reply)["data"]["result"]), None
    except urllib.error.HTTPError as error:
        return 0, json.load(error).get("error", str(error))


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    errors = 0
    for path in sys.argv[1:]:
        dashboard = json.load(open(path, encoding="utf-8"))
        print(f"== {dashboard['title']}")
        for panel in dashboard["panels"]:
            for target in panel.get("targets", []):
                count, error = run(target["expr"])
                name = f"{panel['title']} / {target.get('legendFormat') or target['refId']}"
                if error:
                    errors += 1
                    print(f"  ERROR  {name}: {error}")
                elif count == 0:
                    print(f"  empty  {name}")
        print("  checked")
    sys.exit(1 if errors else 0)


if __name__ == "__main__":
    main()
