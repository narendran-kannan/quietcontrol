#!/usr/bin/env python3
"""Create QuietControl milestones, labels, and issues from docs/issues/*.md.

Idempotent: existing issues are matched by title and updated in place.
Cross references written as {{QC-03}} are replaced with the real GitHub issue number.

Usage:
    ~/.local/bin/gh auth login        # once, or export GITHUB_TOKEN
    python3 scripts/create_issues.py --repo OWNER/quietcontrol
    python3 scripts/create_issues.py --dry-run
"""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ISSUES_DIR = ROOT / "docs" / "issues"
ISSUE_MAP_MD = ROOT / "docs" / "ISSUE_MAP.md"
ISSUE_MAP_JSON = ROOT / "docs" / "issue_map.json"
API = "https://api.github.com"

LABEL_COLORS = {
    "type:task": "0E8A16",
    "type:feature": "1D76DB",
    "type:test": "FBCA04",
    "area:infra": "BFD4F2",
    "area:core": "5319E7",
    "area:ble": "006B75",
    "area:protocol": "0052CC",
    "area:ui": "D93F0B",
    "area:mac-audio": "F9D0C4",
    "area:rules": "A2EEEF",
    "area:docs": "0075CA",
    "priority:p0": "B60205",
    "priority:p1": "D93F0B",
    "priority:p2": "FBCA04",
    "risk:high": "B60205",
    "hardware-needed": "D4C5F9",
    "hardware-report": "D4C5F9",
    "bug": "D73A4A",
    "blocked": "000000",
}

MILESTONE_DESCRIPTIONS = {
    "M0 - Foundations": "Buildable skeleton, CI, and a read-only BLE hardware probe.",
    "M1 - BMAP Core": "Pure-Swift BMAP codec, LE segmentation, typed decoders/builders, fixtures, safety validators.",
    "M2 - BLE Transport & Session": "CoreBluetooth transport, request broker, lifecycle/reconnect, and virtual-headphone tests.",
    "M3 - MVP Menu-Bar App (v0.1)": "Menu-bar UI, status/battery, listening modes, Launch at Login, URL/CLI.",
    "M4 - Immersive Audio & EQ (v0.2)": "Immersive Still/Motion with guarded writes and manual 3-band EQ presets.",
    "M5 - Audio Sources & Mac Audio (v0.3)": "Sources read model, switching fallbacks, pairing, Mac audio recovery, earbuds battery.",
    "M6 - Automation & Differentiators (v0.4)": "Context rules, native automation surface, local Smart EQ, optional RFCOMM fallback.",
    "M7 - Docs, Hardening & v1.0": "Protocol/privacy/security/contributor docs and signed release packaging.",
}


def gh_token() -> str:
    token = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN")
    if token:
        return token.strip()
    gh = os.environ.get("GH_BIN")
    candidates = [gh] if gh else []
    candidates += [str(Path.home() / ".local/bin/gh"), "gh"]
    for binary in candidates:
        if not binary:
            continue
        try:
            out = subprocess.run(
                [binary, "auth", "token", "--hostname", "github.com"],
                capture_output=True, text=True, timeout=15,
            )
        except (FileNotFoundError, subprocess.TimeoutExpired):
            continue
        if out.returncode == 0 and out.stdout.strip():
            return out.stdout.strip()
    sys.exit(
        "No GitHub token found. Authenticate first (~/.local/bin/gh auth login) "
        "or export GITHUB_TOKEN."
    )


class GitHub:
    def __init__(self, token: str):
        self.token = token

    def request(self, method: str, path: str, body=None, ok=(200, 201), params=None):
        url = path if path.startswith("http") else API + path
        if params:
            sep = "&" if "?" in url else "?"
            url = url + sep + urllib.parse.urlencode(params)
        data = None if body is None else json.dumps(body).encode()
        req = urllib.request.Request(url, data=data, method=method)
        req.add_header("Authorization", f"Bearer {self.token}")
        req.add_header("Accept", "application/vnd.github+json")
        req.add_header("X-GitHub-Api-Version", "2022-11-28")
        if data is not None:
            req.add_header("Content-Type", "application/json")
        try:
            with urllib.request.urlopen(req, timeout=60) as resp:
                raw = resp.read().decode()
                return json.loads(raw) if raw else None
        except urllib.error.HTTPError as e:
            detail = e.read().decode(errors="replace")
            raise RuntimeError(f"{method} {url} -> HTTP {e.code}: {detail}") from None

    def paginate(self, path: str, params=None):
        out = []
        page = 1
        while True:
            q = dict(params or {})
            q["per_page"] = 100
            q["page"] = page
            batch = self.request("GET", path, params=q)
            if not isinstance(batch, list) or not batch:
                break
            out.extend(batch)
            if len(batch) < 100:
                break
            page += 1
        return out


def parse_issue_file(path: Path):
    text = path.read_text(encoding="utf-8")
    if not text.startswith("---\n"):
        raise ValueError(f"{path}: missing front matter")
    end = text.find("\n---\n", 4)
    if end < 0:
        raise ValueError(f"{path}: unterminated front matter")
    meta = {}
    for line in text[4:end].splitlines():
        if not line.strip():
            continue
        if ":" not in line:
            raise ValueError(f"{path}: bad front-matter line: {line!r}")
        key, value = line.split(":", 1)
        value = value.strip()
        try:
            meta[key.strip()] = json.loads(value)
        except json.JSONDecodeError:
            meta[key.strip()] = value
    body = text[end + len("\n---\n"):].lstrip("\n")
    for required in ("id", "title", "labels", "milestone", "depends_on"):
        if required not in meta:
            raise ValueError(f"{path}: missing {required}")
    meta["_path"] = path
    meta["_body"] = body
    return meta


def load_issues():
    issues = [parse_issue_file(p) for p in sorted(ISSUES_DIR.glob("qc-*.md"))]
    issues.sort(key=lambda i: int(re.search(r"(\d+)", i["id"]).group(1)))
    ids = [i["id"] for i in issues]
    if len(ids) != len(set(ids)):
        raise ValueError("duplicate local issue ids")
    for issue in issues:
        for dep in issue["depends_on"]:
            if dep not in ids:
                raise ValueError(f"{issue['id']} depends on unknown {dep}")
    return issues


def render_body(issue, numbers: dict[str, int] | None):
    lines = [f"> Local backlog ID: **{issue['id']}** · Milestone: **{issue['milestone']}**"]
    deps = issue["depends_on"]
    if deps:
        if numbers:
            dep_text = ", ".join(f"#{numbers[d]}" for d in deps)
        else:
            dep_text = ", ".join(deps)
        lines.append(f"> Depends on: {dep_text}")
    else:
        lines.append("> Depends on: none")
    lines.append("")
    body = issue["_body"].strip() + "\n"
    if numbers:
        def repl(m):
            local = m.group(1)
            if local not in numbers:
                raise KeyError(f"unknown cross reference {local} in {issue['id']}")
            return f"#{numbers[local]}"
        body = re.sub(r"\{\{(QC-\d+)\}\}", repl, body)
    else:
        body = re.sub(r"\{\{(QC-\d+)\}\}", lambda m: f"`{m.group(1)}`", body)
    return "\n".join(lines) + "\n" + body


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo", default=os.environ.get("QUIETCONTROL_REPO", "narendran-kannan/quietcontrol"))
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--skip-map-write", action="store_true")
    args = ap.parse_args()

    issues = load_issues()
    if args.dry_run:
        for issue in issues:
            print(f"{issue['id']}: {issue['title']} [{issue['milestone']}] deps={issue['depends_on']}")
            render_body(issue, None)
        print(f"\n{len(issues)} issues parsed OK.")
        return

    gh = GitHub(gh_token())
    repo = args.repo

    # 1. Labels
    existing_labels = {l["name"]: l for l in gh.paginate(f"/repos/{repo}/labels")}
    wanted_labels = set(LABEL_COLORS)
    for issue in issues:
        wanted_labels.update(issue["labels"])
    for name in sorted(wanted_labels):
        color = LABEL_COLORS.get(name, "EDEDED")
        if name in existing_labels:
            existing = existing_labels[name]
            if existing.get("color", "").lower() != color.lower():
                gh.request("PATCH", f"/repos/{repo}/labels/{urllib.parse.quote(name)}", {"color": color})
        else:
            gh.request("POST", f"/repos/{repo}/labels", {"name": name, "color": color, "description": ""})
    print(f"Labels ready ({len(wanted_labels)}).")

    # 2. Milestones
    existing_milestones = {m["title"]: m for m in gh.paginate(f"/repos/{repo}/milestones", {"state": "all"})}
    milestone_numbers = {}
    for title in MILESTONE_DESCRIPTIONS:
        if title in existing_milestones:
            milestone_numbers[title] = existing_milestones[title]["number"]
        else:
            created = gh.request(
                "POST", f"/repos/{repo}/milestones",
                {"title": title, "description": MILESTONE_DESCRIPTIONS[title], "state": "open"},
            )
            milestone_numbers[title] = created["number"]
    print("Milestones ready:", ", ".join(f"{t} (#{n})" for t, n in milestone_numbers.items()))

    # 3. Issues (create or update by exact title)
    existing_issues = {
        i["title"]: i for i in gh.paginate(f"/repos/{repo}/issues", {"state": "all"})
        if "pull_request" not in i
    }
    numbers: dict[str, int] = {}
    created_count = 0
    for issue in issues:
        title = issue["title"]
        ms = milestone_numbers.get(issue["milestone"])
        if ms is None:
            raise RuntimeError(f"unknown milestone {issue['milestone']!r} in {issue['id']}")
        payload = {
            "title": title,
            "body": render_body(issue, None),
            "labels": issue["labels"],
            "milestone": ms,
        }
        if title in existing_issues:
            num = existing_issues[title]["number"]
            gh.request("PATCH", f"/repos/{repo}/issues/{num}", payload)
        else:
            created = gh.request("POST", f"/repos/{repo}/issues", payload)
            num = created["number"]
            created_count += 1
        numbers[issue["id"]] = num
        print(f"  {issue['id']} -> #{num} {title}")

    # 4. Second pass: resolve {{QC-xx}} cross references and dependency numbers.
    for issue in issues:
        num = numbers[issue["id"]]
        gh.request("PATCH", f"/repos/{repo}/issues/{num}", {"body": render_body(issue, numbers)})
    print(f"Issues ready ({len(issues)} total, {created_count} newly created); cross-references resolved.")

    # 5. Write mapping docs.
    if not args.skip_map_write:
        rows = ["# Issue map", "",
                "Generated by `scripts/create_issues.py`. Maps local backlog IDs to GitHub issues.", "",
                "| ID | Issue | Milestone | Depends on |", "|---|---|---|---|"]
        mapping = {}
        for issue in issues:
            num = numbers[issue["id"]]
            deps = ", ".join(f"#{numbers[d]}" for d in issue["depends_on"]) or "—"
            url = f"https://github.com/{repo}/issues/{num}"
            rows.append(f"| {issue['id']} | [#{num}]({url}) {issue['title']} | {issue['milestone']} | {deps} |")
            mapping[issue["id"]] = {
                "number": num, "title": issue["title"], "milestone": issue["milestone"],
                "url": url, "depends_on": issue["depends_on"], "file": str(issue["_path"].relative_to(ROOT)),
            }
        ISSUE_MAP_MD.write_text("\n".join(rows) + "\n", encoding="utf-8")
        ISSUE_MAP_JSON.write_text(json.dumps(mapping, indent=2) + "\n", encoding="utf-8")
        print(f"Wrote {ISSUE_MAP_MD.relative_to(ROOT)} and {ISSUE_MAP_JSON.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
