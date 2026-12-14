#!/usr/bin/env python3
"""Read public GitHub release/tag metadata; never modify the host or repository."""
import argparse
import json
import re
import sys
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen
from urllib.parse import quote

ROOT = Path(__file__).resolve().parents[1]
API = "https://api.github.com/repos/"
PROJECT = "masharif46/Laravel-Production-Stack"


def get_json(path):
    request = Request(API + path, headers={"Accept": "application/vnd.github+json",
                                           "User-Agent": "Laravel-Production-Stack-update-checker"})
    with urlopen(request, timeout=15) as response:
        if not response.geturl().startswith(API):
            raise ValueError("Unexpected API redirect")
        raw = response.read(8 * 1024 * 1024 + 1)
        if len(raw) > 8 * 1024 * 1024:
            raise ValueError("API response exceeds size limit")
        return json.loads(raw)


def numeric(version):
    if not isinstance(version, str) or not re.fullmatch(r"[0-9]+(?:\.[0-9]+){2,3}", version):
        raise ValueError("Not a stable numeric version")
    parts = tuple(int(p) for p in version.split("."))
    return parts + (0,) * (4 - len(parts))


def pin(source, key):
    values = re.findall(r"(?m)^\s*" + re.escape(key) + r"=([0-9]+(?:\.[0-9]+){2,3})\s*$", source)
    if len(values) != 1:
        raise ValueError(f"Cannot identify unique installer pin {key}")
    numeric(values[0])
    return values[0]


def latest_tag(repo, prefix, branch):
    # Match the requested branch explicitly, not the upstream mainline or prereleases.
    stem = "refs/tags/" + prefix
    refs = get_json(repo + "/git/matching-refs/tags/" + quote(prefix + branch + ".", safe=""))
    if not isinstance(refs, list):
        raise ValueError("Unexpected tag response")
    pattern = re.compile(re.escape(stem + branch + ".") + r"[0-9]+(?:\.[0-9]+)?\Z")
    versions = [item["ref"][len(stem):] for item in refs
                if isinstance(item, dict) and isinstance(item.get("ref"), str)
                and pattern.fullmatch(item["ref"])]
    if not versions:
        raise ValueError("No matching stable numeric tags; inspect upstream manually")
    return max(versions, key=numeric)


def compare(current, candidate):
    if current is None:
        return "branch-candidate"
    if numeric(candidate) > numeric(current):
        return "update-available"
    if numeric(candidate) < numeric(current):
        return "local-newer-than-upstream"
    return "matches"


def collect():
    release = (ROOT / "VERSION").read_text().strip()
    numeric(release)
    source = (ROOT / "install.sh").read_text()
    nginx, valkey, prom = [pin(source, k) for k in ("NGINX_VERSION", "VALKEY_VERSION", "PROM_VERSION")]
    node = pin(source, "NODE_VERSION")
    components = [
        ("Node.js", "nodejs/node", "v", "26", node),
        ("Nginx", "nginx/nginx", "release-", ".".join(nginx.split(".")[:2]), nginx),
        ("Valkey", "valkey-io/valkey", "", ".".join(valkey.split(".")[:2]), valkey),
        ("PHP", "php/php-src", "php-", "8.5", None),
        ("MySQL", "mysql/mysql-server", "mysql-", "8.4", None),
        ("Laravel", "laravel/framework", "v", "13", None),
        ("Composer", "composer/composer", "", "2", None),
        ("Prometheus (optional)", "prometheus/prometheus", "v", ".".join(prom.split(".")[:2]), prom),
    ]
    rows = []
    project = {"component": "Laravel Production Stack", "selected": release,
               "source": "https://github.com/" + PROJECT + "/releases", "candidate": None}
    try:
        obj = get_json(PROJECT + "/releases/latest")
        tag = obj.get("tag_name", "") if isinstance(obj, dict) else ""
        if not isinstance(obj, dict) or obj.get("draft") or obj.get("prerelease") or not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", tag):
            raise ValueError("No suitable published stable release")
        project.update(candidate=tag[1:], status=compare(release, tag[1:]))
    except HTTPError as exc:
        project.update(status="unavailable", detail=("No accessible published release (HTTP 404)" if exc.code == 404 else f"HTTP {exc.code}"))
    except (URLError, TimeoutError, OSError, ValueError) as exc:
        project.update(status="unavailable", detail=type(exc).__name__)
    rows.append(project)
    for name, repo, prefix, branch, current in components:
        row = {"component": name, "selected": current or branch + ".x", "source": "https://github.com/" + repo + "/tags", "candidate": None}
        try:
            candidate = latest_tag(repo, prefix, branch)
            row.update(candidate=candidate, status=compare(current, candidate))
        except HTTPError as exc:
            row.update(status="unavailable", detail=f"HTTP {exc.code}")
        except (URLError, TimeoutError, OSError, ValueError) as exc:
            row.update(status="unavailable", detail=str(exc) if isinstance(exc, ValueError) else type(exc).__name__)
        rows.append(row)
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--json", action="store_true", help="Output machine-readable report")
    args = parser.parse_args()
    try:
        rows = collect()
    except (OSError, ValueError) as exc:
        print(f"Cannot read release metadata: {exc}", file=sys.stderr)
        return 2
    if args.json:
        print(json.dumps(rows, indent=2))
    else:
        print(f"{'Component':29} {'Installer':14} {'Upstream':14} Status")
        for row in rows:
            print(f"{row['component']:29} {row['selected']:14} {row['candidate'] or '-':14} {row['status']}")
            if row.get('detail'):
                print('  ' + row['detail'])
        print("\nUpstream tags are candidates, not RPM availability or installed-version checks.")
        print("Review vendor advisories, signatures, checksums and compatibility manually. Nothing was updated.")
    return 2 if any(row['status'] == 'unavailable' for row in rows) else 0


if __name__ == "__main__":
    sys.exit(main())
