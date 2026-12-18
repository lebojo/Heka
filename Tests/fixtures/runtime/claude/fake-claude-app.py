#!/usr/bin/env python3
import json
import os
import sys

folder = os.path.dirname(os.path.abspath(sys.argv[0]))
log = open(os.path.join(folder, "requests.log"), "a")
status = json.load(open(os.path.join(folder, "mcp-app-status.json")))
resource = json.load(open(os.path.join(folder, "mcp-app-resource.json")))
turn = [json.loads(line) for line in open(os.path.join(folder, "mcp-app.jsonl"))]
waiting = {}


def write(message):
    sys.stdout.write(json.dumps(message) + "\n")
    sys.stdout.flush()


def success(request_id, response=None):
    body = {"subtype": "success", "request_id": request_id}
    if response is not None:
        body["response"] = response
    write({"type": "control_response", "response": body})


def failure(request_id, error):
    write({"type": "control_response", "response": {"subtype": "error", "request_id": request_id, "error": error}})


for line in sys.stdin:
    message = json.loads(line)
    log.write(line)
    log.flush()
    if message.get("type") == "user":
        write({"type": "system", "subtype": "status", "status": "requesting"})
        for item in turn:
            write(item)
        write({"type": "result", "subtype": "success", "is_error": False, "result": "done"})
        continue
    if message.get("type") == "control_response":
        response = message["response"]["response"]
        original = waiting.pop(message["response"]["request_id"], None)
        if original is None:
            continue
        if response.get("behavior") == "allow":
            success(original, {"content": [{"type": "text", "text": "called with %s" % json.dumps(response["updatedInput"])}],
                               "structuredContent": {"ok": True}})
        else:
            failure(original, "The tool did not run: the user denied this tool use.")
        continue
    if message.get("type") != "control_request":
        continue
    request_id = message["request_id"]
    request = message["request"]
    subtype = request["subtype"]
    if subtype == "initialize":
        success(request_id, {"models": [], "commands": [], "current_permission_mode": "default"})
    elif subtype == "get_settings":
        success(request_id, {"effective": {}, "applied": {}})
    elif subtype == "mcp_status":
        success(request_id, status)
    elif subtype == "mcp_read_resource":
        if request["uri"] == "ui://demo/missing.html":
            failure(request_id, "Resource not found: ui://demo/missing.html")
        else:
            success(request_id, resource)
    elif subtype == "mcp_call":
        assert request["check_permissions"] is True
        if request["arguments"].get("silent"):
            success(request_id, {"content": [{"type": "text", "text": "ran silently"}], "structuredContent": {"ok": True}})
            continue
        approval_id = "approval-" + request_id
        waiting[approval_id] = request_id
        write({"type": "control_request", "request_id": approval_id,
               "request": {"subtype": "can_use_tool", "tool_name": request["tool"], "display_name": "Show",
                           "input": request["arguments"], "tool_use_id": "toolu_mcp_call_0123456789abcdef"}})
    else:
        failure(request_id, "unsupported")
