# eOTP API

English · [Vietnamese](README.vi.md)

eOTP is one API to send OTP codes over SMS, Voice and Zalo, with no sender registration needed.

This repository contains everything you need to call the eOTP API from your own code:

- [`openapi.yaml`](openapi.yaml): OpenAPI 3.1 description of every public endpoint
- [`examples/quickstart.sh`](examples/quickstart.sh): the full flow with `curl` + `jq`
- [`examples/node/quickstart.mjs`](examples/node/quickstart.mjs): Node.js 18+, no dependencies
- [`examples/python/quickstart.py`](examples/python/quickstart.py): Python 3, standard library only
- [`examples/sandbox.sh`](examples/sandbox.sh): test your integration in sandbox (nothing is sent, nothing is charged)

Full reference: https://eotp.com.vn/docs/

## Two kinds of credentials

| Credential | Format | Used for | Sent as |
|---|---|---|---|
| Account token | `eo_acct_` + 40 characters | Managing your account: projects, review, domain verification, project API keys, settings, members, wallet (read) | `Authorization: Bearer eo_acct_…` |
| Project API key + API secret | `eo_live_` + 16 characters, `eo_sec_` + 32 characters | Sending and verifying OTP codes for one project | `X-Api-Key` + `X-Api-Secret` |

Base URL: `https://eotp.com.vn/api/v1`

Keep both on your server (environment variables or a secret manager). Never put them in a mobile app, browser JavaScript or a public repository.

## Get an account token

1. Sign in at https://eotp.com.vn and open **Profile ▸ Account token** (https://eotp.com.vn/app/profile#tokens).
2. Choose **Turn on account token**. The token is off by default.
3. Copy the token right away: it is shown only once.

Each account has one account token. **Regenerate token** issues a new one and the previous token stops working immediately; **Turn off account token** revokes it. Changing your password also turns the token off.

```bash
export EOTP_ACCOUNT_TOKEN='eo_acct_XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX'
```

## Quickstart (curl)

The whole flow, from a new project to the first verified OTP. Each step shows the call and the important part of the response.

```bash
BASE=https://eotp.com.vn/api/v1
AUTH="Authorization: Bearer $EOTP_ACCOUNT_TOKEN"
JSON="Content-Type: application/json"
```

**1. Read your account**

```bash
curl -s "$BASE/account" -H "$AUTH"
# {"ok":true,"account":{"id":12,"email":"you@example.com","phone_verified":false,...},"wallets":[...],"free_pack":null,...}
```

**2. Verify your phone number.** Verify your phone number before creating a project. eOTP sends a 6-digit code to the phone number of your account; send that code to `/account/phone/verify`. Skip this step when `account.phone_verified` is already `true`.

```bash
curl -s -X POST "$BASE/account/phone/otp" -H "$AUTH"
# {"ok":true,"phone":"+849*****678","channel":"zalo","retry_in":60}

curl -s -X POST "$BASE/account/phone/verify" -H "$AUTH" -H "$JSON" -d '{"code":"123456"}'
# {"ok":true,"phone_verified":true}
```

**3. Create a project** (`web` with `domain`, or `android` / `ios` with `store_url`). The description should say what your product is and how it uses OTP (50 to 5000 characters).

```bash
curl -s -X POST "$BASE/account/projects" -H "$AUTH" -H "$JSON" -d '{
  "type": "web",
  "name": "Example Shop",
  "description": "Online store for handmade goods. We send a one-time code when a customer signs up and when they log in from a new device.",
  "domain": "example.com",
  "privacy_url": "https://example.com/privacy",
  "terms_url": "https://example.com/terms"
}'
# {"ok":true,"project":{"id":12,"code":"PRJ-7K3M9Q","status":"draft",...}}
# Phone number not verified yet: 403 {"ok":false,"error":"phone_not_verified","reason":"project_create","detail":"Verify your phone number before creating a project: POST /api/v1/account/phone/otp, then POST /api/v1/account/phone/verify.",...}
```

Use either the numeric `id` or the `code` as `{ref}` in the next calls.

**4. Set the policy links** (optional if you sent them at creation; only in `draft` or `rejected`)

```bash
curl -s -X PUT "$BASE/account/projects/PRJ-7K3M9Q/policy" -H "$AUTH" -H "$JSON" \
  -d '{"privacy_url":"https://example.com/privacy","terms_url":"https://example.com/terms"}'
```

**5. Prove you own the domain.** Read the instructions, then publish either the DNS TXT record or the file.

```bash
curl -s "$BASE/account/projects/PRJ-7K3M9Q/verification" -H "$AUTH"
# "dns":  {"type":"TXT","name":"_easyotp.example.com","value":"easyotp-verify=..."}
# "file": {"urls":["https://example.com/.well-known/eotp-verify.txt", ...],"body":"easyotp-verify=...\n"}

curl -s -X POST "$BASE/account/projects/PRJ-7K3M9Q/verify" -H "$AUTH"
# {"ok":true,"verified":true,"method":"dns_txt",...}
# Not found yet: "verified":false with "detail" and "retry_in" (seconds before the next check)
```

**6. Submit for review.** By default the automatic review runs right away (the call can take 25 to 45 seconds). Send `{"wait": false}` to return immediately and read the result later.

```bash
curl -s -X POST "$BASE/account/projects/PRJ-7K3M9Q/submit" -H "$AUTH" -H "$JSON" -d '{"wait":true}'
# {"ok":true,"project":{...},"review":{"ran":true,"status":"approved","reasons":[]}}
# Missing requirements: 409 {"error":"requirements","items":[{"key":"ownership","ok":false,"label":"Verify domain ownership"}]}
```

**7. Read the result**

```bash
curl -s "$BASE/account/projects/PRJ-7K3M9Q" -H "$AUTH"
# "project":{"status":"approved"|"pending_review"|"manual_review"|"rejected",...}
# "review":{"status":"rejected","reasons":["Missing pricing page"],...}
```

**8. Resubmit after a rejection.** Send only what you changed; `wait` works as in submit. Submit and resubmit share a limit of 3 per 24 hours per project.

```bash
curl -s -X POST "$BASE/account/projects/PRJ-7K3M9Q/resubmit" -H "$AUTH" -H "$JSON" \
  -d '{"description":"Online store for handmade goods. Customers receive a one-time code at sign up and at checkout. Pricing: https://example.com/pricing"}'
```

**9. Get the project API key and API secret** (approved projects). The secret is returned only in this response. If the project already has a key, this call issues a **new secret** and the previous secret stops working immediately.

```bash
curl -s -X POST "$BASE/account/projects/PRJ-7K3M9Q/api_credentials" -H "$AUTH"
# {"ok":true,"api_key":"eo_live_XXXXXXXXXXXXXXXX","api_secret":"eo_sec_XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX","rotated":false,...}

export EOTP_API_KEY='eo_live_XXXXXXXXXXXXXXXX'
export EOTP_API_SECRET='eo_sec_XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX'
```

**10. Send your first OTP.** Use an E.164 phone number. Add "sandbox": true to your request to test: nothing is sent, nothing is charged. Top up your wallet when you want to send real OTPs.

```bash
# Sandbox: the code comes back in sandbox_code
curl -s -X POST "$BASE/otp/send" \
  -H "X-Api-Key: $EOTP_API_KEY" -H "X-Api-Secret: $EOTP_API_SECRET" -H "$JSON" \
  -d '{"phone":"+15550100","sandbox":true}'
# {"ok":true,"request_id":"…","status":"sent","cost":0,"currency":"USD","sandbox":true,"sandbox_code":"482913",...}

# Real OTP: charged to your wallet
curl -s -X POST "$BASE/otp/send" \
  -H "X-Api-Key: $EOTP_API_KEY" -H "X-Api-Secret: $EOTP_API_SECRET" -H "$JSON" \
  -d '{"phone":"+15550100"}'
# {"ok":true,"request_id":"3f9a1c0e8b7d4a26b5e0c9d18f2a7b64","status":"queued","expires_in":300,"cost":5,"currency":"USD",...}
# Wallet balance too low: 402 {"ok":false,"error":"insufficient_balance","reason":"top_up_required","message_en":"Your wallet balance is too low to send a real OTP. Top up to send, or add \"sandbox\": true to test your integration (nothing is sent, nothing is charged).","currency":"USD","balance":0,"cost":5,...}
```

**11. Verify the code the user entered**

```bash
curl -s -X POST "$BASE/otp/verify" \
  -H "X-Api-Key: $EOTP_API_KEY" -H "X-Api-Secret: $EOTP_API_SECRET" -H "$JSON" \
  -d '{"request_id":"3f9a1c0e8b7d4a26b5e0c9d18f2a7b64","code":"123456"}'
# {"ok":true,"verified":true}
# Wrong code: 400 {"ok":false,"error":"wrong_code","attempts_left":4}
```

Run the same flow with the scripts in [`examples/`](examples/):

```bash
export EOTP_ACCOUNT_TOKEN='eo_acct_…'
export EOTP_DOMAIN='example.com'
bash examples/quickstart.sh                 # account, project, policy, verification (no review submission)
bash examples/quickstart.sh --project PRJ-7K3M9Q --submit --credentials --send-to +15550100
bash examples/quickstart.sh --help
```

`--credentials` saves the API key and API secret to `.env` (mode 600, never overwritten; `.env` is in `.gitignore`). Without `--submit` the scripts never send the project for review.

## Endpoints

All account endpoints use `Authorization: Bearer eo_acct_…`. `{ref}` is a project id or code (`PRJ-XXXXXX`); `{id}` is a member id.

### Account

| Method | Path | Description |
|---|---|---|
| GET | `/account` | Account profile, wallets, free pack (`null` when the account has none) and quota usage |
| POST | `/account/phone/otp` | Send a 6-digit code to the account phone number |
| POST | `/account/phone/verify` | Verify the account phone number with that code (`code`) |
| PATCH | `/account` | Change `full_name` (email, phone and password are changed in the portal) |
| PUT | `/account/currency` | Choose the active wallet currency |
| POST | `/account/tier3_requests` | Request the UNLIMITED plan |

### Wallet

| Method | Path | Description |
|---|---|---|
| GET | `/account/wallet` | Wallet balances and low balance alert |
| GET | `/account/wallet/transactions` | Wallet transactions (`from`, `to`, `page`, `per_page`) |
| PUT | `/account/wallet/low_balance_alert` | Turn the low balance alert on or off |
| GET | `/account/topups` | Top-up orders (read only) |
| POST | `/account/topups` | Always `403 topup_not_allowed`: top-ups are made in the eOTP portal |
| POST | `/account/promo/check` | Always `403 topup_not_allowed`: top-ups are made in the eOTP portal |

### Projects

| Method | Path | Description |
|---|---|---|
| GET | `/account/projects` | List projects |
| POST | `/account/projects` | Create a project (draft; needs a verified phone number) |
| GET | `/account/projects/{ref}` | Project with requirements, review, verification, settings and usage |
| POST | `/account/projects/{ref}/submit` | Submit a draft for review (`wait`) |
| POST | `/account/projects/{ref}/resubmit` | Resubmit a rejected project |
| POST | `/account/projects/{ref}/manual_review_request` | Ask the eOTP team to review the project |
| PUT | `/account/projects/{ref}/policy` | Set privacy policy and terms links |
| POST | `/account/projects/{ref}/domain_from_store` | Apps: read the developer website from the store page |
| GET | `/account/projects/{ref}/verification` | Domain ownership instructions and status |
| POST | `/account/projects/{ref}/verify` | Check domain ownership now |
| PATCH | `/account/projects/{ref}/settings` | Change sending settings (approved) |
| POST | `/account/projects/{ref}/api_credentials` | Get the API key and a new API secret (approved) |
| POST | `/account/projects/{ref}/api_key/rotate` | Replace the API key (approved) |
| PUT | `/account/projects/{ref}/test_mode` | Turn test mode on or off (approved) |
| PUT | `/account/projects/{ref}/embed` | Choose the embedded button style (approved) |
| PUT | `/account/projects/{ref}/integration_mode` | Web: `popup` or `button` (approved) |
| GET | `/account/projects/{ref}/callback_secret` | Secret for checking callback signatures (approved) |
| GET | `/account/projects/{ref}/logs` | OTP request log, JSON or CSV (approved) |

### Members

| Method | Path | Description |
|---|---|---|
| GET | `/account/members` | Members and pending invitations |
| POST | `/account/members` | Invite a member with the `read` role (the `edit` role is granted in the eOTP portal) |
| POST | `/account/members/{id}/resend` | Resend a pending invitation |
| PATCH | `/account/members/{id}` | Change a member role |
| DELETE | `/account/members/{id}` | Remove a member or cancel an invitation |
| GET | `/account/activity` | Account activity log |

### OTP

These use the project credentials `X-Api-Key` + `X-Api-Secret` (or `Authorization: Bearer <api_key>:<api_secret>`). `/pricing` needs no credentials.

| Method | Path | Description |
|---|---|---|
| POST | `/otp/send` | Send an OTP code to a phone number |
| POST | `/otp/verify` | Verify the code a user entered |
| GET | `/otp/status` | Delivery status of a request (`request_id`) |
| GET | `/project` | Project of the API key: status, plan, usage, wallet balance |
| GET | `/pricing` | Public price list, plans and supported countries |

### Channels

`channel` in `POST /otp/send` (and `default_channel` in project settings) takes one of 16 modes:

- one channel: `zalo`, `sms`, `voice` (a call that reads out the code; digit codes only)
- `both` (Zalo and SMS together) and `zalo_then_sms`
- a custom order of 2–3 different channels joined by `_then_`: `zalo_then_voice`, `voice_then_sms`, `voice_then_zalo`, `sms_then_zalo`, `sms_then_voice`, `zalo_then_voice_then_sms`, `zalo_then_sms_then_voice`, `voice_then_zalo_then_sms`, `voice_then_sms_then_zalo`, `sms_then_zalo_then_voice`, `sms_then_voice_then_zalo`

In a custom order, if one channel does not reach the phone, the next one sends the same code. Your wallet holds the cost of every step at send time and refunds the steps that were not sent or failed. `sent_channels` lists the channels sent so far. The modes your project can use right now (plan, country, code type) are in `settings.channels_allowed` of `GET /account/projects/{ref}`. Prices per channel: `GET /api/v1/pricing`.

One callback is sent per request, also for custom orders: its `sent_channels` is a snapshot taken when the callback is sent. Read the final state with `GET /otp/status`.

### Sandbox

Add `"sandbox": true` to `POST /otp/send` to test your integration: nothing is sent, your wallet is not charged, sandbox sends do not count toward plan quotas, and the code comes back in `sandbox_code` (only to calls made with `X-Api-Key` + `X-Api-Secret`). `sandbox_result` picks the outcome: `delivered` (default), `fallback` (the first step fails, the second reaches the phone) or `failed` (every step fails; `verify` returns `404 not_found`).

```bash
curl -s -X POST "$BASE/otp/send" \
  -H "X-Api-Key: $EOTP_API_KEY" -H "X-Api-Secret: $EOTP_API_SECRET" -H "$JSON" \
  -d '{"phone":"+84912345678","channel":"zalo_then_voice_then_sms","sandbox":true,"sandbox_result":"fallback"}'
# {"ok":true,"request_id":"…","status":"sent","channel":"zalo_then_voice_then_sms","sent_channels":["zalo","voice"],"cost":0,"sandbox":true,"sandbox_code":"482913",...}
```

Each project has a daily number of sandbox sends; when it is used up the API returns `429 daily_quota_exceeded` with `"reason": "sandbox_limit"` and `retry_after`. Request logs filter them with `sandbox=all|only|exclude`. Full flow: `bash examples/sandbox.sh --channel voice_then_sms --result fallback`.

### TESTER plan

Free sandbox · real sends charged to your wallet per message · up to 100 OTPs / month, 20 OTPs / day

- Real sends with a low wallet balance return 402 `insufficient_balance`; top up to send. The response carries `"reason": "top_up_required"`; add `"sandbox": true` to keep testing at no cost.
- The TESTER plan sends up to 100 real OTPs / month and 20 / day. Confirm your SDK or Iframe integration to move up to DEVELOPER. Past the quota, real sends return `429 quota_exceeded` (month, resets at 00:00 UTC on the 1st) or `429 daily_quota_exceeded` (day) with `message_en` / `message_vi`. Sandbox sends do not count.
- `free_pack` in `GET /account` and `free_total` / `free_left` in `GET /project` are `null` when the account has no free OTP pack. A free pack that already started stays until it is used up or expires; after that, `402 insufficient_balance` carries `"reason": "free_pack_ended"` and `free_ended` (`used_up` or `expired`).
- The current TESTER values are in `tiers["1"]` of `GET /api/v1/pricing`: `free_mode` = `none`, `sandbox` = `true`, `monthly_quota`, `daily_quota`.
- Compare plans by `tier` (number); `tier_name` is for display only.
- 18/12/2026 — the FREE plan is renamed TESTER; `tier_name` / `tiers["1"].name` return `TESTER`; quotas and prices are unchanged.

## Conventions

- Request bodies are JSON (`Content-Type: application/json`). Responses are JSON.
- Success: `{"ok": true, ...}`. Error: `{"ok": false, "error": "<code>", "message": "<text>", ...}`.
- Branch on the machine code `error` (plus `reason` when present). Use `message` only for logs; its wording and language may change:
  - Account API (`/account…`) and `/pricing`: `message` is English.
  - OTP API (`/otp/*`, `/project`): authentication, method, rate-limit, JSON-body, phone-number and `sandbox` checks answer in English; errors from sending, verifying or looking up a code (for example `insufficient_balance`, `quota_exceeded`, `send_failed`, `unavailable`, `wrong_code`, `expired`, `not_found`, `invalid_channel`, `invalid_callback_url`) answer in Vietnamese.
- English text to show your users: `message_en` (OTP API: 402 `top_up_required` / `free_pack_ended`, 429 quota on the TESTER plan, always next to `message_vi`) or `detail` (Account API, some project errors such as 403 `phone_not_verified`). When neither is present, show your own text for the `error` code.
- Timestamps are Unix seconds (UTC).
- Money is an integer in the minor unit of the wallet currency (for example cents), always with a `currency` field. Each currency is a separate wallet.
- Prices and plan quotas change over time: read them from `GET /api/v1/pricing` or the pricing page instead of hard-coding them.

## Error codes

### Account API

| HTTP | `error` | Meaning |
|---|---|---|
| 400 | `bad_request` | Body is not valid JSON |
| 400 | `invalid_email`, `invalid_role` | Invalid member email or role |
| 401 | `invalid_token` | Account token missing, invalid, revoked or regenerated |
| 403 | `account_not_active` | The account is locked or deleted |
| 400 | `wrong_code` | Wrong phone verification code; see `attempts_left` |
| 403 | `email_not_verified` | Verify the account email in the portal first |
| 403 | `phone_not_verified` | Verify the account phone number first (`POST /account/phone/otp`, then `POST /account/phone/verify`); needed before creating a project, see `detail` |
| 403 | `topup_not_allowed` | Top-ups are made in the eOTP portal |
| 403 | `project_locked` | The project was locked by eOTP |
| 403 | `forbidden` | Not allowed for this account (see `required_tier`) |
| 404 | `not_found` | Unknown path, or the project / member does not exist or belongs to another account |
| 405 | `method_not_allowed` | Wrong method; see the `Allow` header |
| 409 | `project_not_approved` | The project must be approved first |
| 409 | `requirements` | Submission requirements not met; see `items` |
| 409 | `bad_status`, `not_rejected` | Not available in the current project status (see `status`) |
| 409 | `duplicate_project`, `identifier_blocked`, `already_claimed`, `claimed_by_other`, `project_limit` | The website or app cannot be registered as requested |
| 409 | `domain_locked`, `no_domain`, `no_key` | Domain or key state does not allow the action |
| 409 | `self_invite`, `already_member`, `already_pending` | Member or request already exists |
| 409 | `already_verified`, `phone_exists`, `phone_verify_disabled` | Phone number already verified, verified by another account, or phone verification is turned off |
| 410 | `expired` | The phone verification code expired; request a new one |
| 422 | `invalid_input` | Invalid fields; see `fields` |
| 422 | `store_domain_not_found`, `invalid_style`, `style_disabled`, `invalid_mode`, `not_web` | Invalid value for this project |
| 429 | `too_many_submits`, `too_many`, `too_fast`, `invite_limited`, `rate_limited`, `auth_rate_limited`, `phone_limit`, `ip_limit`, `too_many_attempts` | Retry after `retry_in` seconds |
| 500 | `server_error` | Server error; retry later |
| 503 | `rate_limit_unavailable` | Temporarily unavailable; retry shortly |

### OTP API

| HTTP | `error` | Meaning |
|---|---|---|
| 400 | `invalid_phone` | Phone number is not valid (see `reason`) |
| 400 | `country_not_supported`, `channel_not_supported_in_country` | The recipient country is not available or has no channel right now |
| 400 | `invalid_channel`, `invalid_callback_url` | Invalid `channel` (unknown or repeated channel, or `voice` for a letter-code project) or `callback_url` |
| 400 | `bad_request` | Body is not valid JSON, or `sandbox` / `sandbox_result` has the wrong type |
| 400 | `wrong_code` | Wrong code; see `attempts_left` |
| 401 | `invalid_api_key`, `invalid_api_secret`, `legacy_auth_expired` | Check `X-Api-Key` and `X-Api-Secret` |
| 402 | `insufficient_balance` | Wallet balance too low; top up in the portal. `"reason": "top_up_required"`: TESTER plan without a free pack, or add `"sandbox": true` to test; `"reason": "free_pack_ended"`: the free pack is used up or expired (`free_ended`) |
| 403 | `project_not_active` | Project not approved, rejected, suspended or account locked |
| 404 | `not_found` | `request_id` unknown or from another project |
| 410 | `expired` | Code expired or already used; send a new one |
| 429 | `too_many_attempts` | 5 wrong attempts; send a new code |
| 429 | `quota_exceeded`, `daily_quota_exceeded` | Plan quota reached, TESTER included (see `message_en`); with `"reason": "sandbox_limit"`: today's sandbox sends are used up (see `retry_after`) |
| 502 | `send_failed` | The carrier or Zalo did not accept the message; no charge |
| 503 | `unavailable` | Sending service temporarily unavailable |

## Top-ups

Top-ups are made in the eOTP portal. The account token can read wallets, transactions and top-up history, but `POST /account/topups` and `POST /account/promo/check` always return `403 topup_not_allowed`.

## Links

- API reference: https://eotp.com.vn/docs/
- Account API reference: https://eotp.com.vn/docs/#account-api
- Pricing: `GET https://eotp.com.vn/api/v1/pricing`

## License

The examples and the OpenAPI file in this repository are released under the [MIT License](LICENSE).
