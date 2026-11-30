#!/usr/bin/env python3
"""Render an Openflow MySQL CDC config.json (and optional SQL) from a flat pod.yaml.

Usage:
  render_config.py pods/pod02/pod.yaml build/pod02/config.json [--sql TEMPLATE OUT] [--template T]
  render_config.py pods/pod02/pod.yaml --get KEY        # print one value (used by deploy_pod.sh)
No third-party dependencies (pod.yaml is flat key: value).
"""
import argparse, json, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_TEMPLATE = os.path.join(HERE, "..", "assets", "config.template.json")
REQUIRED = ["pod_id", "endpoint", "port", "cdc_user", "secret_fqn", "include_schemas",
            "dest_database", "warehouse", "merge_cron", "driver_jar"]


def load_pod(path):
    vals = {}
    for n, line in enumerate(open(path), 1):
        line = re.sub(r"\s+#.*$", "", line).rstrip()
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        if ":" not in line:
            sys.exit(f"{path}:{n}: expected 'key: value'")
        k, v = line.split(":", 1)
        vals[k.strip()] = v.strip().strip("'\"")
    missing = [k for k in REQUIRED if not vals.get(k)]
    if missing:
        sys.exit(f"{path}: missing required keys: {', '.join(missing)}")
    schemas = [s.strip() for s in vals["include_schemas"].split(",") if s.strip()]
    for s in schemas:
        if not re.fullmatch(r"[A-Za-z0-9_$]+", s):
            sys.exit(f"invalid schema name: {s!r}")
    vals["table_pattern"] = "(" + "|".join(schemas) + r")\..*"
    parts = vals["secret_fqn"].split(".")
    if len(parts) != 3:
        sys.exit(f"secret_fqn must be DB.SCHEMA.NAME, got {vals['secret_fqn']!r}")
    vals["secret_db"], vals["secret_schema"] = parts[0], parts[1]
    return vals


def fill(obj, vals):
    if isinstance(obj, str):
        out = re.sub(r"\{\{(\w+)\}\}", lambda m: vals[m.group(1)], obj)
        return out
    if isinstance(obj, list):
        return [fill(x, vals) for x in obj]
    if isinstance(obj, dict):
        return {k: fill(v, vals) for k, v in obj.items()}
    return obj


def main():
    p = argparse.ArgumentParser()
    p.add_argument("pod_yaml")
    p.add_argument("out", nargs="?")
    p.add_argument("--template", default=DEFAULT_TEMPLATE)
    p.add_argument("--sql", nargs=2, metavar=("TEMPLATE", "OUT"))
    p.add_argument("--get")
    a = p.parse_args()
    vals = load_pod(a.pod_yaml)
    if a.get:
        print(vals.get(a.get, ""))
        return
    try:
        cfg = fill(json.load(open(a.template)), vals)
    except KeyError as e:
        sys.exit(f"template uses {e} which is not in {a.pod_yaml}")
    if a.out:
        os.makedirs(os.path.dirname(a.out) or ".", exist_ok=True)
        json.dump(cfg, open(a.out, "w"), indent=2)
        print(f"wrote {a.out}")
    if a.sql:
        sql = re.sub(r"\{\{(\w+)\}\}", lambda m: vals[m.group(1)], open(a.sql[0]).read())
        os.makedirs(os.path.dirname(a.sql[1]) or ".", exist_ok=True)
        open(a.sql[1], "w").write(sql)
        print(f"wrote {a.sql[1]}")


if __name__ == "__main__":
    main()
