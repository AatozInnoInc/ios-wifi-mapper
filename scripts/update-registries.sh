#!/usr/bin/env bash
# Regenerates the maker registries bundled with WiFiMapperCore, which turn hardware addresses and Bluetooth
# company IDs into maker names:
#   oui.tsv                  IEEE MA-L assignments, one "AABBCC<TAB>Organization" per line
#   bluetooth-companies.tsv  Bluetooth SIG company identifiers, one "000D<TAB>Name" per line
# Both sources are public. The output is committed; rerun this now and then to pick up new assignments.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
out="$root/Packages/WiFiMapperCore/Sources/WiFiMapperCore/Resources"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

oui_url="https://standards-oui.ieee.org/oui/oui.csv"
sig_url="https://bitbucket.org/bluetooth-SIG/public/raw/main/assigned_numbers/company_identifiers/company_identifiers.yaml"

# IEEE refuses some default client strings, so send a generic one.
curl -fsSL --retry 3 -A "Mozilla/5.0 (registry-update)" -o "$work/oui.csv" "$oui_url"
curl -fsSL --retry 3 -o "$work/companies.yaml" "$sig_url"

mkdir -p "$out"
python3 -I - "$work/oui.csv" "$work/companies.yaml" "$out" <<'PY'
import csv, re, sys

oui_csv, sig_yaml, out = sys.argv[1:4]

def clean(name):
    # One line per entry: drop control characters and tabs, collapse whitespace.
    name = re.sub(r"[\x00-\x1f\x7f]", " ", name)
    return re.sub(r"\s+", " ", name).strip()

ouis = {}
with open(oui_csv, newline="", encoding="utf-8", errors="replace") as f:
    for row in csv.DictReader(f):
        assignment = (row.get("Assignment") or "").strip().upper()
        name = clean(row.get("Organization Name") or "")
        if row.get("Registry") == "MA-L" and re.fullmatch(r"[0-9A-F]{6}", assignment) and name:
            ouis[assignment] = name

companies = {}
value = None
with open(sig_yaml, encoding="utf-8", errors="replace") as f:
    for line in f:
        m = re.match(r"\s*-?\s*value:\s*0x([0-9A-Fa-f]{1,4})\s*$", line)
        if m:
            value = m.group(1).upper().zfill(4)
            continue
        m = re.match(r"\s*name:\s*(.+?)\s*$", line)
        if m and value is not None:
            raw = m.group(1)
            if len(raw) >= 2 and raw[0] == raw[-1] == "'":
                raw = raw[1:-1].replace("''", "'")
            elif len(raw) >= 2 and raw[0] == raw[-1] == '"':
                raw = raw[1:-1].replace('\\"', '"')
            name = clean(raw)
            if name:
                companies[value] = name
            value = None

# Guard against an error page or a format change silently emptying the registries.
if len(ouis) < 20000 or len(companies) < 2000:
    sys.exit(f"Unexpectedly few entries (OUIs: {len(ouis)}, companies: {len(companies)}); not writing.")

with open(f"{out}/oui.tsv", "w", encoding="utf-8") as f:
    for k in sorted(ouis):
        f.write(f"{k}\t{ouis[k]}\n")
with open(f"{out}/bluetooth-companies.tsv", "w", encoding="utf-8") as f:
    for k in sorted(companies):
        f.write(f"{k}\t{companies[k]}\n")
print(f"Wrote {len(ouis)} OUIs and {len(companies)} Bluetooth companies to {out}")
PY
