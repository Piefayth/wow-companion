"""Pull Harvest chunks from Backblaze B2 (harvest-inbox) to local disk (non-destructive).

Reads B2 credentials from %LOCALAPPDATA%\\wow-companion\\harvest-b2.env.
Downloads into %LOCALAPPDATA%\\wow-companion\\harvest-inbox\\<contributor>\\<install>\\<n>.txt,
decompressing .txt.gz automatically and skipping files already present locally.
Never deletes remote objects.

Usage:
    python tools/harvest_pull.py [--dest <dir>]
"""
import argparse
import datetime
import gzip
import hashlib
import hmac
import os
import sys
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path


def load_env(path: Path) -> dict[str, str]:
    if not path.exists():
        sys.exit(f"Missing B2 env file: {path}")
    out = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        out[k.strip()] = v.strip()
    return out


def _hmac(key: bytes, msg: str) -> bytes:
    return hmac.new(key, msg.encode("utf-8"), hashlib.sha256).digest()


def s3_request(env: dict[str, str], method: str, path: str, query: dict[str, str] | None = None) -> bytes:
    bucket = env["B2_BUCKET"]
    endpoint = env["B2_ENDPOINT"]
    region = endpoint.split(".")[1]  # s3.us-east-005.backblazeb2.com -> us-east-005
    host = f"{bucket}.{endpoint}"

    now = datetime.datetime.now(datetime.timezone.utc)
    amz_date = now.strftime("%Y%m%dT%H%M%SZ")
    date_stamp = now.strftime("%Y%m%d")

    encoded_path = "/" + "/".join(urllib.parse.quote(p, safe="") for p in path.lstrip("/").split("/")) if path.lstrip("/") else "/"
    qs = "&".join(
        f"{urllib.parse.quote(k, safe='')}={urllib.parse.quote(v, safe='')}"
        for k, v in sorted((query or {}).items())
    )
    payload_hash = hashlib.sha256(b"").hexdigest()
    canonical_headers = f"host:{host}\nx-amz-content-sha256:{payload_hash}\nx-amz-date:{amz_date}\n"
    signed_headers = "host;x-amz-content-sha256;x-amz-date"
    canonical_request = "\n".join([method, encoded_path, qs, canonical_headers, signed_headers, payload_hash])

    scope = f"{date_stamp}/{region}/s3/aws4_request"
    string_to_sign = "\n".join([
        "AWS4-HMAC-SHA256",
        amz_date,
        scope,
        hashlib.sha256(canonical_request.encode("utf-8")).hexdigest(),
    ])
    k_date = _hmac(("AWS4" + env["B2_APP_KEY"]).encode("utf-8"), date_stamp)
    k_region = _hmac(k_date, region)
    k_service = _hmac(k_region, "s3")
    k_signing = _hmac(k_service, "aws4_request")
    sig = hmac.new(k_signing, string_to_sign.encode("utf-8"), hashlib.sha256).hexdigest()

    url = f"https://{host}{encoded_path}" + (f"?{qs}" if qs else "")
    req = urllib.request.Request(url, method=method, headers={
        "x-amz-content-sha256": payload_hash,
        "x-amz-date": amz_date,
        "Authorization": f"AWS4-HMAC-SHA256 Credential={env['B2_KEY_ID']}/{scope}, SignedHeaders={signed_headers}, Signature={sig}",
    })
    with urllib.request.urlopen(req, timeout=30) as resp:
        return resp.read()


def list_keys(env: dict[str, str]) -> list[str]:
    keys: list[str] = []
    token: str | None = None
    while True:
        q = {"list-type": "2"}
        if token:
            q["continuation-token"] = token
        xml_bytes = s3_request(env, "GET", "/", q)
        root = ET.fromstring(xml_bytes)
        ns = {"s3": root.tag.split("}")[0].lstrip("{")} if "}" in root.tag else {}
        prefix = "s3:" if ns else ""
        for item in root.findall(f"{prefix}Contents", ns):
            k = item.findtext(f"{prefix}Key", default="", namespaces=ns)
            if k:
                keys.append(k)
        is_trunc = root.findtext(f"{prefix}IsTruncated", default="false", namespaces=ns)
        if is_trunc.lower() == "true":
            token = root.findtext(f"{prefix}NextContinuationToken", default="", namespaces=ns)
            if not token:
                break
        else:
            break
    return keys


def main() -> None:
    local_app = Path(os.environ.get("LOCALAPPDATA", "."))
    ap = argparse.ArgumentParser(description="Pull Harvest chunks from B2 (non-destructive).")
    ap.add_argument("--env", type=Path, default=local_app / "wow-companion" / "harvest-b2.env")
    ap.add_argument("--dest", type=Path, default=local_app / "wow-companion" / "harvest-inbox")
    args = ap.parse_args()

    env = load_env(args.env)
    keys = list_keys(env)
    downloaded = 0
    skipped = 0
    for key in keys:
        rel = key[:-3] if key.endswith(".gz") else key
        out = args.dest / Path(*rel.split("/"))
        if out.exists():
            skipped += 1
            continue
        data = s3_request(env, "GET", "/" + key)
        if key.endswith(".gz"):
            data = gzip.decompress(data)
        out.parent.mkdir(parents=True, exist_ok=True)
        part = out.with_suffix(out.suffix + ".part")
        part.write_bytes(data)
        part.replace(out)
        downloaded += 1
    print(f"harvest_pull: {len(keys)} remote, {downloaded} downloaded, {skipped} already local -> {args.dest}")


if __name__ == "__main__":
    main()
