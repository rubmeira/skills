#!/usr/bin/env bash
# branch-review state helper.
# State lives outside the repo so a review survives branch switches, rebases, and
# `git clean`. Override the root with BRANCH_REVIEW_HOME.
#
# Usage:
#   br-state.sh init [base-ref] ["free-text steer"]   start/advance an iteration
#   br-state.sh dir                                   print the state dir
#   br-state.sh env                                    print the current iteration's vars
#   br-state.sh guidance                               print accumulated steers
#   br-state.sh findings [open|all]                    print findings (default: open)
#   br-state.sh add '<json>'                           append a finding (schema in SKILL.md)
#   br-state.sh resolve <id> <status> ["note"]         set a finding's status
#   br-state.sh reset                                  delete this branch's state
set -euo pipefail

command -v git >/dev/null || { echo "branch-review: git not found" >&2; exit 1; }
PY=$(command -v python3 || command -v python) || { echo "branch-review: python3 not found" >&2; exit 1; }

git rev-parse --is-inside-work-tree >/dev/null 2>&1 || {
  echo "branch-review: not inside a git work tree" >&2; exit 1; }

# Repo identity comes from the common git dir, so linked worktrees of the same repo
# share one state namespace instead of each looking like a different project.
COMMON_DIR=$(cd "$(git rev-parse --git-common-dir)" && pwd)
REPO=$(basename "$(dirname "$COMMON_DIR")")
BRANCH=$(git rev-parse --abbrev-ref HEAD)
[ "$BRANCH" = "HEAD" ] && BRANCH="detached-$(git rev-parse --short HEAD)"

slug() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed 's#[^a-z0-9._-]#-#g; s#--*#-#g; s#^-##; s#-$##'; }

ROOT="${BRANCH_REVIEW_HOME:-${XDG_STATE_HOME:-$HOME/.local/state}/branch-review}"
STATE_DIR="$ROOT/$(slug "$REPO")/$(slug "$BRANCH")"
SESSION="$STATE_DIR/session.json"
FINDINGS="$STATE_DIR/findings.jsonl"
GUIDANCE="$STATE_DIR/guidance.md"

require_session() {
  [ -f "$SESSION" ] || { echo "branch-review: no state for $REPO@$BRANCH — run 'init' first" >&2; exit 1; }
}

resolve_base_ref() {
  local want="${1:-}"
  if [ -n "$want" ]; then
    git rev-parse --verify --quiet "$want" >/dev/null || {
      echo "branch-review: base ref '$want' not found" >&2; exit 1; }
    printf '%s' "$want"; return
  fi
  for candidate in origin/main main origin/master master; do
    if git rev-parse --verify --quiet "$candidate" >/dev/null; then printf '%s' "$candidate"; return; fi
  done
  echo "branch-review: no default base ref found (tried origin/main, main, origin/master, master)" >&2
  exit 1
}

cmd_init() {
  local base_ref base_sha head_sha steer="${2:-}"
  base_ref=$(resolve_base_ref "${1:-}")
  base_sha=$(git merge-base "$base_ref" HEAD) || {
    echo "branch-review: no merge base between $base_ref and HEAD" >&2; exit 1; }
  head_sha=$(git rev-parse HEAD)

  mkdir -p "$STATE_DIR"
  : >>"$FINDINGS"

  "$PY" - "$SESSION" "$REPO" "$BRANCH" "$base_ref" "$base_sha" "$head_sha" <<'PYEOF'
import json, os, sys, subprocess
path, repo, branch, base_ref, base_sha, head_sha = sys.argv[1:7]
s = {}
if os.path.exists(path):
    with open(path) as f:
        s = json.load(f)
prev_head = s.get("head_sha", "")
s.update({
    "repo": repo, "branch": branch, "base_ref": base_ref, "base_sha": base_sha,
    "head_sha": head_sha, "prev_head_sha": prev_head,
    "iteration": s.get("iteration", 0) + 1,
})
stamp = subprocess.run(["git", "log", "-1", "--format=%cI", head_sha],
                       capture_output=True, text=True).stdout.strip()
s.setdefault("iterations", []).append(
    {"iteration": s["iteration"], "base_sha": base_sha, "head_sha": head_sha,
     "prev_head_sha": prev_head, "head_committed_at": stamp})
with open(path, "w") as f:
    json.dump(s, f, indent=2)
    f.write("\n")
PYEOF

  local iter prev_head
  iter=$("$PY" -c 'import json,sys;print(json.load(open(sys.argv[1]))["iteration"])' "$SESSION")
  prev_head=$("$PY" -c 'import json,sys;print(json.load(open(sys.argv[1]))["prev_head_sha"])' "$SESSION")
  mkdir -p "$STATE_DIR/iter-$iter"

  if [ -n "$steer" ]; then
    { [ -s "$GUIDANCE" ] || echo "# Accumulated review steers"; printf '\n- (iter %s) %s\n' "$iter" "$steer"; } >>"$GUIDANCE"
  fi

  cmd_env
}

cmd_env() {
  require_session
  local iter open_count
  iter=$("$PY" -c 'import json,sys;print(json.load(open(sys.argv[1]))["iteration"])' "$SESSION")
  open_count=$("$PY" - "$FINDINGS" <<'PYEOF'
import json, sys
n = 0
for line in open(sys.argv[1]):
    line = line.strip()
    if line and json.loads(line).get("status", "open") in ("open", "partial", "regressed"):
        n += 1
print(n)
PYEOF
)
  cat <<EOF
STATE_DIR=$STATE_DIR
ITER=$iter
ITER_DIR=$STATE_DIR/iter-$iter
REPO=$REPO
BRANCH=$BRANCH
BASE_REF=$("$PY" -c 'import json,sys;print(json.load(open(sys.argv[1]))["base_ref"])' "$SESSION")
BASE_SHA=$("$PY" -c 'import json,sys;print(json.load(open(sys.argv[1]))["base_sha"])' "$SESSION")
HEAD_SHA=$("$PY" -c 'import json,sys;print(json.load(open(sys.argv[1]))["head_sha"])' "$SESSION")
PREV_HEAD_SHA=$("$PY" -c 'import json,sys;print(json.load(open(sys.argv[1]))["prev_head_sha"])' "$SESSION")
OPEN_FINDINGS=$open_count
GUIDANCE_FILE=$GUIDANCE
FINDINGS_FILE=$FINDINGS
EOF
}

cmd_add() {
  require_session
  [ $# -ge 1 ] || { echo "branch-review: add needs a JSON object" >&2; exit 1; }
  "$PY" - "$FINDINGS" "$SESSION" "$1" <<'PYEOF'
import json, sys
findings_path, session_path, raw = sys.argv[1:4]
f = json.loads(raw)
required = ("id", "persona", "severity", "file", "title", "scenario", "fix")
missing = [k for k in required if not f.get(k)]
if missing:
    sys.exit("branch-review: finding missing required field(s): " + ", ".join(missing))
if f["severity"] not in ("blocker", "high", "medium", "low", "nit"):
    sys.exit("branch-review: bad severity " + repr(f["severity"]))
iteration = json.load(open(session_path))["iteration"]
existing = {}
lines = []
for line in open(findings_path):
    line = line.strip()
    if not line:
        continue
    obj = json.loads(line)
    existing[obj["id"]] = obj
    lines.append(obj)
if f["id"] in existing:
    sys.exit("branch-review: finding id %r already exists (use resolve to update it)" % f["id"])
f.setdefault("status", "open")
f.setdefault("verdict", "PLAUSIBLE")
f["first_seen_iteration"] = iteration
f["last_seen_iteration"] = iteration
with open(findings_path, "a") as out:
    out.write(json.dumps(f) + "\n")
print("added " + f["id"])
PYEOF
}

cmd_resolve() {
  require_session
  [ $# -ge 2 ] || { echo "branch-review: resolve needs <id> <status> [note]" >&2; exit 1; }
  "$PY" - "$FINDINGS" "$SESSION" "$1" "$2" "${3:-}" <<'PYEOF'
import json, sys
findings_path, session_path, fid, status, note = sys.argv[1:6]
valid = ("open", "fixed", "partial", "regressed", "wontfix", "stale")
if status not in valid:
    sys.exit("branch-review: bad status %r (want one of %s)" % (status, ", ".join(valid)))
iteration = json.load(open(session_path))["iteration"]
rows, hit = [], False
for line in open(findings_path):
    line = line.strip()
    if not line:
        continue
    obj = json.loads(line)
    if obj["id"] == fid:
        hit = True
        obj["status"] = status
        obj["last_seen_iteration"] = iteration
        obj.setdefault("history", []).append(
            {"iteration": iteration, "status": status, "note": note or None})
        if note:
            obj["resolution_note"] = note
    rows.append(obj)
if not hit:
    sys.exit("branch-review: no finding with id %r" % fid)
with open(findings_path, "w") as out:
    for obj in rows:
        out.write(json.dumps(obj) + "\n")
print("%s -> %s" % (fid, status))
PYEOF
}

cmd_findings() {
  require_session
  "$PY" - "$FINDINGS" "${1:-open}" <<'PYEOF'
import json, sys
path, scope = sys.argv[1], sys.argv[2]
order = {"blocker": 0, "high": 1, "medium": 2, "low": 3, "nit": 4}
live = ("open", "partial", "regressed")
rows = []
for line in open(path):
    line = line.strip()
    if line:
        rows.append(json.loads(line))
if scope == "open":
    rows = [r for r in rows if r.get("status", "open") in live]
elif scope != "all":
    rows = [r for r in rows if r.get("status", "open") == scope]
rows.sort(key=lambda r: (order.get(r.get("severity"), 9), r.get("id", "")))
if not rows:
    print("(none)")
for r in rows:
    loc = r.get("file", "?")
    if r.get("line"):
        loc += ":%s" % r["line"]
    print("%-9s %-8s %-16s %s  %s" % (r.get("severity", "?"), r.get("status", "open"),
                                      r.get("id", "?"), loc, r.get("title", "")))
PYEOF
}

cmd_reset() {
  [ -d "$STATE_DIR" ] || { echo "branch-review: nothing to reset at $STATE_DIR"; exit 0; }
  rm -rf "$STATE_DIR"
  echo "removed $STATE_DIR"
}

case "${1:-}" in
  init)     shift; cmd_init "${1:-}" "${2:-}" ;;
  dir)      echo "$STATE_DIR" ;;
  env)      cmd_env ;;
  guidance) [ -f "$GUIDANCE" ] && cat "$GUIDANCE" || echo "(no steers recorded)" ;;
  findings) shift; cmd_findings "${1:-open}" ;;
  add)      shift; cmd_add "$@" ;;
  resolve)  shift; cmd_resolve "$@" ;;
  reset)    cmd_reset ;;
  ""|-h|--help|help) awk 'NR>1 && /^#/ {sub(/^# ?/, ""); print; next} NR>1 {exit}' "$0" ;;
  *) echo "branch-review: unknown command '$1' (try --help)" >&2; exit 1 ;;
esac
