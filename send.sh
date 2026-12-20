#!/usr/bin/env bash
# Builds the /v2/notify JSON and posts it. All values arrive via env (never interpolated into code).
# PN_DRY_RUN=1 prints the JSON instead of sending (used by tests).
set -u

[ -n "${PN_KEY:-}" ] && echo "::add-mask::$PN_KEY"

topic="${PN_TOPIC:-}"
topic="${topic#"${topic%%[![:space:]]*}"}"; topic="${topic%"${topic##*[![:space:]]}"}"
if [ -n "$topic" ]; then
  if ! [[ "$topic" =~ ^[1-9][0-9]{0,15}$ ]]; then
    echo "::warning::pushnotice: topic must be a positive integer (Telegram topic id), got: ${topic:0:40}. Sending without a topic."
    topic=""
  fi
fi
export PN_TOPIC_RESOLVED="$topic"

status="${PN_STATUS:-}"
level="${PN_LEVEL:-}"
if [ -z "$level" ]; then
  case "$status" in
    success) level=success ;;
    failure) level=error ;;
    cancelled) level=warn ;;
    *) level=info ;;
  esac
fi
text="${PN_TEXT:-}"
[ -z "$text" ] && text="${PN_WORKFLOW:-workflow} on ${PN_REPO:-repo}@${PN_REF:-ref}: ${status:-update}"
source_name="${PN_SOURCE:-}"
[ -z "$source_name" ] && source_name="${PN_REPO##*/}"
link="${PN_LINK:-}"
[ "$link" = none ] && link=""

# Body is built from env vars by jq (or python3 as fallback), so quotes/newlines/unicode are escaped correctly.
export PN_LEVEL_RESOLVED="$level" PN_TEXT_RESOLVED="$text" PN_SOURCE_RESOLVED="$source_name" PN_LINK_RESOLVED="$link"
if command -v jq >/dev/null 2>&1; then
  body=$(jq -n '
    {text: env.PN_TEXT_RESOLVED, level: env.PN_LEVEL_RESOLVED}
    + (if (env.PN_SOURCE_RESOLVED // "") != "" then {source: env.PN_SOURCE_RESOLVED} else {} end)
    + (if (env.PN_TITLE // "") != "" then {title: env.PN_TITLE} else {} end)
    + (if (env.PN_ENV // "") != "" then {env: env.PN_ENV} else {} end)
    + (if (env.PN_TOPIC_RESOLVED // "") != "" then {topic: (env.PN_TOPIC_RESOLVED | tonumber)} else {} end)
    + (if (env.PN_TYPE // "") != "" then {type: env.PN_TYPE} else {} end)
    + ((env.PN_TO // "" | [split(",")[] | gsub("^\\s+|\\s+$"; "") | select(. != "")]) as $to
       | if ($to | length) == 1 then {to: $to[0]} elif ($to | length) > 1 then {to: $to} else {} end)
    + (if (env.PN_LINK_RESOLVED // "") != "" then {link: {url: env.PN_LINK_RESOLVED, label: "Open run"}} else {} end)
    + (if env.PN_SILENT == "true" then {silent: true} elif env.PN_SILENT == "false" then {silent: false} else {} end)')
else
  body=$(python3 - <<'PY'
import json, os
e = os.environ.get
d = {"text": e("PN_TEXT_RESOLVED"), "level": e("PN_LEVEL_RESOLVED")}
for k, v in (("source", "PN_SOURCE_RESOLVED"), ("title", "PN_TITLE"), ("env", "PN_ENV"), ("type", "PN_TYPE")):
    if e(v): d[k] = e(v)
if e("PN_TOPIC_RESOLVED"): d["topic"] = int(e("PN_TOPIC_RESOLVED"))
to = [h.strip() for h in (e("PN_TO") or "").split(",") if h.strip()]
if len(to) == 1: d["to"] = to[0]
elif to: d["to"] = to
if e("PN_LINK_RESOLVED"): d["link"] = {"url": e("PN_LINK_RESOLVED"), "label": "Open run"}
if e("PN_SILENT") in ("true", "false"): d["silent"] = e("PN_SILENT") == "true"
print(json.dumps(d))
PY
)
fi
[ -n "$body" ] || { echo "::warning::pushnotice: could not build JSON body"; [ "${PN_FAIL_ON_ERROR:-false}" = true ] && exit 1; exit 0; }

if [ "${PN_DRY_RUN:-}" = 1 ]; then printf '%s\n' "$body"; exit 0; fi

resp=$(mktemp)
code=$(curl -sS -o "$resp" -w '%{http_code}' --max-time 15 --retry 2 \
  -X POST "${PN_API_URL:-https://api.pushnotice.chat/v2/notify}" \
  -H "Authorization: Bearer $PN_KEY" -H 'Content-Type: application/json' \
  --data-binary "$body") || code=000
if [ "$code" = 202 ] || [ "$code" = 200 ]; then
  id=$(jq -r '.id // empty' "$resp" 2>/dev/null || python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("id",""))' "$resp" 2>/dev/null)
  echo "id=$id" >> "${GITHUB_OUTPUT:-/dev/null}"
  exit 0
fi
echo "::warning::pushnotice: send failed (HTTP $code): $(head -c 300 "$resp" 2>/dev/null)"
[ "${PN_FAIL_ON_ERROR:-false}" = true ] && exit 1
exit 0
