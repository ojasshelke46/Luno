#!/usr/bin/env python3
"""Scripted Codex app-server for Luno's agent lane. No network or credentials.

Each thread plays a script chosen from its task: notifications go out at once,
server requests (approvals, ask_user, render_pdf) wait for Luno's answer.
"""
import json
import os
import sys

args = sys.argv[1:]
assert "--disable" not in args or "shell_tool" not in args, "agent lane must keep the shell"
assert 'web_search="live"' in args, "agent lane needs live web search"

def send(message):
    print(json.dumps(message), flush=True)

threads = {}        # thread id -> {"cwd", "script", "turn"}
waiting = {}        # server request id -> thread id
next_request = [1000]

def note(thread, method, **params):
    send({"method": method, "params": {"threadId": thread, **params}})

def plan(thread, done):
    steps = ["Read memory.md", "Search current laptop prices", "Write the comparison", "Render the PDF"]
    note(thread, "turn/plan/updated", turnId=threads[thread]["turn"], explanation=None,
         plan=[{"step": s, "status": "completed" if i < done else ("inProgress" if i == done else "pending")} for i, s in enumerate(steps)])

def ask(thread, method, params):
    request_id = next_request[0]
    next_request[0] += 1
    waiting[request_id] = thread
    send({"id": request_id, "method": method, "params": {"threadId": thread, "turnId": threads[thread]["turn"], **params}})

def finish(thread, message, status="completed"):
    turn = threads[thread]["turn"]
    note(thread, "item/completed", turnId=turn, item={"type": "agentMessage", "id": "final", "text": message})
    note(thread, "turn/completed", turn={"id": turn, "status": status, "items": [], "error": None})

def laptops_script(thread):
    cwd = threads[thread]["cwd"]
    plan(thread, 0)
    note(thread, "item/started", turnId=threads[thread]["turn"], item={"type": "webSearch", "id": "s1", "query": "best laptops under 80000 rupees"})
    plan(thread, 2)
    with open(os.path.join(cwd, "tmp", "laptops.html"), "w") as html:
        html.write("""<html><body style="font-family:-apple-system;margin:40px"><h1>Laptops under ₹80,000</h1>
        <table border=1 cellpadding=6><tr><th>Laptop</th><th>Price</th><th>CPU</th></tr>
        <tr><td>Alpha 14</td><td>₹74,990</td><td>Ryzen 7</td></tr><tr><td>Beta 15</td><td>₹78,500</td><td>Core i5</td></tr>
        <tr><td>Gamma Air</td><td>₹79,900</td><td>M-series</td></tr></table><p>Sources: fixture data.</p></body></html>""")
    note(thread, "item/started", turnId=threads[thread]["turn"], item={"type": "commandExecution", "id": "c1", "command": "ls tmp"})
    reply = yield ask(thread, "item/commandExecution/requestApproval",
                      {"itemId": "c2", "kind": "command", "startedAtMs": 0, "environmentId": None,
                       "command": "curl -s https://example.com/prices.json", "reason": "Fetch a price list (needs network)"})
    assert reply["decision"] in ("accept", "decline"), reply
    reply = yield ask(thread, "item/tool/call", {"callId": "p1", "namespace": None, "tool": "render_pdf",
                      "arguments": {"html_path": "tmp/laptops.html", "pdf_path": "output/Laptops under 80k.pdf", "one_page": True}})
    assert reply["success"] is True, reply
    assert "1 A4 page" in reply["contentItems"][0]["text"], reply
    escape = yield ask(thread, "item/tool/call", {"callId": "p2", "namespace": None, "tool": "render_pdf",
                       "arguments": {"html_path": "tmp/laptops.html", "pdf_path": "../../escape.pdf"}})
    assert escape["success"] is False, "paths outside the job folder must be refused"
    with open(os.path.join(cwd, "report.md"), "w") as report:
        report.write("# Report\n\nCompared three laptops under ₹80,000. Sources: fixture data.\n")
    plan(thread, 4)
    finish(thread, "I made a one-page PDF comparing three laptops under ₹80,000. It's in output/Laptops under 80k.pdf.")

def delete_script(thread):
    plan(thread, 0)
    reply = yield ask(thread, "item/tool/call", {"callId": "a1", "namespace": None, "tool": "ask_user",
                      "arguments": {"question": "Delete 14 files older than a year from Downloads?", "kind": "approval"}})
    text = reply["contentItems"][0]["text"]
    assert reply["success"] and "Declined" in text, reply
    finish(thread, "You declined, so I deleted nothing and only listed the old files in report.md.")

def slow_script(thread):
    plan(thread, 0)
    note(thread, "item/started", turnId=threads[thread]["turn"], item={"type": "reasoning", "id": "r1"})
    yield None  # runs until Luno interrupts the turn

def advance(thread, reply=None):
    script = threads[thread]["script"]
    try:
        script.send(reply) if reply is not None else next(script)
    except StopIteration:
        pass

for line in sys.stdin:
    message = json.loads(line)
    if "method" not in message:
        thread = waiting.pop(message.get("id"), None)
        if thread:
            advance(thread, message.get("result") or {"error": message.get("error")})
        continue
    if "id" not in message:
        continue
    method, params, result = message["method"], message.get("params", {}), {}
    if method == "account/read":
        result = {"account": {"type": "chatgpt"}}
    elif method == "mcpServerStatus/list":
        result = {"data": [{"name": "mail"}]}
    elif method == "thread/start":
        assert params["sandbox"] == "workspace-write" and params["approvalPolicy"] == "on-request", params
        assert params["config"]["mcp_servers"] == {"mail": {"enabled": False}}, params["config"]
        assert {tool["name"] for tool in params["dynamicTools"]} == {"render_pdf", "ask_user"}
        rules = params["developerInstructions"]
        assert "Never invent facts" in rules and "output/" in rules and "spending money" in rules
        thread = f"thread-{len(threads) + 1}"
        threads[thread] = {"cwd": params["cwd"], "script": None, "turn": f"turn-{len(threads) + 1}"}
        result = {"thread": {"id": thread}}
    elif method == "turn/start":
        thread = params["threadId"]
        policy = params["sandboxPolicy"]
        assert policy["type"] == "workspaceWrite" and policy["writableRoots"] == [threads[thread]["cwd"]] and not policy["networkAccess"]
        task = params["input"][0]["text"].lower()
        script = laptops_script if "laptop" in task else (delete_script if "delete" in task else slow_script)
        threads[thread]["script"] = script(thread)
        send({"id": message["id"], "result": {"turn": {"id": threads[thread]["turn"], "status": "inProgress", "items": []}}})
        note(thread, "turn/started", turn={"id": threads[thread]["turn"], "status": "inProgress", "items": []})
        advance(thread)
        continue
    elif method == "turn/interrupt":
        thread = params["threadId"]
        note(thread, "turn/completed", turn={"id": params["turnId"], "status": "interrupted", "items": [], "error": None})
    send({"id": message["id"], "result": result})
