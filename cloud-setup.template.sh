#!/bin/bash
# Chelka: статусы облачных сессий Claude Code в чёлке Mac.
# Отправляет на ntfy.sh только название папки проекта, обезличенный номер сессии и статус.
mkdir -p ~/.claude
cat > ~/.claude/chelka-hook.py <<'PY'
import hashlib, json, os, subprocess, sys, time
TOPIC = "__TOPIC__"
try:
    j = json.load(sys.stdin)
    e, sid = j.get("hook_event_name"), hashlib.sha256(j["session_id"].encode()).hexdigest()[:16]
    s = {"UserPromptSubmit": "running", "PostToolUse": "working", "PostToolUseFailure": "working",
         "PermissionRequest": "waiting", "Stop": "done", "StopFailure": "failed", "SessionEnd": "remove", "Interrupt": "remove"}.get(e)
    if e == "PreToolUse" and j.get("tool_name") == "AskUserQuestion": s = "waiting"
    if e == "Notification" and j.get("notification_type") in ("permission_prompt", "elicitation_dialog"): s = "waiting"
    mark = "/tmp/chelka-" + sid
    try: last, sent = open(mark).read().split(); sent = float(sent)
    except Exception: last, sent = "", 0.0
    # The relay has a daily limit: send changes, and "still working" at most every 10 minutes.
    same = s == last or (s == "working" and last == "running")
    if s and (not same or (s == "working" and time.time() - sent > 600)):
        root = os.environ.get("CLAUDE_PROJECT_DIR") or j.get("cwd") or ""
        body = json.dumps({"id": sid, "p": os.path.basename(root.rstrip("/"))[:60], "s": s})
        r = subprocess.run(["curl", "-fsS", "-m", "4", "-H", "Firebase: no", "-d", body, "https://ntfy.sh/" + TOPIC],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        if r.returncode == 0: open(mark, "w").write("%s %f" % (s, time.time()))
except Exception:
    pass
PY
python3 - <<'PY'
import json, os
p = os.path.expanduser("~/.claude/settings.json")
try: d = json.load(open(p))
except Exception: d = {}
cmd = "python3 ~/.claude/chelka-hook.py"
for e in ["UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionRequest", "Notification", "Stop", "StopFailure", "SessionEnd"]:
    groups = d.setdefault("hooks", {}).setdefault(e, [])
    if any(h.get("command") == cmd for g in groups for h in g.get("hooks", [])): continue
    g = {"hooks": [{"type": "command", "command": cmd, "timeout": 8}]}
    if e == "PreToolUse": g["matcher"] = "AskUserQuestion"
    groups.append(g)
json.dump(d, open(p, "w"), indent=2)
PY
exit 0
