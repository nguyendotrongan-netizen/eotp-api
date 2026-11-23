#!/usr/bin/env python3
"""eOTP account API quickstart for Python 3 (standard library only).

    EOTP_ACCOUNT_TOKEN=eo_acct_... EOTP_DOMAIN=example.com python3 examples/python/quickstart.py
    python3 examples/python/quickstart.py --project PRJ-XXXXXX --submit
    python3 examples/python/quickstart.py --project PRJ-XXXXXX --credentials

Steps: read the account, create a project (or use --project), read the project,
submit it for review (only with --submit), get the API key + a new API secret (only with --credentials,
approved projects; if the project already has a secret, the previous secret stops working).
--credentials writes EOTP_API_KEY / EOTP_API_SECRET to .env (mode 600) or --keys-file PATH.
"""

import argparse
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request

TOKEN = os.environ.get("EOTP_ACCOUNT_TOKEN", "")
DOMAIN = os.environ.get("EOTP_DOMAIN", "")
BASE = os.environ.get("EOTP_BASE", "https://eotp.com.vn").rstrip("/")


class ApiError(Exception):
    def __init__(self, step, status, body):
        super().__init__(f"{step} failed (HTTP {status}): {body.get('error', 'unknown')} - {body.get('message', '')}")
        self.body = body


def api(method, path, body=None):
    data = None
    headers = {"Authorization": f"Bearer {TOKEN}", "Accept": "application/json"}
    if body is not None:
        data = json.dumps(body).encode("utf-8")
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(f"{BASE}/api/v1{path}", data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=90) as res:
            status, raw = res.status, res.read()
    except urllib.error.HTTPError as e:
        status, raw = e.code, e.read()
    try:
        out = json.loads(raw.decode("utf-8"))
    except ValueError:
        out = {"ok": False, "error": "invalid_response", "message": "Response is not JSON."}
    if not out.get("ok"):
        raise ApiError(f"{method} {path}", status, out)
    return out


def project_path(ref, suffix=""):
    return f"/account/projects/{urllib.parse.quote(ref, safe='')}{suffix}"


def main():
    parser = argparse.ArgumentParser(description="eOTP account API quickstart")
    parser.add_argument("--project", help="existing project id or PRJ-XXXXXX")
    parser.add_argument("--submit", action="store_true", help="submit a draft project for review")
    parser.add_argument("--no-wait", action="store_true", help="return at once; the review queue processes it")
    parser.add_argument("--credentials", action="store_true", help="get the API key + a new API secret (approved projects)")
    parser.add_argument("--keys-file", default=".env", help="where --credentials saves the key and secret")
    args = parser.parse_args()

    if not TOKEN:
        sys.exit("Set EOTP_ACCOUNT_TOKEN to your account token (Profile > Account token > Turn on account token).")
    ref = args.project
    if not ref and not DOMAIN:
        sys.exit("Set EOTP_DOMAIN (e.g. example.com) to create a project, or pass --project REF.")

    print("== Account")
    acc = api("GET", "/account")
    a = acc["account"]
    print(f"  {a['email']}  currency: {a['currency']}  tier: {a.get('tier_name') or 'none'}")
    for w in acc["wallets"]:
        print(f"  wallet {w['currency']}: {w['balance_minor']} (minor units){', active' if w['active'] else ''}")

    if not ref:
        print(f"== Create a web project for {DOMAIN}")
        created = api("POST", "/account/projects", {
            "type": "web",
            "name": os.environ.get("EOTP_PROJECT_NAME") or f"Quickstart {DOMAIN}",
            "description": os.environ.get("EOTP_PROJECT_DESCRIPTION")
            or f"Website {DOMAIN}. We send a one-time code to confirm the phone number when a user signs up "
               "and when they sign in from a new device.",
            "domain": DOMAIN,
            "privacy_url": os.environ.get("EOTP_PRIVACY_URL") or f"https://{DOMAIN}/privacy",
            "terms_url": os.environ.get("EOTP_TERMS_URL") or f"https://{DOMAIN}/terms",
        })
        ref = created["project"]["code"]
        print(f"  created {ref} (status: {created['project']['status']})")

    print(f"== Project {ref}")
    detail = api("GET", project_path(ref))
    print(f"  {detail['project']['name']}  status: {detail['project']['status']}")
    for r in detail["requirements"]:
        print(f"  [{'x' if r['ok'] else ' '}] {r['label']}")
    v = detail["verification"]
    if not v.get("verified") and v.get("dns"):
        print(f"  Domain ownership: TXT {v['dns']['name']} = {v['dns']['value']}")
        print(f"  or file {v['file']['urls'][0]} containing {v['file']['body'].strip()}")

    if args.submit:
        if detail["project"]["status"] != "draft":
            print(f"== Submit skipped: the project is not a draft (status: {detail['project']['status']})")
        else:
            wait = not args.no_wait
            print(f"== Submit for review (wait: {str(wait).lower()})")
            review = api("POST", project_path(ref, "/submit"), {"wait": wait})["review"]
            print(f"  review ran: {str(review['ran']).lower()}  status: {review['status']}")
            for reason in review.get("reasons", []):
                print(f"  reason: {reason}")
            detail = api("GET", project_path(ref))
    else:
        print(f"== Review skipped (dry run). Add --submit to send {ref} for review.")

    if args.credentials:
        if detail["project"]["status"] != "approved":
            print(f"== Credentials skipped: the project must be approved (status: {detail['project']['status']})")
        else:
            if os.path.exists(args.keys_file):
                sys.exit(f"{args.keys_file} already exists. Remove it or pass --keys-file PATH.")
            print("== API key + API secret")
            c = api("POST", project_path(ref, "/api_credentials"))
            # The secret is shown only once: save it right away (mode 600, never overwrite an existing file).
            fd = os.open(args.keys_file, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            with os.fdopen(fd, "w") as f:
                f.write(f"EOTP_API_KEY={c['api_key']}\nEOTP_API_SECRET={c['api_secret']}\n")
            print(f"  api_key: {c['api_key']}")
            print(f"  api_secret: {c['api_secret'][:11]}... (saved with the key to {args.keys_file})")
            if c.get("rotated"):
                print("  Note: a new secret was issued; the previous secret no longer works.")


if __name__ == "__main__":
    try:
        main()
    except ApiError as err:
        print(err, file=sys.stderr)
        if err.body.get("fields"):
            print(f"  fields: {', '.join(err.body['fields'])}", file=sys.stderr)
        for item in err.body.get("items") or []:
            if not item.get("ok"):
                print(f"  missing: {item.get('label')} ({item.get('key')})", file=sys.stderr)
        if err.body.get("retry_in"):
            print(f"  retry in {err.body['retry_in']} s", file=sys.stderr)
        sys.exit(1)
    except urllib.error.URLError as err:
        sys.exit(f"Network error: {err.reason}")
