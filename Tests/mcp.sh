#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -D MCP_TEST MCP/main.swift Sources/Proposals.swift -o "$work/server"
MCP_TEST_DIR="$work/inbox" "$work/server" > "$work/out" <<'JSON'
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","clientInfo":{"name":"test","version":"1"},"capabilities":{}}}
{"jsonrpc":"2.0","method":"notifications/initialized"}
{"jsonrpc":"2.0","id":2,"method":"tools/list"}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"propose_terms","arguments":{"terms":[{"written":"bad\nrow"}]}}}
{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"propose_terms","arguments":{"terms":[{"written":"My, SDK","readings":["エスディーケー","エスデーケー"]}]}}}
{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"propose_terms","arguments":{"terms":[{"written":"duplicate request"}]}}}
{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"read_dictionary"}}
{"jsonrpc":"2.0","id":7,"method":"ping"}
JSON
python3 - "$work" <<'PY'
from pathlib import Path
import sys,json,csv
work=Path(sys.argv[1])
rows=[json.loads(s) for s in (work/'out').read_text().splitlines()]
assert [r['id'] for r in rows]==list(range(1,8))
assert rows[0]['result']['protocolVersion']=='2025-06-18'
assert [t['name'] for t in rows[1]['result']['tools']]==['propose_terms']
assert [r['result']['isError'] for r in rows[2:5]]==[True,False,True]
assert rows[5]['error']['code']==-32602 and rows[6]['result']=={}
path,=(work/'inbox').glob('*.csv')
assert list(csv.reader(path.read_text().splitlines()))==[['表記','読み'],['My, SDK','エスディーケー、エスデーケー']]
print('OK: MCP negotiation, validation, queue, quoting, no dictionary access')
PY
