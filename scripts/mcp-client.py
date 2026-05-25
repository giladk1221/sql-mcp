#!/usr/bin/env python3
"""
Interactive MCP client for the SQL MCP demo.

Usage:
    python3 scripts/mcp-client.py [mi-multidb|obo]

Then type a tool call as JSON, e.g.:
    > describe_entities
    > read_records Customer
    > read_records Customer 5
    > read_records GLAccount
    > aggregate Order count
    > quit

Uses client credentials (Sales App secret) to get a token. Tokens are valid
for ~1 hour and auto-refresh when expired.
"""
import os, sys, json, time, urllib.request, urllib.error
from pathlib import Path

# Load .entra-values
ENV = {}
for line in (Path(__file__).parent.parent / ".entra-values").read_text().splitlines():
    if "=" in line and not line.startswith("#"):
        k, v = line.split("=", 1)
        ENV[k.strip()] = v.strip().strip("'").strip('"')

TENANT  = ENV["TENANT_ID"]
APP_ID  = ENV["SALES_APP_ID"]
SECRET  = ENV["DAB_OBO_CLIENT_SECRET"]

APIM = os.environ.get("APIM", "sqlmcp-apim-khl4t7")
GW   = f"https://{APIM}.azure-api.net"
EP   = sys.argv[1] if len(sys.argv) > 1 else "mi-multidb"
URL  = f"{GW}/{EP}/mcp"

_token = {"value": None, "expires": 0}
def token():
    if _token["value"] and time.time() < _token["expires"] - 60:
        return _token["value"]
    data = f"client_id={APP_ID}&client_secret={SECRET}&scope=api://{APP_ID}/.default&grant_type=client_credentials".encode()
    r = urllib.request.urlopen(urllib.request.Request(
        f"https://login.microsoftonline.com/{TENANT}/oauth2/v2.0/token",
        data=data, method="POST",
        headers={"Content-Type": "application/x-www-form-urlencoded"}), timeout=30)
    d = json.loads(r.read())
    _token["value"] = d["access_token"]
    _token["expires"] = time.time() + d["expires_in"]
    print(f"  (new token, expires in {d['expires_in']}s)")
    return _token["value"]

_sid = None
def call(payload):
    global _sid
    h = {"Authorization": f"Bearer {token()}",
         "Content-Type": "application/json",
         "Accept": "application/json, text/event-stream"}
    if _sid:
        h["mcp-session-id"] = _sid
    r = urllib.request.urlopen(urllib.request.Request(
        URL, data=json.dumps(payload).encode(), method="POST", headers=h), timeout=60)
    if r.headers.get("mcp-session-id"):
        _sid = r.headers["mcp-session-id"]
    body = r.read().decode()
    for line in body.split("\n"):
        if line.startswith("data: "):
            return json.loads(line[6:])
    return json.loads(body) if body else None

def pretty(d):
    return json.dumps(d, indent=2)[:2000]

# Initialize session
print(f"Endpoint:  {URL}")
print(f"Audience:  api://{APP_ID}")
r = call({"jsonrpc":"2.0","id":1,"method":"initialize",
         "params":{"protocolVersion":"2025-06-18","capabilities":{},
                   "clientInfo":{"name":"mcp-client","version":"1.0"}}})
si = r['result']['serverInfo']
print(f"Connected: {si['name']} v{si['version']}  session={_sid}\n")
call({"jsonrpc":"2.0","method":"notifications/initialized"})

print("Commands:")
print("  describe_entities")
print("  read_records <Entity> [first]")
print("  aggregate <Entity> count|sum:<field>|avg:<field>|min:<field>|max:<field>")
print("  tools                   # list available tools")
print("  raw {json...}           # send raw JSON-RPC payload")
print("  quit\n")

next_id = 100
while True:
    try:
        line = input(f"[{EP}]> ").strip()
    except (EOFError, KeyboardInterrupt):
        print(); break
    if not line: continue
    if line in ("quit","exit","q"): break

    next_id += 1
    p = line.split()
    cmd = p[0]
    args = {}

    if cmd == "tools":
        r = call({"jsonrpc":"2.0","id":next_id,"method":"tools/list","params":{}})
        for t in r.get('result',{}).get('tools',[]):
            print(f"  {t['name']:22} {t.get('description','')[:80]}")
        continue

    if cmd == "describe_entities":
        tool, args = "describe_entities", {}
    elif cmd == "read_records":
        if len(p) < 2: print("usage: read_records <Entity> [first]"); continue
        args = {"entity": p[1]}
        if len(p) > 2: args["first"] = int(p[2])
        tool = "read_records"
    elif cmd == "aggregate":
        if len(p) < 3:
            print("usage: aggregate <Entity> <function>:<field>   (e.g. count:Id, sum:TotalUsd)")
            continue
        args = {"entity": p[1]}
        agg = p[2]
        if ":" in agg:
            fn, field = agg.split(":", 1)
            args["function"] = fn
            args["field"] = field
        else:
            print("usage: aggregate <Entity> <function>:<field>   (count needs a field too, usually Id)")
            continue
        tool = "aggregate_records"
    elif cmd == "raw":
        try:
            payload = json.loads(line[4:].strip())
            r = call(payload)
            print(pretty(r)); continue
        except Exception as e:
            print(f"  parse error: {e}"); continue
    else:
        print(f"unknown command: {cmd}"); continue

    r = call({"jsonrpc":"2.0","id":next_id,"method":"tools/call",
             "params":{"name": tool, "arguments": args}})
    content = (r.get('result',{}) or {}).get('content',[])
    if content and content[0].get('type')=='text':
        try:
            print(pretty(json.loads(content[0]['text'])))
        except:
            print(content[0]['text'][:2000])
    elif r and r.get('error'):
        print(f"  ERROR: {r['error']}")
    else:
        print(pretty(r))
