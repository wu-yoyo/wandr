"""Cached, certificate-verified downloads. Never used on an API request path."""
import hashlib
import json
import os
from pathlib import Path
import ssl
import time
from urllib.error import HTTPError
from urllib.request import Request, urlopen

DATA = Path(__file__).parent / "data"
CACHE = Path(os.getenv("WANDR_CATALOG_CACHE", Path(__file__).parent / ".cache"))
USER_AGENT = "WandrCatalog/0.1 (open travel catalog; development import)"


def fetch(url, name, refresh=False):
    CACHE.mkdir(parents=True, exist_ok=True)
    path = CACHE / name
    if path.exists() and not refresh:
        return path.read_bytes()
    context = ssl.create_default_context(cafile="/etc/ssl/cert.pem" if Path("/etc/ssl/cert.pem").exists() else None)
    for attempt in range(3):
        try:
            with urlopen(Request(url, headers={"User-Agent": USER_AGENT, "Accept": "application/json, text/plain, */*"}), context=context, timeout=90) as response:
                data = response.read()
            temporary = path.with_suffix(path.suffix + ".tmp")
            temporary.write_bytes(data)
            temporary.replace(path)
            return data
        except HTTPError as error:
            if error.code not in (429, 502, 503, 504) or attempt == 2:
                raise
            # Do not shorten a provider's requested wait. The temporary WDQS
            # outage policy is one request/minute even without Retry-After.
            try:
                delay = float(error.headers.get("Retry-After", 65 if error.code == 429 else 5 * (attempt + 1)))
            except ValueError:
                from email.utils import parsedate_to_datetime
                delay = max(0, parsedate_to_datetime(error.headers["Retry-After"]).timestamp() - time.time())
            if delay > 300: raise
            time.sleep(max(0, delay))
    raise RuntimeError("Download failed")


def sparql(query, name):
    from urllib.parse import urlencode
    url = "https://query.wikidata.org/sparql?" + urlencode({"query": query, "format": "json"})
    payload = json.loads(fetch(url, name + ".json"))
    return payload["results"]["bindings"]


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()
