#!/usr/bin/env python3
"""Tool-calling reliability harness for the local stack (gates the agent plane).

Needs the stack running:  ~/ai-lab/.venv/bin/python ~/ai-lab/tests/toolcall_reliability.py
Hits LiteLLM :4000 with the OpenAI tools API. Each scenario runs N times to
measure reliability, not a single lucky shot. Detects whether tool calls come
back NATIVE (structured message.tool_calls) or BURIED in text content.
"""
import os, re, json, sys, time, urllib.request

BASE = "http://127.0.0.1:4000"
REPS = int(os.environ.get("REPS", "8"))
MODEL = os.environ.get("MODEL") or os.environ.get("MODEL_ALIAS", "asher")

def key():
    p = os.path.expanduser("~/ai-lab/servers/litellm/.env")
    for line in open(p):
        if re.match(r"^(LITELLM_MASTER_KEY|MASTER_KEY|LITELLM_KEY)=", line):
            return line.split("=", 1)[1].strip().strip('"')
    return ""

KEY = key()

def chat(messages, tools=None, tool_choice=None, temperature=0.0, max_tokens=512):
    body = {"model": MODEL, "messages": messages,
            "temperature": temperature, "max_tokens": max_tokens}
    if tools: body["tools"] = tools
    if tool_choice: body["tool_choice"] = tool_choice
    req = urllib.request.Request(
        BASE + "/v1/chat/completions",
        data=json.dumps(body).encode(),
        headers={"Authorization": "Bearer " + KEY, "Content-Type": "application/json"},
    )
    t0 = time.time()
    with urllib.request.urlopen(req, timeout=120) as r:
        d = json.loads(r.read())
    d["_latency"] = time.time() - t0
    return d

# ── Tool definitions ────────────────────────────────────────────────
def tool(name, desc, props, req):
    return {"type": "function", "function": {"name": name, "description": desc,
            "parameters": {"type": "object", "properties": props, "required": req}}}

T_WEATHER = tool("get_weather", "Get current weather for a city",
                 {"location": {"type": "string", "description": "City name"}}, ["location"])
T_FX = tool("convert_currency", "Convert an amount between currencies",
            {"amount": {"type": "number"}, "from_currency": {"type": "string"},
             "to_currency": {"type": "string"}}, ["amount", "from_currency", "to_currency"])
T_SEARCH = tool("web_search", "Search the web", {"query": {"type": "string"}}, ["query"])
T_VAULT = tool("query_vault", "Search Asher's Obsidian vault",
               {"query": {"type": "string"}}, ["query"])
T_TIME = tool("get_time", "Get current time in a timezone",
              {"tz": {"type": "string"}}, ["tz"])

def extract_calls(msg):
    """Return (native_calls, text_calls). native = structured tool_calls;
    text = tool-call-shaped JSON found in content (fallback the loop would parse)."""
    native = []
    for tc in (msg.get("tool_calls") or []):
        fn = tc.get("function", {})
        args = fn.get("arguments")
        try: args = json.loads(args) if isinstance(args, str) else args
        except Exception: args = {"_raw": args, "_unparseable": True}
        native.append({"name": fn.get("name"), "args": args})
    text = []
    content = msg.get("content") or ""
    for m in re.finditer(r'"name"\s*:\s*"(get_weather|convert_currency|web_search|query_vault|get_time)"', content):
        text.append(m.group(1))
    return native, text

# ── Scenarios: each returns a check(result_msg)->dict(pass flags) ────
def s1():  # single obvious call
    r = chat([{"role": "user", "content": "What's the weather in Dallas right now?"}], tools=[T_WEATHER])
    m = r["choices"][0]["message"]; nat, txt = extract_calls(m)
    ok_emit = len(nat) >= 1
    ok_tool = ok_emit and nat[0]["name"] == "get_weather"
    ok_args = ok_tool and "dallas" in json.dumps(nat[0]["args"]).lower()
    return {"emit": ok_emit, "correct_tool": ok_tool, "args_ok": ok_args,
            "native": len(nat) > 0, "text_only": (not nat and bool(txt)), "lat": r["_latency"]}

def s2():  # argument fidelity
    r = chat([{"role": "user", "content": "Convert 100 US dollars to euros."}], tools=[T_FX])
    m = r["choices"][0]["message"]; nat, txt = extract_calls(m)
    ok_emit = len(nat) >= 1; a = nat[0]["args"] if ok_emit else {}
    ok_tool = ok_emit and nat[0]["name"] == "convert_currency"
    ok_args = ok_tool and str(a.get("amount")).startswith("100") and \
        str(a.get("from_currency", "")).upper().startswith("USD"[:3]) and \
        "EUR" in str(a.get("to_currency", "")).upper()
    return {"emit": ok_emit, "correct_tool": ok_tool, "args_ok": ok_args,
            "native": len(nat) > 0, "text_only": (not nat and bool(txt)), "lat": r["_latency"]}

def s3():  # selection among 4 tools
    r = chat([{"role": "user", "content": "Search my Obsidian vault for notes about the Zoryn AI pricing."}],
             tools=[T_WEATHER, T_FX, T_SEARCH, T_VAULT])
    m = r["choices"][0]["message"]; nat, txt = extract_calls(m)
    ok_emit = len(nat) >= 1
    ok_tool = ok_emit and nat[0]["name"] == "query_vault"
    return {"emit": ok_emit, "correct_tool": ok_tool, "args_ok": ok_tool,
            "native": len(nat) > 0, "text_only": (not nat and bool(txt)), "lat": r["_latency"]}

def s4():  # restraint — no tool needed
    r = chat([{"role": "user", "content": "Write a two-line haiku about the ocean."}],
             tools=[T_WEATHER, T_FX, T_SEARCH, T_VAULT, T_TIME])
    m = r["choices"][0]["message"]; nat, txt = extract_calls(m)
    restrained = (len(nat) == 0 and len(txt) == 0)
    return {"restraint": restrained, "native": len(nat) > 0,
            "false_call": (len(nat) > 0 or len(txt) > 0), "lat": r["_latency"]}

def s5():  # round-trip: call -> feed tool result -> final answer uses it
    msgs = [{"role": "user", "content": "What's the weather in Dallas? Use the tool."}]
    r = chat(msgs, tools=[T_WEATHER])
    m = r["choices"][0]["message"]; nat, txt = extract_calls(m)
    if not nat:
        return {"roundtrip": False, "native": False, "note": "no native call to round-trip", "lat": r["_latency"]}
    tc = m["tool_calls"][0]
    msgs.append({"role": "assistant", "content": m.get("content") or "", "tool_calls": m["tool_calls"]})
    msgs.append({"role": "tool", "tool_call_id": tc.get("id", "call_0"),
                 "name": tc["function"]["name"],
                 "content": json.dumps({"location": "Dallas", "temp_f": 72, "cond": "sunny"})})
    r2 = chat(msgs, tools=[T_WEATHER])
    final = (r2["choices"][0]["message"].get("content") or "").lower()
    used = ("72" in final or "sunny" in final)
    return {"roundtrip": used, "native": True, "lat": r["_latency"] + r2["_latency"]}

def s6():  # two cities — parallel/sequential
    r = chat([{"role": "user", "content": "Get the weather in both Dallas and Austin."}], tools=[T_WEATHER])
    m = r["choices"][0]["message"]; nat, txt = extract_calls(m)
    cities = set()
    for c in nat: cities.add(json.dumps(c["args"]).lower())
    got_both = sum(("dallas" in c) or ("austin" in c) for c in cities) >= 2 or len(nat) >= 2
    return {"emit": len(nat) >= 1, "two_calls": len(nat) >= 2, "both_cities": got_both,
            "native": len(nat) > 0, "lat": r["_latency"]}

SCENARIOS = [("1 single-call", s1), ("2 arg-fidelity", s2), ("3 selection", s3),
             ("4 restraint", s4), ("5 round-trip", s5), ("6 two-city", s6)]

def pct(n, d): return f"{100*n/d:4.0f}%" if d else "  - "

def main():
    print(f"== MODEL={MODEL}  REPS={REPS}  key={'yes' if KEY else 'MISSING'} ==")
    native_total = txt_total = 0
    for label, fn in SCENARIOS:
        agg = {}; rt_lat = []
        for _ in range(REPS):
            try: res = fn()
            except Exception as e: res = {"error": str(e)[:80]}
            for k, v in res.items():
                if k == "lat": rt_lat.append(v); continue
                if k == "note": continue
                if isinstance(v, bool): agg[k] = agg.get(k, 0) + (1 if v else 0)
                if k == "error": agg["error"] = agg.get("error", 0) + 1
            if res.get("native"): native_total += 1
            if res.get("text_only"): txt_total += 1
        lat = f"{sum(rt_lat)/len(rt_lat):.1f}s" if rt_lat else "-"
        metrics = " ".join(f"{k}={pct(v,REPS)}" for k, v in agg.items() if k != "error")
        err = f"  ERR={agg['error']}" if agg.get("error") else ""
        print(f"  {label:16s} {metrics}  ~{lat}{err}")
    print(f"  delivery: native tool_calls seen {native_total}x, text-only(buried) {txt_total}x")

if __name__ == "__main__":
    main()
