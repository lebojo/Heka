#!/usr/bin/env python3
import json
import os
import sys

log = open(os.path.join(os.path.dirname(os.path.abspath(sys.argv[0])), "requests.log"), "a")
log.write(json.dumps(sys.argv[1:]) + "\n")
state = {"model": "claude-opus-5-5", "effort": "medium", "mode": "default"}
if "--permission-mode" in sys.argv:
    state["mode"] = sys.argv[sys.argv.index("--permission-mode") + 1]
if "--effort" in sys.argv:
    state["effort"] = sys.argv[sys.argv.index("--effort") + 1]
folder = os.path.dirname(os.path.abspath(sys.argv[0]))
panels = json.load(open(os.path.join(folder, "panels.json"))) if os.path.exists(os.path.join(folder, "panels.json")) else {}
disabled = set()
resolved = {"default": "claude-opus-5-5", "opus": "claude-opus-5-5", "sonnet": "claude-sonnet-5-5", "haiku": "claude-haiku-4-5"}


def write(message):
    sys.stdout.write(json.dumps(message) + "\n")
    sys.stdout.flush()


def success(request_id, response=None):
    body = {"subtype": "success", "request_id": request_id}
    if response is not None:
        body["response"] = response
    write({"type": "control_response", "response": body})


for line in sys.stdin:
    message = json.loads(line)
    log.write(line)
    log.flush()
    if message.get("type") != "control_request":
        continue
    request_id = message["request_id"]
    request = message["request"]
    subtype = request["subtype"]
    if subtype == "initialize":
        success(request_id, {
            "models": [
                {"value": "default", "displayName": "Default (recommended)", "supportsEffort": True,
                 "supportedEffortLevels": ["low", "medium", "high", "max"]},
                {"value": "sonnet", "displayName": "Sonnet 5.5", "supportsEffort": True, "supportedEffortLevels": ["low", "high"]},
                {"value": "haiku", "displayName": "Haiku 4.5"},
            ],
            "commands": [
                {"name": "compact", "description": "Clear history but keep a summary", "argumentHint": "<instructions>"},
                {"name": "review-pr", "description": "Review a pull request", "argumentHint": ""},
                {"name": "model", "description": "Set the model", "argumentHint": "[model]"},
                {"name": "mcp", "description": "Manage MCP servers", "argumentHint": "[reconnect|enable|disable [<server>|all]]"},
            ],
            "agents": panels.get("initialize", {}).get("agents", []),
            "available_output_styles": ["default", "Concise"],
            "output_style": "default",
            "current_permission_mode": state["mode"],
        })
        if panels:
            write(panels["background_tasks_changed"])
    elif subtype == "get_settings":
        success(request_id, {"effective": {"model": "default"}, "applied": {"model": state["model"], "effort": state["effort"]}})
    elif subtype == "set_model":
        if request["model"] not in resolved:
            write({"type": "control_response", "response": {"subtype": "error", "request_id": request_id,
                                                              "error": "Model '%s' not found" % request["model"]}})
            continue
        state["model"] = resolved[request["model"]]
        if request["model"] == "haiku":
            state["effort"] = None
        success(request_id, {"model": state["model"]})
    elif subtype == "set_permission_mode":
        if request["mode"] not in ("default", "acceptEdits", "plan", "bypassPermissions"):
            write({"type": "control_response", "response": {"subtype": "error", "request_id": request_id, "error": "invalid_mode"}})
            continue
        state["mode"] = request["mode"]
        success(request_id, {"mode": state["mode"]})
        write({"type": "system", "subtype": "status", "status": None, "permissionMode": state["mode"]})
    elif subtype == "apply_flag_settings":
        if "effortLevel" in request["settings"]:
            state["effort"] = request["settings"]["effortLevel"]
        success(request_id)
    elif subtype == "mcp_status":
        servers = [dict(server, status="disabled" if server["name"] in disabled else server["status"]) for server in panels["mcp_status"]["mcpServers"]]
        success(request_id, {"mcpServers": servers})
    elif subtype == "mcp_toggle":
        (disabled.discard if request["enabled"] else disabled.add)(request["serverName"])
        success(request_id)
    elif subtype == "mcp_reconnect":
        write({"type": "control_response", "response": {"subtype": "error", "request_id": request_id, "error": "Server %s failed to start" % request["serverName"]}})
    elif subtype == "stop_task":
        tasks = [task for task in panels["background_tasks_changed"]["tasks"] if task["task_id"] != request["task_id"]]
        write(dict(panels["background_tasks_changed"], tasks=tasks))
        success(request_id)
    elif subtype == "get_task_output":
        success(request_id, {"output": "ready on :3000", "total_bytes": 14, "truncated": False})
    elif subtype in ("get_context_usage", "list_permission_rules", "get_hooks_listing", "get_usage"):
        success(request_id, panels[subtype])
    elif subtype in ("update_settings", "reload_skills"):
        success(request_id, {"skills": []} if subtype == "reload_skills" else None)
    else:
        write({"type": "control_response", "response": {"subtype": "error", "request_id": request_id, "error": "unsupported"}})
