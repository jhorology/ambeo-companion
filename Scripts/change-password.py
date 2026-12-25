#!/usr/bin/env python3
"""
Change the Sennheiser AMBEO Soundbar webserver password over the local network
without factory-resetting the soundbar (firmware 1.0.138+ with authMode=setData).

Uses the StreamSDK Webclient HMAC_SHA256_AES256 protocol (stdlib + macOS openssl).
Passwords are read securely via getpass and never written to disk or printed.

Usage:
  ./Scripts/change-password.py
  ./Scripts/change-password.py --host 192.168.0.20
"""

import argparse
import base64
import getpass
import hashlib
import hmac
import json
import os
import socket
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

MIN_PASSWORD_LEN = 8
MAX_PASSWORD_LEN = 128


def aes256_cbc_encrypt_b64(key_bytes: bytes, plaintext: str) -> str:
    iv = os.urandom(16)
    proc = subprocess.run(
        [
            "openssl",
            "enc",
            "-aes-256-cbc",
            "-K",
            key_bytes.hex(),
            "-iv",
            iv.hex(),
        ],
        input=plaintext.encode("utf-8"),
        capture_output=True,
        check=True,
    )
    return base64.b64encode(iv + proc.stdout).decode("ascii")


def make_auth_header(
    uri: str,
    user: str,
    password: str,
    salt: bytes,
    payload: str | None = None,
    encrypted: bool = False,
) -> tuple[str, bytes]:
    salt_b64 = base64.b64encode(salt).decode("ascii")
    hashed_pw = hashlib.sha256(salt + password.encode("utf-8")).digest()
    now_ms = int(time.time() * 1000)

    if payload:
        data_to_sign = f"{user}.{salt_b64}.{now_ms}.{uri}.{payload}".encode("utf-8")
    else:
        data_to_sign = f"{user}.{salt_b64}.{now_ms}.{uri}".encode("utf-8")

    sig_b64 = base64.b64encode(
        hmac.new(hashed_pw, data_to_sign, hashlib.sha256).digest()
    ).decode("ascii")
    user_b64 = base64.b64encode(user.encode("utf-8")).decode("ascii")
    scheme = "HMAC_SHA256_AES256" if encrypted else "HMAC_SHA256"
    return f"{scheme} {user_b64}.{salt_b64}.{now_ms}.{sig_b64}", hashed_pw


def send_request(req: urllib.request.Request) -> tuple[int, str]:
    try:
        with urllib.request.urlopen(req, timeout=10) as resp:
            return resp.status, resp.read().decode("utf-8", errors="replace")
    except urllib.error.HTTPError as err:
        return err.code, err.read().decode("utf-8", errors="replace")


def verify_password(host_ip: str, user: str, password: str) -> int:
    q = urllib.parse.urlencode({"path": "webserver:changePassword", "roles": "value"})
    uri = f"http://{host_ip}/api/getData?{q}"
    auth_header, _ = make_auth_header(
        uri=uri,
        user=user,
        password=password,
        salt=os.urandom(16),
        payload=None,
        encrypted=False,
    )
    req = urllib.request.Request(uri, headers={"Authorization": auth_header})
    status, _ = send_request(req)
    return status


def change_password(host_ip: str, user: str, old_password: str, new_password: str) -> tuple[int, str]:
    uri = f"http://{host_ip}/api/setData"
    salt = os.urandom(16)
    hashed_pw = hashlib.sha256(salt + old_password.encode("utf-8")).digest()

    value_json = json.dumps(
        {"name": user, "newPassword": new_password, "oldPassword": old_password},
        separators=(",", ":"),
        sort_keys=True,
    )
    encrypted_value = aes256_cbc_encrypt_b64(hashed_pw, value_json)
    payload = json.dumps(
        {
            "path": "webserver:changePassword",
            "platform": "browser",
            "role": "activate",
            "value": encrypted_value,
        },
        separators=(",", ":"),
        sort_keys=True,
    )
    auth_header, _ = make_auth_header(
        uri=uri,
        user=user,
        password=old_password,
        salt=salt,
        payload=payload,
        encrypted=True,
    )

    req = urllib.request.Request(
        uri,
        data=payload.encode("utf-8"),
        method="POST",
        headers={
            "Content-Type": "application/json; charset=utf-8",
            "Accept": "application/json, text/plain;q=0.1",
            "Authorization": auth_header,
        },
    )
    return send_request(req)


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Change the Sennheiser AMBEO Soundbar device password."
    )
    parser.add_argument(
        "--host",
        default="ambeo.local",
        help="Soundbar hostname or IPv4 address (default: ambeo.local)",
    )
    parser.add_argument(
        "--user",
        default="user",
        help="Webserver username (default: user)",
    )
    args = parser.parse_args()

    try:
        # Resolve IPv4 explicitly because AMBEO HTTP port 80 does not answer on IPv6 link-local.
        host_ip = socket.gethostbyname(args.host)
    except OSError as err:
        print(f"Error: Could not resolve '{args.host}': {err}", file=sys.stderr)
        return 1

    print(f"Soundbar: {args.host} ({host_ip})")

    try:
        current_pw = getpass.getpass("Current password (leave empty if unset): ")
        new_pw = getpass.getpass(f"New password ({MIN_PASSWORD_LEN}-{MAX_PASSWORD_LEN} chars): ")
        confirm_pw = getpass.getpass("Confirm new password: ")
    except (EOFError, KeyboardInterrupt):
        print("\nCancelled.")
        return 130

    if len(new_pw) < MIN_PASSWORD_LEN:
        print(f"Error: New password must be at least {MIN_PASSWORD_LEN} characters.", file=sys.stderr)
        return 1
    if len(new_pw) > MAX_PASSWORD_LEN:
        print(f"Error: New password must be at most {MAX_PASSWORD_LEN} characters.", file=sys.stderr)
        return 1
    if new_pw != confirm_pw:
        print("Error: New passwords do not match.", file=sys.stderr)
        return 1

    try:
        status, body = change_password(host_ip, args.user, current_pw, new_pw)
    except Exception as err:
        print(f"Error: Request failed: {err}", file=sys.stderr)
        return 1

    if status in (401, 403):
        print("Error: Current password is incorrect (HTTP 401/403).", file=sys.stderr)
        return 1
    if not (200 <= status < 300):
        print(f"Error: Soundbar returned HTTP {status}: {body[:200]}", file=sys.stderr)
        return 1

    verify_status = verify_password(host_ip, args.user, new_pw)
    if 200 <= verify_status < 300:
        print("Password changed and verified successfully.")
        return 0

    print(
        f"Warning: Password change returned HTTP {status}, but verification returned HTTP {verify_status}.",
        file=sys.stderr,
    )
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
