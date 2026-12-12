#!/usr/bin/env bash
# eOTP API quickstart: account -> project -> policy -> domain verification -> review -> API keys -> first OTP.
# Verify your phone number before creating a project: POST /account/phone/otp, then POST /account/phone/verify.
#
# Requirements: bash, curl, jq.
#
# Environment:
#   EOTP_ACCOUNT_TOKEN   required   account token (eo_acct_...), from Profile > Account token in the eOTP portal
#   EOTP_BASE            optional   default https://eotp.com.vn
#   EOTP_DOMAIN          required to create a project (web), e.g. example.com
#   EOTP_PROJECT_NAME, EOTP_PROJECT_DESCRIPTION, EOTP_PRIVACY_URL, EOTP_TERMS_URL   optional overrides
#   EOTP_API_KEY, EOTP_API_SECRET   optional, used by --send-to when --credentials is not given
#
# Without --submit the script never sends the project for review, so a dry run does not enter the review queue.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: bash examples/quickstart.sh [options]

  --project REF     use an existing project (id or PRJ-XXXXXX) instead of creating one
  --submit          submit a draft project for review (runs the automatic review)
  --no-wait         with --submit / --resubmit: return at once and let the review queue process it
  --resubmit        resubmit a rejected project (uses EOTP_PROJECT_DESCRIPTION when set)
  --credentials     get the project API key + a NEW API secret (approved projects only;
                    if the project already has a secret, the previous secret stops working)
  --keys-file PATH   where --credentials writes EOTP_API_KEY / EOTP_API_SECRET (default: .env, mode 600)
  --send-to PHONE   send a first OTP to PHONE (E.164, e.g. +15550100), then ask for the code and verify it
  -h, --help        show this help
EOF
}

PROJECT_REF=""
DO_SUBMIT=0
DO_RESUBMIT=0
DO_CREDENTIALS=0
WAIT=true
ENV_FILE=".env"
SEND_TO=""

while [ $# -gt 0 ]; do
  case "$1" in
    --project)     PROJECT_REF="${2:-}"; shift 2 ;;
    --submit)      DO_SUBMIT=1; shift ;;
    --resubmit)    DO_RESUBMIT=1; shift ;;
    --no-wait)     WAIT=false; shift ;;
    --credentials) DO_CREDENTIALS=1; shift ;;
    --keys-file)    ENV_FILE="${2:-}"; shift 2 ;;
    --send-to)     SEND_TO="${2:-}"; shift 2 ;;
    -h|--help)     usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

for bin in curl jq; do
  command -v "$bin" >/dev/null 2>&1 || { echo "Missing dependency: $bin" >&2; exit 2; }
done

if [ -z "${EOTP_ACCOUNT_TOKEN:-}" ]; then
  echo "Set EOTP_ACCOUNT_TOKEN to your account token (Profile > Account token > Turn on account token)." >&2
  exit 2
fi
if [ -z "$PROJECT_REF" ] && [ -z "${EOTP_DOMAIN:-}" ]; then
  echo "Set EOTP_DOMAIN (e.g. example.com) to create a project, or pass --project REF." >&2
  exit 2
fi

BASE="${EOTP_BASE:-https://eotp.com.vn}"
API="${BASE%/}/api/v1"
TMP_BODY="$(mktemp)"
trap 'rm -f "$TMP_BODY"' EXIT

RESP=""
HTTP=""

# api METHOD PATH [JSON_BODY] -> sets RESP + HTTP; returns 0 when the response has "ok": true.
# The token is passed to curl through a file descriptor, so it never appears in the process list or the output.
api() {
  local method="$1" path="$2" body="${3:-}"
  local args=(-sS -X "$method" -o "$TMP_BODY" -w '%{http_code}' --max-time 90 -H 'Accept: application/json')
  if [ -n "$body" ]; then
    args+=(-H 'Content-Type: application/json' --data-binary "$body")
  fi
  HTTP="$(curl "${args[@]}" -H @<(printf 'Authorization: Bearer %s\n' "$EOTP_ACCOUNT_TOKEN") "$API$path")" \
    || { RESP='{}'; HTTP="000"; return 1; }
  RESP="$(cat "$TMP_BODY")"
  [ "$(jq -r '.ok // false' <<<"$RESP" 2>/dev/null)" = "true" ]
}

# otp_api METHOD PATH [JSON_BODY] -> same, with the project API key + API secret.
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
  local step="$1"
  echo >&2
  echo "Step failed: $step (HTTP $HTTP)" >&2
  if jq -e . >/dev/null 2>&1 <<<"$RESP"; then
    jq -r '"  error:   \(.error // "unknown")", "  message: \(.message_en // .message // "")"' <<<"$RESP" >&2
    jq -r 'if .reason then "  reason:  \(.reason)" else empty end' <<<"$RESP" >&2
    jq -r 'if .detail then "  detail:  \(.detail)" else empty end' <<<"$RESP" >&2
    jq -r 'if .fields then "  fields:  \(.fields | join(", "))" else empty end' <<<"$RESP" >&2
    jq -r 'if .items then (.items[] | select(.ok == false) | "  missing: \(.label) (\(.key))") else empty end' <<<"$RESP" >&2
    jq -r 'if .retry_in then "  retry in \(.retry_in) s" else empty end' <<<"$RESP" >&2
  else
    echo "  (response is not JSON)" >&2
  fi
  exit 1
}

step() { printf '\n== %s\n' "$1"; }

# 1. Account -------------------------------------------------------------
step "1. Read the account"
api GET /account || fail "GET /account"
jq -r '"  email: \(.account.email)  currency: \(.account.currency)  tier: \(.account.tier_name // "none")  phone verified: \(.account.phone_verified)",
       (.wallets[] | "  wallet \(.currency): \(.balance_minor) (minor units)\(if .active then ", active" else "" end)")' <<<"$RESP"

# 2. Project -------------------------------------------------------------
if [ -z "$PROJECT_REF" ]; then
  step "2. Create a web project for $EOTP_DOMAIN"
  NAME="${EOTP_PROJECT_NAME:-Quickstart $EOTP_DOMAIN}"
  DESC="${EOTP_PROJECT_DESCRIPTION:-Website $EOTP_DOMAIN. We send a one-time code to confirm the phone number when a user signs up and when they sign in from a new device.}"
  PRIVACY="${EOTP_PRIVACY_URL:-https://$EOTP_DOMAIN/privacy}"
  TERMS="${EOTP_TERMS_URL:-https://$EOTP_DOMAIN/terms}"
  BODY="$(jq -cn --arg n "$NAME" --arg d "$DESC" --arg dom "$EOTP_DOMAIN" --arg p "$PRIVACY" --arg t "$TERMS" \
    '{type:"web", name:$n, description:$d, domain:$dom, privacy_url:$p, terms_url:$t}')"
  api POST /account/projects "$BODY" || fail "POST /account/projects"
  PROJECT_REF="$(jq -r '.project.code' <<<"$RESP")"
  echo "  created $PROJECT_REF (status: $(jq -r '.project.status' <<<"$RESP"))"
fi

step "2. Project $PROJECT_REF"
api GET "/account/projects/$PROJECT_REF" || fail "GET /account/projects/$PROJECT_REF"
STATUS="$(jq -r '.project.status' <<<"$RESP")"
echo "  project $PROJECT_REF: $(jq -r '.project.name' <<<"$RESP") (status: $STATUS)"

# 3. Policy links --------------------------------------------------------
if [ "$STATUS" = "draft" ] || [ "$STATUS" = "rejected" ]; then
  PRIVACY="$(jq -r '.project.privacy_url // empty' <<<"$RESP")"
  TERMS="$(jq -r '.project.terms_url // empty' <<<"$RESP")"
  DOMAIN="$(jq -r '.project.domain // empty' <<<"$RESP")"
  PRIVACY="${EOTP_PRIVACY_URL:-${PRIVACY:-https://$DOMAIN/privacy}}"
  TERMS="${EOTP_TERMS_URL:-${TERMS:-https://$DOMAIN/terms}}"
  step "3. Set policy links"
  BODY="$(jq -cn --arg p "$PRIVACY" --arg t "$TERMS" '{privacy_url:$p, terms_url:$t}')"
  api PUT "/account/projects/$PROJECT_REF/policy" "$BODY" || fail "PUT policy"
  echo "  privacy: $PRIVACY"
  echo "  terms:   $TERMS"
fi

# 4. Domain verification -------------------------------------------------
step "4. Domain ownership"
api GET "/account/projects/$PROJECT_REF/verification" || fail "GET verification"
if [ "$(jq -r '.verification.verified' <<<"$RESP")" = "true" ]; then
  echo "  already verified"
else
  jq -r '.verification |
    if .dns then "  Option A, DNS TXT record:\n    name:  \(.dns.name)\n    value: \(.dns.value)" else empty end,
    if .file then "  Option B, file at \(.file.urls[0]) with this content:\n    \(.file.body | rtrimstr("\n"))" else empty end,
    (.methods[]? | select(.method == "store_domain") | "  App project: call POST /account/projects/{ref}/domain_from_store first.")' <<<"$RESP"
  if api POST "/account/projects/$PROJECT_REF/verify"; then
    if [ "$(jq -r '.verified' <<<"$RESP")" = "true" ]; then
      echo "  verified ($(jq -r '.method' <<<"$RESP"))"
    else
      echo "  not found yet: $(jq -r '.detail // "record not found"' <<<"$RESP")"
      echo "  Publish one of the records above, then run again with --project $PROJECT_REF."
    fi
  elif [ "$(jq -r '.error' <<<"$RESP")" = "too_fast" ]; then
    echo "  checked recently; run again in $(jq -r '.retry_in' <<<"$RESP") s"
  else
    fail "POST verify"
  fi
fi

# 5. Submit / resubmit ---------------------------------------------------
if [ "$DO_SUBMIT" = 1 ] && [ "$STATUS" = "draft" ]; then
  step "5. Submit for review (wait: $WAIT)"
  api POST "/account/projects/$PROJECT_REF/submit" "{\"wait\":$WAIT}" || fail "POST submit"
  jq -r '"  review ran: \(.review.ran)  status: \(.review.status)", (.review.reasons[]? | "  reason: \(.)")' <<<"$RESP"
elif [ "$DO_RESUBMIT" = 1 ] && [ "$STATUS" = "rejected" ]; then
  step "5. Resubmit (wait: $WAIT)"
  if [ -n "${EOTP_PROJECT_DESCRIPTION:-}" ]; then
    BODY="$(jq -cn --arg d "$EOTP_PROJECT_DESCRIPTION" --argjson w "$WAIT" '{description:$d, wait:$w}')"
  else
    BODY="{\"wait\":$WAIT}"
  fi
  api POST "/account/projects/$PROJECT_REF/resubmit" "$BODY" || fail "POST resubmit"
  jq -r '"  review ran: \(.review.ran)  status: \(.review.status)", (.review.reasons[]? | "  reason: \(.)")' <<<"$RESP"
elif [ "$DO_SUBMIT" = 0 ] && [ "$DO_RESUBMIT" = 0 ]; then
  step "5. Review"
  echo "  Skipped (dry run). Run again with --project $PROJECT_REF --submit to send the project for review."
else
  step "5. Review"
  echo "  Nothing to send: --submit needs a draft project, --resubmit needs a rejected one (status: $STATUS)."
fi

# 6. Result --------------------------------------------------------------
step "6. Project status"
api GET "/account/projects/$PROJECT_REF" || fail "GET /account/projects/$PROJECT_REF"
STATUS="$(jq -r '.project.status' <<<"$RESP")"
jq -r '"  status: \(.project.status)",
       (.requirements[]? | "  [\(if .ok then "x" else " " end)] \(.label)"),
       (.review.reasons[]? | "  reason: \(.)")' <<<"$RESP"
if [ "$STATUS" = "rejected" ]; then
  echo "  Fix the reasons, then run again with --project $PROJECT_REF --resubmit."
fi

# 7. API credentials -----------------------------------------------------
API_KEY="${EOTP_API_KEY:-}"
API_SECRET="${EOTP_API_SECRET:-}"
if [ "$DO_CREDENTIALS" = 1 ]; then
  step "7. Project API key + API secret"
  if [ "$STATUS" != "approved" ]; then
    echo "  Skipped: the project must be approved first (status: $STATUS)."
  else
    if [ -e "$ENV_FILE" ]; then
      echo "  $ENV_FILE already exists. Remove it or pass --keys-file PATH." >&2
      exit 1
    fi
    api POST "/account/projects/$PROJECT_REF/api_credentials" || fail "POST api_credentials"
    API_KEY="$(jq -r '.api_key' <<<"$RESP")"
    API_SECRET="$(jq -r '.api_secret' <<<"$RESP")"
    ( umask 077; printf 'EOTP_API_KEY=%s\nEOTP_API_SECRET=%s\n' "$API_KEY" "$API_SECRET" > "$ENV_FILE" )
    echo "  api_key: $API_KEY"
    echo "  api_secret: ${API_SECRET:0:11}... (saved with the key to $ENV_FILE; shown only once)"
    if [ "$(jq -r '.rotated' <<<"$RESP")" = "true" ]; then
      echo "  Note: a new secret was issued; the previous secret no longer works."
    fi
  fi
fi

# 8. First OTP -----------------------------------------------------------
if [ -n "$SEND_TO" ]; then
  step "8. Send an OTP to $SEND_TO"
  if [ -z "$API_KEY" ] || [ -z "$API_SECRET" ]; then
    echo "  Needs the project API key + secret: pass --credentials or set EOTP_API_KEY and EOTP_API_SECRET." >&2
    exit 1
  fi
  BODY="$(jq -cn --arg p "$SEND_TO" '{phone:$p}')"
  otp_api POST /otp/send "$BODY" || fail "POST /otp/send"
  REQUEST_ID="$(jq -r '.request_id' <<<"$RESP")"
  jq -r '"  request_id: \(.request_id)  status: \(.status // "sent")  expires_in: \(.expires_in) s",
         "  cost: \(.cost // 0) \(.currency // "")"' <<<"$RESP"

  step "9. Verify the code"
  if [ ! -t 0 ]; then
    echo "  No terminal to read the code from. Verify later with POST /otp/verify and request_id $REQUEST_ID."
    exit 0
  fi
  read -r -p "  Code received on $SEND_TO: " CODE
  BODY="$(jq -cn --arg r "$REQUEST_ID" --arg c "$CODE" '{request_id:$r, code:$c}')"
  otp_api POST /otp/verify "$BODY" || fail "POST /otp/verify"
  echo "  verified: $(jq -r '.verified' <<<"$RESP")"
fi

printf '\nDone. Project: %s\n' "$PROJECT_REF"
