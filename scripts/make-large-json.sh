#!/usr/bin/env bash
# Writes a large JSON file for trying the large-file viewer by hand.
#
#   scripts/make-large-json.sh [size-in-MB] [output-file]
#
# Defaults to 1024 MB in a temporary folder. The file is an array of records like an API
# export (about 300 bytes each), streamed to disk so the script itself uses little memory.
set -euo pipefail

size_mb="${1:-1024}"
output="${2:-${TMPDIR:-/tmp}/lf-paper-large-${size_mb}MB.json}"

if ! [[ "$size_mb" =~ ^[0-9]+$ ]] || (( size_mb < 1 )); then
    echo "Size must be a whole number of megabytes, got: $size_mb" >&2
    exit 1
fi

python3 -I - "$size_mb" "$output" <<'PY'
import sys

target = int(sys.argv[1]) * 1024 * 1024
path = sys.argv[2]
written = 0
index = 0
with open(path, "w", encoding="utf-8") as out:
    out.write("[")
    written += 1
    while written < target:
        record = (
            f'{"," if index else ""}{{"id":{index},"name":"User {index}","email":"user{index}@example.com",'
            f'"active":{"true" if index % 3 == 0 else "false"},"score":{index * 1.5},'
            f'"tags":["alpha","beta","gamma"],'
            f'"address":{{"street":"{index} Main Street","city":"Springfield","zip":"{10000 + index % 90000}"}},'
            f'"notes":"Lorem ipsum dolor sit amet, consectetur adipiscing elit."}}'
        )
        out.write(record)
        written += len(record)
        index += 1
    out.write("]")
print(f"Wrote {index:,} records ({(written + 1) / 1048576:.0f} MB) to {path}")
PY
