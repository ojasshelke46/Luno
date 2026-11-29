#!/usr/bin/env python3
"""App-server fixture for the signed-in voice path. No network or credentials."""
import base64
import hashlib
import json
import os
import re
import sys
import time

def send(message):
    print(json.dumps(message), flush=True)

signed_in = False
cleanup_thread = False
for line in sys.stdin:
    message = json.loads(line)
    if "id" not in message:
        continue
    method = message["method"]
    params = message["params"]
    result = {}
    if method == "account/read":
        result = {"account": {"type": "chatgpt"} if signed_in else None}
    elif method == "account/login/start":
        assert params["type"] == "chatgpt"
        result = {"type": "chatgpt", "loginId": "fixture-login", "authUrl": "https://login.invalid/fixture"}
    elif method == "model/list":
        result = {"data": [{"model": "test-vision", "inputModalities": ["image"], "supportedReasoningEfforts": [{"reasoningEffort": "low"}]}]}
    elif method == "mcpServerStatus/list":
        result = {"data": []}
    elif method == "thread/start":
        assert params["ephemeral"] and params["sandbox"] == "read-only"
        cleanup_thread = params["baseInstructions"].startswith("Edit the dictated text")
        result = {"thread": {"id": "fixture"}}
    elif method == "turn/start":
        assert params["effort"] == "low"
        images = [item["url"] for item in params["input"] if item.get("type") == "image"]
        question = params["input"][-1]["text"].lower()
        if images:
            label = next(item["text"] for item in params["input"] if item.get("text", "").startswith("screen1"))
            width, height = map(int, re.search(r"(\d+)×(\d+)", label).groups())
            target = f"INT:{round(1194 * width / 1280)},{round(42 * height / 720)}:Share:screen1]"
        receipt = os.environ.get("LUNO_FIXTURE_RECEIPT")
        if receipt:
            with open(receipt, "w") as output:
                json.dump({"text": params["input"][-1]["text"], "images": [
                    hashlib.sha256(base64.b64decode(image.split(",", 1)[1])).hexdigest() for image in images]}, output)
        if cleanup_thread:
            assert not images
            deltas = [params["input"][-1]["text"].replace("i has", "I have")]
        elif not images:
            deltas = ["[POINT:none] I can answer using your words."]
        elif "login" in question:
            deltas = ["[POINT:none] Use the sign-in button."]
        elif "dark mode settings" in question:
            deltas = ["[POINT:none][DR", "AW:arrow:screen1:180,340:560,340]",
                      "[DRAW:arrow:screen1:560,340:980,340]", " Open Appearance and select Dark."]
        elif "compare" in question:
            deltas = ["[POINT:none] Dark changes the palette. ", "[CA", "RD]## Appearance modes\n",
                      "| Mode | Effect |\n| --- | --- |\n| Dark | Dark palette |\n| Auto | Follows the system |"]
        elif "detail" in question:
            deltas = ["[POINT:none] ", "The automatic setting follows the current system appearance. " * 7]
        else:
            deltas = ["[PO", target, " Open Share", " and choose Download."]
        result = {"turn": {"id": "answer"}}
    send({"id": message["id"], "result": result})
    if method == "account/login/start":
        time.sleep(0.05)
        signed_in = True
        send({"method": "account/login/completed", "params": {"loginId": "fixture-login", "success": True}})
    if method == "turn/start":
        for delta in deltas:
            send({"method": "item/agentMessage/delta", "params": {"threadId": "fixture", "turnId": "answer", "delta": delta}})
            time.sleep(0.045)
        send({"method": "turn/completed", "params": {"threadId": "fixture", "turn": {"id": "answer", "status": "completed"}}})
