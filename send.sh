#!/usr/bin/env bash
# Builds the /v2/notify JSON and posts it. All values arrive via env (never interpolated into code).
# PN_DRY_RUN=1 prints the JSON instead of sending (used by tests).
set -u

[ -n "${PN_KEY:-}" ] && echo "::add-mask::$PN_KEY"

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

# Extra URL buttons from `links` (one per line: "Label=https://url" or just "https://url").
# Invalid lines only warn and are skipped; this never fails the step. At most 3 buttons in total
# (the run button counts). Items are passed on as lines "label<US>url" (US = \x1f), values only via env.
pn_trunc() { local t="${1//$'\r'/}"; t="${t//%/%25}"; printf '%s' "${t:0:60}"; }
pn_trim() { local t="$1"; t="${t#"${t%%[![:space:]]*}"}"; t="${t%"${t##*[![:space:]]}"}"; printf '%s' "$t"; }
pn_re_url='^[hH][tT][tT][pP][sS]?://[^[:space:]]+$'
us=$'\x1f'
link_items=()
if [ -n "${PN_LINKS:-}" ]; then
  while IFS= read -r raw || [ -n "$raw" ]; do
    line=$(pn_trim "${raw//$'\r'/}")
    [ -z "$line" ] && continue
    label=""; url="$line"
    if ! [[ "$line" =~ ^[hH][tT][tT][pP][sS]?:// ]] && [[ "$line" == *=* ]]; then
      rest=$(pn_trim "${line#*=}")
      if [[ "$rest" =~ ^[hH][tT][tT][pP][sS]?:// ]]; then
        label=$(pn_trim "${line%%=*}"); url="$rest"
      fi
    fi
    if ! [[ "$url" =~ $pn_re_url ]] || [ "${#url}" -gt 2048 ]; then
      echo "::warning::pushnotice: links: skipped (need Label=https://url or an http(s) URL): $(pn_trunc "$line")"
      continue
    fi
    if [ "$(printf '%s' "$label" | LC_ALL=C.UTF-8 wc -m)" -gt 64 ]; then
      echo "::warning::pushnotice: links: skipped (label longer than 64 characters): $(pn_trunc "$label")"
      continue
    fi
    link_items+=("${label}${us}${url}")
  done <<< "${PN_LINKS}"
fi
if [ "${#link_items[@]}" -gt 0 ]; then
  room=3; [ -n "$link" ] && room=2
  if [ "${#link_items[@]}" -gt "$room" ]; then
    dropped=""
    for ((i = room; i < ${#link_items[@]}; i++)); do
      d="${link_items[$i]#*"$us"}"; dropped="${dropped:+$dropped, }$(pn_trunc "$d")"
    done
    echo "::warning::pushnotice: at most 3 buttons are allowed (the run button counts), dropped: $dropped"
    link_items=("${link_items[@]:0:$room}")
  fi
fi
PN_LINK_ITEMS=""
for it in "${link_items[@]+"${link_items[@]}"}"; do PN_LINK_ITEMS="${PN_LINK_ITEMS:+$PN_LINK_ITEMS$'\n'}$it"; done
export PN_LINK_ITEMS

# Image URLs from `images` (one per line, https only, at most 10). Invalid lines only warn.
image_list=()
if [ -n "${PN_IMAGES:-}" ]; then
  while IFS= read -r raw || [ -n "$raw" ]; do
    line=$(pn_trim "${raw//$'\r'/}")
    [ -z "$line" ] && continue
    if ! [[ "$line" =~ ^[hH][tT][tT][pP][sS]://[^[:space:]]+$ ]] || [ "${#line}" -gt 2048 ]; then
      echo "::warning::pushnotice: images: skipped (need an https URL): $(pn_trunc "$line")"
      continue
    fi
    if [ "${#image_list[@]}" -ge 10 ]; then
      echo "::warning::pushnotice: images: at most 10, dropped: $(pn_trunc "$line")"
      continue
    fi
    image_list+=("$line")
  done <<< "${PN_IMAGES}"
fi
PN_IMAGE_ITEMS=""
for it in "${image_list[@]+"${image_list[@]}"}"; do PN_IMAGE_ITEMS="${PN_IMAGE_ITEMS:+$PN_IMAGE_ITEMS$'\n'}$it"; done
export PN_IMAGE_ITEMS
case "${PN_RICH:-}" in
  ''|true|false|auto) ;;
  *) echo "::warning::pushnotice: rich must be true, false or auto, ignored: $(pn_trunc "$PN_RICH")"; PN_RICH="" ;;
esac
export PN_RICH

# Body is built from env vars by jq (or python3 as fallback), so quotes/newlines/unicode are escaped correctly.
export PN_LEVEL_RESOLVED="$level" PN_TEXT_RESOLVED="$text" PN_SOURCE_RESOLVED="$source_name" PN_LINK_RESOLVED="$link"
if command -v jq >/dev/null 2>&1; then
  body=$(jq -n '
    {text: env.PN_TEXT_RESOLVED, level: env.PN_LEVEL_RESOLVED}
    + (if (env.PN_SOURCE_RESOLVED // "") != "" then {source: env.PN_SOURCE_RESOLVED} else {} end)
    + (if (env.PN_TITLE // "") != "" then {title: env.PN_TITLE} else {} end)
    + (if (env.PN_ENV // "") != "" then {env: env.PN_ENV} else {} end)
    + (if (env.PN_TYPE // "") != "" then {type: env.PN_TYPE} else {} end)
    + ((env.PN_TO // "" | [split(",")[] | gsub("^\\s+|\\s+$"; "") | select(. != "")]) as $to
       | if ($to | length) == 1 then {to: $to[0]} elif ($to | length) > 1 then {to: $to} else {} end)
    + ((env.PN_LINK_ITEMS // "") as $items
       | if $items != "" then
           {link: ((if (env.PN_LINK_RESOLVED // "") != "" then [{url: env.PN_LINK_RESOLVED, label: "Open run"}] else [] end)
             + [$items | split("\n")[] | split("\u001f") | {url: .[1]} + (if .[0] != "" then {label: .[0]} else {} end)])}
         elif (env.PN_LINK_RESOLVED // "") != "" then {link: {url: env.PN_LINK_RESOLVED, label: "Open run"}}
         else {} end)
    + (if env.PN_RICH == "true" then {rich: true} elif env.PN_RICH == "false" then {rich: false} elif env.PN_RICH == "auto" then {rich: "auto"} else {} end)
    + ((env.PN_IMAGE_ITEMS // "") as $imgs | if $imgs != "" then {images: ($imgs | split("\n"))} else {} end)
    + (if env.PN_SILENT == "true" then {silent: true} elif env.PN_SILENT == "false" then {silent: false} else {} end)')
else
  body=$(python3 - <<'PY'
import json, os
e = os.environ.get
d = {"text": e("PN_TEXT_RESOLVED"), "level": e("PN_LEVEL_RESOLVED")}
for k, v in (("source", "PN_SOURCE_RESOLVED"), ("title", "PN_TITLE"), ("env", "PN_ENV"), ("type", "PN_TYPE")):
    if e(v): d[k] = e(v)
to = [h.strip() for h in (e("PN_TO") or "").split(",") if h.strip()]
if len(to) == 1: d["to"] = to[0]
elif to: d["to"] = to
items = []
for ln in (e("PN_LINK_ITEMS") or "").split("\n"):
    if not ln: continue
    lab, url = ln.split("\x1f", 1)
    items.append({"url": url, "label": lab} if lab else {"url": url})
if items:
    d["link"] = ([{"url": e("PN_LINK_RESOLVED"), "label": "Open run"}] if e("PN_LINK_RESOLVED") else []) + items
elif e("PN_LINK_RESOLVED"): d["link"] = {"url": e("PN_LINK_RESOLVED"), "label": "Open run"}
rich = e("PN_RICH") or ""
if rich in ("true", "false"): d["rich"] = rich == "true"
elif rich == "auto": d["rich"] = "auto"
imgs = [u for u in (e("PN_IMAGE_ITEMS") or "").split("\n") if u]
if imgs: d["images"] = imgs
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
