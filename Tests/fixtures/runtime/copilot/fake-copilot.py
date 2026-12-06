#!/usr/bin/env python3
import json
import os
import sys

PROTOCOL = 3 if "v3" in os.path.basename(sys.argv[0]) else 4
SIGNED_OUT = "signed-out" in os.path.basename(sys.argv[0])
stdin = sys.stdin.buffer
stdout = sys.stdout.buffer
next_id = [1000]
counter = [0]
waiting = {}
options = {"enabled": False, "model": None, "effort": "low", "mode": "interactive"}
skills = {"hello": True}
agent = [None]


def write(message):
    message["jsonrpc"] = "2.0"
    body = json.dumps(message).encode()
    stdout.write(b"Content-Length: %d\r\n\r\n" % len(body) + body)
    stdout.flush()


def read():
    headers = {}
    while True:
        line = stdin.readline()
        if not line:
            return None
        line = line.decode().strip()
        if not line:
            break
        key, value = line.split(":", 1)
        headers[key.strip().lower()] = value.strip()
    return json.loads(stdin.read(int(headers["content-length"])))


def event(session, kind, data, **extra):
    counter[0] += 1
    write({"method": "session.event", "params": {"sessionId": session, "event": dict(type=kind, data=data, id="e%d" % counter[0], **extra)}})


def reply(message, result):
    write({"id": message["id"], "result": result})


def finish(session, text):
    event(session, "assistant.message", {"messageId": "m%d" % counter[0], "content": text})
    event(session, "session.idle", {}, ephemeral=True)


def send(message):
    params = message["params"]
    session = params["sessionId"]
    prompt = params["prompt"]
    reply(message, {"messageId": "u%d" % counter[0]})
    event(session, "user.message", {"content": prompt, "messageId": "u-" + prompt, "interactionId": "i-" + prompt})
    event(session, "assistant.turn_start", {"turnId": "0", "interactionId": "i-" + prompt})
    if prompt == "ask":
        next_id[0] += 1
        waiting[next_id[0]] = ("ask", session)
        write({"id": next_id[0], "method": "userInput.request",
               "params": {"sessionId": session, "requestId": "q1", "question": "Pick one", "choices": ["red", "blue"], "allowFreeform": True}})
    elif prompt == "perm":
        event(session, "tool.execution_start", {"toolCallId": "t1", "toolName": "bash", "arguments": {"command": "touch x"}})
        event(session, "permission.requested", {"requestId": "p1", "permissionRequest": {
            "kind": "shell", "fullCommandText": "touch x", "intention": "Create x", "canOfferSessionApproval": True,
            "possiblePaths": [], "commands": [], "possibleUrls": [], "hasWriteFileRedirection": False, "toolCallId": "t1"}})
    elif prompt == "slow":
        event(session, "assistant.message_delta", {"messageId": "slow%d" % counter[0], "deltaContent": "Once"})
    else:
        finish(session, "echo:" + prompt + (":" + params["mode"] if "mode" in params else ""))


def main():
    while True:
        message = read()
        if message is None:
            return
        method = message.get("method")
        params = message.get("params") or {}
        if method is None:
            kind, session = waiting.pop(message["id"])
            answer = (message.get("result") or {}).get("answer", "dismissed")
            event(session, "user_input.completed", {"requestId": "q1", "answer": answer})
            finish(session, "answer:" + answer)
        elif method == "connect":
            reply(message, {"ok": True, "protocolVersion": PROTOCOL, "version": "9.9.9-fake"})
        elif method == "auth.getStatus":
            reply(message, {"isAuthenticated": not SIGNED_OUT})
        elif method == "session.create":
            options["enabled"] = params.get("workingDirectory", "").endswith("heka-options")
            options["effort"] = (params.get("inference") or {}).get("reasoningEffort", "low")
            event("s1", "session.start", {"sessionId": "s1", "selectedModel": params.get("model", "auto")})
            reply(message, {"sessionId": "s1"})
        elif method == "session.resume":
            reply(message, {"sessionId": params["sessionId"]})
            event(params["sessionId"], "session.resume", {"selectedModel": "gpt-6-luna", "alreadyInUse": False})
        elif method == "session.getMessages":
            reply(message, {"events": [
                {"type": "user.message", "id": "h1", "data": {"content": "earlier", "messageId": "hu"}},
                {"type": "assistant.turn_start", "id": "h2", "data": {"turnId": "0"}},
                {"type": "assistant.message", "id": "h3", "data": {"messageId": "hm", "content": "before"}},
            ]})
        elif method == "session.send":
            send(message)
        elif method == "session.abort":
            reply(message, {})
            event(params["sessionId"], "abort", {"reason": "user_initiated"})
            event(params["sessionId"], "session.idle", {"aborted": True}, ephemeral=True)
        elif method == "session.permissions.handlePendingPermissionRequest":
            reply(message, {"success": True})
            session = params["sessionId"]
            event(session, "permission.completed", {"requestId": params["requestId"], "result": {"kind": "approved"}})
            event(session, "tool.shell_output", {"toolCallId": "t1", "text": "done\n", "sequence": 0})
            event(session, "tool.execution_complete", {"toolCallId": "t1", "success": True, "result": {"content": "ok"}})
            finish(session, "perm:" + params["result"]["kind"])
        elif options["enabled"] and method == "models.list":
            reply(message, {"models": [
                {"id": "auto", "name": "Auto", "capabilities": {}},
                {"id": "claude-sonnet-5.5", "name": "Claude Sonnet 5.5", "capabilities": {}, "policy": {"state": "enabled"},
                 "supportedReasoningEfforts": ["low", "high"], "defaultReasoningEffort": "low"},
                {"id": "gpt-6-luna", "name": "GPT-6 Luna", "capabilities": {"supports": {"reasoning_effort": ["none", "medium"]}}},
                {"id": "blocked", "name": "Blocked", "capabilities": {}, "policy": {"state": "disabled"}}]})
        elif options["enabled"] and method == "session.model.getCurrent":
            current = {"reasoningEffort": options["effort"]}
            if options["model"]:
                current["modelId"] = options["model"]
            reply(message, current)
        elif options["enabled"] and method == "session.model.switchTo":
            options["model"] = params["modelId"]
            options["effort"] = params.get("reasoningEffort") or options["effort"]
            reply(message, {"status": "applied", "modelId": options["model"],
                            "modelState": {"modelId": options["model"], "reasoningEffort": options["effort"]}})
            event(params["sessionId"], "session.model_change", {"source": "sdk", "newModel": options["model"], "reasoningEffort": options["effort"]})
        elif options["enabled"] and method == "session.model.setReasoningEffort":
            options["effort"] = params["reasoningEffort"]
            reply(message, {"reasoningEffort": options["effort"]})
        elif options["enabled"] and method == "session.mode.get":
            reply(message, options["mode"])
        elif options["enabled"] and method == "session.mode.set":
            if params["mode"] not in ("interactive", "plan", "autopilot"):
                write({"id": message["id"], "error": {"code": -32603, "message": "unknown variant `%s`" % params["mode"]}})
                continue
            previous, options["mode"] = options["mode"], params["mode"]
            reply(message, {"status": "unchanged", "modelChanged": False, "modeApplied": True})
            event(params["sessionId"], "session.mode_changed", {"previousMode": previous, "newMode": options["mode"]})
        elif options["enabled"] and method == "session.commands.list":
            reply(message, {"commands": [
                {"name": "compact", "description": "Summarize the conversation", "kind": "builtin", "input": {"hint": "focus"}, "allowDuringAgentExecution": False},
                {"name": "usage", "description": "Show the usage", "kind": "builtin", "allowDuringAgentExecution": True},
                {"name": "dialog", "description": "Opens a dialog", "kind": "builtin", "allowDuringAgentExecution": True},
                {"name": "model", "description": "Change the model", "kind": "builtin", "allowDuringAgentExecution": True},
                {"name": "index", "description": "Experimental", "kind": "builtin", "experimental": True, "allowDuringAgentExecution": True}]})
        elif options["enabled"] and method == "session.commands.invoke" and params["name"] != "chronicle":
            name = params["name"]
            if name == "compact":
                reply(message, {"kind": "agent-prompt", "prompt": "compact:" + params.get("input", ""), "displayPrompt": "/compact"})
            elif name == "usage":
                reply(message, {"kind": "text", "text": "usage: 3 requests"})
            else:
                reply(message, {"kind": "show-dialog"})
        elif method == "session.skills.list":
            reply(message, {"skills": [{"name": name, "commandName": name, "description": "Says hello", "source": "project", "userInvocable": True,
                                        "enabled": enabled, "path": "/tmp/project/.github/skills/hello/SKILL.md"} for name, enabled in skills.items()]})
        elif method in ("session.skills.enable", "session.skills.disable"):
            if params["name"] not in skills:
                write({"id": message["id"], "error": {"code": -32603, "message": "Request %s failed with message: Unknown skill %s" % (method, params["name"])}})
            else:
                skills[params["name"]] = method.endswith("enable")
                reply(message, None)
        elif method == "session.mcp.listConfigured":
            reply(message, {"servers": [{"name": "files", "enabled": True, "source": "user", "live": {"status": "not_configured"}}]})
        elif method == "session.mcp.list":
            reply(message, {"servers": [{"name": "files", "status": "connected", "source": "user"}]})
        elif method == "session.mcp.listTools":
            reply(message, {"tools": [{"name": "read", "description": "Read a file\nwith details"}]})
        elif method == "session.agent.list":
            reply(message, {"agents": [{"name": "reviewer", "displayName": "Reviewer", "description": "Reviews code", "id": "reviewer", "source": "project"}]})
        elif method == "session.agent.getCurrent":
            reply(message, {"agent": {"name": agent[0], "displayName": agent[0], "description": "", "id": agent[0]} if agent[0] else None})
        elif method == "session.agent.select":
            agent[0] = params["name"]
            reply(message, {"agent": {"name": agent[0], "displayName": agent[0], "description": "", "id": agent[0]}})
        elif method == "session.commands.invoke" and params["name"] == "chronicle":
            if "input" in params:
                reply(message, {"kind": "text", "text": "ran " + params["input"]})
            else:
                reply(message, {"kind": "select-subcommand", "command": "chronicle", "title": "Chronicle",
                                "options": [{"name": "reindex", "description": "Reindex", "group": "Utilities"}]})
        elif method == "session.detach":
            reply(message, {"success": True})
        elif "id" in message:
            write({"id": message["id"], "error": {"code": -32601, "message": "unknown " + method}})


main()
