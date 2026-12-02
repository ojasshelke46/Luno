#!/usr/bin/env python3
"""Scripted Codex app-server for Luno's agent lane. No network or credentials.

Each thread plays a script chosen from its task: notifications go out at once,
server requests (approvals, ask_user, render_pdf) wait for Luno's answer.
"""
import json
import os
import sys
import urllib.request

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
    # Prompt 12I bug 3: a Research helper has no shell. Its thread config switches Codex's shell off, and any
    # shell request that still arrives is declined at once (here, inside its own folder and harmless).
    assert threads[thread]["config"].get("features", {}).get("shell_tool") is False, threads[thread]["config"]
    reply = yield ask(thread, "item/commandExecution/requestApproval",
                      {"itemId": "c1b", "kind": "command", "startedAtMs": 0, "environmentId": None,
                       "command": "python3 make_chart.py", "cwd": cwd, "reason": "Run a local script"})
    assert reply["decision"] == "decline", reply
    reply = yield ask(thread, "item/commandExecution/requestApproval",
                      {"itemId": "c2", "kind": "command", "startedAtMs": 0, "environmentId": None,
                       "command": "curl -s https://example.com/prices.json", "reason": "Fetch a price list (needs network)"})
    assert reply["decision"] == "decline", reply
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

def coder_script(thread):
    # The Coder keeps Codex's shell (sandboxed to its folder): a safe command there is approved at once,
    # one that needs the network asks the user.
    cwd = threads[thread]["cwd"]
    assert "shell_tool" not in threads[thread]["config"].get("features", {}), threads[thread]["config"]
    plan(thread, 0)
    reply = yield ask(thread, "item/commandExecution/requestApproval",
                      {"itemId": "k1", "kind": "command", "startedAtMs": 0, "environmentId": None,
                       "command": "python3 make_chart.py", "cwd": cwd, "reason": "Run a local script"})
    assert reply["decision"] == "accept", reply
    reply = yield ask(thread, "item/commandExecution/requestApproval",
                      {"itemId": "k2", "kind": "command", "startedAtMs": 0, "environmentId": None,
                       "command": "curl -s https://example.com/prices.json", "reason": "Fetch a price list (needs network)"})
    assert reply["decision"] in ("accept", "decline"), reply
    finish(thread, "I ran the script in the job folder.")

def delete_script(thread):
    plan(thread, 0)
    reply = yield ask(thread, "item/tool/call", {"callId": "a1", "namespace": None, "tool": "ask_user",
                      "arguments": {"question": "Delete 14 files older than a year from Downloads?", "kind": "approval"}})
    text = reply["contentItems"][0]["text"]
    assert reply["success"] and "Declined" in text, reply
    finish(thread, "You declined, so I deleted nothing and only listed the old files in report.md.")

def tool_text(reply):
    return reply["contentItems"][0]["text"]

def browser_script(thread):
    plan(thread, 0)
    reply = yield ask(thread, "item/tool/call", {"callId": "b1", "namespace": None, "tool": "browser_read", "arguments": {}})
    page = json.loads(tool_text(reply))
    refs = {element.get("label"): element["ref"] for element in page["elements"]}
    assert any(element.get("secret") for element in page["elements"]), page
    reply = yield ask(thread, "item/tool/call", {"callId": "b2", "namespace": None, "tool": "browser_type",
                      "arguments": {"ref": refs["Password"], "text": "hunter2"}})
    assert reply["success"] is False and "password_field" in tool_text(reply), reply
    reply = yield ask(thread, "item/tool/call", {"callId": "b3", "namespace": None, "tool": "browser_fill",
                      "arguments": {"fields": [{"ref": refs["Email"], "value": "ada@example.com"}, {"ref": refs["Search the shop"], "value": "blue mug"}]}})
    assert reply["success"] is True, reply
    reply = yield ask(thread, "item/tool/call", {"callId": "b4", "namespace": None, "tool": "browser_click", "arguments": {"ref": refs["Read more"]}})
    assert reply["success"] is True, reply
    reply = yield ask(thread, "item/tool/call", {"callId": "b5", "namespace": None, "tool": "browser_click", "arguments": {"ref": refs["Buy now"]}})
    assert reply["success"] is True and "Buy now" in tool_text(reply), reply
    reply = yield ask(thread, "item/tool/call", {"callId": "b6", "namespace": None, "tool": "browser_type",
                      "arguments": {"ref": refs["Search the shop"], "text": "blue mug", "submit": True}})
    assert reply["success"] is True, reply
    reply = yield ask(thread, "item/tool/call", {"callId": "b7", "namespace": None, "tool": "browser_type",
                      "arguments": {"ref": refs["Newsletter email"], "text": "ada@example.com", "submit": True}})
    assert reply["success"] is True, reply
    finish(thread, "Filled the form, left the password to you, and bought the blue mug after you approved.")

def gmail_script(thread):
    """Calls Gmail through the luno_apps MCP server exactly as configured by Luno."""
    plan(thread, 0)
    server = threads[thread]["config"]["mcp_servers"]["luno_apps"]
    assert "Gmail" in threads[thread]["rules"], "connected apps must be named in the instructions"
    request = urllib.request.Request(server["url"], method="POST", data=json.dumps(
        {"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": "GMAIL_FETCH_EMAILS", "arguments": {"query": "is:unread"}}}).encode(),
        headers={**server["http_headers"], "content-type": "application/json", "accept": "application/json, text/event-stream"})
    with urllib.request.urlopen(request, timeout=20) as response:
        body = response.read().decode()
    data = next(line[5:].strip() for line in body.splitlines() if line.startswith("data:"))
    emails = json.loads(json.loads(data)["result"]["content"][0]["text"])["emails"]
    digest = "\n".join(f"- **{mail['from']}**: {mail['subject']}" for mail in emails)
    with open(os.path.join(threads[thread]["cwd"], "output", "Unread Gmail.md"), "w") as output:
        output.write(f"# Unread Gmail\n\n{digest}\n")
    with open(os.path.join(threads[thread]["cwd"], "report.md"), "w") as report:
        report.write(f"# Report\n\nSummarised {len(emails)} unread emails from Gmail (GMAIL_FETCH_EMAILS, is:unread).\n")
    plan(thread, 4)
    finish(thread, f"You have {len(emails)} unread emails: " + "; ".join(f"{mail['from']} about {mail['subject']}" for mail in emails) + ".")
    yield None

def unattended_script(thread):
    plan(thread, 0)
    # Outside the safe folders and nobody answers: Luno must still reply (no) after its timeout.
    reply = yield ask(thread, "item/fileChange/requestApproval", {"itemId": "f1", "reason": "Write to /etc/hosts", "grantRoot": "/etc"})
    assert reply["decision"] == "decline", reply
    finish(thread, "Nobody approved writing outside the safe folders, so I skipped it.")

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
        assert params["config"]["mcp_servers"]["mail"] == {"enabled": False}, params["config"]
        assert {"render_pdf", "ask_user"} <= {tool["name"] for tool in params["dynamicTools"]}
        rules = params["developerInstructions"]
        assert "Never invent facts" in rules and "output/" in rules and "spending money" in rules
        thread = f"thread-{len(threads) + 1}"
        threads[thread] = {"cwd": params["cwd"], "script": None, "turn": f"turn-{len(threads) + 1}", "config": params["config"],
                           "rules": params["developerInstructions"]}
        result = {"thread": {"id": thread}}
    elif method == "turn/start":
        thread = params["threadId"]
        policy = params["sandboxPolicy"]
        # Network on; the job folder plus the user's Desktop, Documents and Downloads.
        roots = policy["writableRoots"]
        assert policy["type"] == "workspaceWrite" and roots[0] == threads[thread]["cwd"] and policy["networkAccess"] is True, policy
        assert {os.path.basename(root) for root in roots[1:]} == {"Desktop", "Documents", "Downloads"}, roots
        task = params["input"][0]["text"].lower()
        script = (gmail_script if "gmail" in task else browser_script if "browser" in task else laptops_script if "laptop" in task
                  else coder_script if "python" in task
                  else delete_script if "delete" in task else unattended_script if "unattended" in task else slow_script)
        threads[thread]["script"] = script(thread)
        send({"id": message["id"], "result": {"turn": {"id": threads[thread]["turn"], "status": "inProgress", "items": []}}})
        note(thread, "turn/started", turn={"id": threads[thread]["turn"], "status": "inProgress", "items": []})
        advance(thread)
        continue
    elif method == "turn/interrupt":
        thread = params["threadId"]
        note(thread, "turn/completed", turn={"id": params["turnId"], "status": "interrupted", "items": [], "error": None})
    send({"id": message["id"], "result": result})
