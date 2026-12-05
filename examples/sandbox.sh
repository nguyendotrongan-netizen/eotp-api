#!/usr/bin/env bash
# eOTP sandbox: test your integration without sending anything and without charging your wallet.
# send (sandbox) -> read sandbox_code -> verify -> read the final status.
#
# Requirements: bash, curl, jq.
#
# Environment:
#   EOTP_API_KEY, EOTP_API_SECRET   required   project API key + API secret (approved project)
#   EOTP_BASE                       optional   default https://eotp.com.vn
#
# Sandbox sends do not count toward plan quotas. Each project has a daily number of sandbox sends;
# when it is used up the API returns 429 daily_quota_exceeded with "reason": "sandbox_limit" and retry_after.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: bash examples/sandbox.sh [options]

  --phone PHONE      recipient in E.164 (default +15550100); nothing is sent to it
  --channel MODE     sending mode, e.g. sms, voice, zalo_then_voice_then_sms (default: project default)
  --result RESULT    delivered (default) | fallback | failed
  -h, --help         show this help
EOF
}

PHONE="+15550100"
CHANNEL=""
RESULT="delivered"

while [ $# -gt 0 ]; do
  case "$1" in
    --phone)   PHONE="${2:-}"; shift 2 ;;
    --channel) CHANNEL="${2:-}"; shift 2 ;;
    --result)  RESULT="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

for bin in curl jq; do
  command -v "$bin" >/dev/null 2>&1 || { echo "Missing $bin" >&2; exit 2; }
done
API_KEY="${EOTP_API_KEY:-}"
API_SECRET="${EOTP_API_SECRET:-}"
if [ -z "$API_KEY" ] || [ -z "$API_SECRET" ]; then
  echo "Set EOTP_API_KEY and EOTP_API_SECRET (see examples/quickstart.sh --credentials)." >&2
  exit 2
fi

BASE="${EOTP_BASE:-https://eotp.com.vn}"
API="${BASE%/}/api/v1"
TMP_BODY="$(mktemp)"
trap 'rm -f "$TMP_BODY"' EXIT

RESP=""
HTTP=""

# otp_api METHOD PATH [JSON_BODY] -> sets RESP + HTTP; returns 0 when the response has "ok": true.
# The key and secret are passed to curl through a file descriptor, so they never appear in the process list.
otp_api() {
  local method="$1" path="$2" body="${3:-}"
  local args=(-sS -X "$method" -o "$TMP_BODY" -w '%{http_code}' --max-time 60 -H 'Accept: application/json')
  if [ -n "$body" ]; then
    args+=(-H 'Content-Type: application/json' --data-binary "$body")
  fi
  HTTP="$(curl "${args[@]}" -H @<(printf 'X-Api-Key: %s\nX-Api-Secret: %s\n' "$API_KEY" "$API_SECRET") "$API$path")" \
    || { RESP='{}'; HTTP="000"; return 1; }
  RESP="$(cat "$TMP_BODY")"
  [ "$(jq -r '.ok // false' <<<"$RESP" 2>/dev/null)" = "true" ]
}

fail() {
  echo >&2
  echo "Step failed: $1 (HTTP $HTTP)" >&2
  if jq -e . >/dev/null 2>&1 <<<"$RESP"; then
    jq -r '"  error:   \(.error // "unknown")", "  message: \(.message // "")"' <<<"$RESP" >&2
    jq -r 'if .reason then "  reason:  \(.reason)" else empty end' <<<"$RESP" >&2
    jq -r 'if .retry_after then "  retry after \(.retry_after) s" else empty end' <<<"$RESP" >&2
  else
    echo "  (response is not JSON)" >&2
  fi
  exit 1
}

step() { printf '\n== %s\n' "$1"; }

# 1. Sandbox send --------------------------------------------------------
step "1. Sandbox send to $PHONE (sandbox_result: $RESULT)"
BODY="$(jq -cn --arg p "$PHONE" --arg c "$CHANNEL" --arg r "$RESULT" \
  '{phone:$p, sandbox:true, sandbox_result:$r} + (if $c == "" then {} else {channel:$c} end)')"
otp_api POST /otp/send "$BODY" || fail "POST /otp/send"
REQUEST_ID="$(jq -r '.request_id' <<<"$RESP")"
CODE="$(jq -r '.sandbox_code // empty' <<<"$RESP")"
jq -r '"  request_id: \(.request_id)  status: \(.status)  channel: \(.channel)",
       "  sent_channels: \(.sent_channels | join(" -> "))  cost: \(.cost // 0) \(.currency // "")  sandbox: \(.sandbox)"' <<<"$RESP"

# 2. Verify --------------------------------------------------------------
if [ "$(jq -r '.status' <<<"$RESP")" = "failed" ]; then
  step "2. Every step failed: there is no code to verify (verify returns 404 not_found)"
else
  step "2. Verify with sandbox_code $CODE"
  BODY="$(jq -cn --arg r "$REQUEST_ID" --arg c "$CODE" '{request_id:$r, code:$c}')"
  otp_api POST /otp/verify "$BODY" || fail "POST /otp/verify"
  echo "  verified: $(jq -r '.verified' <<<"$RESP")"
fi

# 3. Final status --------------------------------------------------------
step "3. Final status"
otp_api GET "/otp/status?request_id=$REQUEST_ID" || fail "GET /otp/status"
jq -r '"  status: \(.status // "")  channel: \(.channel // "")  error: \(.error // "none")"' <<<"$RESP"

printf '\nDone. Nothing was sent and your wallet was not charged.\n'
