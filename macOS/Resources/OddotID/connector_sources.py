"""Fixed, read-only provider adapters. Only the app's signed copy runs. Input from stdin."""
import base64
import csv
import email.utils
import gzip
import hashlib
import html as html_lib
import io
import ipaddress
import json
import os
import re
import secrets
import shutil
import sqlite3
import ssl
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse as url
import urllib.request
import webbrowser
import xml.etree.ElementTree as ET
import zipfile
from collections import defaultdict
from contextlib import closing
from datetime import datetime, timezone, timedelta
from html.parser import HTMLParser
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

CLOUD = (
    "google-workspace",
    "ms-teams",
    "linear",
    "slack",
    "weread",
    "dida365",
    "tencent-docs",
    "amap-maps",
    "caiyun-weather",
    "mcdonalds",
    "variflight",
    "rollinggo-hotel",
    # Group 1: Official Remote MCP & Official HTTPS APIs (12)
    "didi-ride",
    "luckin-coffee",
    "kuaidi100",
    "eastmoney",
    "futu-cloud",
    "qichacha",
    "tianyancha",
    "aqara-home",
    "hellobike-hitch",
    "ctrip-wendao",
    "qweather",
    "zhihu-open",
    # Group 2: Official Office / Knowledge / Reading APIs (5)
    "yuque",
    "cubox",
    "neodb",
    "dingtalk",
    "wps365",
)
LIVE_MCP = (
    "tencent-docs",
    "amap-maps",
    "caiyun-weather",
    "mcdonalds",
    "variflight",
    "rollinggo-hotel",
)
EXTENDED_REMOTE_MCP = (
    "didi-ride",
    "luckin-coffee",
    "kuaidi100",
    "eastmoney",
    "futu-cloud",
    "qichacha",
    "tianyancha",
    "aqara-home",
    "hellobike-hitch",
)
ALL_REMOTE_MCP = LIVE_MCP + EXTENDED_REMOTE_MCP
LOCAL_MCP_BRIDGES = (
    "home-assistant",
    "ezbookkeeping",
    "health-phr",
    "finance-local",
)
APPLE = ("apple-reminders", "apple-notes", "apple-weather")
SERVICES = (
    APPLE
    + CLOUD
    + (
        "wechat-export",
        "wecom",
        "cn-bills",
        "rail-12306",
        # Group 3: Self-hosted standard protocol bridges (4)
        "home-assistant",
        "ezbookkeeping",
        "health-phr",
        "webdav-drives",
        # Group 4: Personal content / invoice / podcast / feed / market / power toolkits (7)
        "cn-invoices",
        "bilibili-shelf",
        "xiaoyuzhou-podcast",
        "social-snapshots",
        "rss-feeds",
        "finance-local",
        "state-grid",
    )
)
HOSTS = {
    "www.googleapis.com",
    "gmail.googleapis.com",
    "oauth2.googleapis.com",
    "login.microsoftonline.com",
    "graph.microsoft.com",
    "api.linear.app",
    "slack.com",
    "geocoding-api.open-meteo.com",
    "api.open-meteo.com",
    "i.weread.qq.com",
    "dida365.com",
    "api.dida365.com",
    "ticktick.com",
    "api.ticktick.com",
    "docs.qq.com",
    "mcp.amap.com",
    "mcp-weather.caiyunapp.com",
    "mcp.mcd.cn",
    "ai.variflight.com",
    "mcp.rollinggo.cn",
    "kyfw.12306.cn",
    # Group 1 hosts (QWeather uses strict regex *.qweatherapi.com; devapi.qweather.com forbidden)
    "mcp.didichuxing.com",
    "gwmcp.lkcoffee.com",
    "api.kuaidi100.com",
    "mxapi.eastmoney.com",
    "mcp.futunn.com",
    "agent.qcc.com",
    "mcp.tianyancha.com",
    "ai-echo.aqara.cn",
    "agent.aqara.com",
    "hellohitchapi.hellobike.com",
    "wendao-skill-prod.ctrip.com",
    "openapi.zhihu.com",
    # Group 2 hosts
    "www.yuque.com",
    "cubox.pro",
    "cubox.cc",
    "neodb.social",
    "api.dingtalk.com",
    "openapi.wps.cn",
    # Group 4 official public host
    "www.xiaoyuzhoufm.com",
}

_QWEATHER_HOST_RE = re.compile(r"^[a-z0-9-]+\.(?:re\.)?qweatherapi\.com$")
_YUQUE_HOST_RE = re.compile(r"^[a-z0-9-]+\.yuque\.com$")

WEREAD_GATEWAY = "https://i.weread.qq.com/api/agent/gateway"
WEREAD_DEFAULT_VERSION = "1.0.7"
MCP_PROTOCOL_VERSION = "2025-06-18"
MCP_LABELS = {
    "tencent-docs": "腾讯文档",
    "amap-maps": "高德地图",
    "caiyun-weather": "彩云天气",
    "mcdonalds": "麦当劳",
    "variflight": "飞常准",
    "rollinggo-hotel": "酒旅 / RollingGo",
    "didi-ride": "滴滴出行",
    "luckin-coffee": "瑞幸咖啡",
    "kuaidi100": "快递100",
    "eastmoney": "东方财富妙想",
    "futu-cloud": "富途牛牛",
    "qichacha": "企查查",
    "tianyancha": "天眼查",
    "aqara-home": "绿米 Aqara",
    "hellobike-hitch": "哈啰顺风车",
    "home-assistant": "Home Assistant 全屋智能",
    "ezbookkeeping": "ezBookkeeping 个人记账",
    "health-phr": "健康档案 PHR",
    "finance-local": "本地合规行情",
}
RAIL_STATION_JS_URL = "https://kyfw.12306.cn/otn/resources/js/framework/station_name.js"
RAIL_INIT_URL = "https://kyfw.12306.cn/otn/leftTicket/init"
RAIL_QUERY_URL = "https://kyfw.12306.cn/otn/leftTicket/queryZ"
RAIL_HEADERS = {
    "User-Agent": (
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
        "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
    ),
    "Referer": RAIL_INIT_URL,
    "Accept": "application/json, text/javascript, */*; q=0.01",
    "X-Requested-With": "XMLHttpRequest",
}
_RAIL_STATION_MEM_CACHE = None

WMO_ZH = {
    0: "晴朗", 1: "大部晴朗", 2: "局部多云", 3: "阴天",
    45: "有雾", 48: "冻雾",
    51: "毛毛雨", 53: "小雨", 55: "中度毛毛雨",
    56: "冻毛毛雨", 57: "较强冻毛毛雨",
    61: "小雨", 63: "中雨", 65: "大雨",
    66: "小冻雨", 67: "大冻雨",
    71: "小雪", 73: "中雪", 75: "大雪", 77: "米雪",
    80: "小阵雨", 81: "中阵雨", 82: "强阵雨",
    85: "小阵雪", 86: "大阵雪",
    95: "雷阵雨", 96: "雷阵雨伴冰雹", 99: "强雷阵雨伴冰雹",
}

GOOGLE_SCOPES = {
    "drive": "https://www.googleapis.com/auth/drive.metadata.readonly",
    "calendar": "https://www.googleapis.com/auth/calendar.readonly",
    "gmail": "https://www.googleapis.com/auth/gmail.readonly",
}


class Failure(Exception):
    pass


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        raise Failure("redirect")


def _validate_uri(uri):
    p = url.urlsplit(uri)
    host_allowed = (
        p.netloc in HOSTS
        or bool(_QWEATHER_HOST_RE.fullmatch(p.netloc))
        or bool(_YUQUE_HOST_RE.fullmatch(p.netloc))
    )
    if p.scheme != "https" or not host_allowed or p.fragment:
        raise Failure("destination")
    return p


_LINK_LOCAL_V4 = ipaddress.ip_network("169.254.0.0/16")
_LINK_LOCAL_V6 = ipaddress.ip_network("fe80::/10")
_RFC1918_V4 = (
    ipaddress.ip_network("10.0.0.0/8"),
    ipaddress.ip_network("172.16.0.0/12"),
    ipaddress.ip_network("192.168.0.0/16"),
)
_LOOPBACK_V4 = ipaddress.ip_network("127.0.0.0/8")
_METADATA_HOSTNAMES = {"metadata.google.internal", "metadata", "metadata.goog"}
_OBFUSCATED_IP_RE = re.compile(r"^(?:0x[0-9a-f]+|\d+)(?:\.(?:0x[0-9a-f]+|\d+))*$", re.IGNORECASE)
_VALID_HOSTNAME_RE = re.compile(
    r"^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)*$"
)


def _validate_local_or_lan_uri(uri, *, allow_public_https=False):
    if not isinstance(uri, str) or not uri.strip() or any(ord(ch) <= 32 for ch in uri):
        raise Failure("destination")
    p = url.urlsplit(uri)
    if p.scheme not in ("http", "https") or p.fragment or not p.hostname:
        raise Failure("destination")
    if p.username is not None or p.password is not None:
        raise Failure("destination")
    try:
        port = p.port
    except ValueError:
        raise Failure("destination") from None
    if port is not None and not (1 <= port <= 65535):
        raise Failure("destination")

    raw_host = p.hostname.lower().rstrip(".")
    if not raw_host or "%" in raw_host:
        raise Failure("destination")
    if raw_host in _METADATA_HOSTNAMES or raw_host.endswith(".internal"):
        raise Failure("destination")

    ip_obj = None
    try:
        ip_obj = ipaddress.ip_address(raw_host)
    except ValueError:
        ip_obj = None

    if ip_obj is not None:
        if isinstance(ip_obj, ipaddress.IPv6Address) and ip_obj.ipv4_mapped is not None:
            ip_obj = ip_obj.ipv4_mapped
        if ip_obj.is_link_local or ip_obj.is_unspecified or ip_obj.is_multicast:
            raise Failure("destination")
        if isinstance(ip_obj, ipaddress.IPv4Address):
            if ip_obj in _LINK_LOCAL_V4 or str(ip_obj) == "100.100.100.200":
                raise Failure("destination")
            is_local_lan = (ip_obj in _LOOPBACK_V4) or any(ip_obj in net for net in _RFC1918_V4)
        else:
            if ip_obj in _LINK_LOCAL_V6:
                raise Failure("destination")
            is_local_lan = ip_obj.is_loopback
        if p.scheme == "http":
            if not is_local_lan:
                raise Failure("destination")
            return p
        if is_local_lan:
            return p
        if allow_public_https and ip_obj.is_global:
            return p
        raise Failure("destination")

    if _OBFUSCATED_IP_RE.fullmatch(raw_host):
        raise Failure("destination")
    if not _VALID_HOSTNAME_RE.fullmatch(raw_host):
        raise Failure("destination")

    is_local_name = raw_host == "localhost" or raw_host.endswith(".local")
    if p.scheme == "http":
        if not is_local_name:
            raise Failure("destination")
        return p
    if is_local_name:
        return p
    if allow_public_https and "." in raw_host:
        return p
    raise Failure("destination")


def _maybe_gunzip(raw, resp_headers=None):
    if not raw:
        return raw
    is_gz = (raw[:2] == b"\x1f\x8b") or ("gzip" in _header(resp_headers, "Content-Encoding").lower())
    if not is_gz:
        return raw
    try:
        with gzip.GzipFile(fileobj=io.BytesIO(raw)) as gz:
            out = gz.read(8388609)
    except OSError:
        raise Failure("format") from None
    if len(out) > 8388608:
        raise Failure("size")
    return out


def fetch_local_raw(uri, headers, body=None, method=None, *, allow_public_https=False):
    _validate_local_or_lan_uri(uri, allow_public_https=allow_public_https)
    ca = Path(__file__).resolve().parents[1] / "Connector/dependencies/certifi/cacert.pem"
    ctx = ssl.create_default_context(cafile=str(ca) if ca.exists() else None)
    opener = urllib.request.build_opener(
        NoRedirect(),
        urllib.request.HTTPHandler(),
        urllib.request.HTTPSHandler(context=ctx),
    )
    req = urllib.request.Request(uri, data=body, headers=headers or {}, method=method)
    for attempt in range(3):
        try:
            with opener.open(req, timeout=20) as response:
                raw = response.read(8388609)
                if len(raw) > 8388608:
                    raise Failure("size")
                return response.status, _pack_headers(response.headers), raw
        except urllib.error.HTTPError as e:
            if e.code >= 500 and attempt < 2:
                time.sleep(1 + attempt)
                continue
            raw = e.read(8388609) if hasattr(e, "read") else b""
            if len(raw) > 8388608:
                raise Failure("size")
            return e.code, _pack_headers(getattr(e, "headers", None)), raw
        except (TimeoutError, urllib.error.URLError):
            if attempt == 2:
                raise Failure("network") from None


def _pack_headers(msg):
    out = {}
    if not msg:
        return out
    items = msg.items() if hasattr(msg, "items") else []
    for k, v in items:
        existing = next((ek for ek in out if ek.lower() == k.lower()), None)
        if existing is not None:
            sep = "\n" if k.lower() == "set-cookie" else ", "
            out[existing] = out[existing] + sep + v
        else:
            out[k] = v
    return out


def _header(headers, name, default=""):
    if not headers:
        return default
    target = name.lower()
    for k, v in headers.items():
        if k.lower() == target:
            return v
    return default


def _extract_cookie_header(headers):
    raw_cookies = _header(headers, "Set-Cookie", "")
    if not raw_cookies:
        return ""
    pairs = {}
    for line in str(raw_cookies).splitlines():
        segment = line.split(";", 1)[0].strip()
        if "=" in segment:
            k, v = segment.split("=", 1)
            k = k.strip()
            if k:
                pairs[k] = v.strip()
    return "; ".join(f"{k}={v}" for k, v in pairs.items())


def fetch_raw(uri, headers, body=None, method=None):
    _validate_uri(uri)
    ca = Path(__file__).resolve().parents[1] / "Connector/dependencies/certifi/cacert.pem"
    ctx = ssl.create_default_context(cafile=str(ca) if ca.exists() else None)
    opener = urllib.request.build_opener(NoRedirect(), urllib.request.HTTPSHandler(context=ctx))
    req = urllib.request.Request(uri, data=body, headers=headers or {}, method=method)
    for attempt in range(3):
        try:
            with opener.open(req, timeout=20) as response:
                raw = response.read(8388609)
                if len(raw) > 8388608:
                    raise Failure("size")
                return response.status, _pack_headers(response.headers), raw
        except urllib.error.HTTPError as e:
            if e.code >= 500 and attempt < 2:
                time.sleep(1 + attempt)
                continue
            raw = e.read(8388609) if hasattr(e, "read") else b""
            if len(raw) > 8388608:
                raise Failure("size")
            return e.code, _pack_headers(getattr(e, "headers", None)), raw
        except (TimeoutError, urllib.error.URLError):
            if attempt == 2:
                raise Failure("network") from None


def fetch(uri, headers, body=None):
    p = _validate_uri(uri)
    status, _, raw = fetch_raw(uri, headers, body=body)
    if status >= 400:
        if status in (401, 403) or (body and "token" in p.path):
            raise Failure("auth")
        if status == 429:
            raise Failure("rate")
        raise Failure("api")
    return json.loads(raw)


def _as_raw_transport(transport=fetch, transport_raw=None):
    if transport_raw is not None:
        return transport_raw
    if transport is fetch:
        return fetch_raw

    def adapter(uri, headers, body=None, method=None):
        res = transport(uri, headers, body)
        if isinstance(res, tuple) and len(res) == 3:
            return res
        if isinstance(res, (bytes, bytearray)):
            return 200, {"Content-Type": "application/octet-stream"}, bytes(res)
        if isinstance(res, str):
            return 200, {"Content-Type": "text/plain; charset=utf-8"}, res.encode("utf-8")
        return 200, {"Content-Type": "application/json"}, json.dumps(res, ensure_ascii=False).encode("utf-8")

    return adapter


def millis(value):
    if value is None or isinstance(value, bool):
        raise Failure("format")
    s = str(value).strip()
    if not s:
        raise Failure("format")
    if re.fullmatch(r"\d{9,13}(\.\d+)?", s):
        num = float(s)
        if num <= 0 or num != num or num == float("inf"):
            raise Failure("format")
        return int(num * (1 if num >= 10**12 else 1000))
    norm = s.replace("Z", "+00:00")
    if re.fullmatch(r"\d{4}/\d{1,2}/\d{1,2}(?:[ T]\d{1,2}:\d{2}(?::\d{2})?)?", norm):
        parts = re.split(r"[ T]", norm, maxsplit=1)
        y, mo, d = parts[0].split("/")
        norm = f"{int(y):04d}-{int(mo):02d}-{int(d):02d}" + (" " + parts[1] if len(parts) > 1 else "")
    try:
        dt = datetime.fromisoformat(norm)
    except ValueError:
        raise Failure("format") from None
    return int(dt.timestamp() * 1000)


def _safe_stamp(value, fallback):
    if value is None or isinstance(value, bool):
        return fallback
    s = str(value).strip()
    if not s or s == "0":
        return fallback
    try:
        millis(s)
        return s
    except Failure:
        return fallback


def _normalize_iso8601(value):
    if value is None or isinstance(value, bool):
        return ""
    s = str(value).strip()
    if not s:
        return ""
    norm = s.replace("Z", "+00:00")
    norm = re.sub(r"([+-]\d{2})(\d{2})$", r"\1:\2", norm)
    try:
        dt = datetime.fromisoformat(norm)
    except ValueError:
        return ""
    return dt.isoformat(timespec="seconds")


def entry(key, stamp, title, body, mine=None):
    if not key or not stamp or not isinstance(title,str) or not isinstance(body,str):
        raise Failure("format")
    return (str(key), millis(stamp), mine, title[:500], body[:12000])


class Plain(HTMLParser):
    def __init__(self):
        super().__init__()
        self.parts=[]
    def handle_data(self,data):
        self.parts.append(data)
    def handle_starttag(self,tag,attrs):
        if tag in ("br","p","div"): self.parts.append("\n")


def _normalize_weread_token(raw_token):
    token = (raw_token or "").strip()
    if token.lower().startswith("bearer "):
        token = token[7:].strip()
    updated = None
    if not token:
        raise Failure("auth")
    if not token.startswith("wrk-"):
        if len(token) >= 16:
            token = "wrk-" + token
            updated = token
        else:
            raise Failure("auth")
    if not re.fullmatch(r"[!-~]{6,16384}", token):
        raise Failure("auth")
    return token, updated


def renew(kind, key, transport):
    if kind == "weread" and not key.startswith("{"):
        return _normalize_weread_token(key)
    if not key.startswith("{"):
        return key, None
    if kind not in ("google-workspace", "ms-teams", "dida365"):
        raise Failure("auth")
    data = json.loads(key)
    form = {k: data[k] for k in ("client_id", "client_secret", "refresh_token") if data.get(k)}
    if not form.get("client_id") or not form.get("refresh_token"):
        raise Failure("auth")
    form["grant_type"] = "refresh_token"
    headers = {"Content-Type": "application/x-www-form-urlencoded"}
    if kind == "google-workspace":
        target = "https://oauth2.googleapis.com/token"
    elif kind == "dida365":
        raw_host = str(data.get("host") or "").strip().lower()
        raw_scope = str(data.get("scope") or "").strip().lower()
        host = "ticktick.com" if raw_host == "ticktick.com" or "ticktick" in raw_scope else "dida365.com"
        target = f"https://{host}/oauth/token"
        if form.get("client_secret"):
            basic = base64.b64encode(f"{form['client_id']}:{form['client_secret']}".encode("utf-8")).decode("ascii")
            headers["Authorization"] = "Basic " + basic
    else:
        tenant = str(data.get("tenant") or "organizations").strip()
        if not re.fullmatch(r"[A-Za-z0-9.-]{1,128}", tenant):
            raise Failure("auth")
        target = f"https://login.microsoftonline.com/{tenant}/oauth2/v2.0/token"
    token = transport(target, headers, url.urlencode(form).encode())
    if not isinstance(token, dict) or not token.get("access_token"):
        raise Failure("auth")
    if token.get("refresh_token"):
        data["refresh_token"] = token["refresh_token"]
    return token["access_token"], json.dumps(data)


def oauth_login(kind, payload, transport=fetch, open_browser=None):
    if kind not in ("google-workspace", "ms-teams", "dida365"):
        raise Failure("source")
    client_id = str(payload.get("client_id") or "").strip()
    client_secret = str(payload.get("client_secret") or "").strip()
    client_json = str(payload.get("client_json") or "").strip()
    scope = str(payload.get("scope") or "").strip()
    tenant = str(payload.get("tenant") or "organizations").strip()
    dida_host = "dida365.com"

    if kind == "google-workspace":
        if client_json:
            path = Path(client_json)
            if path.is_symlink() or not path.is_file() or path.stat().st_size > 65536:
                raise Failure("auth")
            cfg = json.loads(path.read_text("utf-8")).get("installed") or {}
            client_id = str(cfg.get("client_id") or "").strip()
            client_secret = str(cfg.get("client_secret") or "").strip()
        if not client_id:
            raise Failure("auth")
        oauth_scope = GOOGLE_SCOPES.get(scope or "drive")
        if not oauth_scope:
            raise Failure("scope")
        auth_endpoint = "https://accounts.google.com/o/oauth2/v2/auth"
        token_endpoint = "https://oauth2.googleapis.com/token"
        host_label = "127.0.0.1"
    elif kind == "dida365":
        if not client_id:
            raise Failure("auth")
        dida_host = "ticktick.com" if "ticktick" in scope.lower() else "dida365.com"
        oauth_scope = "tasks:read tasks:write"
        auth_endpoint = f"https://{dida_host}/oauth/authorize"
        token_endpoint = f"https://{dida_host}/oauth/token"
        host_label = "127.0.0.1"
    else:
        if not client_id:
            raise Failure("auth")
        if not re.fullmatch(r"[A-Za-z0-9.-]{1,128}", tenant):
            raise Failure("auth")
        if payload.get("channel_mode") == "channel" or "groupId=" in scope or "/" in scope:
            oauth_scope = "offline_access ChannelMessage.Read.All"
        elif payload.get("channel_mode") == "chat":
            oauth_scope = "offline_access Chat.Read"
        else:
            oauth_scope = "offline_access Chat.Read ChannelMessage.Read.All"
        auth_endpoint = f"https://login.microsoftonline.com/{tenant}/oauth2/v2.0/authorize"
        token_endpoint = f"https://login.microsoftonline.com/{tenant}/oauth2/v2.0/token"
        host_label = "localhost"

    state = secrets.token_urlsafe(32)
    verifier = secrets.token_urlsafe(56)
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).decode().rstrip("=")
    start_path = "/start/" + secrets.token_urlsafe(20)
    holder = {}

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def setup(self):
            self.request.settimeout(8)
            super().setup()

        def do_GET(self):
            u = url.urlsplit(self.path)
            if u.path == start_path:
                self.send_response(302)
                self.send_header("Location", holder["auth_url"])
                self.send_header("Cache-Control", "no-store")
                self.send_header("Referrer-Policy", "no-referrer")
                self.end_headers()
                return
            if u.path != "/callback":
                return self.send_error(404)
            q = url.parse_qs(u.query)
            if not secrets.compare_digest(q.get("state", [""])[0].encode(), state.encode()):
                return self.send_error(403)
            self.server.code = "" if q.get("error") else q.get("code", [""])[0]
            self.send_response(200)
            self.send_header("Content-Type", "text/html;charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Referrer-Policy", "no-referrer")
            self.end_headers()
            zh = self.headers.get("Accept-Language", "").lower().startswith("zh")
            title = "奇异点 · OAuth" if zh else "Oddot · OAuth"
            message = (
                "奇异点已收到授权响应，请返回应用完成连接。"
                if zh
                else "Oddot received the authorization response. Return to the app to finish connecting."
            )
            self.wfile.write(
                f'<title>{title}</title><script>history.replaceState(null,"","/done")</script>{message}'.encode()
            )

    with HTTPServer(("127.0.0.1", 0), Handler) as server:
        port = server.server_port
        redirect_uri = f"http://{host_label}:{port}/callback"
        params = {
            "client_id": client_id,
            "response_type": "code",
            "redirect_uri": redirect_uri,
            "scope": oauth_scope,
            "state": state,
            "code_challenge": challenge,
            "code_challenge_method": "S256",
        }
        if kind == "google-workspace":
            params["access_type"] = "offline"
            params["prompt"] = "consent"
        holder["auth_url"] = auth_endpoint + "?" + url.urlencode(params)
        start_url = f"http://{host_label}:{port}{start_path}"
        opener = open_browser or (lambda u: webbrowser.open(u, new=2))
        if not opener(start_url):
            raise Failure("network")
        server.timeout = 2
        deadline = time.monotonic() + 270
        while not hasattr(server, "code"):
            if time.monotonic() > deadline:
                raise Failure("auth")
            server.handle_request()
        code = server.code
    if not code:
        raise Failure("auth")
    form = {
        "grant_type": "authorization_code",
        "client_id": client_id,
        "code": code,
        "redirect_uri": redirect_uri,
        "code_verifier": verifier,
    }
    if kind == "dida365":
        form["scope"] = oauth_scope
    if client_secret:
        form["client_secret"] = client_secret
    token_headers = {"Content-Type": "application/x-www-form-urlencoded"}
    if kind == "dida365" and client_secret:
        basic = base64.b64encode(f"{client_id}:{client_secret}".encode("utf-8")).decode("ascii")
        token_headers["Authorization"] = "Basic " + basic
    token = transport(
        token_endpoint,
        token_headers,
        url.urlencode(form).encode(),
    )
    if not isinstance(token, dict) or not (token.get("refresh_token") or token.get("access_token")):
        raise Failure("auth")
    if token.get("refresh_token"):
        saved = {"client_id": client_id, "refresh_token": token["refresh_token"]}
        if client_secret:
            saved["client_secret"] = client_secret
        if kind == "ms-teams" and tenant != "organizations":
            saved["tenant"] = tenant
        if kind == "dida365" and dida_host != "dida365.com":
            saved["host"] = dida_host
        return {"secret": json.dumps(saved)}
    return {"secret": token["access_token"]}


def weather_city(city, transport=fetch):
    name = (city or "").strip()
    if not (1 <= len(name) <= 100) or any(ord(ch) < 32 for ch in name):
        raise Failure("scope")
    geo = None
    for lang in ("zh", "en"):
        res = transport(
            "https://geocoding-api.open-meteo.com/v1/search?"
            + url.urlencode({"name": name, "count": 1, "language": lang, "format": "json"}),
            {"Accept": "application/json"},
        )
        items = res.get("results") if isinstance(res, dict) else None
        if isinstance(items, list) and items:
            geo = items[0]
            break
    if not geo:
        raise Failure("scope")
    lat = float(geo["latitude"])
    lon = float(geo["longitude"])
    place = str(geo.get("name") or name)
    admin = str(geo.get("admin1") or "")
    country = str(geo.get("country") or "")
    label = " · ".join(p for p in [place, admin if admin and admin != place else "", country] if p)
    data = transport(
        "https://api.open-meteo.com/v1/forecast?"
        + url.urlencode(
            {
                "latitude": f"{lat:.4f}",
                "longitude": f"{lon:.4f}",
                "current": "temperature_2m,apparent_temperature,relative_humidity_2m,weather_code,wind_speed_10m",
                "daily": "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max",
                "timezone": "auto",
                "forecast_days": 3,
            }
        ),
        {"Accept": "application/json"},
    )
    if not isinstance(data, dict) or not isinstance(data.get("current"), dict):
        raise Failure("format")
    cur = data["current"]
    code = int(cur.get("weather_code", -1))
    cond = WMO_ZH.get(code, f"天气代码 {code}")
    lines = [
        f"地点：{label}",
        f"当前：{cond}，{cur.get('temperature_2m', '?')}°C（体感 {cur.get('apparent_temperature', '?')}°C）",
        f"湿度：{cur.get('relative_humidity_2m', '?')}% · 风速：{cur.get('wind_speed_10m', '?')} km/h",
    ]
    daily = data.get("daily") or {}
    dates = daily.get("time") or []
    tmax = daily.get("temperature_2m_max") or []
    tmin = daily.get("temperature_2m_min") or []
    dcode = daily.get("weather_code") or []
    pop = daily.get("precipitation_probability_max") or []
    for i, day in enumerate(dates[:3]):
        dc = int(dcode[i]) if i < len(dcode) else -1
        dcond = WMO_ZH.get(dc, "—")
        lo = tmin[i] if i < len(tmin) else "?"
        hi = tmax[i] if i < len(tmax) else "?"
        rain = f" · 降水 {pop[i]}%" if i < len(pop) and pop[i] is not None else ""
        lines.append(f"{day}：{dcond} {lo}°C ~ {hi}°C{rain}")
    now_iso = datetime.now(timezone.utc).isoformat(timespec="seconds")
    return [entry("forecast", now_iso, f"天气 · {place}", "\n".join(lines))]


def _weread_version(scope):
    m = re.search(r"(?:^|[\s,;&])version=([A-Za-z0-9._-]{1,32})(?:$|[\s,;&])", scope or "")
    return m.group(1) if m else WEREAD_DEFAULT_VERSION


def _weread_call(token, api_name, params=None, *, skill_version=WEREAD_DEFAULT_VERSION, raw_transport=fetch_raw):
    _validate_uri(WEREAD_GATEWAY)
    payload = {"api_name": api_name, "skill_version": skill_version}
    if params:
        payload.update(params)
    body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
    headers = {
        "Authorization": "Bearer " + token,
        "Content-Type": "application/json",
        "Accept": "application/json",
    }
    status, _, raw = raw_transport(WEREAD_GATEWAY, headers, body)
    if status == 499:
        raise Failure("weread_upgrade")
    if status in (401, 403):
        raise Failure("auth")
    if status == 429:
        raise Failure("rate")
    if status >= 400:
        raise Failure("api")
    try:
        data = json.loads(raw)
    except ValueError:
        raise Failure("format") from None
    if not isinstance(data, dict):
        raise Failure("format")
    errcode = data.get("errcode")
    if errcode is None:
        errcode = data.get("errCode")
    if errcode is not None and errcode not in (0, "0"):
        s = str(errcode)
        if s == "499":
            raise Failure("weread_upgrade")
        if s in ("-2012", "-2010", "401", "403"):
            raise Failure("auth")
        if s == "429":
            raise Failure("rate")
        raise Failure("api")
    return data


def _collect_weread(token, scope, raw_transport=fetch_raw):
    version = _weread_version(scope)
    now_iso = datetime.now(timezone.utc).isoformat(timespec="seconds")
    records = {}
    book_titles = {}

    def add(row):
        if row[0] in records or len(records) < 1000:
            records[row[0]] = row

    shelf = _weread_call(token, "/shelf/sync", skill_version=version, raw_transport=raw_transport)
    shelf_data = shelf.get("data") if isinstance(shelf.get("data"), dict) else shelf
    books = shelf_data.get("books") if isinstance(shelf_data.get("books"), list) else []
    progress_list = shelf_data.get("bookProgress") if isinstance(shelf_data.get("bookProgress"), list) else []
    progress_map = {
        str(p.get("bookId")): p
        for p in progress_list
        if isinstance(p, dict) and p.get("bookId") is not None
    }
    for b in books[:200]:
        if not isinstance(b, dict):
            continue
        bid = str(b.get("bookId") or b.get("id") or "").strip()
        title = str(b.get("title") or "").strip()
        if not bid or not title:
            continue
        book_titles[bid] = title
        author = str(b.get("author") or "").strip()
        category = str(b.get("category") or "").strip()
        prog = progress_map.get(bid) or {}
        pct = prog.get("progress") if prog.get("progress") is not None else b.get("progress")
        read_sec = prog.get("readingTime") or b.get("readingTime") or 0
        stamp = _safe_stamp(
            prog.get("updateTime") or b.get("readUpdateTime") or b.get("updateTime") or b.get("publishTime"),
            now_iso,
        )
        lines = []
        if author:
            lines.append(f"作者：{author}")
        if category:
            lines.append(f"分类：{category}")
        if pct is not None:
            lines.append(f"阅读进度：{pct}%")
        if isinstance(read_sec, (int, float)) and read_sec > 0:
            lines.append(f"阅读时长：{int(read_sec // 60)} 分钟")
        if b.get("finishReading"):
            lines.append("状态：已读完")
        intro = str(b.get("intro") or "").strip()
        if intro:
            lines.append(intro[:600])
        add(entry(f"weread:book:{bid}", stamp, f"书架 · {title}", "\n".join(lines) or title))

    nb_resp = _weread_call(token, "/user/notebooks", skill_version=version, raw_transport=raw_transport)
    nb_data = nb_resp.get("data") if isinstance(nb_resp.get("data"), dict) else nb_resp
    notebooks = nb_data.get("books") if isinstance(nb_data.get("books"), list) else []

    def _nb_sort_key(item):
        if not isinstance(item, dict):
            return 0
        for k in ("sort", "updateTime", "noteUpdateTime"):
            val = item.get(k)
            if isinstance(val, (int, float)):
                return val
            if isinstance(val, str) and val.isdigit():
                return int(val)
        return 0

    notebooks_sorted = sorted([n for n in notebooks if isinstance(n, dict)], key=_nb_sort_key, reverse=True)
    for nb in notebooks_sorted[:30]:
        book_obj = nb.get("book") if isinstance(nb.get("book"), dict) else {}
        bid = str(nb.get("bookId") or book_obj.get("bookId") or "").strip()
        if not bid:
            continue
        btitle = str(book_obj.get("title") or nb.get("title") or book_titles.get(bid) or bid).strip()
        book_titles[bid] = btitle
        bm_resp = _weread_call(
            token,
            "/book/bookmarklist",
            {"bookId": bid},
            skill_version=version,
            raw_transport=raw_transport,
        )
        bm_data = bm_resp.get("data") if isinstance(bm_resp.get("data"), dict) else bm_resp
        chapters = {
            str(c.get("chapterUid")): str(c.get("title") or "").strip()
            for c in (bm_data.get("chapters") or [])
            if isinstance(c, dict) and c.get("chapterUid") is not None
        }
        updated_marks = bm_data.get("updated") or bm_data.get("bookmarks") or []
        lines = []
        latest_ts = None
        for mk in updated_marks:
            if not isinstance(mk, dict):
                continue
            text = str(mk.get("markText") or mk.get("content") or "").strip()
            if not text:
                continue
            ch_name = str(mk.get("chapterName") or chapters.get(str(mk.get("chapterUid") or "")) or "").strip()
            prefix = f"[{ch_name}] " if ch_name else ""
            lines.append(f"- {prefix}{text}")
            ct = mk.get("createTime") or mk.get("updateTime")
            if ct is not None:
                try:
                    ms = millis(ct)
                    if latest_ts is None or ms > latest_ts:
                        latest_ts = ms
                except Failure:
                    pass
        note_count = nb.get("noteCount") or len(lines)
        review_count = nb.get("reviewCount") or 0
        header_line = f"书名：{btitle}（划线 {note_count} 条，想法 {review_count} 条）"
        body = header_line + ("\n" + "\n".join(lines) if lines else "")
        stamp = str(latest_ts) if latest_ts else _safe_stamp(nb.get("sort") or nb.get("updateTime"), now_iso)
        add(entry(f"weread:highlights:{bid}", stamp, f"划线 · {btitle}", body, mine=1))

    rev_resp = _weread_call(
        token,
        "/review/list/mine",
        {"count": 200, "synckey": 0},
        skill_version=version,
        raw_transport=raw_transport,
    )
    rev_data = rev_resp.get("data") if isinstance(rev_resp.get("data"), dict) else rev_resp
    reviews = rev_data.get("reviews") if isinstance(rev_data.get("reviews"), list) else []
    for idx, item in enumerate(reviews):
        if not isinstance(item, dict):
            continue
        rev = item.get("review") if isinstance(item.get("review"), dict) else item
        rid = str(item.get("reviewId") or rev.get("reviewId") or "").strip()
        bid = str(rev.get("bookId") or item.get("bookId") or "").strip()
        book_info = rev.get("book") if isinstance(rev.get("book"), dict) else {}
        btitle = str(book_info.get("title") or book_titles.get(bid) or bid or "微信读书").strip()
        thought = str(rev.get("content") or "").strip()
        quote = str(rev.get("abstract") or rev.get("markText") or "").strip()
        if not thought and not quote:
            continue
        chapter = str(rev.get("chapterTitle") or rev.get("chapterName") or "").strip()
        parts = []
        if chapter:
            parts.append(f"章节：{chapter}")
        if thought:
            parts.append(f"想法：{thought}")
        if quote:
            parts.append(f"原文摘录：{quote}")
        stamp = _safe_stamp(rev.get("createTime") or item.get("createTime"), now_iso)
        key = rid or hashlib.sha256(f"{bid}:{idx}:{thought}:{quote}".encode("utf-8")).hexdigest()[:16]
        add(entry(f"weread:review:{key}", stamp, f"想法 · {btitle}", "\n".join(parts), mine=1))

    return list(records.values())


def weread_import(token, title, content, fmt="md", scope="", *, transport_raw=None):
    norm_token, updated = _normalize_weread_token(token)
    title = str(title or "").strip()
    content = str(content or "")
    fmt = str(fmt or "md").strip().lower()
    if not title or not content or fmt not in ("md", "html"):
        raise Failure("format")
    if len(content.encode("utf-8")) > 4 * 1024 * 1024:
        raise Failure("size")
    version = _weread_version(scope)
    raw_fn = transport_raw or fetch_raw
    result = _weread_call(
        norm_token,
        "/file/import",
        {"title": title, "content": content, "format": fmt},
        skill_version=version,
        raw_transport=raw_fn,
    )
    out = {"ok": True, "result": result}
    if updated:
        out["updated"] = updated
    return out


def _collect_dida365(token, scope, transport=fetch):
    base = (
        "https://api.ticktick.com/open/v1"
        if "ticktick" in (scope or "").lower()
        else "https://api.dida365.com/open/v1"
    )
    headers = {"Authorization": "Bearer " + token, "Accept": "application/json"}
    now_iso = datetime.now(timezone.utc).isoformat(timespec="seconds")
    records = {}
    seen = set()

    def get_json(uri):
        _validate_uri(uri)
        if uri in seen:
            raise Failure("cursor")
        seen.add(uri)
        if len(seen) > 100:
            raise Failure("size")
        return transport(uri, headers)

    def add(row):
        if row[0] in records or len(records) < 1000:
            records[row[0]] = row

    prio_map = {0: "无", 1: "低", 3: "中", 5: "高"}

    def ingest_tasks(tasks, default_proj_id, default_proj_name, project_names):
        if not isinstance(tasks, list):
            return
        for task in tasks:
            if not isinstance(task, dict):
                continue
            tid = str(task.get("id") or "").strip()
            title = str(task.get("title") or "").strip()
            if not tid or not title:
                continue
            pid = str(task.get("projectId") or default_proj_id or "inbox").strip()
            pname = project_names.get(pid) or default_proj_name or ("收集箱" if pid.startswith("inbox") else pid)
            status_val = task.get("status", 0)
            status_text = "已完成" if status_val == 2 else "待办"
            prio = prio_map.get(task.get("priority", 0), str(task.get("priority", 0)))
            tags = [str(t).strip() for t in (task.get("tags") or []) if str(t).strip()]
            due_iso = _normalize_iso8601(task.get("dueDate"))
            mod_iso = _normalize_iso8601(task.get("modifiedTime"))
            start_iso = _normalize_iso8601(task.get("startDate"))
            created_iso = _normalize_iso8601(task.get("createdTime"))
            stamp = mod_iso or due_iso or start_iso or created_iso or now_iso
            lines = [f"清单：{pname} · 状态：{status_text} · 优先级：{prio}"]
            if due_iso:
                lines.append(f"截止：{due_iso}")
            if mod_iso:
                lines.append(f"更新：{mod_iso}")
            if tags:
                lines.append("标签：" + " ".join(f"#{t}" for t in tags))
            content = str(task.get("content") or task.get("desc") or "").strip()
            if content:
                lines.append(content)
            items = task.get("items") or []
            sub_lines = []
            for sub in items:
                if not isinstance(sub, dict):
                    continue
                stitle = str(sub.get("title") or "").strip()
                if not stitle:
                    continue
                mark = "✓" if sub.get("status") in (1, 2, True) else "○"
                sub_lines.append(f"- {mark} {stitle}")
            if sub_lines:
                lines.append("子任务：\n" + "\n".join(sub_lines))
            add(entry(f"dida365:{tid}", stamp, f"{pname} · {title}", "\n".join(lines), mine=1))

    projects_raw = get_json(base + "/project")
    if isinstance(projects_raw, dict) and isinstance(projects_raw.get("projects"), list):
        projects = projects_raw["projects"]
    elif isinstance(projects_raw, list):
        projects = projects_raw
    else:
        raise Failure("format")

    project_names = {"inbox": "收集箱"}
    active_projects = []
    for p in projects:
        if not isinstance(p, dict):
            continue
        pid = str(p.get("id") or "").strip()
        if not pid:
            continue
        project_names[pid] = str(p.get("name") or pid).strip()
        if not p.get("closed"):
            active_projects.append(p)

    # Explicitly fetch Inbox, tolerating 404 or empty responses without aborting sync.
    try:
        inbox_data = get_json(base + "/project/inbox/data")
        if isinstance(inbox_data, dict):
            inbox_proj = inbox_data.get("project") if isinstance(inbox_data.get("project"), dict) else {}
            inbox_id = str(inbox_proj.get("id") or "inbox")
            project_names.setdefault(inbox_id, "收集箱")
            ingest_tasks(inbox_data.get("tasks") or [], inbox_id, "收集箱", project_names)
    except Failure as err:
        if str(err) not in ("api", "format", "empty"):
            raise

    for p in active_projects[:30]:
        pid = str(p.get("id") or "").strip()
        pname = project_names.get(pid, pid)
        data = get_json(base + f"/project/{url.quote(pid, safe='')}/data")
        if isinstance(data, dict):
            ingest_tasks(data.get("tasks") or [], pid, pname, project_names)

    return list(records.values())


def _looks_like_jwt(token):
    return bool(re.fullmatch(r"[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}", token))


def _mcp_endpoint(kind, token, scope=""):
    raw = (token or "").strip()
    has_bearer = raw.lower().startswith("bearer ")
    bare = raw[7:].strip() if has_bearer else raw
    if not re.fullmatch(r"[!-~]{6,16384}", bare):
        raise Failure("auth")
    if kind == "tencent-docs":
        auth_val = ("Bearer " + bare) if has_bearer else bare
        return "https://docs.qq.com/openapi/mcp", {"Authorization": auth_val}
    if kind == "amap-maps":
        return "https://mcp.amap.com/mcp?" + url.urlencode({"key": bare}), {}
    if kind == "caiyun-weather":
        return "https://mcp-weather.caiyunapp.com/mcp", {"X-Caiyun-API-Key": bare}
    if kind == "mcdonalds":
        return "https://mcp.mcd.cn", {"Authorization": "Bearer " + bare}
    if kind == "variflight":
        if has_bearer:
            hdrs = {"Authorization": "Bearer " + bare}
        elif _looks_like_jwt(bare):
            hdrs = {"Authorization": "Bearer " + bare, "X-API-Key": bare}
        else:
            hdrs = {"X-API-Key": bare}
        return "https://ai.variflight.com/servers/aviation/mcp", hdrs
    if kind == "rollinggo-hotel":
        return "https://mcp.rollinggo.cn/mcp", {"Authorization": "Bearer " + bare}
    if kind == "didi-ride":
        return "https://mcp.didichuxing.com/mcp-servers?" + url.urlencode({"key": bare}), {}
    if kind == "luckin-coffee":
        return "https://gwmcp.lkcoffee.com/order/user/mcp", {"Authorization": "Bearer " + bare}
    if kind == "kuaidi100":
        return "https://api.kuaidi100.com/mcp/streamable?" + url.urlencode({"key": bare}), {}
    if kind == "eastmoney":
        return "https://mxapi.eastmoney.com/mxds/mcp", {"em_api_key": bare}
    if kind == "futu-cloud":
        return "https://mcp.futunn.com/mcp", {"Authorization": "Bearer " + bare}
    if kind == "qichacha":
        qcc_url = "https://agent.qcc.com/mcp"
        raw_scope = (scope or "").strip()
        if raw_scope:
            for tok in re.split(r"[\s,;]+", raw_scope):
                cand = tok.strip()
                if not cand:
                    continue
                if cand.startswith("https://agent.qcc.com/"):
                    parsed_qcc = url.urlparse(cand)
                    if (
                        parsed_qcc.scheme == "https"
                        and (parsed_qcc.hostname or "").lower() == "agent.qcc.com"
                        and parsed_qcc.port is None
                        and not parsed_qcc.username
                        and not parsed_qcc.password
                        and ".." not in parsed_qcc.path
                        and parsed_qcc.path.startswith("/")
                    ):
                        qcc_url = "https://agent.qcc.com" + parsed_qcc.path
                        if parsed_qcc.query:
                            qcc_url += "?" + parsed_qcc.query
                        break
                elif cand.startswith("/") and ".." not in cand and "@" not in cand and "\\" not in cand:
                    qcc_url = "https://agent.qcc.com" + cand
                    break
        return qcc_url, {"Authorization": "Bearer " + bare}
    if kind == "tianyancha":
        return "https://mcp.tianyancha.com/mcp", {"Authorization": "Bearer " + bare}
    if kind == "aqara-home":
        sc_low = (scope or "").strip().lower()
        if "global" in sc_low or "agent.aqara.com" in sc_low:
            return "https://agent.aqara.com/open/mcp", {"Authorization": "Bearer " + bare}
        return "https://ai-echo.aqara.cn/echo/mcp", {"Authorization": "Bearer " + bare}
    if kind == "hellobike-hitch":
        auth_val = ("Bearer " + bare) if has_bearer else bare
        return "https://hellohitchapi.hellobike.com/ai-openplatform/mcp", {"Authorization": auth_val}
    raise Failure("source")


def _parse_sse_jsonrpc(raw_bytes, req_id=None):
    text = raw_bytes.decode("utf-8", errors="replace")
    frames = []
    data_lines = []

    def flush():
        nonlocal data_lines
        if not data_lines:
            return
        chunk = "\n".join(data_lines).strip()
        data_lines = []
        if chunk and chunk != "[DONE]":
            try:
                obj = json.loads(chunk)
                if isinstance(obj, dict):
                    frames.append(obj)
            except ValueError:
                pass

    for line in text.splitlines():
        if line == "":
            flush()
            continue
        if line.startswith(":"):
            continue
        if line.startswith("data:"):
            val = line[5:]
            if val.startswith(" "):
                val = val[1:]
            data_lines.append(val)
    flush()

    if req_id is not None:
        for frame in frames:
            if frame.get("id") == req_id:
                return frame
    for frame in reversed(frames):
        if "result" in frame or "error" in frame:
            return frame
    raise Failure("format")


def _mcp_rpc(
    endpoint,
    headers,
    method,
    params=None,
    session_id=None,
    transport_raw=None,
    disable_sampling=False,
    request_id=1,
    allow_local=False,
):
    if allow_local:
        _validate_local_or_lan_uri(endpoint, allow_public_https=False)
        raw_fn = transport_raw or fetch_local_raw
    else:
        _validate_uri(endpoint)
        raw_fn = transport_raw or fetch_raw
    is_notification = method.startswith("notifications/")
    req_id = None if is_notification else request_id
    payload = {"jsonrpc": "2.0", "method": method}
    if req_id is not None:
        payload["id"] = req_id
    if params is not None:
        payload["params"] = params
    if disable_sampling and method == "initialize":
        p_dict = dict(payload.get("params") or {})
        caps = dict(p_dict.get("capabilities") or {})
        caps.pop("sampling", None)
        p_dict["capabilities"] = caps
        payload["params"] = p_dict

    req_headers = dict(headers or {})
    req_headers["Accept"] = "application/json, text/event-stream"
    req_headers["Content-Type"] = "application/json"
    req_headers["MCP-Protocol-Version"] = MCP_PROTOCOL_VERSION
    if session_id:
        req_headers["Mcp-Session-Id"] = session_id

    body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
    status, resp_headers, raw = raw_fn(endpoint, req_headers, body)
    new_session = _header(resp_headers, "Mcp-Session-Id") or session_id

    if status in (401, 403):
        raise Failure("auth")
    if status == 429:
        raise Failure("rate")
    if status >= 400:
        raise Failure("api")

    if is_notification and (status in (202, 204) or not raw or not raw.strip()):
        return None, new_session

    ctype = _header(resp_headers, "Content-Type").lower()
    if "text/event-stream" in ctype:
        frame = _parse_sse_jsonrpc(raw, req_id=req_id)
    else:
        if not raw or not raw.strip():
            if is_notification:
                return None, new_session
            raise Failure("format")
        try:
            frame = json.loads(raw)
        except ValueError:
            if b"data:" in raw:
                frame = _parse_sse_jsonrpc(raw, req_id=req_id)
            else:
                raise Failure("format") from None

    if not isinstance(frame, dict):
        raise Failure("format")
    if frame.get("status") == "0" and (
        str(frame.get("infocode") or "") in ("10001", "10002", "10003", "10004")
        or "INVALID_USER_KEY" in str(frame.get("info") or "").upper()
    ):
        raise Failure("auth")
    if "result" not in frame or isinstance(frame.get("result"), bool):
        top_code = str(frame.get("code") or "").strip()
        top_msg = str(frame.get("message") or frame.get("msg") or "")
        if (
            top_code in ("401", "403")
            or "鉴权失败" in top_msg
            or "令牌无效" in top_msg
            or "unauthorized" in top_msg.lower()
        ):
            raise Failure("auth")
    if frame.get("error"):
        err = frame["error"]
        code = err.get("code") if isinstance(err, dict) else None
        msg = str(err.get("message", "") if isinstance(err, dict) else err).lower()
        if (
            code in (-32001, -32002, 401, 403)
            or "unauth" in msg
            or "invalid token" in msg
            or "forbidden" in msg
            or "鉴权失败" in msg
            or "令牌无效" in msg
            or ("无效" in msg and any(k in msg for k in ("key", "token", "凭据", "鉴权")))
        ):
            raise Failure("auth")
        if code == 429 or "rate" in msg:
            raise Failure("rate")
        raise Failure("api")
    return frame.get("result"), new_session


_MCP_WRITE_VERBS_RE = re.compile(
    r"(?:^|[_-])("
    r"create|update|edit|write|delete|remove|drop|destroy|insert|append|replace|"
    r"set|put|post|send|submit|pay|book|buy|sell|claim|redeem|cancel|"
    r"grant|revoke|upload|import|place|control|unlock|upgrade|ota|"
    r"flash|reboot|restart|trigger|toggle|execute|exec|run|activate|"
    r"deactivate|apply|turn|switch|add|save|record|modify|transfer|dispatch|"
    r"call[_-]?service"
    r")(?:$|[_-])",
    re.IGNORECASE,
)
_MCP_WRITE_RE = re.compile(
    r"(?:^|[_-])("
    r"create|update|edit|write|delete|remove|drop|destroy|insert|append|replace|"
    r"set|put|post|send|submit|order|pay|book|buy|sell|claim|redeem|cancel|share|"
    r"grant|revoke|upload|import|trade|place|control|lock|unlock|upgrade|ota|"
    r"firmware|flash|reboot|restart|trigger|toggle|execute|exec|run|activate|"
    r"deactivate|apply|turn|switch|add|save|record|modify|transfer|dispatch|"
    r"call[_-]?service"
    r")(?:$|[_-])",
    re.IGNORECASE,
)
_MCP_READ_PREFIX_RE = re.compile(
    r"^(?:get|list|query|read|search|fetch|describe|show|find|check)[_-]",
    re.IGNORECASE,
)


def _mcp_tool_digest(name, description, input_schema):
    schema_json = json.dumps(
        input_schema if isinstance(input_schema, dict) else {},
        sort_keys=True,
        separators=(",", ":"),
        ensure_ascii=False,
    )
    material = f"{name}\n{description}\n{schema_json}".encode("utf-8")
    return schema_json, hashlib.sha256(material).hexdigest()


def _mcp_tool_risk(tool):
    annotations = tool.get("annotations") if isinstance(tool.get("annotations"), dict) else {}
    if annotations.get("destructiveHint") is True:
        return "write"
    if annotations.get("readOnlyHint") is True:
        return "read"
    name = str(tool.get("name") or "")
    norm_name = re.sub(r"([a-z0-9])([A-Z])", r"\1_\2", name)
    if _MCP_READ_PREFIX_RE.search(norm_name):
        if _MCP_WRITE_VERBS_RE.search(norm_name):
            return "write"
        return "read"
    if _MCP_WRITE_RE.search(norm_name):
        return "write"
    if re.search(r"(?:^|[_-])scene(?:$|[_-])", norm_name, re.IGNORECASE):
        return "write"
    return "read"


def _mcp_pick_tencent_docs_list_tool(tools):
    forbidden = ("delete", "create", "update", "edit", "write")
    candidates = []
    for t in tools:
        if not isinstance(t, dict):
            continue
        name = str(t.get("name") or "").strip()
        low = name.lower()
        if not name or any(bad in low for bad in forbidden):
            continue
        if "recent" in low:
            candidates.append((0, t))
        elif "list" in low:
            candidates.append((1, t))
        elif "search" in low:
            candidates.append((2, t))
    candidates.sort(key=lambda item: item[0])
    return candidates[0][1] if candidates else None


def _mcp_extract_docs(result, now_iso):
    rows = []
    if not isinstance(result, dict) or result.get("isError"):
        return rows
    content = result.get("content")
    texts = []
    if isinstance(content, list):
        for block in content:
            if isinstance(block, dict) and block.get("type") == "text" and isinstance(block.get("text"), str):
                texts.append(block["text"].strip())
    elif isinstance(result.get("docs"), list) or isinstance(result.get("files"), list):
        texts.append(json.dumps(result, ensure_ascii=False))
    joined = "\n".join(t for t in texts if t).strip()
    if not joined:
        return rows
    parsed = None
    try:
        parsed = json.loads(joined)
    except ValueError:
        parsed = None
    docs = None
    if isinstance(parsed, list):
        docs = parsed
    elif isinstance(parsed, dict):
        for key in ("docs", "files", "items", "list", "data", "results"):
            if isinstance(parsed.get(key), list):
                docs = parsed[key]
                break
    if docs:
        for idx, doc in enumerate(docs[:20]):
            if not isinstance(doc, dict):
                continue
            title = str(doc.get("title") or doc.get("name") or doc.get("docName") or doc.get("fileName") or "").strip()
            link = str(doc.get("url") or doc.get("webUrl") or doc.get("link") or "").strip()
            if link and not link.startswith("https://"):
                link = ""
            if not title and not link:
                continue
            doc_id = str(
                doc.get("id") or doc.get("docId") or doc.get("doc_id") or doc.get("fileId") or f"idx_{idx}"
            ).strip()
            stamp = _safe_stamp(
                doc.get("updatedAt") or doc.get("updateTime") or doc.get("modifyTime") or doc.get("lastModifiedTime"),
                now_iso,
            )
            doc_type = str(doc.get("type") or doc.get("fileType") or doc.get("mimeType") or "").strip()
            lines = []
            if doc_type:
                lines.append(f"类型：{doc_type}")
            if link:
                lines.append(f"链接：{link}")
            summary = str(doc.get("summary") or doc.get("snippet") or "").strip()
            if summary:
                lines.append(summary)
            rows.append(entry(f"tencent-docs:doc:{doc_id}", stamp, title or link, "\n".join(lines) or title))
    else:
        rows.append(entry("tencent-docs:recent", now_iso, "腾讯文档 · 近期文档", joined[:12000]))
    return rows


def _mcp_handshake_and_catalog(kind, token, scope, transport_raw=None):
    if kind not in ALL_REMOTE_MCP:
        raise Failure("source")
    endpoint, headers = _mcp_endpoint(kind, token, scope)
    raw_fn = transport_raw or fetch_raw

    init_params = {
        "protocolVersion": MCP_PROTOCOL_VERSION,
        "capabilities": {},
        "clientInfo": {"name": "Oddot", "version": "1.0.0"},
    }
    _, session_id = _mcp_rpc(
        endpoint,
        headers,
        "initialize",
        params=init_params,
        session_id=None,
        transport_raw=raw_fn,
        disable_sampling=True,
        request_id=1,
    )
    _, session_id = _mcp_rpc(
        endpoint,
        headers,
        "notifications/initialized",
        params={},
        session_id=session_id,
        transport_raw=raw_fn,
    )

    tools = []
    cursor = None
    for page_idx in range(5):
        params = {"cursor": cursor} if cursor else {}
        res, session_id = _mcp_rpc(
            endpoint,
            headers,
            "tools/list",
            params=params,
            session_id=session_id,
            transport_raw=raw_fn,
            request_id=2 + page_idx,
        )
        if not isinstance(res, dict):
            raise Failure("format")
        page_tools = res.get("tools")
        if not isinstance(page_tools, list):
            raise Failure("format")
        tools.extend(page_tools)
        cursor = res.get("nextCursor")
        if not cursor:
            break

    mcp_tools = []
    seen_names = set()
    for t in tools:
        if not isinstance(t, dict):
            continue
        name = str(t.get("name") or "").strip()
        if not name or name in seen_names:
            continue
        seen_names.add(name)
        desc = str(t.get("description") or "").strip()[:4000]
        schema = t.get("inputSchema") if isinstance(t.get("inputSchema"), dict) else {}
        schema_json, digest = _mcp_tool_digest(name, desc, schema)
        risk = _mcp_tool_risk(t)
        mcp_tools.append((name, desc, schema_json, digest, risk))

    now_iso = datetime.now(timezone.utc).isoformat(timespec="seconds")
    label = MCP_LABELS.get(kind, kind)
    host = url.urlsplit(endpoint).netloc
    summary_lines = [
        f"服务：{label} ({host})",
        f"协议：Streamable HTTP MCP ({MCP_PROTOCOL_VERSION})",
        f"已发现官方工具：{len(mcp_tools)} 个",
    ]
    for name, desc, _, digest, risk in mcp_tools[:60]:
        short_desc = desc.splitlines()[0][:120] if desc else ""
        summary_lines.append(f"- {name} [{risk}] {short_desc} (sha256:{digest[:12]})".strip())

    rows = [
        entry(
            f"{kind}:catalog",
            now_iso,
            f"{label} · 已连接（{len(mcp_tools)} 个官方工具）",
            "\n".join(summary_lines),
        )
    ]

    if kind == "tencent-docs":
        list_tool = _mcp_pick_tencent_docs_list_tool(tools)
        if list_tool:
            tname = str(list_tool["name"]).strip()
            schema = list_tool.get("inputSchema") if isinstance(list_tool.get("inputSchema"), dict) else {}
            props = schema.get("properties") if isinstance(schema.get("properties"), dict) else {}
            args = {}
            for limit_key in ("limit", "page_size", "pageSize", "size", "count"):
                if limit_key in props:
                    args[limit_key] = 20
                    break
            scope_clean = (scope or "").strip()
            for query_key in ("keyword", "query", "q"):
                if query_key in props and (scope_clean or query_key in (schema.get("required") or [])):
                    args[query_key] = scope_clean
                    break
            try:
                call_res, _ = _mcp_rpc(
                    endpoint,
                    headers,
                    "tools/call",
                    params={"name": tname, "arguments": args},
                    session_id=session_id,
                    transport_raw=raw_fn,
                    request_id=10,
                )
                rows.extend(_mcp_extract_docs(call_res, now_iso))
            except (Failure, ValueError, KeyError, TypeError):
                pass

    return rows, mcp_tools


def _mcp_local_handshake_and_catalog(kind, endpoint, headers, label, *, transport_raw=None):
    _validate_local_or_lan_uri(endpoint, allow_public_https=False)
    raw_fn = transport_raw or fetch_local_raw
    init_params = {
        "protocolVersion": MCP_PROTOCOL_VERSION,
        "capabilities": {},
        "clientInfo": {"name": "Oddot", "version": "1.0.0"},
    }
    _, session_id = _mcp_rpc(
        endpoint,
        headers,
        "initialize",
        params=init_params,
        session_id=None,
        transport_raw=raw_fn,
        disable_sampling=True,
        request_id=1,
        allow_local=True,
    )
    _, session_id = _mcp_rpc(
        endpoint,
        headers,
        "notifications/initialized",
        params={},
        session_id=session_id,
        transport_raw=raw_fn,
        allow_local=True,
    )
    tools = []
    cursor = None
    for page_idx in range(5):
        params = {"cursor": cursor} if cursor else {}
        res, session_id = _mcp_rpc(
            endpoint,
            headers,
            "tools/list",
            params=params,
            session_id=session_id,
            transport_raw=raw_fn,
            request_id=2 + page_idx,
            allow_local=True,
        )
        if not isinstance(res, dict):
            raise Failure("format")
        page_tools = res.get("tools")
        if not isinstance(page_tools, list):
            raise Failure("format")
        tools.extend(page_tools)
        cursor = res.get("nextCursor")
        if not cursor:
            break

    mcp_tools = []
    seen_names = set()
    for t in tools:
        if not isinstance(t, dict):
            continue
        name = str(t.get("name") or "").strip()
        if not name or name in seen_names:
            continue
        seen_names.add(name)
        desc = str(t.get("description") or "").strip()[:4000]
        schema = t.get("inputSchema") if isinstance(t.get("inputSchema"), dict) else {}
        schema_json, digest = _mcp_tool_digest(name, desc, schema)
        risk = _mcp_tool_risk(t)
        mcp_tools.append((name, desc, schema_json, digest, risk))

    now_iso = datetime.now(timezone.utc).isoformat(timespec="seconds")
    host = url.urlsplit(endpoint).netloc
    summary_lines = [
        f"服务：{label} ({host})",
        f"协议：本地/局域网 Streamable HTTP MCP ({MCP_PROTOCOL_VERSION})",
        f"已发现工具：{len(mcp_tools)} 个",
    ]
    for name, desc, _, digest, risk in mcp_tools[:60]:
        short_desc = desc.splitlines()[0][:120] if desc else ""
        summary_lines.append(f"- {name} [{risk}] {short_desc} (sha256:{digest[:12]})".strip())

    catalog_row = entry(
        f"{kind}:catalog",
        now_iso,
        f"{label} · 已连接（{len(mcp_tools)} 个工具）",
        "\n".join(summary_lines),
    )
    return catalog_row, mcp_tools


def mcp_call_tool(kind, token, tool_name, arguments=None, *, scope="", transport_raw=None):
    tool_name = str(tool_name or "").strip()
    if not tool_name:
        raise Failure("format")
    allow_local = False
    if kind in ALL_REMOTE_MCP:
        endpoint, headers = _mcp_endpoint(kind, token, scope)
        raw_fn = transport_raw or fetch_raw
    elif kind in LOCAL_MCP_BRIDGES:
        endpoint = _resolve_local_mcp_endpoint(kind, scope)
        headers = _optional_bearer_headers(token)
        raw_fn = transport_raw or fetch_local_raw
        allow_local = True
    else:
        raise Failure("source")
    init_params = {
        "protocolVersion": MCP_PROTOCOL_VERSION,
        "capabilities": {},
        "clientInfo": {"name": "Oddot", "version": "1.0.0"},
    }
    _, session_id = _mcp_rpc(
        endpoint,
        headers,
        "initialize",
        params=init_params,
        session_id=None,
        transport_raw=raw_fn,
        disable_sampling=True,
        request_id=1,
        allow_local=allow_local,
    )
    _, session_id = _mcp_rpc(
        endpoint,
        headers,
        "notifications/initialized",
        params={},
        session_id=session_id,
        transport_raw=raw_fn,
        allow_local=allow_local,
    )
    result, _ = _mcp_rpc(
        endpoint,
        headers,
        "tools/call",
        params={"name": tool_name, "arguments": arguments if isinstance(arguments, dict) else {}},
        session_id=session_id,
        transport_raw=raw_fn,
        request_id=2,
        allow_local=allow_local,
    )
    return {"ok": True, "result": result}


def collect(kind, token, scope, transport=fetch, *, transport_raw=None):
    if kind not in CLOUD: raise Failure("source")
    raw_fn = _as_raw_transport(transport, transport_raw)
    if kind in ALL_REMOTE_MCP:
        rows, _ = _mcp_handshake_and_catalog(kind, token, scope, transport_raw=raw_fn)
        return rows, None
    if kind == "ctrip-wendao":
        rows, _ = ctrip_wendao_sync(token, scope)
        return rows, None
    if kind == "qweather":
        rows, _ = qweather_sync(token, scope, transport_raw=raw_fn)
        return rows, None
    if kind == "zhihu-open":
        rows, _ = zhihu_open_sync(token, scope, transport_raw=raw_fn)
        return rows, None
    if kind == "yuque":
        rows = yuque_sync(token, scope, transport_raw=raw_fn)
        return rows, None
    if kind == "cubox":
        rows, _ = cubox_sync(token, scope, transport_raw=raw_fn)
        return rows, None
    if kind == "neodb":
        rows = neodb_sync(token, scope, transport_raw=raw_fn)
        return rows, None
    if kind == "dingtalk":
        rows = dingtalk_sync(token, scope, transport_raw=raw_fn)
        return rows, None
    if kind == "wps365":
        rows = wps365_sync(token, scope, transport_raw=raw_fn)
        return rows, None
    token, renewed = renew(kind, token.strip(), transport)
    if not re.fullmatch(r"[!-~]{6,16384}", token): raise Failure("auth")
    if kind == "weread":
        rows = _collect_weread(token, scope, raw_transport=raw_fn)
        return rows, renewed
    if kind == "dida365":
        rows = _collect_dida365(token, scope, transport=transport)
        return rows, renewed
    header = {"Authorization":token if kind=="linear" and token.startswith("lin_api_") else "Bearer "+token}
    records, seen = {}, set()
    def add(row):
        if row[0] in records or len(records)<1000:
            records[row[0]]=row
    def call(endpoint, params=None, post=None):
        uri=endpoint+("?"+url.urlencode(params) if params else "")
        key=(uri,json.dumps(post,sort_keys=True))
        if key in seen: raise Failure("cursor")
        seen.add(key)
        if len(seen)>300: raise Failure("size")
        result=transport(uri,{**header,"Content-Type":"application/json"},json.dumps(post).encode() if post else None)
        if not isinstance(result,dict): raise Failure("format")
        if result.get("errors") or result.get("error") or result.get("ok") is False:
            problem=result.get("error","")
            if problem in ("invalid_auth","token_revoked","token_expired","missing_scope","not_authed"): raise Failure("auth")
            if problem in ("ratelimited","rate_limited"): raise Failure("rate")
            raise Failure("api")
        return result

    if kind=="google-workspace":
        service=scope or "drive"
        if service=="drive":
            path="https://www.googleapis.com/drive/v3/files"
            options=dict(q="trashed = false",pageSize=100,orderBy="modifiedTime desc",supportsAllDrives="true",
                         includeItemsFromAllDrives="true",fields="nextPageToken,incompleteSearch,files(id,name,modifiedTime,mimeType,webViewLink)")
        elif service=="calendar":
            path="https://www.googleapis.com/calendar/v3/calendars/primary/events"
            now=datetime.now(timezone.utc)
            options=dict(singleEvents="true",orderBy="startTime",maxResults=250,timeMin=(now-timedelta(days=30)).isoformat(),
                         timeMax=(now+timedelta(days=30)).isoformat())
        elif service=="gmail":
            path="https://gmail.googleapis.com/gmail/v1/users/me/messages"
            options=dict(maxResults=50)
        else: raise Failure("scope")
        while True:
            page=call(path,options)
            if page.get("incompleteSearch"): raise Failure("scope")
            if service=="drive":
                for f in page["files"]:
                    add(entry(f["id"],f["modifiedTime"],f["name"],f["mimeType"]+"\n"+f.get("webViewLink","")))
            elif service=="calendar":
                for e in page["items"]:
                    if e.get("status")=="cancelled" or e.get("visibility")=="private": continue
                    d=e["start"]
                    add(entry(e["id"],d.get("dateTime") or d["date"],e.get("summary","Event"),e.get("location","")))
            else:
                for m in page.get("messages",[]):
                    if len(records)>=100:break
                    full=call(path+"/"+url.quote(m["id"],safe=""),{"format":"metadata","metadataHeaders":"Subject"})
                    subject=next((h["value"] for h in (full.get("payload") or {}).get("headers",[]) if h["name"].lower()=="subject"),"Gmail")
                    add(entry(m["id"],full["internalDate"],subject,full.get("snippet",""),int("SENT" in full.get("labelIds",[]))))
            if not page.get("nextPageToken") or len(records)>=(100 if service=="gmail" else 1000): break
            options["pageToken"]=page["nextPageToken"]
    elif kind=="linear":
        cursor=None
        query="""query OddotIssues($after:String){issues(first:50,after:$after,orderBy:updatedAt){
          nodes{id identifier title description updatedAt url state{name}}
          pageInfo{hasNextPage endCursor}}}"""
        while True:
            page=call("https://api.linear.app/graphql",post={"query":query,"variables":{"after":cursor}})["data"]["issues"]
            for x in page["nodes"]:
                add(entry(x["id"],x["updatedAt"],x["identifier"]+" · "+x["title"],
                          x["state"]["name"]+"\n"+(x.get("description") or "")+"\n"+x["url"]))
            info=page["pageInfo"]
            if not info["hasNextPage"] or len(records)>=1000: break
            cursor=info["endCursor"]
            if not cursor: raise Failure("cursor")
    elif kind=="slack":
        channel=scope.strip().split("/archives/")[-1].split("/")[0].split("?")[0]
        if not re.fullmatch(r"[CGD][A-Z0-9]{5,24}",channel): raise Failure("scope")
        opts=dict(channel=channel,limit=100)
        for _ in range(10):
            page=call("https://slack.com/api/conversations.history",opts)
            if page.get("ok") is not True: raise Failure("api")
            for m in page["messages"]:
                if not m.get("text") or m.get("subtype") in ("message_deleted","channel_join"):continue
                add(entry(channel+":"+m["ts"],m["ts"],channel+" · "+m.get("user","Slack"),m["text"]))
            cursor=page.get("response_metadata",{}).get("next_cursor")
            if not cursor:
                if page.get("has_more"):raise Failure("cursor")
                break
            opts["cursor"]=cursor
    else:
        value=scope.strip()
        if value.startswith("https://"):
            link=url.urlsplit(value)
            if link.netloc not in ("teams.microsoft.com","teams.cloud.microsoft"):raise Failure("scope")
            segments=link.path.strip("/").split("/")
            if segments[:2]==["l","channel"] and len(segments)>2:
                value=url.parse_qs(link.query).get("groupId",[""])[0]+"/"+url.unquote(segments[2])
            elif segments[:2]==["l","chat"] and len(segments)>2:
                value=url.unquote(segments[2])
            else:raise Failure("scope")
        parts=value.split("/",1)
        if not all(re.fullmatch(r"[\w.@:-]{2,255}",piece) and piece not in (".","..") for piece in parts):raise Failure("scope")
        ids=[url.quote(value,safe="") for value in parts]
        path=("chats/"+ids[0] if len(ids)==1 else "teams/"+ids[0]+"/channels/"+ids[1])
        prefix="https://graph.microsoft.com/v1.0/"+path+"/messages"
        uri=prefix+"?$top=50"+("&$expand=replies" if len(ids)==2 else "")
        def graph(link):
            target=url.urlsplit(link)
            expected=url.unquote(url.urlsplit(prefix).path)
            actual=url.unquote(target.path)
            if (target.scheme!="https" or target.netloc!="graph.microsoft.com" or target.fragment
                or ".." in actual or not (actual==expected or re.fullmatch(re.escape(expected)+r"/[^/]+/replies",actual))):
                raise Failure("destination")
            return call(link)
        def message(m):
            if m.get("deletedDateTime") or m.get("messageType","message")!="message":return
            body=m["body"]["content"] or ""
            if m["body"].get("contentType")=="html":
                parser=Plain();parser.feed(body);body="".join(parser.parts).strip()
            user=((m.get("from") or {}).get("user") or {}).get("displayName","Teams")
            if body:add(entry(m["id"],m.get("lastModifiedDateTime") or m["createdDateTime"],user,body))
        while uri:
            page=graph(uri)
            for m in page["value"]:
                if len(records)>=1000:break
                message(m)
                for reply in m.get("replies",[]):message(reply)
                more=m.get("replies@odata.nextLink")
                while more and len(records)<1000:
                    sub=graph(more)
                    for reply in sub["value"]:message(reply)
                    more=sub.get("@odata.nextLink")
            uri=page.get("@odata.nextLink") if len(records)<1000 else None
    return list(records.values()),renewed


def wechat_conversation(row, chat, meta):
    """Identify the conversation, never a group member or the message ID."""
    def field(*names):
        for source in (row, meta):
            for name in names:
                value = source.get(name)
                if value is not None and str(value).strip():
                    return str(value).strip()
        return ""

    room = field("groupId", "group_id", "chatroom_id")
    peer = room or field("chat_id", "chatId", "session", "session_id", "talker", "peer", "会话ID")
    if not peer and (chat.endswith("@chatroom") or chat.startswith("wxid_")):
        peer = chat
    flag = field("is_group", "isGroup", "是否群聊").lower()
    kind = (field("chat_type", "chatType", "会话类型") or str(meta.get("type", ""))).lower()
    if room or peer.endswith("@chatroom") or flag in ("1", "true", "yes", "是") or kind in ("group", "chatroom", "群聊"):
        kind = "group"
    elif peer.startswith("wxid_") or peer == "filehelper" or flag in ("0", "false", "no", "否") or kind in ("direct", "private", "single", "私聊", "单聊"):
        kind = "direct"
    else:
        kind = "unknown"
    return {"id": "id:" + peer if peer else "name:" + chat, "name": chat, "kind": kind}


def wechat_filter(scope):
    if (not isinstance(scope, dict) or scope.get("mode") not in ("all", "allow", "deny")
            or type(scope.get("direct")) is not bool or type(scope.get("group")) is not bool
            or not isinstance(scope.get("peers"), list)
            or not all(isinstance(p, str) and p for p in scope["peers"])):
        raise Failure("wechat_scope")
    peers = set(scope["peers"])

    def includes(chat):
        kind = chat["kind"]
        enabled = scope["direct"] and scope["group"] if kind == "unknown" else scope[kind]
        return enabled and (scope["mode"] == "all" or (chat["id"] in peers) == (scope["mode"] == "allow"))

    return includes


def archive(path, *, scope=None, list_chats=False):
    file=Path(path)
    if file.is_symlink() or not file.is_file() or file.stat().st_size>64*1024*1024:raise Failure("size")
    raw=file.read_text("utf-8-sig")
    default_chat=None
    chat_meta = {}
    owner_id=None
    is_chatlab=False
    suffix=file.suffix.lower()
    if suffix==".csv":
        rows=csv.DictReader(io.StringIO(raw))
    elif suffix in (".jsonl",".ndjson"):
        rows=[]
        for line in raw.split("\n"):
            stripped=line.strip()
            if not stripped:continue
            row = json.loads(stripped)
            if isinstance(row, dict) and row.get("_type") == "header" and isinstance(row.get("chatlab"), dict):
                is_chatlab = True
                chat_meta = row.get("meta") or {}
                default_chat = str(chat_meta.get("name") or "").strip() or None
                owner_id = str(chat_meta.get("ownerId") or "").strip() or None
                continue
            rows.append(row)
    else:
        parsed=json.loads(raw)
        if isinstance(parsed,dict):
            meta=parsed.get("meta")
            if isinstance(meta,dict) and isinstance(parsed.get("chatlab"),dict):
                is_chatlab=True
                chat_meta = meta
                default_chat=str(meta.get("name") or "").strip() or None
                owner_id=str(meta.get("ownerId") or "").strip() or None
            rows=parsed.get("messages",parsed.get("records"))
        else:
            rows=parsed
    if rows is None or (not isinstance(rows,(list,csv.DictReader))):raise Failure("format")
    includes = wechat_filter(scope) if scope is not None else None
    conversations = {}
    values={}
    for m in rows:
        if not isinstance(m,dict):raise Failure("format")
        stamp=m.get("timestamp")
        if stamp is None or stamp=="":stamp=m.get("time") or m.get("时间")
        raw_text=m.get("text")
        if raw_text is None:raw_text=m.get("body")
        if raw_text is None:raw_text=m.get("content")
        if raw_text is None:raw_text=m.get("内容")
        text=str(raw_text).strip() if raw_text is not None else ""
        # Skip empty non-text rows (images, stickers, recalls) instead of failing the entire export.
        if not text:continue
        raw_chat=m.get("chat") or m.get("title") or m.get("会话") or default_chat
        chat=str(raw_chat).strip() if raw_chat is not None else ""
        if not stamp or not chat:raise Failure("format")
        conversation = wechat_conversation(m, chat, chat_meta)
        identity = conversation["id"]
        previous = conversations.get(identity)
        if previous and previous["kind"] != conversation["kind"]:
            # An ambiguous identity must not show a different scope at import time.
            raise Failure("format")
        conversations[identity] = conversation
        if list_chats or (includes and not includes(conversation)):
            continue
        if is_chatlab and m.get("accountName") and owner_id and str(m.get("sender") or "").strip()!=owner_id:
            acc=str(m.get("accountName")).strip()
            if acc and acc!=chat and not text.startswith(f"[{acc}] "):
                text=f"[{acc}] {text}"
        if "direction" in m or "mine" in m or "方向" in m:
            direction=str(m.get("direction",m.get("mine",m.get("方向","")))).strip().lower()
            mine=1 if direction in ("sent","1","true","发出") else 0 if direction in ("received","0","false","收到") else None
        elif is_chatlab and owner_id and m.get("sender") is not None:
            mine=1 if str(m.get("sender")).strip()==owner_id else 0
        else:
            mine=None
        key=str(m.get("id") or hashlib.sha256(json.dumps([stamp,mine,text],ensure_ascii=False).encode()).hexdigest())
        event_id = [chat, key] if identity.startswith("name:") else [identity, chat, key]
        values[(identity,key)]=entry(json.dumps(event_id,ensure_ascii=False),stamp,chat,text,mine)
    # A valid file filtered to zero must replace the previous cache, even
    # though a genuinely empty or damaged export remains a failed sync.
    if not conversations:raise Failure("empty")
    return list(conversations.values()) if list_chats else list(values.values())


def _local_tag(tag):
    return tag.rsplit("}", 1)[-1] if isinstance(tag, str) else ""


def _col_index(cell_ref):
    m = re.match(r"([A-Za-z]+)", cell_ref or "")
    if not m:
        return None
    idx = 0
    for ch in m.group(1).upper():
        idx = idx * 26 + (ord(ch) - ord("A") + 1)
    return idx - 1


def _read_xlsx_rows(path):
    file = Path(path)
    if file.is_symlink() or not file.is_file() or file.stat().st_size > 64 * 1024 * 1024:
        raise Failure("size")
    try:
        with zipfile.ZipFile(file, "r") as zf:
            names = zf.namelist()
            total_uncompressed = 0

            def read_member(name):
                nonlocal total_uncompressed
                info = zf.getinfo(name)
                if info.file_size > 64 * 1024 * 1024:
                    raise Failure("size")
                total_uncompressed += info.file_size
                if total_uncompressed > 128 * 1024 * 1024:
                    raise Failure("size")
                return zf.read(name)

            shared = []
            shared_name = next((n for n in names if n.lower() == "xl/sharedstrings.xml"), None)
            if shared_name:
                root = ET.fromstring(read_member(shared_name))
                for elem in root:
                    if _local_tag(elem.tag) == "si":
                        shared.append("".join(t.text or "" for t in elem.iter() if _local_tag(t.tag) == "t"))

            sheet_name = next((n for n in names if n.lower() == "xl/worksheets/sheet1.xml"), None)
            if not sheet_name:
                sheets = sorted(
                    n for n in names if re.fullmatch(r"xl/worksheets/sheet\d+\.xml", n, re.IGNORECASE)
                )
                sheet_name = sheets[0] if sheets else None
            if not sheet_name:
                raise Failure("format")

            sheet_root = ET.fromstring(read_member(sheet_name))
            rows = []
            for elem in sheet_root.iter():
                if _local_tag(elem.tag) != "row":
                    continue
                cells = {}
                next_col = 0
                for c in elem:
                    if _local_tag(c.tag) != "c":
                        continue
                    col = _col_index(c.attrib.get("r", ""))
                    if col is None:
                        col = next_col
                    next_col = col + 1
                    ctype = c.attrib.get("t", "")
                    val = ""
                    if ctype == "s":
                        v_el = next((ch for ch in c if _local_tag(ch.tag) == "v"), None)
                        if v_el is not None and v_el.text is not None:
                            try:
                                sidx = int(v_el.text.strip())
                                if 0 <= sidx < len(shared):
                                    val = shared[sidx]
                            except ValueError:
                                val = ""
                    elif ctype == "inlineStr":
                        val = "".join(t.text or "" for t in c.iter() if _local_tag(t.tag) == "t")
                    else:
                        is_el = next((ch for ch in c if _local_tag(ch.tag) == "is"), None)
                        if is_el is not None:
                            val = "".join(t.text or "" for t in is_el.iter() if _local_tag(t.tag) == "t")
                        else:
                            v_el = next((ch for ch in c if _local_tag(ch.tag) == "v"), None)
                            if v_el is not None and v_el.text is not None:
                                raw_v = v_el.text.strip()
                                if ctype == "b":
                                    val = "TRUE" if raw_v == "1" else "FALSE"
                                else:
                                    val = raw_v
                    cells[col] = val
                if not cells or not any(str(v).strip() for v in cells.values()):
                    continue
                width = max(cells.keys()) + 1
                rows.append([cells.get(i, "") for i in range(width)])
            return rows
    except (zipfile.BadZipFile, ET.ParseError, KeyError):
        raise Failure("format") from None


def _read_csv_rows(path):
    file = Path(path)
    if file.is_symlink() or not file.is_file() or file.stat().st_size > 64 * 1024 * 1024:
        raise Failure("size")
    raw = file.read_bytes()
    text = None
    for enc in ("utf-8-sig", "gb18030", "gbk"):
        try:
            text = raw.decode(enc)
            break
        except UnicodeDecodeError:
            continue
    if text is None:
        raise Failure("format")
    return [[cell.strip() for cell in row] for row in csv.reader(io.StringIO(text))]


def _is_bill_header(cells):
    norm = [str(c or "").strip().lstrip("\ufeff") for c in cells if str(c or "").strip()]
    if len(norm) < 3:
        return False
    low = [c.lower() for c in norm]
    has_time = any(
        ("交易时间" in c) or ("付款时间" in c) or c in ("time", "timestamp", "date", "transaction_time")
        for c in low
    )
    has_party_or_amt = any(
        ("金额" in c) or ("交易对方" in c) or ("商户" in c) or ("收/支" in c)
        or c in ("amount", "merchant", "counterparty")
        for c in low
    )
    return has_time and has_party_or_amt


def _parse_bill_amount(value):
    if value is None or isinstance(value, bool):
        return None
    s = str(value).strip()
    if not s:
        return None
    s = re.sub(r"[¥￥$,，元\s]", "", s)
    try:
        num = float(s)
    except ValueError:
        return None
    if num != num or num == float("inf") or num == float("-inf") or num <= 0:
        return None
    return round(abs(num), 2)


def _is_skipped_bill_status(status):
    s = str(status or "").strip().lower()
    if not s:
        return False
    skip_tokens = (
        "失败",
        "已关闭",
        "交易关闭",
        "已全额退款",
        "全额退款",
        "已退款",
        "已撤回",
        "failed",
        "closed",
        "cancelled",
        "canceled",
        "refunded",
    )
    return any(tok in s for tok in skip_tokens)


def _parse_bill_time(value):
    s = str(value or "").strip()
    if not s:
        return None, ""
    if re.fullmatch(r"\d{5}(?:\.\d+)?", s):
        num = float(s)
        if 25569 <= num <= 73050:
            dt = datetime(1899, 12, 30, tzinfo=timezone.utc) + timedelta(days=num)
            iso = dt.strftime("%Y-%m-%d %H:%M:%S")
            return int(dt.timestamp() * 1000), iso
    try:
        return millis(s), s
    except Failure:
        return None, ""


def _extract_ym(time_str, ts_ms):
    m = re.search(r"(\d{4})[-/](\d{1,2})", time_str or "")
    if m:
        return f"{int(m.group(1)):04d}-{int(m.group(2)):02d}"
    return datetime.fromtimestamp(ts_ms / 1000, tz=timezone.utc).strftime("%Y-%m")


def _normalize_bill_direction(value):
    s = str(value or "").strip().lower()
    if s in ("支出", "expense", "out", "debit", "pay", "spend"):
        return "支出"
    if s in ("收入", "income", "in", "credit", "receive"):
        return "收入"
    return "不计收支"


def _parse_table_bills(rows, default_channel):
    header_idx = None
    for idx, row in enumerate(rows[:40]):
        if _is_bill_header(row):
            header_idx = idx
            break
    if header_idx is None:
        raise Failure("format")
    headers = [str(c or "").strip().lstrip("\ufeff") for c in rows[header_idx]]
    header_joined = " ".join(headers)
    if "交易单号" in header_joined or "支付方式" in header_joined:
        channel = "微信支付"
    elif "交易订单号" in header_joined or "收/付款方式" in header_joined or "对方账号" in header_joined:
        channel = "支付宝"
    else:
        channel = default_channel

    def col_for(*candidates):
        for cand in candidates:
            for idx, h in enumerate(headers):
                if h.lower() == cand.lower():
                    return idx
        for cand in candidates:
            for idx, h in enumerate(headers):
                if cand.lower() in h.lower():
                    return idx
        return None

    c_time = col_for("交易时间", "付款时间", "交易创建时间", "transaction_time", "timestamp", "time", "date")
    c_merchant = col_for("交易对方", "商户", "merchant", "counterparty", "payee")
    c_item = col_for("商品说明", "商品名称", "商品", "item", "description", "product")
    c_dir = col_for("收/支", "收支", "direction", "type")
    c_amt = col_for("金额(元)", "金额（元）", "金额", "amount", "money")
    c_method = col_for("支付方式", "收/付款方式", "payment_method", "method")
    c_status = col_for("当前状态", "交易状态", "status", "state")
    c_oid = col_for("交易单号", "交易订单号", "交易号", "order_id", "id")

    if c_time is None or c_amt is None:
        raise Failure("format")

    txs = []
    for row in rows[header_idx + 1 :]:
        if not row or not any(str(c or "").strip() for c in row):
            continue

        def cell(idx):
            return str(row[idx]).strip() if idx is not None and idx < len(row) and row[idx] is not None else ""

        status = cell(c_status)
        if _is_skipped_bill_status(status):
            continue
        ts_ms, time_str = _parse_bill_time(cell(c_time))
        amount = _parse_bill_amount(cell(c_amt))
        if ts_ms is None or amount is None:
            continue
        merchant = cell(c_merchant)
        item = cell(c_item)
        if not merchant and not item:
            continue
        direction = _normalize_bill_direction(cell(c_dir))
        method = cell(c_method)
        order_id = cell(c_oid)
        txs.append(
            {
                "channel": channel,
                "ts_ms": ts_ms,
                "time_str": time_str,
                "ym": _extract_ym(time_str, ts_ms),
                "merchant": merchant,
                "item": item,
                "direction": direction,
                "amount": amount,
                "method": method,
                "status": status,
                "order_id": order_id,
            }
        )
    return txs


def _parse_bridge_jsonl_bills(path):
    file = Path(path)
    if file.is_symlink() or not file.is_file() or file.stat().st_size > 64 * 1024 * 1024:
        raise Failure("size")
    raw = file.read_text("utf-8-sig")
    suffix = file.suffix.lower()
    items = []
    if suffix in (".jsonl", ".ndjson"):
        for line in raw.splitlines():
            stripped = line.strip()
            if not stripped:
                continue
            obj = json.loads(stripped)
            if not isinstance(obj, dict):
                raise Failure("format")
            if obj.get("_type") == "header":
                continue
            items.append(obj)
    else:
        parsed = json.loads(raw)
        if isinstance(parsed, list):
            items = parsed
        elif isinstance(parsed, dict):
            for key in ("records", "transactions", "items", "bills", "rows", "messages"):
                if isinstance(parsed.get(key), list):
                    items = parsed[key]
                    break
            else:
                raise Failure("format")
        else:
            raise Failure("format")

    txs = []
    for obj in items:
        if not isinstance(obj, dict):
            raise Failure("format")
        status = str(obj.get("status") or obj.get("当前状态") or obj.get("交易状态") or "").strip()
        if _is_skipped_bill_status(status):
            continue
        raw_time = (
            obj.get("time")
            or obj.get("timestamp")
            or obj.get("transaction_time")
            or obj.get("date")
            or obj.get("交易时间")
            or obj.get("付款时间")
        )
        ts_ms, time_str = _parse_bill_time(raw_time)
        raw_amt = obj.get("amount")
        if raw_amt is None:
            raw_amt = obj.get("money") or obj.get("金额") or obj.get("金额(元)")
        amount = _parse_bill_amount(raw_amt)
        if ts_ms is None or amount is None:
            continue
        merchant = str(
            obj.get("merchant") or obj.get("counterparty") or obj.get("payee") or obj.get("交易对方") or ""
        ).strip()
        item = str(
            obj.get("item") or obj.get("description") or obj.get("product") or obj.get("商品说明") or obj.get("商品") or ""
        ).strip()
        if not merchant and not item:
            continue
        direction = _normalize_bill_direction(
            obj.get("direction") or obj.get("收/支") or obj.get("type") or "支出"
        )
        method = str(obj.get("method") or obj.get("payment_method") or obj.get("支付方式") or "").strip()
        channel = str(obj.get("channel") or obj.get("platform") or obj.get("source") or "本地账单").strip()
        order_id = str(obj.get("id") or obj.get("order_id") or obj.get("交易单号") or "").strip()
        txs.append(
            {
                "channel": channel,
                "ts_ms": ts_ms,
                "time_str": time_str,
                "ym": _extract_ym(time_str, ts_ms),
                "merchant": merchant,
                "item": item,
                "direction": direction,
                "amount": amount,
                "method": method,
                "status": status,
                "order_id": order_id,
            }
        )
    return txs


def parse_cn_bills(path):
    target = Path(path)
    if target.is_symlink():
        raise Failure("size")
    if not target.exists():
        raise Failure("scope")
    files = []
    if target.is_dir():
        for child in sorted(target.iterdir()):
            if child.is_symlink() or not child.is_file():
                continue
            if child.suffix.lower() in (".xlsx", ".csv", ".jsonl", ".ndjson", ".json"):
                files.append(child)
        files = files[:20]
    else:
        files = [target]

    all_txs = []
    for file in files:
        suffix = file.suffix.lower()
        if suffix == ".xlsx":
            all_txs.extend(_parse_table_bills(_read_xlsx_rows(file), "微信支付"))
        elif suffix == ".csv":
            all_txs.extend(_parse_table_bills(_read_csv_rows(file), "支付宝"))
        elif suffix in (".jsonl", ".ndjson", ".json"):
            all_txs.extend(_parse_bridge_jsonl_bills(file))
        else:
            raise Failure("format")
    return all_txs


def _normalize_merchant(merchant):
    s = str(merchant or "").strip()
    s = re.sub(r"[\(（][^\)）]{1,24}[\)）]$", "", s).strip()
    s = re.sub(r"[-_\s#]*\d{4,}$", "", s).strip()
    s = re.sub(r"\s+", " ", s).strip()
    return s.lower()


def _detect_subscriptions(transactions):
    groups = defaultdict(list)
    display_names = {}
    for tx in transactions:
        if tx.get("direction") != "支出":
            continue
        raw_name = tx.get("merchant") or tx.get("item") or ""
        norm = _normalize_merchant(raw_name)
        if not norm:
            continue
        groups[norm].append(tx)
        if norm not in display_names or len(raw_name) < len(display_names[norm]):
            display_names[norm] = raw_name

    subscriptions = []
    for norm, txs in groups.items():
        by_month = defaultdict(list)
        for tx in txs:
            by_month[tx["ym"]].append(tx)
        if len(by_month) < 2:
            continue
        if not all(1 <= len(m_txs) <= 2 for m_txs in by_month.values()):
            continue
        ordered = sorted(txs, key=lambda x: x["ts_ms"])
        first_amt = ordered[0]["amount"]
        latest_amt = ordered[-1]["amount"]
        delta = round(latest_amt - first_amt, 2)
        pct = round((delta / first_amt) * 100.0, 1) if first_amt > 0 else 0.0
        months_sorted = sorted(by_month.keys())
        y1, m1 = map(int, months_sorted[0].split("-"))
        y2, m2 = map(int, months_sorted[-1].split("-"))
        span = max(1, (y2 * 12 + m2) - (y1 * 12 + m1))
        monthly_rate = (len(months_sorted) - 1) / span
        annual_est = round(latest_amt * 12.0 * monthly_rate, 2)
        subscriptions.append(
            {
                "merchant": display_names[norm],
                "norm_key": norm,
                "months": len(months_sorted),
                "count": len(ordered),
                "first_amount": first_amt,
                "latest_amount": latest_amt,
                "delta": delta,
                "pct_change": pct,
                "price_hiked": delta > 0.01,
                "annual_est": annual_est,
                "first_ym": months_sorted[0],
                "latest_ym": months_sorted[-1],
            }
        )
    subscriptions.sort(key=lambda s: (not s["price_hiked"], -s["annual_est"], s["merchant"]))
    total_annual = round(sum(s["annual_est"] for s in subscriptions), 2)
    return subscriptions, total_annual


def cn_bills_sync(scope):
    path_str = (scope or "").strip()
    if not path_str:
        raise Failure("scope")
    txs = parse_cn_bills(path_str)
    if not txs:
        raise Failure("empty")

    total_expense = round(sum(t["amount"] for t in txs if t["direction"] == "支出"), 2)
    total_income = round(sum(t["amount"] for t in txs if t["direction"] == "收入"), 2)
    subs, total_annual = _detect_subscriptions(txs)
    hiked = [s for s in subs if s["price_hiked"]]

    txs_desc = sorted(txs, key=lambda t: t["ts_ms"], reverse=True)
    latest_ts = str(txs_desc[0]["ts_ms"])

    summary_lines = [
        f"共解析有效交易 {len(txs)} 笔（总支出 ¥{total_expense:.2f}，总收入 ¥{total_income:.2f}）",
        f"识别周期订阅 {len(subs)} 项，年度预估总支出 ¥{total_annual:.2f}",
    ]
    if hiked:
        summary_lines.append(f"\n涨价预警（{len(hiked)} 项）：")
        for s in hiked:
            summary_lines.append(
                f"- [涨价 +{s['pct_change']:.1f}%] {s['merchant']}：首期 ¥{s['first_amount']:.2f} ({s['first_ym']}) "
                f"→ 末期 ¥{s['latest_amount']:.2f} ({s['latest_ym']})，上涨 ¥{s['delta']:.2f}，年预估 ¥{s['annual_est']:.2f}"
            )
    if subs:
        summary_lines.append("\n周期性订阅明细：")
        for s in subs:
            tag = "涨价" if s["price_hiked"] else ("降价" if s["delta"] < -0.01 else "稳定")
            summary_lines.append(
                f"- {s['merchant']} [{tag}]：跨 {s['months']} 个月共 {s['count']} 笔，"
                f"首期 ¥{s['first_amount']:.2f} → 末期 ¥{s['latest_amount']:.2f}，年预估 ¥{s['annual_est']:.2f}"
            )

    rows = [
        entry(
            "cn-bills:summary",
            latest_ts,
            "账单体检 · 周期订阅与涨价摘要",
            "\n".join(summary_lines),
        )
    ]

    used_keys = set()
    for idx, t in enumerate(txs_desc[:2000]):
        base_key = t["order_id"] or hashlib.sha256(
            json.dumps(
                [t["channel"], t["ts_ms"], t["merchant"], t["item"], t["direction"], t["amount"]],
                ensure_ascii=False,
            ).encode("utf-8")
        ).hexdigest()[:20]
        key = f"cn-bills:tx:{base_key}"
        if key in used_keys:
            key = f"{key}:{idx}"
        used_keys.add(key)
        party = t["merchant"] or t["item"] or "交易"
        title = f"{t['direction']} ¥{t['amount']:.2f} · {party}"
        body_lines = [
            f"渠道：{t['channel']}",
            f"时间：{t['time_str']}",
            f"交易对方：{t['merchant'] or '—'}",
            f"商品说明：{t['item'] or '—'}",
            f"收/支：{t['direction']} · 金额：¥{t['amount']:.2f}",
        ]
        if t["method"]:
            body_lines.append(f"支付方式：{t['method']}")
        if t["status"]:
            body_lines.append(f"状态：{t['status']}")
        mine = 1 if t["direction"] == "支出" else (0 if t["direction"] == "收入" else None)
        rows.append(entry(key, str(t["ts_ms"]), title, "\n".join(body_lines), mine=mine))
    return rows


def _parse_12306_stations(js_text):
    name_to_code = {}
    code_to_name = {}
    for chunk in js_text.split("@")[1:]:
        parts = chunk.split("|")
        if len(parts) >= 3:
            name = parts[1].strip()
            code = parts[2].strip().upper()
            if name and re.fullmatch(r"[A-Z]{3}", code):
                name_to_code[name] = code
                code_to_name[code] = name
    return name_to_code, code_to_name


def _load_12306_stations(raw_transport, cache_dir=None, *, use_mem_cache=False):
    global _RAIL_STATION_MEM_CACHE
    if use_mem_cache and _RAIL_STATION_MEM_CACHE is not None:
        return _RAIL_STATION_MEM_CACHE

    cache_file = None
    if cache_dir is not None:
        cdir = Path(cache_dir)
        if not cdir.is_symlink():
            cache_file = cdir / "stations_cache.json"
            if cache_file.is_file() and not cache_file.is_symlink():
                try:
                    age = time.time() - cache_file.stat().st_mtime
                    if age < 7 * 86400 and cache_file.stat().st_size <= 4 * 1024 * 1024:
                        cached = json.loads(cache_file.read_text("utf-8"))
                        if isinstance(cached, dict) and isinstance(cached.get("name_to_code"), dict):
                            pair = (cached["name_to_code"], cached.get("code_to_name") or {})
                            if use_mem_cache:
                                _RAIL_STATION_MEM_CACHE = pair
                            return pair
                except (OSError, ValueError):
                    pass

    status, _, raw = raw_transport(
        RAIL_STATION_JS_URL,
        {
            "User-Agent": RAIL_HEADERS["User-Agent"],
            "Referer": RAIL_INIT_URL,
            "Accept": "*/*",
        },
    )
    if status >= 400:
        raise Failure("api")
    js_text = raw.decode("utf-8", errors="replace")
    name_to_code, code_to_name = _parse_12306_stations(js_text)
    if not name_to_code:
        raise Failure("format")
    if use_mem_cache:
        _RAIL_STATION_MEM_CACHE = (name_to_code, code_to_name)
    if cache_file is not None:
        try:
            cache_file.parent.mkdir(parents=True, mode=0o700, exist_ok=True)
            if not cache_file.parent.is_symlink():
                cache_file.write_text(
                    json.dumps({"name_to_code": name_to_code, "code_to_name": code_to_name}, ensure_ascii=False),
                    encoding="utf-8",
                )
        except OSError:
            pass
    return name_to_code, code_to_name


def _parse_12306_result(result_rows, station_map, code_to_name):
    trains = []
    for raw_row in result_rows:
        if not isinstance(raw_row, str) or "|" not in raw_row:
            continue
        parts = raw_row.split("|")
        if len(parts) < 33:
            continue
        train_no = parts[3].strip()
        if not train_no:
            continue
        f_code = parts[6].strip().upper()
        t_code = parts[7].strip().upper()

        def seat(idx):
            val = parts[idx].strip() if idx < len(parts) else ""
            return val if val else "--"

        swz = seat(32)
        if swz == "--":
            swz = seat(25)
        trains.append(
            {
                "train_no": train_no,
                "from_station": station_map.get(f_code) or code_to_name.get(f_code) or f_code,
                "to_station": station_map.get(t_code) or code_to_name.get(t_code) or t_code,
                "from_code": f_code,
                "to_code": t_code,
                "depart_time": parts[8].strip(),
                "arrive_time": parts[9].strip(),
                "duration": parts[10].strip(),
                "can_buy": parts[11].strip() == "Y",
                "status": parts[1].strip(),
                "seats": {
                    "business": swz,
                    "first_class": seat(31),
                    "second_class": seat(30),
                    "soft_sleeper": seat(23),
                    "hard_sleeper": seat(28),
                    "hard_seat": seat(29),
                    "no_seat": seat(26),
                },
            }
        )
    return trains


def rail_12306_query_tickets(
    from_station,
    to_station,
    date,
    *,
    transport_raw=None,
    transport=None,
    cache_dir=None,
):
    from_str = str(from_station or "").strip()
    to_str = str(to_station or "").strip()
    date_str = str(date or "").strip()
    if not from_str or not to_str or not re.fullmatch(r"\d{4}-\d{2}-\d{2}", date_str):
        raise Failure("scope")
    try:
        datetime.strptime(date_str, "%Y-%m-%d")
    except ValueError:
        raise Failure("scope") from None

    is_default = transport_raw is None and (transport is None or transport is fetch)
    raw_fn = _as_raw_transport(transport or fetch, transport_raw)
    name_to_code, code_to_name = _load_12306_stations(raw_fn, cache_dir=cache_dir, use_mem_cache=is_default)

    def resolve_station(label):
        up = label.upper()
        if re.fullmatch(r"[A-Z]{3}", up) and up in code_to_name:
            return up, code_to_name[up]
        if label in name_to_code:
            return name_to_code[label], label
        stripped = label[:-1] if label.endswith("站") and len(label) > 1 else label
        if stripped in name_to_code:
            return name_to_code[stripped], stripped
        raise Failure("scope")

    from_code, from_display = resolve_station(from_str)
    to_code, to_display = resolve_station(to_str)
    query_params = {
        "leftTicketDTO.train_date": date_str,
        "leftTicketDTO.from_station": from_code,
        "leftTicketDTO.to_station": to_code,
        "purpose_codes": "ADULT",
    }

    def run_query(query_base, cookie_hdr=""):
        uri = query_base + "?" + url.urlencode(query_params)
        _validate_uri(uri)
        hdrs = dict(RAIL_HEADERS)
        if cookie_hdr:
            hdrs["Cookie"] = cookie_hdr
        return raw_fn(uri, hdrs)

    def try_parse_payload(status, raw):
        if status != 200 or not raw:
            return None
        try:
            obj = json.loads(raw)
        except ValueError:
            return None
        return obj if isinstance(obj, dict) else None

    cookie_hdr = ""
    payload = None
    needs_init = False
    try:
        st, _, raw = run_query(RAIL_QUERY_URL)
        payload = try_parse_payload(st, raw)
        if payload is None or not payload.get("data"):
            needs_init = True
    except Failure as err:
        if str(err) == "redirect":
            needs_init = True
        else:
            raise

    if needs_init:
        init_st, init_hdrs, init_raw = raw_fn(
            RAIL_INIT_URL,
            {
                "User-Agent": RAIL_HEADERS["User-Agent"],
                "Accept": "text/html,application/xhtml+xml,*/*;q=0.8",
            },
        )
        if init_st >= 400:
            raise Failure("api")
        cookie_hdr = _extract_cookie_header(init_hdrs)
        query_base = RAIL_QUERY_URL
        if isinstance(payload, dict) and isinstance(payload.get("c_url"), str):
            c_url = payload["c_url"].strip().lstrip("/")
            if re.fullmatch(r"leftTicket/query[A-Za-z0-9_]{0,12}", c_url):
                query_base = "https://kyfw.12306.cn/otn/" + c_url
        elif init_raw:
            init_html = init_raw.decode("utf-8", errors="ignore")
            m_url = re.search(r"var\s+CLeftTicketUrl\s*=\s*['\"](leftTicket/query[A-Za-z0-9_]{0,12})['\"]", init_html)
            if m_url:
                query_base = "https://kyfw.12306.cn/otn/" + m_url.group(1)
        st, _, raw = run_query(query_base, cookie_hdr=cookie_hdr)
        payload = try_parse_payload(st, raw)
        if isinstance(payload, dict) and isinstance(payload.get("c_url"), str) and not payload.get("data"):
            c_url = payload["c_url"].strip().lstrip("/")
            if re.fullmatch(r"leftTicket/query[A-Za-z0-9_]{0,12}", c_url):
                st, _, raw = run_query("https://kyfw.12306.cn/otn/" + c_url, cookie_hdr=cookie_hdr)
                payload = try_parse_payload(st, raw)

    if not isinstance(payload, dict) or not isinstance(payload.get("data"), dict):
        raise Failure("format")
    data = payload["data"]
    result_rows = data.get("result") if isinstance(data.get("result"), list) else []
    station_map = data.get("map") if isinstance(data.get("map"), dict) else {}
    trains = _parse_12306_result(result_rows, station_map, code_to_name)
    return {
        "from_station": from_display,
        "to_station": to_display,
        "from_code": from_code,
        "to_code": to_code,
        "date": date_str,
        "count": len(trains),
        "trains": trains,
    }


def rail_12306_sync(scope):
    now_iso = datetime.now(timezone.utc).isoformat(timespec="seconds")
    raw_scope = (scope or "").strip()
    routes = []
    if raw_scope:
        for chunk in re.split(r"[,，;；\n]+", raw_scope):
            part = chunk.strip()
            if not part:
                continue
            pair = re.split(r"\s*(?:->|→|—|–|-|到)\s*", part, maxsplit=1)
            if len(pair) == 2 and pair[0].strip() and pair[1].strip():
                routes.append((pair[0].strip(), pair[1].strip()))

    tool_desc = "匿名只读查询 12306 火车余票（车次、发到时间、历时及各席别余票，无需账号登录）"
    tool_schema = {
        "type": "object",
        "properties": {
            "from_station": {"type": "string", "description": "出发站名或 3 位电报码，如 北京 / BJP"},
            "to_station": {"type": "string", "description": "到达站名或 3 位电报码，如 上海 / SHH"},
            "date": {"type": "string", "description": "出发日期 YYYY-MM-DD"},
        },
        "required": ["from_station", "to_station", "date"],
    }
    schema_json, digest = _mcp_tool_digest("query_tickets", tool_desc, tool_schema)
    mcp_tools = [("query_tickets", tool_desc, schema_json, digest, "read")]

    summary_lines = [
        "模式：12306 匿名只读余票查询（零登录）",
        f"可用实时工具：query_tickets [read] (sha256:{digest[:12]})",
    ]
    if routes:
        summary_lines.append("已配置常用路线：" + "、".join(f"{a} → {b}" for a, b in routes))
    else:
        summary_lines.append("常用路线：未预设（可随时按任意出发站、到达站与日期实时查询）")

    rows = [
        entry(
            "rail-12306:config",
            now_iso,
            f"12306 铁路 · 匿名余票查询已就绪（{len(routes)} 条常用路线）",
            "\n".join(summary_lines),
        )
    ]
    for idx, (src, dst) in enumerate(routes[:30]):
        rows.append(
            entry(
                f"rail-12306:route:{idx}",
                now_iso,
                f"常用路线 · {src} → {dst}",
                f"出发站：{src}\n到达站：{dst}\n使用工具 query_tickets 可实时查询余票与历时。",
            )
        )
    return rows, mcp_tools


# ---------------------------------------------------------------------------
# Batch 2 & 3 Connectors (28 third-party downloadable connectors, pure stdlib)
# ---------------------------------------------------------------------------


def _arg(data, key, default=""):
    if key in data and data[key] is not None and data[key] != "":
        return data[key]
    args = data.get("arguments")
    if isinstance(args, dict) and key in args and args[key] is not None:
        return args[key]
    return default


def _strip_bearer(token):
    raw = str(token or "").strip()
    if raw.lower().startswith("bearer "):
        raw = raw[7:].strip()
    if not re.fullmatch(r"[!-~]{6,16384}", raw):
        raise Failure("auth")
    return raw


def _optional_bearer_headers(token):
    raw = str(token or "").strip()
    if not raw:
        return {}
    if raw.lower().startswith("bearer "):
        bare = raw[7:].strip()
        if not re.fullmatch(r"[!-~]{1,16384}", bare):
            raise Failure("auth")
        return {"Authorization": "Bearer " + bare}
    if not re.fullmatch(r"[!-~]{1,16384}", raw):
        raise Failure("auth")
    return {"Authorization": "Bearer " + raw}


def _html_to_text(raw_html):
    if not raw_html:
        return ""
    parser = Plain()
    parser.feed(str(raw_html))
    parser.close()
    text = html_lib.unescape("".join(parser.parts))
    lines = [ln.strip() for ln in text.splitlines()]
    out = []
    blank = False
    for ln in lines:
        if not ln:
            if not blank and out:
                out.append("")
            blank = True
        else:
            out.append(ln)
            blank = False
    return "\n".join(out).strip()


def _make_tool_row(name, description, schema, risk="read"):
    schema_json, digest = _mcp_tool_digest(name, description, schema)
    return (name, description, schema_json, digest, risk)


def _http_json_call(
    uri,
    headers,
    body=None,
    method=None,
    *,
    transport_raw=None,
    allow_local=False,
    allow_public_https=False,
):
    if allow_local:
        _validate_local_or_lan_uri(uri, allow_public_https=allow_public_https)
        raw_fn = transport_raw or (
            lambda u, h, b=None, m=None: fetch_local_raw(u, h, b, m, allow_public_https=allow_public_https)
        )
    else:
        _validate_uri(uri)
        raw_fn = transport_raw or fetch_raw
    status, resp_headers, raw = raw_fn(uri, headers, body, method)
    if status in (401, 403):
        raise Failure("auth")
    if status == 429:
        raise Failure("rate")
    if status >= 400:
        raise Failure("api")
    raw = _maybe_gunzip(raw, resp_headers)
    try:
        return json.loads(raw.decode("utf-8", errors="replace"))
    except ValueError:
        raise Failure("format") from None


def _read_text_file_safe(path, *, max_bytes=64 * 1024 * 1024):
    file = Path(path)
    if file.is_symlink():
        raise Failure("size")
    if not file.exists() or not file.is_file():
        raise Failure("scope")
    if file.stat().st_size > max_bytes:
        raise Failure("size")
    raw = file.read_bytes()
    for enc in ("utf-8-sig", "gb18030", "gbk"):
        try:
            return raw.decode(enc)
        except UnicodeDecodeError:
            continue
    raise Failure("format")


def _looks_like_local_file(scope, exts):
    s = str(scope or "").strip()
    if not s or s.lower().startswith(("http://", "https://")):
        return False
    p = Path(s)
    if p.suffix.lower() in exts:
        return True
    try:
        return p.exists() and (p.is_file() or p.is_symlink())
    except OSError:
        return False


def _load_records_file(path, *, max_bytes=64 * 1024 * 1024):
    file = Path(path)
    text = _read_text_file_safe(file, max_bytes=max_bytes)
    suffix = file.suffix.lower()
    if suffix == ".csv":
        return [
            {str(k).strip().lstrip("\ufeff"): (str(v).strip() if v is not None else "") for k, v in row.items() if k is not None}
            for row in csv.DictReader(io.StringIO(text))
        ]
    if suffix in (".jsonl", ".ndjson"):
        out = []
        for line in text.splitlines():
            stripped = line.strip()
            if not stripped:
                continue
            try:
                obj = json.loads(stripped)
            except ValueError:
                raise Failure("format") from None
            if not isinstance(obj, dict):
                raise Failure("format")
            if obj.get("_type") == "header":
                continue
            out.append(obj)
        return out
    try:
        parsed = json.loads(text)
    except ValueError:
        raise Failure("format") from None
    if isinstance(parsed, list):
        return [x for x in parsed if isinstance(x, dict)]
    if isinstance(parsed, dict):
        for key in (
            "records",
            "items",
            "data",
            "list",
            "notes",
            "cards",
            "bookmarks",
            "invoices",
            "orders",
            "videos",
            "medias",
            "episodes",
            "tasks",
            "files",
            "events",
            "interests",
            "subjects",
            "bills",
            "daily",
            "monthly",
            "messages",
        ):
            val = parsed.get(key)
            if isinstance(val, list):
                return [x for x in val if isinstance(x, dict)]
        return [parsed]
    raise Failure("format")


# ---------------------------------------------------------------------------
# Group 1.3: kuaidi100 local SMS parcel pickup code parser (zero network)
# ---------------------------------------------------------------------------

_COURIER_PATTERNS = (
    ("顺丰速运", r"顺丰|SF\d{10,15}"),
    ("中通快递", r"中通|ZTO\d{10,15}"),
    ("圆通速递", r"圆通|YT\d{10,16}"),
    ("韵达快递", r"韵达|YD\d{10,16}"),
    ("申通快递", r"申通|STO\d{10,15}"),
    ("京东快递", r"京东(?:快递|物流|包裹)?|JD[0-9A-Z]{10,16}"),
    ("极兔速递", r"极兔|JT\d{10,16}"),
    ("中国邮政EMS", r"邮政|EMS|E[A-Z]\d{9}CN"),
    ("德邦快递", r"德邦|DPK\d{10,15}"),
    ("跨越速运", r"跨越|KY\d{10,15}"),
    ("菜鸟速递", r"菜鸟速递|丹鸟"),
    ("百世快递", r"百世"),
)
_STATION_SIGS = (
    "菜鸟驿站",
    "菜鸟",
    "丰巢",
    "兔喜生活",
    "兔喜",
    "妈妈驿站",
    "蜜蜂箱",
    "速递易",
    "近邻宝",
    "驿站",
    "快递柜",
)
_PHONE_MASK_RE = re.compile(r"(?<!\d)(?:1[3-9]\d{9}|400-?\d{3}-?\d{4}|95\d{3,4}|0\d{2,3}-?\d{7,8})(?!\d)")


def parse_parcel_sms(text):
    raw = str(text or "").strip()
    if not raw:
        raise Failure("format")

    sigs = [s.strip() for s in re.findall(r"[【\[]([^】\]]{1,24})[】\]]", raw) if s.strip()]
    body_no_sig = re.sub(r"[【\[][^】\]]{1,24}[】\]]", " ", raw)

    # 1. Tracking number (mask mobile/service phone numbers first)
    masked = _PHONE_MASK_RE.sub(" ", raw)
    tracking_number = ""
    m_tr = re.search(
        r"(?:运单号|快递单号|快件单号|包裹单号|单号|订单号)\s*[:：为]?\s*([A-Za-z]{0,4}\d{9,18}[A-Za-z]{0,2})",
        masked,
    )
    if m_tr:
        tracking_number = m_tr.group(1).strip()
    if not tracking_number:
        m_pref = re.search(
            r"(?<![A-Za-z0-9])((?:SF|YT|YD|JD|JT|STO|ZTO|DPK|KY|TT|E[A-Z])[A-Za-z0-9]{9,18})(?![A-Za-z0-9])",
            masked,
        )
        if m_pref:
            tracking_number = m_pref.group(1).strip()
    if not tracking_number:
        m_num = re.search(r"(?<!\d)(\d{12,18})(?!\d)", masked)
        if m_num:
            tracking_number = m_num.group(1).strip()

    # 2. Courier company (prefer explicit mention in body over station signature)
    courier = ""
    for cname, pat in _COURIER_PATTERNS:
        if re.search(pat, body_no_sig, re.IGNORECASE):
            courier = cname
            break
    if not courier:
        for sig in sigs:
            if any(st in sig for st in _STATION_SIGS):
                continue
            for cname, pat in _COURIER_PATTERNS:
                if re.search(pat, sig, re.IGNORECASE):
                    courier = cname
                    break
            if courier:
                break
    if not courier and tracking_number:
        for cname, pat in _COURIER_PATTERNS:
            if re.search(pat, tracking_number, re.IGNORECASE):
                courier = cname
                break

    # 3. Pickup code(s)
    pickup_codes = []
    code_pat = re.compile(
        r"(?:取件码|提货码|取货码|开箱码|取件密码|提取码|凭码)\s*[:：是为]?\s*"
        r"([A-Za-z0-9]{1,6}(?:[-—][A-Za-z0-9]{1,6}){1,3}|[A-Za-z]?\d{4,8})(?![0-9])"
    )
    for m_code in code_pat.finditer(raw):
        cand = m_code.group(1).replace("—", "-").strip()
        if cand and cand != tracking_number and cand not in pickup_codes:
            pickup_codes.append(cand)
        tail = raw[m_code.end() : m_code.end() + 96]
        m_extra = re.match(
            r"((?:\s*[、,，/]\s*(?:[A-Za-z0-9]{1,6}(?:[-—][A-Za-z0-9]{1,6}){1,3}|[A-Za-z]?\d{4,8}))+)",
            tail,
        )
        if m_extra:
            for extra in re.split(r"[、,，/]", m_extra.group(1)):
                c2 = extra.replace("—", "-").strip()
                if c2 and c2 != tracking_number and c2 not in pickup_codes:
                    pickup_codes.append(c2)
    if not pickup_codes:
        # Fallback: dash-separated shelf code like 3-2-1048 (exclude dates like 2026-12-29)
        for m_dash in re.finditer(r"(?<![A-Za-z0-9-])([A-Za-z]?\d{1,3}-\d{1,3}-\d{2,5})(?![A-Za-z0-9-])", raw):
            cand = m_dash.group(1).strip()
            if not re.match(r"^(?:19|20)\d{2}-", cand) and cand not in pickup_codes:
                pickup_codes.append(cand)

    # 4. Station / Locker address
    station = ""
    station_suffix = (
        r"(?:菜鸟驿站|丰巢(?:快递|智能)?柜|兔喜(?:生活|快递)?(?:超市|驿站)?|"
        r"妈妈驿站|蜜蜂箱|中邮速递易|速递易|近邻宝|快递柜|智能柜|驿站|代收点|传达室|收发室|物业(?:中心)?|便利店|超市)"
    )
    m_st = re.search(
        r"(?:已到达|已送达|已投放至?|已放至?|已存入|放至|投放至|请到|到|至)\s*"
        r"([^，。,；;！!\n(（]{1,48}?" + station_suffix + r")",
        body_no_sig,
    )
    if m_st:
        station = re.sub(r"^[的至到在]+", "", m_st.group(1).strip())
    if not station:
        m_st2 = re.search(r"([^，。,；;！!\n(（\s]{0,36}" + station_suffix + r")", body_no_sig)
        if m_st2:
            station = re.sub(r"^[的至到在]+", "", m_st2.group(1).strip())
    if not station:
        for sig in sigs:
            if any(st in sig for st in _STATION_SIGS):
                station = sig
                break

    return {
        "ok": True,
        "courier": courier,
        "station": station,
        "pickup_code": pickup_codes[0] if pickup_codes else "",
        "pickup_codes": pickup_codes,
        "tracking_number": tracking_number,
        "raw_text": raw,
    }


# ---------------------------------------------------------------------------
# Group 1.10: ctrip-wendao (携程问道 BYOK Read-Only HTTP)
# ---------------------------------------------------------------------------

CTRIP_WENDAO_URL = "https://wendao-skill-prod.ctrip.com/api/v1/query"


def ctrip_wendao_sync(token, scope=""):
    _strip_bearer(token)
    now_iso = datetime.now(timezone.utc).isoformat(timespec="seconds")
    tool = _make_tool_row(
        "query_travel",
        "只读查询携程问道出行与机酒攻略信息（BYOK 个人 Token）",
        {
            "type": "object",
            "properties": {
                "query": {"type": "string", "description": "出行、航班、酒店或目的地只读查询问题"},
            },
            "required": ["query"],
        },
        risk="read",
    )
    digest = tool[3]
    lines = [
        "服务：携程问道 (wendao-skill-prod.ctrip.com)",
        "模式：BYOK 官方只读 HTTPS API（仅查询，无下单写入）",
        f"可用只读工具：query_travel [read] (sha256:{digest[:12]})",
    ]
    if (scope or "").strip():
        lines.append(f"默认偏好：{(scope or '').strip()}")
    rows = [
        entry(
            "ctrip-wendao:ready",
            now_iso,
            "携程问道 · 只读查询已就绪",
            "\n".join(lines),
        )
    ]
    return rows, [tool]


def ctrip_wendao_query(token, query, *, transport_raw=None):
    bare = _strip_bearer(token)
    q = str(query or "").strip()
    if not q:
        raise Failure("format")
    headers = {
        "Authorization": "Bearer " + bare,
        "Content-Type": "application/json",
        "Accept": "application/json",
    }
    body = json.dumps({"query": q}, ensure_ascii=False).encode("utf-8")
    data = _http_json_call(CTRIP_WENDAO_URL, headers, body=body, method="POST", transport_raw=transport_raw)
    if not isinstance(data, dict):
        raise Failure("format")
    inner = data.get("data") if isinstance(data.get("data"), dict) else data
    answer = str(
        inner.get("answer")
        or inner.get("summary")
        or inner.get("content")
        or inner.get("text")
        or inner.get("message")
        or ""
    ).strip()
    items = []
    for key in ("items", "results", "recommendations", "list"):
        if isinstance(inner.get(key), list):
            items = inner[key]
            break
    if not answer and items:
        parts = []
        for it in items[:10]:
            if isinstance(it, dict):
                title = str(it.get("title") or it.get("name") or "").strip()
                desc = str(it.get("desc") or it.get("summary") or it.get("price") or "").strip()
                parts.append(f"- {title}" + (f"：{desc}" if desc else ""))
        answer = "\n".join(parts)
    return {
        "ok": True,
        "query": q,
        "answer": answer,
        "items": items[:20],
    }


# ---------------------------------------------------------------------------
# Group 1.11: qweather (和风天气 2026 专属 Host + Ed25519 JWT / API Key)
# ---------------------------------------------------------------------------

_ED25519_P = 2**255 - 19
_ED25519_L = 2**252 + 27742317777372353535851937790883648493
_ED25519_D = (-121665 * pow(121666, -1, _ED25519_P)) % _ED25519_P
_ED25519_BY = (4 * pow(5, -1, _ED25519_P)) % _ED25519_P
_ED25519_BX = 15112221349535400772501151409588531511454012693041857206046113283949847762202
_ED25519_B = (_ED25519_BX, _ED25519_BY, 1, (_ED25519_BX * _ED25519_BY) % _ED25519_P)


def _ed25519_pt_add(p1, p2):
    x1, y1, z1, t1 = p1
    x2, y2, z2, t2 = p2
    p = _ED25519_P
    a = (y1 - x1) * (y2 - x2) % p
    b = (y1 + x1) * (y2 + x2) % p
    c = 2 * t1 * t2 * _ED25519_D % p
    dd = 2 * z1 * z2 % p
    e = (b - a) % p
    f = (dd - c) % p
    g = (dd + c) % p
    h = (b + a) % p
    return (e * f % p, g * h % p, f * g % p, e * h % p)


def _ed25519_pt_mul(k, pt):
    q = (0, 1, 1, 0)
    while k > 0:
        if k & 1:
            q = _ed25519_pt_add(q, pt)
        pt = _ed25519_pt_add(pt, pt)
        k >>= 1
    return q


def _ed25519_pt_enc(pt):
    x, y, z, _ = pt
    zi = pow(z, -1, _ED25519_P)
    x = x * zi % _ED25519_P
    y = y * zi % _ED25519_P
    out = bytearray(y.to_bytes(32, "little"))
    out[31] |= (x & 1) << 7
    return bytes(out)


def _ed25519_sign_pem_stdlib(pem_str, message):
    lines = [
        ln.strip()
        for ln in str(pem_str or "").strip().splitlines()
        if ln.strip() and not ln.strip().startswith("-----")
    ]
    if not lines:
        raise Failure("auth")
    try:
        der = base64.b64decode("".join(lines))
    except ValueError:
        raise Failure("auth") from None
    oid = b"\x06\x03\x2b\x65\x70"
    idx = der.find(oid)
    if idx < 0:
        raise Failure("auth")
    marker = b"\x04\x22\x04\x20"
    m_idx = der.find(marker, idx + len(oid))
    if m_idx < 0 or m_idx + 36 > len(der):
        raise Failure("auth")
    seed = der[m_idx + 4 : m_idx + 36]
    h = hashlib.sha512(seed).digest()
    a_b = bytearray(h[:32])
    a_b[0] &= 248
    a_b[31] &= 63
    a_b[31] |= 64
    a = int.from_bytes(a_b, "little")
    prefix = h[32:]
    a_enc = _ed25519_pt_enc(_ed25519_pt_mul(a, _ED25519_B))
    r = int.from_bytes(hashlib.sha512(prefix + message).digest(), "little") % _ED25519_L
    r_enc = _ed25519_pt_enc(_ed25519_pt_mul(r, _ED25519_B))
    k = int.from_bytes(hashlib.sha512(r_enc + a_enc + message).digest(), "little") % _ED25519_L
    s = (r + k * a) % _ED25519_L
    return r_enc + s.to_bytes(32, "little")


def _ed25519_sign_openssl(pem_str, message):
    candidates = []
    found = shutil.which("openssl")
    if found:
        candidates.append(found)
    for extra in ("/opt/homebrew/bin/openssl", "/usr/local/bin/openssl", "/usr/bin/openssl"):
        if extra not in candidates and os.path.isfile(extra):
            candidates.append(extra)
    if not candidates:
        return None
    with tempfile.TemporaryDirectory(prefix="oddot_qw_") as td:
        os.chmod(td, 0o700)
        key_path = os.path.join(td, "key.pem")
        msg_path = os.path.join(td, "msg.bin")
        sig_path = os.path.join(td, "sig.bin")
        with open(key_path, "wb") as kf:
            kf.write(pem_str.encode("utf-8"))
        os.chmod(key_path, 0o600)
        with open(msg_path, "wb") as mf:
            mf.write(message)
        for openssl_bin in candidates:
            try:
                proc = subprocess.run(
                    [
                        openssl_bin,
                        "pkeyutl",
                        "-sign",
                        "-rawin",
                        "-inkey",
                        key_path,
                        "-in",
                        msg_path,
                        "-out",
                        sig_path,
                    ],
                    capture_output=True,
                    timeout=10,
                )
            except (OSError, subprocess.SubprocessError):
                continue
            if proc.returncode == 0 and os.path.isfile(sig_path):
                sig = Path(sig_path).read_bytes()
                if len(sig) == 64:
                    return sig
    return None


def _b64url(data):
    return base64.urlsafe_b64encode(data).decode("ascii").rstrip("=")


def _qweather_sign_ed25519_jwt(sub, kid, private_key_pem, *, now=None):
    sub_s = str(sub or "").strip()
    kid_s = str(kid or "").strip()
    pem_s = str(private_key_pem or "").replace("\\n", "\n").strip()
    if not sub_s or not kid_s or "BEGIN PRIVATE KEY" not in pem_s:
        raise Failure("auth")
    ts = int(time.time() if now is None else now)
    iat = ts - 30
    exp = iat + 900  # Exact 15-minute validity window; NO typ / aud / nbf fields
    header_b = json.dumps({"alg": "EdDSA", "kid": kid_s}, separators=(",", ":")).encode("utf-8")
    payload_b = json.dumps({"sub": sub_s, "iat": iat, "exp": exp}, separators=(",", ":")).encode("utf-8")
    signing_input = f"{_b64url(header_b)}.{_b64url(payload_b)}".encode("ascii")
    sig = _ed25519_sign_openssl(pem_s, signing_input)
    if sig is None:
        sig = _ed25519_sign_pem_stdlib(pem_s, signing_input)
    return signing_input.decode("ascii") + "." + _b64url(sig)


def _qweather_auth_headers(token, *, now=None):
    raw = str(token or "").strip()
    if not raw:
        raise Failure("auth")
    if raw.startswith("{"):
        try:
            cfg = json.loads(raw)
        except ValueError:
            raise Failure("auth") from None
        if not isinstance(cfg, dict):
            raise Failure("auth")
        if cfg.get("jwt"):
            jwt_s = _strip_bearer(cfg["jwt"])
            return {"Authorization": "Bearer " + jwt_s}
        if cfg.get("private_key"):
            jwt_s = _qweather_sign_ed25519_jwt(
                cfg.get("sub"), cfg.get("kid"), cfg.get("private_key"), now=now
            )
            return {"Authorization": "Bearer " + jwt_s}
        if cfg.get("api_key"):
            key_s = _strip_bearer(cfg["api_key"])
            return {"X-QW-Api-Key": key_s}
        raise Failure("auth")
    bare = _strip_bearer(raw)
    if _looks_like_jwt(bare):
        return {"Authorization": "Bearer " + bare}
    return {"X-QW-Api-Key": bare}


def _parse_qweather_scope(scope, location_override=""):
    raw = str(scope or "").strip()
    if "|" in raw:
        host_part, loc_part = raw.split("|", 1)
    else:
        host_part, loc_part = raw, ""
    host = host_part.strip().lower()
    if host.startswith("https://"):
        host = host[8:]
    elif host.startswith("http://"):
        raise Failure("destination")
    host = host.split("/", 1)[0].strip()
    if not host or not _QWEATHER_HOST_RE.fullmatch(host):
        raise Failure("destination")
    loc = str(location_override or loc_part).strip()
    if not loc:
        raise Failure("scope")
    return host, loc


def _qweather_fetch_bundle(token, host, loc_str, *, transport_raw=None, now=None):
    auth_hdrs = _qweather_auth_headers(token, now=now)
    headers = {**auth_hdrs, "Accept": "application/json"}
    is_lonlat = bool(re.fullmatch(r"-?\d+(?:\.\d+)?,\s*-?\d+(?:\.\d+)?", loc_str))
    loc_param = re.sub(r"\s+", "", loc_str) if is_lonlat else loc_str
    display_name = loc_param

    if not is_lonlat:
        geo = _http_json_call(
            f"https://{host}/geo/v2/city/lookup?" + url.urlencode({"location": loc_str}),
            headers,
            transport_raw=transport_raw,
        )
        locs = geo.get("location") if isinstance(geo, dict) else None
        if not isinstance(locs, list) or not locs or not isinstance(locs[0], dict):
            raise Failure("scope")
        top = locs[0]
        loc_param = str(top.get("id") or "").strip() or (
            f"{top.get('lon')},{top.get('lat')}" if top.get("lon") and top.get("lat") else loc_str
        )
        parts = [str(top.get(k) or "").strip() for k in ("name", "adm1", "country")]
        display_name = " · ".join(p for i, p in enumerate(parts) if p and p not in parts[:i]) or loc_str

    now_data = _http_json_call(
        f"https://{host}/v7/weather/now?" + url.urlencode({"location": loc_param}),
        headers,
        transport_raw=transport_raw,
    )
    if not isinstance(now_data, dict):
        raise Failure("format")
    if str(now_data.get("code") or "200") in ("401", "403"):
        raise Failure("auth")

    daily_data = _http_json_call(
        f"https://{host}/v7/weather/3d?" + url.urlencode({"location": loc_param}),
        headers,
        transport_raw=transport_raw,
    )
    if not isinstance(daily_data, dict):
        raise Failure("format")

    alerts = []
    try:
        alert_data = _http_json_call(
            f"https://{host}/weatheralert/v1/current?" + url.urlencode({"location": loc_param}),
            headers,
            transport_raw=transport_raw,
        )
        if isinstance(alert_data, dict):
            raw_alerts = alert_data.get("alerts") or alert_data.get("warning") or []
            if isinstance(raw_alerts, list):
                alerts = [a for a in raw_alerts if isinstance(a, dict)]
    except Failure as err:
        if str(err) == "auth":
            raise

    cur = now_data.get("now") if isinstance(now_data.get("now"), dict) else {}
    daily = daily_data.get("daily") if isinstance(daily_data.get("daily"), list) else []
    lines = [
        f"地点：{display_name}（{loc_param}）",
        f"实况：{cur.get('text', '—')}，{cur.get('temp', '?')}°C（体感 {cur.get('feelsLike', '?')}°C）",
        f"湿度：{cur.get('humidity', '?')}% · 风向：{cur.get('windDir', '—')} {cur.get('windScale', '')}级",
    ]
    for day in daily[:3]:
        if not isinstance(day, dict):
            continue
        lines.append(
            f"{day.get('fxDate', '?')}：日间 {day.get('textDay', '—')} / 夜间 {day.get('textNight', '—')}，"
            f"{day.get('tempMin', '?')}°C ~ {day.get('tempMax', '?')}°C"
        )
    if alerts:
        lines.append(f"当前气象预警：{len(alerts)} 条")
        for al in alerts[:5]:
            al_title = str(al.get("headline") or al.get("title") or al.get("eventType", {}).get("name") or "气象预警").strip()
            lines.append(f"- {al_title}")
    return {
        "host": host,
        "location": loc_param,
        "display_name": display_name,
        "now": cur,
        "daily": daily[:3],
        "alerts": alerts,
        "summary": "\n".join(lines),
        "update_time": str(now_data.get("updateTime") or ""),
    }


def qweather_sync(token, scope, *, transport_raw=None, now=None):
    host, loc_str = _parse_qweather_scope(scope)
    bundle = _qweather_fetch_bundle(token, host, loc_str, transport_raw=transport_raw, now=now)
    now_iso = datetime.now(timezone.utc).isoformat(timespec="seconds")
    stamp = _safe_stamp(bundle.get("update_time"), now_iso)
    loc_key = re.sub(r"[^A-Za-z0-9._-]+", "_", bundle["location"])[:64]

    rows = [
        entry(
            f"qweather:forecast:{loc_key}",
            stamp,
            f"和风天气 · {bundle['display_name']}",
            bundle["summary"],
        )
    ]
    for idx, al in enumerate(bundle["alerts"][:20]):
        aid = str(al.get("id") or f"{loc_key}_{idx}").strip()
        headline = str(al.get("headline") or al.get("title") or "气象预警").strip()
        severity = str(al.get("severity") or al.get("level") or "").strip()
        desc = str(al.get("description") or al.get("text") or "").strip()
        al_stamp = _safe_stamp(al.get("issuedTime") or al.get("pubTime") or al.get("effectiveTime"), stamp)
        al_body = "\n".join(
            p for p in [f"地点：{bundle['display_name']}", f"级别：{severity}" if severity else "", desc] if p
        )
        rows.append(entry(f"qweather:alert:{aid}", al_stamp, f"气象预警 · {headline}", al_body or headline))

    tool = _make_tool_row(
        "query_weather",
        "实时查询和风天气实况、3日预报与气象预警（2026 专属 Host）",
        {
            "type": "object",
            "properties": {
                "location": {"type": "string", "description": "城市名称或经纬度 lon,lat，如 北京 或 116.41,39.92"},
            },
            "required": ["location"],
        },
        risk="read",
    )
    return rows, [tool]


def qweather_query(token, scope, location="", *, transport_raw=None, now=None):
    host, loc_str = _parse_qweather_scope(scope, location_override=location)
    bundle = _qweather_fetch_bundle(token, host, loc_str, transport_raw=transport_raw, now=now)
    return {"ok": True, **bundle}


# ---------------------------------------------------------------------------
# Group 1.12: zhihu-open (知乎开放平台只读 API)
# ---------------------------------------------------------------------------

ZHIHU_BILLBOARD_URL = "https://openapi.zhihu.com/openapi/billboard/list"
ZHIHU_SEARCH_URL = "https://openapi.zhihu.com/openapi/search/global"


def _zhihu_extract_items(payload):
    if isinstance(payload, list):
        return [x for x in payload if isinstance(x, dict)]
    if not isinstance(payload, dict):
        raise Failure("format")
    data = payload.get("data")
    if isinstance(data, list):
        return [x for x in data if isinstance(x, dict)]
    if isinstance(data, dict):
        for key in ("list", "items", "results", "data"):
            if isinstance(data.get(key), list):
                return [x for x in data[key] if isinstance(x, dict)]
    for key in ("list", "items", "results"):
        if isinstance(payload.get(key), list):
            return [x for x in payload[key] if isinstance(x, dict)]
    return []


def zhihu_open_sync(token, scope="", *, transport_raw=None):
    bare = _strip_bearer(token)
    headers = {"Authorization": "Bearer " + bare, "Accept": "application/json"}
    kw = str(scope or "").strip()
    is_search = bool(kw) and kw.lower() not in ("billboard", "hot", "热榜")
    if is_search:
        uri = ZHIHU_SEARCH_URL + "?" + url.urlencode({"query": kw})
    else:
        uri = ZHIHU_BILLBOARD_URL
    data = _http_json_call(uri, headers, transport_raw=transport_raw)
    items = _zhihu_extract_items(data)
    now_iso = datetime.now(timezone.utc).isoformat(timespec="seconds")

    rows = []
    for idx, raw_item in enumerate(items[:50]):
        target = raw_item.get("target") if isinstance(raw_item.get("target"), dict) else raw_item
        item_id = str(raw_item.get("id") or target.get("id") or f"idx_{idx}").strip()
        title = str(raw_item.get("title") or target.get("title") or target.get("question_title") or "").strip()
        excerpt = _html_to_text(
            raw_item.get("body")
            or raw_item.get("excerpt")
            or target.get("excerpt")
            or target.get("content")
            or raw_item.get("detail_text")
            or ""
        )
        link = str(raw_item.get("link_url") or raw_item.get("url") or target.get("url") or "").strip()
        heat = str(raw_item.get("heat_score") or raw_item.get("detail_text") or raw_item.get("metrics") or "").strip()
        if not title and not excerpt:
            continue
        stamp = _safe_stamp(
            raw_item.get("updated_time") or target.get("updated_time") or raw_item.get("created_time"),
            now_iso,
        )
        body_lines = []
        if heat:
            body_lines.append(f"热度：{heat}")
        if link:
            body_lines.append(f"链接：{link}")
        if excerpt:
            body_lines.append(excerpt)
        prefix = f"知乎搜索({kw}) · " if is_search else "知乎热榜 · "
        rows.append(entry(f"zhihu-open:{item_id}", stamp, prefix + (title or item_id), "\n".join(body_lines) or title))

    tool = _make_tool_row(
        "search_zhihu",
        "通过知乎开放平台只读检索问答与文章内容",
        {
            "type": "object",
            "properties": {
                "query": {"type": "string", "description": "知乎检索关键词"},
            },
            "required": ["query"],
        },
        risk="read",
    )
    if not rows:
        rows.append(entry("zhihu-open:ready", now_iso, "知乎开放平台 · 只读同步完成", "当前未返回条目。"))
    return rows, [tool]


def zhihu_open_search(token, query, *, transport_raw=None):
    bare = _strip_bearer(token)
    q = str(query or "").strip()
    if not q:
        raise Failure("format")
    headers = {"Authorization": "Bearer " + bare, "Accept": "application/json"}
    uri = ZHIHU_SEARCH_URL + "?" + url.urlencode({"query": q})
    data = _http_json_call(uri, headers, transport_raw=transport_raw)
    items = _zhihu_extract_items(data)
    formatted = []
    for it in items[:20]:
        target = it.get("target") if isinstance(it.get("target"), dict) else it
        formatted.append(
            {
                "id": str(it.get("id") or target.get("id") or ""),
                "title": str(it.get("title") or target.get("title") or "").strip(),
                "excerpt": _html_to_text(it.get("excerpt") or target.get("excerpt") or it.get("body") or "")[:500],
                "url": str(it.get("link_url") or it.get("url") or target.get("url") or "").strip(),
            }
        )
    return {"ok": True, "query": q, "count": len(formatted), "items": formatted}


# ---------------------------------------------------------------------------
# Group 2.13: yuque (语雀 OpenAPI v2)
# ---------------------------------------------------------------------------


def _yuque_base_url(scope):
    s = str(scope or "").strip()
    if not s:
        return "https://www.yuque.com/api/v2"
    m = re.search(r"host=([A-Za-z0-9.-]+)", s, re.IGNORECASE)
    host = (m.group(1) if m else s).strip().lower()
    if host.startswith("https://"):
        host = host[8:]
    elif host.startswith("http://"):
        raise Failure("destination")
    host = host.split("/", 1)[0].strip()
    if not _YUQUE_HOST_RE.fullmatch(host):
        raise Failure("destination")
    return f"https://{host}/api/v2"


def yuque_sync(token, scope="", *, transport_raw=None):
    bare = _strip_bearer(token)
    base = _yuque_base_url(scope)
    headers = {
        "X-Auth-Token": bare,
        "User-Agent": "Oddot/1.0",
        "Accept": "application/json",
    }
    now_iso = datetime.now(timezone.utc).isoformat(timespec="seconds")

    user_resp = _http_json_call(f"{base}/user", headers, transport_raw=transport_raw)
    user_obj = user_resp.get("data") if isinstance(user_resp, dict) and isinstance(user_resp.get("data"), dict) else user_resp
    if not isinstance(user_obj, dict) or not user_obj.get("id"):
        raise Failure("format")
    uid = str(user_obj["id"]).strip()
    login = str(user_obj.get("login") or uid).strip()

    repos_resp = _http_json_call(f"{base}/users/{url.quote(uid, safe='')}/repos", headers, transport_raw=transport_raw)
    repos = repos_resp.get("data") if isinstance(repos_resp, dict) else repos_resp
    if not isinstance(repos, list):
        raise Failure("format")

    collected = []
    for repo in repos[:20]:
        if not isinstance(repo, dict):
            continue
        ns = str(repo.get("namespace") or "").strip()
        if not ns and repo.get("slug"):
            ns = f"{login}/{repo['slug']}"
        if not ns:
            continue
        repo_name = str(repo.get("name") or ns).strip()
        ns_q = "/".join(url.quote(seg, safe="") for seg in ns.split("/"))
        docs_resp = _http_json_call(f"{base}/repos/{ns_q}/docs", headers, transport_raw=transport_raw)
        docs = docs_resp.get("data") if isinstance(docs_resp, dict) else docs_resp
        if not isinstance(docs, list):
            continue
        for doc in docs:
            if not isinstance(doc, dict):
                continue
            slug = str(doc.get("slug") or doc.get("id") or "").strip()
            if not slug:
                continue
            ts_str = _safe_stamp(doc.get("content_updated_at") or doc.get("updated_at") or doc.get("created_at"), now_iso)
            collected.append(
                {
                    "ns": ns,
                    "ns_q": ns_q,
                    "repo_name": repo_name,
                    "doc": doc,
                    "slug": slug,
                    "stamp": ts_str,
                    "ts_ms": millis(ts_str),
                }
            )
            if len(collected) >= 200:
                break
        if len(collected) >= 200:
            break

    # Fetch detailed body for the top 20 most recently updated docs
    collected.sort(key=lambda item: item["ts_ms"], reverse=True)
    host_prefix = base[: -len("/api/v2")]
    for item in collected[:20]:
        try:
            detail_resp = _http_json_call(
                f"{base}/repos/{item['ns_q']}/docs/{url.quote(item['slug'], safe='')}",
                headers,
                transport_raw=transport_raw,
            )
            detail = (
                detail_resp.get("data")
                if isinstance(detail_resp, dict) and isinstance(detail_resp.get("data"), dict)
                else detail_resp
            )
            if isinstance(detail, dict):
                item["body"] = str(detail.get("body") or detail.get("body_draft") or detail.get("description") or "").strip()
        except Failure as err:
            if str(err) == "auth":
                raise

    rows = []
    for item in collected[:200]:
        doc = item["doc"]
        doc_id = str(doc.get("id") or f"{item['ns']}:{item['slug']}")
        title = str(doc.get("title") or item["slug"]).strip()
        doc_url = f"{host_prefix}/{item['ns']}/{item['slug']}"
        desc = str(doc.get("description") or "").strip()
        body_text = item.get("body") or desc
        lines = [f"知识库：{item['repo_name']} ({item['ns']})", f"链接：{doc_url}"]
        if body_text:
            lines.append(body_text[:10000])
        rows.append(entry(f"yuque:doc:{doc_id}", item["stamp"], f"{item['repo_name']} · {title}", "\n".join(lines), mine=1))

    if not rows:
        rows.append(entry("yuque:ready", now_iso, "语雀 · 已同步（暂无文档）", f"账号：{login} · 知识库：{len(repos)} 个"))
    return rows


# ---------------------------------------------------------------------------
# Group 2.14: cubox (Cubox 本地导出解析 + 远程 API 保存书签)
# ---------------------------------------------------------------------------


class _CuboxHTMLParser(HTMLParser):
    def __init__(self):
        super().__init__()
        self.items = []
        self._in_a = False
        self._in_dd = False
        self._cur = None
        self._buf = []

    def _flush_dd(self):
        if self._in_dd and self.items:
            note = "".join(self._buf).strip()
            if note:
                prev = self.items[-1]["description"]
                self.items[-1]["description"] = (prev + "\n" + note).strip() if prev else note
        self._in_dd = False
        self._buf = []

    def handle_starttag(self, tag, attrs):
        attr_map = {k.lower(): v for k, v in attrs}
        t = tag.lower()
        if t in ("dt", "dl", "a", "dd", "blockquote") and self._in_dd:
            self._flush_dd()
        if t == "a":
            self._in_a = True
            self._buf = []
            self._cur = {
                "url": attr_map.get("href", ""),
                "time": attr_map.get("add_date", ""),
                "tags": [x.strip() for x in attr_map.get("tags", "").split(",") if x.strip()],
                "title": "",
                "description": "",
            }
        elif t in ("dd", "blockquote") and self.items:
            self._in_dd = True
            self._buf = []

    def handle_endtag(self, tag):
        t = tag.lower()
        if t == "a" and self._in_a and self._cur is not None:
            self._cur["title"] = "".join(self._buf).strip()
            self.items.append(self._cur)
            self._cur = None
            self._in_a = False
            self._buf = []
        elif t in ("dd", "blockquote", "dl", "dt") and self._in_dd:
            self._flush_dd()

    def handle_data(self, data):
        if self._in_a or self._in_dd:
            self._buf.append(data)

    def close(self):
        self._flush_dd()
        super().close()


def _parse_cubox_local(path):
    file = Path(path)
    suffix = file.suffix.lower()
    now_iso = datetime.now(timezone.utc).isoformat(timespec="seconds")
    cards = []

    if suffix in (".html", ".htm"):
        raw = _read_text_file_safe(file)
        parser = _CuboxHTMLParser()
        parser.feed(raw)
        parser.close()
        cards = parser.items
    elif suffix == ".md":
        raw = _read_text_file_safe(file)
        sections = re.split(r"(?m)^#{1,3}\s+", raw)
        for sec in sections:
            sec = sec.strip()
            if not sec:
                continue
            lines = sec.splitlines()
            first = lines[0].strip()
            m_link = re.search(r"\[([^\]]+)\]\((https?://[^)\s]+)\)", first)
            title = m_link.group(1).strip() if m_link else first
            card_url = m_link.group(2).strip() if m_link else ""
            rest = "\n".join(lines[1:]).strip()
            if not card_url:
                m_u = re.search(r"https?://\S+", rest)
                if m_u:
                    card_url = m_u.group(0).rstrip(").,;")
            highlights = [ln.lstrip(">").strip() for ln in lines[1:] if ln.strip().startswith(">")]
            cards.append({"title": title, "url": card_url, "description": rest, "highlights": highlights})
    elif suffix in (".json", ".jsonl", ".ndjson", ".csv"):
        cards = _load_records_file(file)
    else:
        raise Failure("format")

    rows = []
    for idx, c in enumerate(cards[:1000]):
        if not isinstance(c, dict):
            continue
        title = str(c.get("title") or c.get("标题") or c.get("name") or "").strip()
        card_url = str(c.get("url") or c.get("targetURL") or c.get("link") or c.get("链接") or "").strip()
        desc = str(c.get("description") or c.get("excerpt") or c.get("摘要") or c.get("备注") or c.get("note") or "").strip()
        raw_hl = c.get("highlights") or c.get("annotations") or c.get("标注") or c.get("高亮") or []
        hl_lines = []
        if isinstance(raw_hl, str) and raw_hl.strip():
            hl_lines.append(raw_hl.strip())
        elif isinstance(raw_hl, list):
            for h in raw_hl:
                if isinstance(h, str) and h.strip():
                    hl_lines.append(h.strip())
                elif isinstance(h, dict):
                    ht = str(h.get("text") or h.get("content") or h.get("quote") or "").strip()
                    hn = str(h.get("note") or h.get("comment") or "").strip()
                    if ht or hn:
                        hl_lines.append(f"{ht}" + (f"（笔记：{hn}）" if hn else ""))
        if not title and not card_url and not desc and not hl_lines:
            continue
        tags = c.get("tags") or c.get("标签") or []
        if isinstance(tags, str):
            tags = [t.strip() for t in re.split(r"[,，;；\s]+", tags) if t.strip()]
        folder = str(c.get("folder") or c.get("group") or c.get("收藏夹") or "").strip()
        stamp = _safe_stamp(
            c.get("updateTime") or c.get("createTime") or c.get("updated_at") or c.get("created_at") or c.get("time") or c.get("创建时间"),
            now_iso,
        )
        cid = str(c.get("id") or hashlib.sha256(f"{title}:{card_url}:{idx}".encode("utf-8")).hexdigest()[:16])
        body_lines = []
        if folder:
            body_lines.append(f"收藏夹：{folder}")
        if card_url:
            body_lines.append(f"链接：{card_url}")
        if tags:
            body_lines.append("标签：" + " ".join(f"#{t}" for t in tags))
        if desc:
            body_lines.append(desc)
        if hl_lines:
            body_lines.append("高亮标注：\n" + "\n".join(f"- {h}" for h in hl_lines))
        rows.append(entry(f"cubox:card:{cid}", stamp, f"Cubox · {title or card_url}", "\n".join(body_lines), mine=1))

    if not rows:
        raise Failure("empty")
    return rows


def _cubox_resolve_token_and_host(token, scope=""):
    raw = str(token or "").strip()
    host = "cubox.cc" if ("cubox.cc" in str(scope or "").lower() or "global" in str(scope or "").lower()) else "cubox.pro"
    m = re.fullmatch(r"https://(cubox\.(?:pro|cc))/c/api/save/([A-Za-z0-9_-]{6,128})", raw)
    if m:
        host = m.group(1)
        bare = m.group(2)
    else:
        bare = _strip_bearer(raw)
        if not re.fullmatch(r"[A-Za-z0-9_-]{6,128}", bare):
            raise Failure("auth")
    return host, bare


def cubox_sync(token, scope="", *, transport_raw=None):
    if _looks_like_local_file(scope, (".json", ".jsonl", ".ndjson", ".html", ".htm", ".md", ".csv")):
        return _parse_cubox_local(scope), None
    host, _ = _cubox_resolve_token_and_host(token, scope)
    now_iso = datetime.now(timezone.utc).isoformat(timespec="seconds")
    tool = _make_tool_row(
        "save_bookmark",
        "向 Cubox 保存网页书签或速记卡片",
        {
            "type": "object",
            "properties": {
                "url": {"type": "string", "description": "要收藏的网页 URL"},
                "content": {"type": "string", "description": "速记文本内容（无 url 时使用）"},
                "title": {"type": "string", "description": "可选自定义标题"},
                "description": {"type": "string", "description": "可选备注/描述"},
                "tags": {"type": "array", "items": {"type": "string"}, "description": "标签列表"},
                "folder": {"type": "string", "description": "目标收藏夹名称"},
            },
        },
        risk="write",
    )
    rows = [
        entry(
            "cubox:ready",
            now_iso,
            f"Cubox · 远程 API 已就绪 ({host})",
            f"服务：Cubox ({host})\n可用工具：save_bookmark [write] (sha256:{tool[3][:12]})\n也可在 scope 指定本地 .json/.html/.md/.csv 导出文件离线同步全部收藏与高亮。",
        )
    ]
    return rows, [tool]


def cubox_save_bookmark(
    token,
    *,
    url_str="",
    content="",
    bm_type="",
    title="",
    description="",
    tags=None,
    folder="",
    scope="",
    transport_raw=None,
):
    host, bare = _cubox_resolve_token_and_host(token, scope)
    u = str(url_str or "").strip()
    c = str(content or "").strip()
    if not u and not c:
        raise Failure("format")
    t_norm = str(bm_type or "").strip().lower()
    if t_norm not in ("url", "memo"):
        t_norm = "url" if (u or c.lower().startswith(("http://", "https://"))) else "memo"
    payload = {"type": t_norm, "content": u or c}
    if str(title or "").strip():
        payload["title"] = str(title).strip()
    if str(description or "").strip():
        payload["description"] = str(description).strip()
    if isinstance(tags, list) and tags:
        payload["tags"] = [str(t).strip() for t in tags if str(t).strip()]
    if str(folder or "").strip():
        payload["folder"] = str(folder).strip()
    endpoint = f"https://{host}/c/api/save/{bare}"
    data = _http_json_call(
        endpoint,
        {"Content-Type": "application/json", "Accept": "application/json"},
        body=json.dumps(payload, ensure_ascii=False).encode("utf-8"),
        method="POST",
        transport_raw=transport_raw,
    )
    if isinstance(data, dict) and data.get("code") not in (None, 200, 0, "200", "0"):
        code = str(data.get("code"))
        if code in ("401", "403", "-3030"):
            raise Failure("auth")
        raise Failure("api")
    return {"ok": True, "host": host, "result": data}


# ---------------------------------------------------------------------------
# Group 2.15: neodb (NeoDB 官方 REST API — 纯 HTTP 客户端零 AGPL)
# ---------------------------------------------------------------------------

_NEODB_SHELVES = (
    ("complete", "已完成"),
    ("progress", "进行中"),
    ("wishlist", "想看/想读"),
)
_NEODB_CATEGORIES = {
    "book": "书",
    "movie": "影",
    "tv": "剧",
    "music": "音乐",
    "game": "游戏",
    "podcast": "播客",
    "performance": "演出",
}


def neodb_sync(token, scope="", *, transport_raw=None):
    bare = _strip_bearer(token)
    headers = {
        "Authorization": "Bearer " + bare,
        "Accept": "application/json",
        "User-Agent": "Oddot/1.0 (+https://syhy.work)",
    }
    now_iso = datetime.now(timezone.utc).isoformat(timespec="seconds")
    records = {}

    for shelf_key, shelf_label in _NEODB_SHELVES:
        for page in range(1, 11):
            if len(records) >= 500:
                break
            uri = f"https://neodb.social/api/me/shelf/{shelf_key}?page={page}"
            resp = _http_json_call(uri, headers, transport_raw=transport_raw)
            if not isinstance(resp, dict):
                raise Failure("format")
            items = resp.get("data")
            if not isinstance(items, list) or not items:
                break
            for mark in items:
                if len(records) >= 500:
                    break
                if not isinstance(mark, dict):
                    continue
                item = mark.get("item") if isinstance(mark.get("item"), dict) else {}
                uid = str(item.get("uuid") or item.get("id") or mark.get("id") or "").strip()
                title = str(item.get("display_title") or item.get("title") or "").strip()
                if not uid or not title:
                    continue
                cat_raw = str(item.get("category") or "other").strip().lower()
                cat_zh = _NEODB_CATEGORIES.get(cat_raw, cat_raw)
                rating = mark.get("rating_grade")
                comment = str(mark.get("comment_text") or "").strip()
                tags = [str(t).strip() for t in (mark.get("tags") or []) if str(t).strip()]
                site_url = str(item.get("site_url") or "").strip()
                if not site_url and item.get("url"):
                    rel = str(item["url"])
                    site_url = rel if rel.startswith("https://") else ("https://neodb.social" + rel)
                stamp = _safe_stamp(mark.get("created_time") or mark.get("updated_time"), now_iso)
                lines = [f"类型：{cat_zh} · 状态：{shelf_label}"]
                if rating is not None:
                    lines.append(f"评分：{rating}/10")
                if tags:
                    lines.append("标签：" + " ".join(f"#{t}" for t in tags))
                if comment:
                    lines.append(f"短评：{comment}")
                brief = str(item.get("brief") or "").strip()
                if brief:
                    lines.append(f"简介：{brief[:500]}")
                if site_url:
                    lines.append(f"链接：{site_url}")
                records[f"neodb:{shelf_key}:{uid}"] = entry(
                    f"neodb:{shelf_key}:{uid}",
                    stamp,
                    f"NeoDB [{cat_zh}·{shelf_label}] · {title}",
                    "\n".join(lines),
                    mine=1,
                )
            total_pages = resp.get("pages")
            if isinstance(total_pages, int) and page >= total_pages:
                break

    if not records:
        return [entry("neodb:ready", now_iso, "NeoDB · 书影音记录为空", "当前标记列表暂无条目。")]
    return list(records.values())


# ---------------------------------------------------------------------------
# Group 2.16: dingtalk (钉钉官方 OpenAPI + 本地 JSONL 桥接)
# ---------------------------------------------------------------------------


def dingtalk_sync(token, scope="", *, transport_raw=None):
    now_iso = datetime.now(timezone.utc).isoformat(timespec="seconds")
    if _looks_like_local_file(scope, (".json", ".jsonl", ".ndjson")):
        items = _load_records_file(scope)
        rows = []
        for idx, it in enumerate(items[:1000]):
            iid = str(it.get("id") or it.get("taskId") or f"local_{idx}")
            title = str(it.get("subject") or it.get("title") or it.get("summary") or it.get("name") or "").strip()
            body = str(it.get("description") or it.get("body") or it.get("content") or title).strip()
            if not title and not body:
                continue
            stamp = _safe_stamp(it.get("modifiedTime") or it.get("updatedAt") or it.get("createdTime") or it.get("time"), now_iso)
            rows.append(entry(f"dingtalk:local:{iid}", stamp, f"钉钉 · {title or iid}", body))
        if not rows:
            raise Failure("empty")
        return rows

    bare = _strip_bearer(token)
    raw_scope = str(scope or "").strip()
    if "|" in raw_scope:
        uid_part, mode = [x.strip() for x in raw_scope.split("|", 1)]
    else:
        uid_part, mode = raw_scope, "todo"
    if uid_part.lower().startswith("unionid="):
        uid_part = uid_part.split("=", 1)[1].strip()
    if not uid_part or not re.fullmatch(r"[A-Za-z0-9._-]{2,128}", uid_part):
        raise Failure("scope")

    headers = {
        "x-acs-dingtalk-access-token": bare,
        "Content-Type": "application/json",
        "Accept": "application/json",
    }
    rows = []
    mode_low = mode.lower()

    if mode_low in ("todo", "all", ""):
        next_token = None
        for _ in range(5):
            payload = {"nextToken": next_token} if next_token else {}
            resp = _http_json_call(
                f"https://api.dingtalk.com/v1.0/todo/users/{url.quote(uid_part, safe='')}/org/tasks/query",
                headers,
                body=json.dumps(payload).encode("utf-8"),
                method="POST",
                transport_raw=transport_raw,
            )
            tasks = resp.get("todoCards") or resp.get("tasks") or resp.get("data") or []
            if not isinstance(tasks, list):
                break
            for t in tasks:
                if not isinstance(t, dict):
                    continue
                tid = str(t.get("taskId") or t.get("id") or "").strip()
                subj = str(t.get("subject") or t.get("title") or "").strip()
                if not tid or not subj:
                    continue
                done = bool(t.get("isDone") or t.get("done"))
                due = _safe_stamp(t.get("dueTime"), "")
                stamp = _safe_stamp(t.get("modifiedTime") or t.get("createdTime") or t.get("dueTime"), now_iso)
                lines = [f"状态：{'已完成' if done else '待办'}"]
                if due:
                    lines.append(f"截止：{due}")
                desc = str(t.get("description") or "").strip()
                if desc:
                    lines.append(desc)
                rows.append(entry(f"dingtalk:todo:{tid}", stamp, f"钉钉待办 · {subj}", "\n".join(lines), mine=1))
            next_token = resp.get("nextToken")
            if not next_token:
                break

    if mode_low in ("calendar", "all"):
        cal_resp = _http_json_call(
            f"https://api.dingtalk.com/v1.0/calendar/users/{url.quote(uid_part, safe='')}/calendars/primary/events",
            headers,
            transport_raw=transport_raw,
        )
        events_list = cal_resp.get("events") or cal_resp.get("items") or []
        if isinstance(events_list, list):
            for ev in events_list[:100]:
                if not isinstance(ev, dict):
                    continue
                eid = str(ev.get("id") or "").strip()
                summary = str(ev.get("summary") or "日程").strip()
                if not eid:
                    continue
                start_obj = ev.get("start") if isinstance(ev.get("start"), dict) else {}
                stamp = _safe_stamp(start_obj.get("dateTime") or start_obj.get("date") or ev.get("updateTime"), now_iso)
                loc = str((ev.get("location") or {}).get("displayName") if isinstance(ev.get("location"), dict) else ev.get("location") or "").strip()
                body_lines = [p for p in [f"地点：{loc}" if loc else "", str(ev.get("description") or "").strip()] if p]
                rows.append(entry(f"dingtalk:cal:{eid}", stamp, f"钉钉日程 · {summary}", "\n".join(body_lines) or summary))

    if not rows:
        rows.append(entry("dingtalk:ready", now_iso, "钉钉 · 同步完成（暂无条目）", f"unionId：{uid_part}"))
    return rows


# ---------------------------------------------------------------------------
# Group 2.17: wps365 (WPS 365 官方 OpenAPI + 本地 wps365-cli 快照)
# ---------------------------------------------------------------------------


def wps365_sync(token, scope="", *, transport_raw=None):
    now_iso = datetime.now(timezone.utc).isoformat(timespec="seconds")
    if _looks_like_local_file(scope, (".json", ".jsonl", ".ndjson")):
        items = _load_records_file(scope)
        rows = []
        for idx, it in enumerate(items[:1000]):
            fid = str(it.get("id") or it.get("file_id") or f"local_{idx}")
            name = str(it.get("name") or it.get("title") or it.get("file_name") or "").strip()
            link = str(it.get("url") or it.get("link") or it.get("web_url") or "").strip()
            body = str(it.get("summary") or it.get("content") or it.get("body") or "").strip()
            if not name and not body:
                continue
            stamp = _safe_stamp(it.get("mtime") or it.get("modified_time") or it.get("updated_at") or it.get("time"), now_iso)
            lines = [p for p in [f"链接：{link}" if link else "", body] if p]
            rows.append(entry(f"wps365:local:{fid}", stamp, f"WPS 365 · {name or fid}", "\n".join(lines) or name, mine=1))
        if not rows:
            raise Failure("empty")
        return rows

    bare = _strip_bearer(token)
    headers = {"Authorization": "Bearer " + bare, "Accept": "application/json"}
    rows = []
    page_token = None
    for _ in range(5):
        params = {"page_size": 50}
        if page_token:
            params["page_token"] = page_token
        uri = "https://openapi.wps.cn/v7/drives/files?" + url.urlencode(params)
        resp = _http_json_call(uri, headers, transport_raw=transport_raw)
        data = resp.get("data") if isinstance(resp, dict) and isinstance(resp.get("data"), dict) else resp
        files = []
        if isinstance(data, dict):
            files = data.get("items") or data.get("files") or []
        elif isinstance(data, list):
            files = data
        if not isinstance(files, list):
            break
        for f in files:
            if not isinstance(f, dict) or len(rows) >= 200:
                continue
            fid = str(f.get("id") or f.get("file_id") or "").strip()
            name = str(f.get("name") or f.get("title") or "").strip()
            if not fid or not name:
                continue
            ftype = str(f.get("type") or f.get("mime_type") or "").strip()
            link = str(f.get("web_url") or f.get("link_url") or f.get("url") or "").strip()
            size_val = f.get("size")
            stamp = _safe_stamp(f.get("mtime") or f.get("modified_time") or f.get("ctime"), now_iso)
            lines = []
            if ftype:
                lines.append(f"类型：{ftype}")
            if isinstance(size_val, int) and size_val >= 0:
                lines.append(f"大小：{size_val} B")
            if link:
                lines.append(f"链接：{link}")
            rows.append(entry(f"wps365:file:{fid}", stamp, f"WPS 云文档 · {name}", "\n".join(lines) or name, mine=1))
        page_token = data.get("next_page_token") if isinstance(data, dict) else None
        if not page_token or len(rows) >= 200:
            break

    if "calendar" in str(scope or "").lower() or "all" in str(scope or "").lower():
        try:
            cal = _http_json_call("https://openapi.wps.cn/v7/calendars/primary/events", headers, transport_raw=transport_raw)
            cdata = cal.get("data") if isinstance(cal, dict) and isinstance(cal.get("data"), dict) else cal
            ev_list = cdata.get("items") or cdata.get("events") or [] if isinstance(cdata, dict) else []
            for ev in ev_list[:100]:
                if not isinstance(ev, dict):
                    continue
                eid = str(ev.get("id") or "").strip()
                summary = str(ev.get("summary") or "日程").strip()
                if not eid:
                    continue
                st_obj = ev.get("start_time") if isinstance(ev.get("start_time"), dict) else {}
                stamp = _safe_stamp(st_obj.get("datetime") or st_obj.get("date") or ev.get("start_time"), now_iso)
                rows.append(entry(f"wps365:cal:{eid}", stamp, f"WPS 日历 · {summary}", str(ev.get("description") or summary)))
        except Failure as err:
            if str(err) == "auth":
                raise

    if not rows:
        rows.append(entry("wps365:ready", now_iso, "WPS 365 · 同步完成（暂无云文档）", "当前云文档列表为空。"))
    return rows


# ---------------------------------------------------------------------------
# Group 3: Self-hosted Local / LAN Standard Protocol Bridges (SSRF-hardened)
# ---------------------------------------------------------------------------


def _resolve_local_mcp_endpoint(kind, scope):
    base = str(scope or "").strip().rstrip("/")
    if not base:
        raise Failure("scope")
    p = _validate_local_or_lan_uri(base, allow_public_https=False)
    if p.path.rstrip("/").endswith("/mcp"):
        return base
    if kind == "home-assistant":
        return base + "/api/mcp"
    if kind == "ezbookkeeping":
        return base + "/mcp"
    return base


def home_assistant_sync(scope, secret="", *, transport_raw=None):
    base = str(scope or "").strip().rstrip("/")
    if not base:
        raise Failure("scope")
    p = _validate_local_or_lan_uri(base, allow_public_https=False)
    headers = _optional_bearer_headers(secret)
    if p.path.rstrip("/").endswith("/mcp"):
        mcp_url = base
        ha_base = base[: -len("/api/mcp")] if base.endswith("/api/mcp") else f"{p.scheme}://{p.netloc}"
    else:
        mcp_url = base + "/api/mcp"
        ha_base = base
    states_url = ha_base + "/api/states"
    now_iso = datetime.now(timezone.utc).isoformat(timespec="seconds")

    rows = []
    mcp_tools = None
    first_err = None

    try:
        cat_row, tools = _mcp_local_handshake_and_catalog(
            "home-assistant", mcp_url, headers, "Home Assistant 全屋智能", transport_raw=transport_raw
        )
        rows.append(cat_row)
        mcp_tools = tools
    except Failure as err:
        first_err = err

    try:
        states = _http_json_call(
            states_url,
            {**headers, "Accept": "application/json"},
            transport_raw=transport_raw,
            allow_local=True,
        )
        if isinstance(states, list):
            by_domain = defaultdict(list)
            for st in states:
                if not isinstance(st, dict):
                    continue
                eid = str(st.get("entity_id") or "").strip()
                if "." not in eid:
                    continue
                dom = eid.split(".", 1)[0]
                attrs = st.get("attributes") if isinstance(st.get("attributes"), dict) else {}
                fname = str(attrs.get("friendly_name") or eid).strip()
                val = str(st.get("state") or "unknown").strip()
                unit = str(attrs.get("unit_of_measurement") or "").strip()
                by_domain[dom].append((eid, fname, f"{val} {unit}".strip()))
            lines = [f"Home Assistant 在线实体总数：{sum(len(v) for v in by_domain.values())}"]
            for dom in sorted(by_domain.keys()):
                ents = by_domain[dom]
                sample = "、".join(f"{fn}={val}" for _, fn, val in ents[:8])
                lines.append(f"- {dom} ({len(ents)}): {sample}")
            rows.append(
                entry(
                    "home-assistant:states",
                    now_iso,
                    f"全屋智能 · 设备状态摘要（{sum(len(v) for v in by_domain.values())} 个实体）",
                    "\n".join(lines),
                )
            )
    except Failure as err:
        if first_err is None:
            first_err = err
        elif str(err) == "auth" and str(first_err) == "auth":
            raise Failure("auth") from None

    if not rows:
        raise first_err or Failure("network")
    return rows, mcp_tools


def ezbookkeeping_sync(scope, secret="", *, transport_raw=None):
    base = str(scope or "").strip().rstrip("/")
    if not base:
        raise Failure("scope")
    p = _validate_local_or_lan_uri(base, allow_public_https=False)
    headers = _optional_bearer_headers(secret)
    if p.path.rstrip("/").endswith("/mcp"):
        mcp_url = base
        api_base = base[: -len("/mcp")] if base.endswith("/mcp") else f"{p.scheme}://{p.netloc}"
    else:
        mcp_url = base + "/mcp"
        api_base = base
    tx_url = api_base + "/api/v1/transactions/list.json?count=50"
    now_iso = datetime.now(timezone.utc).isoformat(timespec="seconds")

    rows = []
    mcp_tools = None
    first_err = None

    try:
        cat_row, tools = _mcp_local_handshake_and_catalog(
            "ezbookkeeping", mcp_url, headers, "ezBookkeeping 个人记账", transport_raw=transport_raw
        )
        rows.append(cat_row)
        mcp_tools = tools
    except Failure as err:
        first_err = err

    try:
        resp = _http_json_call(
            tx_url,
            {**headers, "Accept": "application/json"},
            transport_raw=transport_raw,
            allow_local=True,
        )
        items = []
        if isinstance(resp, dict):
            res = resp.get("result")
            if isinstance(res, dict) and isinstance(res.get("items"), list):
                items = res["items"]
            elif isinstance(res, list):
                items = res
            elif isinstance(resp.get("items"), list):
                items = resp["items"]
        elif isinstance(resp, list):
            items = resp
        if items:
            type_labels = {1: "余额调整", 2: "收入", 3: "支出", 4: "转账"}
            total_exp = 0.0
            total_inc = 0.0
            tx_lines = []
            for idx, tx in enumerate(items[:100]):
                if not isinstance(tx, dict):
                    continue
                tid = str(tx.get("id") or f"tx_{idx}")
                raw_type = tx.get("type")
                tlabel = type_labels.get(raw_type, str(raw_type or "账目"))
                raw_amt = tx.get("sourceAmount") if tx.get("sourceAmount") is not None else tx.get("amount", 0)
                try:
                    amt_val = float(raw_amt)
                    if isinstance(raw_amt, int) and abs(amt_val) >= 100 and tx.get("sourceAmount") is not None:
                        amt_val = amt_val / 100.0
                except (TypeError, ValueError):
                    amt_val = 0.0
                if raw_type == 3:
                    total_exp += amt_val
                elif raw_type == 2:
                    total_inc += amt_val
                cat = tx.get("category") if isinstance(tx.get("category"), dict) else {}
                cat_name = str(cat.get("name") or tx.get("categoryName") or tlabel).strip()
                comment = str(tx.get("comment") or "").strip()
                stamp = _safe_stamp(tx.get("time") or tx.get("timestamp"), now_iso)
                tx_lines.append(f"- [{tlabel}] {cat_name} ¥{amt_val:.2f}" + (f" ({comment})" if comment else ""))
                rows.append(
                    entry(
                        f"ezbookkeeping:tx:{tid}",
                        stamp,
                        f"记账 · {tlabel} ¥{amt_val:.2f} · {cat_name}",
                        f"分类：{cat_name}\n类型：{tlabel}\n金额：¥{amt_val:.2f}" + (f"\n备注：{comment}" if comment else ""),
                        mine=1 if raw_type == 3 else (0 if raw_type == 2 else None),
                    )
                )
            rows.append(
                entry(
                    "ezbookkeeping:summary",
                    now_iso,
                    f"个人记账 · 近期 {len(tx_lines)} 笔摘要",
                    f"近期支出合计：¥{total_exp:.2f} · 近期收入合计：¥{total_inc:.2f}\n" + "\n".join(tx_lines[:20]),
                )
            )
    except Failure as err:
        if first_err is None:
            first_err = err
        elif str(err) == "auth" and str(first_err) == "auth":
            raise Failure("auth") from None

    if not rows:
        raise first_err or Failure("network")
    return rows, mcp_tools


def _parse_apple_health_dt(raw_str):
    """Parse Apple Health timestamp while strictly preserving original local timezone offset (apple-health-mcp#40)."""
    s = str(raw_str or "").strip()
    if not s:
        return None, "", ""
    # Typical format: "2026-12-28 00:30:00 +0800"
    m = re.fullmatch(r"(\d{4}-\d{2}-\d{2})[ T](\d{2}:\d{2}:\d{2})(?:\.\d+)?\s*([+-]\d{2}):?(\d{2})?", s)
    if m:
        date_p, time_p, tzh, tzm = m.group(1), m.group(2), m.group(3), m.group(4) or "00"
        iso_in = f"{date_p}T{time_p}{tzh}:{tzm}"
        try:
            dt = datetime.fromisoformat(iso_in)
            return dt, dt.isoformat(timespec="seconds"), dt.strftime("%Y-%m-%d")
        except ValueError:
            return None, "", ""
    iso = _normalize_iso8601(s)
    if iso:
        dt = datetime.fromisoformat(iso)
        return dt, iso, dt.strftime("%Y-%m-%d")
    return None, "", ""


_APPLE_HEALTH_TYPE_NAMES = {
    "HKQuantityTypeIdentifierStepCount": ("步数", "sum"),
    "HKQuantityTypeIdentifierDistanceWalkingRunning": ("步行跑步距离", "sum"),
    "HKQuantityTypeIdentifierActiveEnergyBurned": ("活动能量", "sum"),
    "HKQuantityTypeIdentifierHeartRate": ("心率", "avg"),
    "HKQuantityTypeIdentifierRestingHeartRate": ("静息心率", "avg"),
    "HKQuantityTypeIdentifierOxygenSaturation": ("血氧饱和度", "avg"),
    "HKQuantityTypeIdentifierBodyMass": ("体重", "avg"),
    "HKCategoryTypeIdentifierSleepAnalysis": ("睡眠记录", "count"),
}


def _parse_apple_health_xml(path):
    file = Path(path)
    if file.is_symlink():
        raise Failure("size")
    if not file.exists() or not file.is_file():
        raise Failure("scope")
    if file.stat().st_size > 256 * 1024 * 1024:
        raise Failure("size")

    daily_metrics = {}
    workouts = []
    record_count = 0

    try:
        for _, elem in ET.iterparse(str(file), events=("end",)):
            tag = _local_tag(elem.tag)
            if tag == "Record":
                record_count += 1
                rtype = elem.attrib.get("type", "").strip()
                start_raw = elem.attrib.get("startDate", "")
                unit = elem.attrib.get("unit", "").strip()
                val_raw = elem.attrib.get("value", "").strip()
                source = elem.attrib.get("sourceName", "").strip()
                dt, iso_ts, local_day = _parse_apple_health_dt(start_raw)
                if rtype and dt is not None and local_day:
                    short_type = rtype.replace("HKQuantityTypeIdentifier", "").replace("HKCategoryTypeIdentifier", "")
                    key = (local_day, rtype)
                    bucket = daily_metrics.get(key)
                    if bucket is None:
                        bucket = {
                            "day": local_day,
                            "type": rtype,
                            "short": short_type,
                            "unit": unit,
                            "count": 0,
                            "sum": 0.0,
                            "min": None,
                            "max": None,
                            "first_iso": iso_ts,
                            "last_iso": iso_ts,
                            "last_ms": int(dt.timestamp() * 1000),
                            "sources": set(),
                        }
                        daily_metrics[key] = bucket
                    bucket["count"] += 1
                    if source:
                        bucket["sources"].add(source)
                    ts_ms = int(dt.timestamp() * 1000)
                    if ts_ms >= bucket["last_ms"]:
                        bucket["last_ms"] = ts_ms
                        bucket["last_iso"] = iso_ts
                    try:
                        num = float(val_raw)
                        bucket["sum"] += num
                        bucket["min"] = num if bucket["min"] is None else min(bucket["min"], num)
                        bucket["max"] = num if bucket["max"] is None else max(bucket["max"], num)
                    except ValueError:
                        pass
                elem.clear()
            elif tag == "Workout":
                wtype = elem.attrib.get("workoutActivityType", "Workout").replace("HKWorkoutActivityType", "")
                start_raw = elem.attrib.get("startDate", "")
                end_raw = elem.attrib.get("endDate", "")
                dt_s, iso_s, local_day = _parse_apple_health_dt(start_raw)
                _, iso_e, _ = _parse_apple_health_dt(end_raw)
                if dt_s is not None:
                    workouts.append(
                        {
                            "type": wtype,
                            "day": local_day,
                            "start_iso": iso_s,
                            "end_iso": iso_e,
                            "ts_ms": int(dt_s.timestamp() * 1000),
                            "duration": elem.attrib.get("duration", ""),
                            "duration_unit": elem.attrib.get("durationUnit", "min"),
                            "distance": elem.attrib.get("totalDistance", ""),
                            "distance_unit": elem.attrib.get("totalDistanceUnit", ""),
                            "energy": elem.attrib.get("totalEnergyBurned", ""),
                            "energy_unit": elem.attrib.get("totalEnergyBurnedUnit", ""),
                            "source": elem.attrib.get("sourceName", ""),
                        }
                    )
                elem.clear()
    except ET.ParseError:
        raise Failure("format") from None

    if not daily_metrics and not workouts:
        raise Failure("empty")

    rows = []
    ordered_metrics = sorted(daily_metrics.values(), key=lambda b: (b["day"], b["short"]), reverse=True)
    for b in ordered_metrics[:800]:
        label, agg = _APPLE_HEALTH_TYPE_NAMES.get(b["type"], (b["short"], "avg"))
        if agg == "sum" and b["min"] is not None:
            stat = f"合计 {b['sum']:.1f} {b['unit']}".strip()
        elif agg == "avg" and b["min"] is not None:
            avg = b["sum"] / max(1, b["count"])
            stat = f"均值 {avg:.1f}（范围 {b['min']:.1f} ~ {b['max']:.1f}）{b['unit']}".strip()
        else:
            stat = f"共 {b['count']} 条记录"
        body_lines = [
            f"本地日期：{b['day']}",
            f"指标：{label} ({b['short']})",
            f"统计：{stat}",
            f"记录时间范围：{b['first_iso']} ~ {b['last_iso']}",
        ]
        if b["sources"]:
            body_lines.append("数据来源：" + "、".join(sorted(b["sources"])))
        rows.append(
            entry(
                f"health-phr:daily:{b['day']}:{b['short']}",
                str(b["last_ms"]),
                f"健康日汇总 · {b['day']} · {label}",
                "\n".join(body_lines),
                mine=1,
            )
        )

    for idx, w in enumerate(sorted(workouts, key=lambda x: x["ts_ms"], reverse=True)[:200]):
        w_lines = [
            f"本地日期：{w['day']}",
            f"开始时间：{w['start_iso']}",
        ]
        if w["end_iso"]:
            w_lines.append(f"结束时间：{w['end_iso']}")
        if w["duration"]:
            w_lines.append(f"时长：{w['duration']} {w['duration_unit']}".strip())
        if w["distance"]:
            w_lines.append(f"距离：{w['distance']} {w['distance_unit']}".strip())
        if w["energy"]:
            w_lines.append(f"消耗：{w['energy']} {w['energy_unit']}".strip())
        if w["source"]:
            w_lines.append(f"来源：{w['source']}")
        rows.append(
            entry(
                f"health-phr:workout:{w['ts_ms']}:{idx}",
                str(w["ts_ms"]),
                f"运动记录 · {w['day']} · {w['type']}",
                "\n".join(w_lines),
                mine=1,
            )
        )

    latest_ms = max(
        [b["last_ms"] for b in ordered_metrics] + [w["ts_ms"] for w in workouts]
    )
    rows.insert(
        0,
        entry(
            "health-phr:summary",
            str(latest_ms),
            f"Apple Health 归档摘要（{record_count} 条指标 · {len(workouts)} 次运动）",
            f"共流式解析 {record_count} 条 <Record>（归并为 {len(daily_metrics)} 条按本地日期统计）与 {len(workouts)} 条 <Workout>，已完整保留原始本地时区偏移。",
            mine=1,
        ),
    )
    return rows


def health_phr_sync(scope, secret="", *, transport_raw=None):
    raw_scope = str(scope or "").strip()
    if not raw_scope:
        raise Failure("scope")
    # Mode B: local/LAN PHR MCP (Mirobody / Health Auto Export / Garmin MCP)
    if raw_scope.lower().startswith(("http://", "https://")):
        _validate_local_or_lan_uri(raw_scope, allow_public_https=False)
        headers = _optional_bearer_headers(secret)
        cat_row, mcp_tools = _mcp_local_handshake_and_catalog(
            "health-phr", raw_scope, headers, "健康档案 PHR MCP", transport_raw=transport_raw
        )
        return [cat_row], mcp_tools

    # Mode A: local file offline import (Apple Health export.xml / CSV / JSONL / JSON)
    target = Path(raw_scope)
    if target.is_symlink():
        raise Failure("size")
    if not target.exists() or not target.is_file():
        raise Failure("scope")
    if target.suffix.lower() == ".xml":
        return _parse_apple_health_xml(target), None
    if target.suffix.lower() in (".csv", ".jsonl", ".ndjson", ".json"):
        items = _load_records_file(target)
        now_iso = datetime.now(timezone.utc).isoformat(timespec="seconds")
        rows = []
        for idx, it in enumerate(items[:1000]):
            metric = str(it.get("metric") or it.get("type") or it.get("name") or it.get("指标") or "健康记录").strip()
            val = str(it.get("value") or it.get("val") or it.get("数值") or "").strip()
            unit = str(it.get("unit") or it.get("单位") or "").strip()
            raw_t = it.get("timestamp") or it.get("startDate") or it.get("date") or it.get("time") or it.get("日期")
            dt, iso_ts, local_day = _parse_apple_health_dt(raw_t)
            stamp = str(int(dt.timestamp() * 1000)) if dt is not None else _safe_stamp(raw_t, now_iso)
            lines = [f"指标：{metric}"]
            if val:
                lines.append(f"数值：{val} {unit}".strip())
            if iso_ts:
                lines.append(f"时间：{iso_ts}（本地日期 {local_day}）")
            note = str(it.get("note") or it.get("summary") or it.get("备注") or "").strip()
            if note:
                lines.append(note)
            rows.append(entry(f"health-phr:rec:{idx}", stamp, f"健康记录 · {metric}", "\n".join(lines), mine=1))
        if not rows:
            raise Failure("empty")
        return rows, None
    raise Failure("format")


# ---------------------------------------------------------------------------
# Group 3.21: webdav-drives (多网盘只读 WebDAV — 严格只读 PROPFIND + GET)
# ---------------------------------------------------------------------------

_WEBDAV_PROPFIND_BODY = (
    b'<?xml version="1.0" encoding="utf-8"?>'
    b'<d:propfind xmlns:d="DAV:"><d:prop>'
    b"<d:displayname/><d:getcontentlength/><d:getlastmodified/><d:resourcetype/><d:getcontenttype/>"
    b"</d:prop></d:propfind>"
)
_WEBDAV_READABLE_EXTS = (".md", ".txt", ".json")
_WEBDAV_MAX_TEXT_BYTES = 256 * 1024


def _webdav_readonly_call(uri, headers, method, *, body=None, transport_raw=None):
    if method not in ("PROPFIND", "GET"):
        raise Failure("destination")
    _validate_local_or_lan_uri(uri, allow_public_https=False)
    raw_fn = transport_raw or fetch_local_raw
    return raw_fn(uri, headers, body, method)


def _parse_rfc_or_iso_date(raw_date, fallback):
    s = str(raw_date or "").strip()
    if not s:
        return fallback
    iso = _normalize_iso8601(s)
    if iso:
        return iso
    try:
        dt = email.utils.parsedate_to_datetime(s)
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=timezone.utc)
        return dt.isoformat(timespec="seconds")
    except (TypeError, ValueError):
        return fallback


def webdav_drives_sync(scope, secret="", *, transport_raw=None):
    base_url = str(scope or "").strip()
    if not base_url:
        raise Failure("scope")
    base_p = _validate_local_or_lan_uri(base_url, allow_public_https=False)
    base_headers = {"Accept": "application/xml, text/xml, */*"}
    raw_secret = str(secret or "").strip()
    if raw_secret:
        if ":" in raw_secret:
            basic = base64.b64encode(raw_secret.encode("utf-8")).decode("ascii")
            base_headers["Authorization"] = "Basic " + basic
        else:
            base_headers["Authorization"] = "Bearer " + _strip_bearer(raw_secret)

    prop_headers = {
        **base_headers,
        "Depth": "1",
        "Content-Type": "application/xml; charset=utf-8",
    }
    status, _, raw = _webdav_readonly_call(
        base_url, prop_headers, "PROPFIND", body=_WEBDAV_PROPFIND_BODY, transport_raw=transport_raw
    )
    if status in (401, 403):
        raise Failure("auth")
    if status == 429:
        raise Failure("rate")
    if status >= 400:
        raise Failure("api")

    try:
        root = ET.fromstring(raw)
    except ET.ParseError:
        raise Failure("format") from None

    base_path_norm = base_p.path.rstrip("/")
    now_iso = datetime.now(timezone.utc).isoformat(timespec="seconds")
    entries = []
    for resp_el in root.iter():
        if _local_tag(resp_el.tag) != "response":
            continue
        href = ""
        displayname = ""
        length_val = None
        last_mod = ""
        is_dir = False
        for child in resp_el.iter():
            t = _local_tag(child.tag)
            if t == "href" and not href and child.text:
                href = child.text.strip()
            elif t == "displayname" and child.text:
                displayname = child.text.strip()
            elif t == "getcontentlength" and child.text:
                try:
                    length_val = int(child.text.strip())
                except ValueError:
                    pass
            elif t == "getlastmodified" and child.text:
                last_mod = child.text.strip()
            elif t == "collection":
                is_dir = True
        if not href:
            continue
        resolved = url.urljoin(base_url if base_url.endswith("/") else base_url + "/", href)
        res_p = url.urlsplit(resolved)
        # Enforce same origin + local/LAN guard against XML-injected SSRF
        if res_p.scheme != base_p.scheme or res_p.netloc != base_p.netloc:
            continue
        if res_p.path.rstrip("/") == base_path_norm:
            continue
        name = displayname or url.unquote(res_p.path.rstrip("/").rsplit("/", 1)[-1])
        entries.append(
            {
                "url": resolved,
                "name": name,
                "is_dir": is_dir,
                "size": length_val,
                "stamp": _parse_rfc_or_iso_date(last_mod, now_iso),
            }
        )

    index_lines = [f"WebDAV 只读挂载：{base_p.netloc}{base_p.path}", f"目录条目：{len(entries)} 项"]
    for it in entries[:100]:
        kind_tag = "[目录]" if it["is_dir"] else "[文件]"
        sz = f" ({it['size']} B)" if it["size"] is not None and not it["is_dir"] else ""
        index_lines.append(f"- {kind_tag} {it['name']}{sz}")

    rows = [
        entry(
            "webdav-drives:index",
            now_iso,
            f"WebDAV 只读目录 · {base_p.netloc}（{len(entries)} 项）",
            "\n".join(index_lines),
        )
    ]

    fetched = 0
    for it in entries:
        if fetched >= 10:
            break
        if it["is_dir"]:
            continue
        low_name = it["name"].lower()
        if not any(low_name.endswith(ext) for ext in _WEBDAV_READABLE_EXTS):
            continue
        if it["size"] is not None and it["size"] > _WEBDAV_MAX_TEXT_BYTES:
            continue
        try:
            gst, _, graw = _webdav_readonly_call(
                it["url"], base_headers, "GET", transport_raw=transport_raw
            )
        except Failure:
            continue
        if gst != 200 or not graw or len(graw) > _WEBDAV_MAX_TEXT_BYTES:
            continue
        try:
            content = graw.decode("utf-8-sig")
        except UnicodeDecodeError:
            content = graw.decode("gb18030", errors="replace")
        fkey = hashlib.sha256(it["url"].encode("utf-8")).hexdigest()[:16]
        rows.append(
            entry(
                f"webdav-drives:file:{fkey}",
                it["stamp"],
                f"WebDAV 文档 · {it['name']}",
                f"路径：{url.urlsplit(it['url']).path}\n\n{content[:11000]}",
            )
        )
        fetched += 1
    return rows


# ---------------------------------------------------------------------------
# Group 4.22: cn-invoices (数电与 GB/T 33190 OFD 电子发票归档与月度报销汇总)
# ---------------------------------------------------------------------------


def _parse_signed_amount(raw_val):
    if raw_val is None or isinstance(raw_val, bool):
        return None
    s = str(raw_val).strip()
    if not s:
        return None
    neg = "-" in s or "负" in s
    cleaned = re.sub(r"[¥￥$,，元\s+\-（()）负]", "", s)
    try:
        num = float(cleaned)
    except ValueError:
        return None
    if num != num or num == float("inf") or num == float("-inf"):
        return None
    val = round(abs(num), 2)
    return -val if neg else val


def _extract_ofd_invoice(path):
    file = Path(path)
    if file.is_symlink() or not file.is_file() or file.stat().st_size > 64 * 1024 * 1024:
        raise Failure("size")
    try:
        with zipfile.ZipFile(file, "r") as zf:
            names = zf.namelist()
            total_uncompressed = 0

            def read_member(name):
                nonlocal total_uncompressed
                info = zf.getinfo(name)
                if info.file_size > 32 * 1024 * 1024:
                    raise Failure("size")
                total_uncompressed += info.file_size
                if total_uncompressed > 128 * 1024 * 1024:
                    raise Failure("size")
                return zf.read(name)

            custom = {}
            ofd_xml_name = next((n for n in names if n.lower() == "ofd.xml"), None)
            if ofd_xml_name:
                ofd_root = ET.fromstring(read_member(ofd_xml_name))
                for elem in ofd_root.iter():
                    if _local_tag(elem.tag) == "CustomData":
                        k = elem.attrib.get("Name", "").strip()
                        v = (elem.text or "").strip()
                        if k and v:
                            custom[k] = v

            content_files = sorted(
                n for n in names if re.search(r"pages/[^/]+/content\.xml$", n, re.IGNORECASE)
            )
            if not content_files:
                content_files = sorted(n for n in names if n.lower().endswith("content.xml"))
            if not content_files and not custom:
                raise Failure("format")

            text_parts = []
            for cf in content_files[:20]:
                croot = ET.fromstring(read_member(cf))
                for elem in croot.iter():
                    if _local_tag(elem.tag) == "TextCode" and elem.text:
                        t = elem.text.strip()
                        if t:
                            text_parts.append(t)
    except (zipfile.BadZipFile, ET.ParseError, KeyError):
        raise Failure("format") from None

    full_text = "\n".join(text_parts)

    # 1. Invoice number (prioritize 20-digit e-invoice number, then 8-12 digit legacy)
    inv_no = ""
    for k in ("发票号码", "InvoiceNo", "invoice_no"):
        if custom.get(k):
            m = re.search(r"\d{20}|\d{8,12}", custom[k])
            if m:
                inv_no = m.group(0)
                break
    if not inv_no:
        m = re.search(r"发票号码\s*[:：]?\s*(\d{20}|\d{8,12})", full_text)
        if m:
            inv_no = m.group(1)
    if not inv_no:
        m20 = re.search(r"(?<!\d)(\d{20})(?!\d)", full_text)
        if m20:
            inv_no = m20.group(1)

    # 2. Issue date
    date_str = ""
    for k in ("开票日期", "IssueDate", "issue_date"):
        if custom.get(k):
            date_str = custom[k]
            break
    if not date_str:
        m_dt = re.search(r"开票日期\s*[:：]?\s*(\d{4})\s*[年/-]\s*(\d{1,2})\s*[月/-]\s*(\d{1,2})\s*日?", full_text)
        if m_dt:
            date_str = f"{int(m_dt.group(1)):04d}-{int(m_dt.group(2)):02d}-{int(m_dt.group(3)):02d}"
    if not date_str:
        m_dt2 = re.search(r"(\d{4})\s*年\s*(\d{1,2})\s*月\s*(\d{1,2})\s*日", full_text)
        if m_dt2:
            date_str = f"{int(m_dt2.group(1)):04d}-{int(m_dt2.group(2)):02d}-{int(m_dt2.group(3)):02d}"
    if date_str:
        m_norm = re.search(r"(\d{4})\s*[年/-]\s*(\d{1,2})\s*[月/-]\s*(\d{1,2})", date_str)
        if m_norm:
            date_str = f"{int(m_norm.group(1)):04d}-{int(m_norm.group(2)):02d}-{int(m_norm.group(3)):02d}"

    # 3. Total amount (价税合计, strictly preserving negative red-letter sign!)
    amount = None
    for k in ("价税合计", "TotalAmount", "total_amount", "合计金额"):
        if custom.get(k):
            amount = _parse_signed_amount(custom[k])
            if amount is not None:
                break
    if amount is None:
        m_low = re.search(
            r"(?:（小写）|\(小写\)|小写)\s*[:：]?\s*([+-]?\s*[¥￥]?\s*[+-]?\s*\d[\d,]*(?:\.\d{1,2})?)",
            full_text,
        )
        if m_low:
            amount = _parse_signed_amount(m_low.group(1))
    if amount is None:
        m_amt = re.search(
            r"价税合计[^\n]{0,30}?\s*[:：]?\s*([+-]?\s*[¥￥]?\s*[+-]?\s*\d[\d,]*(?:\.\d{1,2})?)",
            full_text,
        )
        if m_amt:
            amount = _parse_signed_amount(m_amt.group(1))
    if amount is None:
        m_yen = re.findall(r"([+-]?\s*[¥￥]\s*[+-]?\s*\d[\d,]*(?:\.\d{1,2})?)", full_text)
        if m_yen:
            amount = _parse_signed_amount(m_yen[-1])
    if amount is not None and amount > 0 and re.search(r"（负数）|\(负数\)|电子发票[（(]红字[）)]", full_text):
        amount = -amount

    # 4. Buyer & Seller names and Tax IDs
    buyer = custom.get("购方名称", "") or custom.get("购买方名称", "")
    seller = custom.get("销方名称", "") or custom.get("销售方名称", "")
    buyer_tax = custom.get("购方税号", "") or custom.get("购买方纳税人识别号", "")
    seller_tax = custom.get("销方税号", "") or custom.get("销售方纳税人识别号", "")

    if not buyer:
        m_b = re.search(r"(?:购买方名称|购方名称)\s*[:：]?\s*([^\n]{2,80})", full_text)
        if m_b:
            buyer = m_b.group(1).strip()
    if not seller:
        m_s = re.search(r"(?:销售方名称|销方名称)\s*[:：]?\s*([^\n]{2,80})", full_text)
        if m_s:
            seller = m_s.group(1).strip()
    if not buyer or not seller:
        generic_names = [m.group(1).strip() for m in re.finditer(r"(?:^|\n)名\s*称\s*[:：]\s*([^\n]{2,80})", full_text)]
        if not buyer and len(generic_names) >= 1:
            buyer = generic_names[0]
        if not seller and len(generic_names) >= 2:
            seller = generic_names[1]

    if not buyer_tax:
        m_bt = re.search(r"(?:购买方|购方)(?:纳税人识别号|统一社会信用代码|税号)\s*[:：]?\s*([0-9A-Z]{15,20})", full_text)
        if m_bt:
            buyer_tax = m_bt.group(1).strip()
    if not seller_tax:
        m_st = re.search(r"(?:销售方|销方)(?:纳税人识别号|统一社会信用代码|税号)\s*[:：]?\s*([0-9A-Z]{15,20})", full_text)
        if m_st:
            seller_tax = m_st.group(1).strip()
    if not buyer_tax or not seller_tax:
        tax_ids = [
            m.group(1).strip()
            for m in re.finditer(r"(?:纳税人识别号|统一社会信用代码(?:/纳税人识别号)?)\s*[:：]?\s*([0-9A-Z]{15,20})", full_text)
        ]
        if not tax_ids:
            tax_ids = re.findall(r"(?<![0-9A-Z])(9[123][0-9A-Z]{16})(?![0-9A-Z])", full_text)
        if not buyer_tax and len(tax_ids) >= 1:
            buyer_tax = tax_ids[0]
        if not seller_tax and len(tax_ids) >= 2:
            seller_tax = tax_ids[1]

    if not inv_no and amount is None and not seller and not buyer:
        raise Failure("format")

    return {
        "invoice_no": inv_no,
        "date": date_str,
        "amount": amount if amount is not None else 0.0,
        "buyer": buyer,
        "buyer_tax_id": buyer_tax,
        "seller": seller,
        "seller_tax_id": seller_tax,
        "source_file": file.name,
        "format": "ofd",
    }


def _extract_tabular_invoices(path):
    file = Path(path)
    records = _load_records_file(file)
    out = []
    for rec in records:
        inv_no = str(
            rec.get("invoice_no")
            or rec.get("invoiceNumber")
            or rec.get("invoice_number")
            or rec.get("发票号码")
            or rec.get("票号")
            or ""
        ).strip()
        date_raw = str(
            rec.get("date")
            or rec.get("issue_date")
            or rec.get("issueDate")
            or rec.get("开票日期")
            or ""
        ).strip()
        m_d = re.search(r"(\d{4})\s*[年/-]\s*(\d{1,2})\s*[月/-]\s*(\d{1,2})", date_raw)
        date_str = f"{int(m_d.group(1)):04d}-{int(m_d.group(2)):02d}-{int(m_d.group(3)):02d}" if m_d else date_raw
        amt_raw = (
            rec.get("total_amount")
            if rec.get("total_amount") is not None
            else rec.get("amount")
            if rec.get("amount") is not None
            else rec.get("价税合计")
            if rec.get("价税合计") is not None
            else rec.get("金额")
        )
        amt = _parse_signed_amount(amt_raw)
        is_red = str(rec.get("is_red") or rec.get("red") or rec.get("红字") or "").strip().lower() in (
            "1",
            "true",
            "yes",
            "是",
            "红字",
        )
        if amt is not None and is_red and amt > 0:
            amt = -amt
        buyer = str(rec.get("buyer") or rec.get("buyer_name") or rec.get("购方名称") or rec.get("购买方名称") or "").strip()
        seller = str(rec.get("seller") or rec.get("seller_name") or rec.get("销方名称") or rec.get("销售方名称") or "").strip()
        buyer_tax = str(rec.get("buyer_tax_id") or rec.get("购方税号") or rec.get("购买方税号") or "").strip()
        seller_tax = str(rec.get("seller_tax_id") or rec.get("销方税号") or rec.get("销售方税号") or "").strip()
        if not inv_no and amt is None and not seller:
            continue
        out.append(
            {
                "invoice_no": inv_no,
                "date": date_str,
                "amount": amt if amt is not None else 0.0,
                "buyer": buyer,
                "buyer_tax_id": buyer_tax,
                "seller": seller,
                "seller_tax_id": seller_tax,
                "source_file": file.name,
                "format": file.suffix.lower().lstrip("."),
            }
        )
    return out


def parse_cn_invoices(path):
    target = Path(path)
    if target.is_symlink():
        raise Failure("size")
    if not target.exists():
        raise Failure("scope")
    if target.is_dir():
        files = [
            c
            for c in sorted(target.iterdir())
            if not c.is_symlink() and c.is_file() and c.suffix.lower() in (".ofd", ".json", ".jsonl", ".ndjson", ".csv")
        ][:200]
    else:
        files = [target]

    raw_invoices = []
    for f in files:
        suf = f.suffix.lower()
        if suf == ".ofd":
            raw_invoices.append(_extract_ofd_invoice(f))
        elif suf in (".json", ".jsonl", ".ndjson", ".csv"):
            raw_invoices.extend(_extract_tabular_invoices(f))
        else:
            raise Failure("format")

    deduped = []
    seen_keys = set()
    duplicates = 0
    for inv in raw_invoices:
        dedup_key = inv["invoice_no"] or hashlib.sha256(
            json.dumps([inv["date"], inv["amount"], inv["seller"], inv["buyer"]], ensure_ascii=False).encode("utf-8")
        ).hexdigest()[:20]
        if dedup_key in seen_keys:
            duplicates += 1
            continue
        seen_keys.add(dedup_key)
        inv["dedup_key"] = dedup_key
        deduped.append(inv)
    return deduped, duplicates


def cn_invoices_sync(scope):
    path_str = str(scope or "").strip()
    if not path_str:
        raise Failure("scope")
    invoices, duplicates = parse_cn_invoices(path_str)
    if not invoices:
        raise Failure("empty")

    now_iso = datetime.now(timezone.utc).isoformat(timespec="seconds")
    by_month = defaultdict(lambda: {"count": 0, "positive": 0.0, "red": 0.0, "net": 0.0})
    pos_total = 0.0
    red_total = 0.0
    for inv in invoices:
        amt = float(inv["amount"])
        ym = inv["date"][:7] if re.match(r"\d{4}-\d{2}", inv["date"]) else "未知月份"
        by_month[ym]["count"] += 1
        by_month[ym]["net"] = round(by_month[ym]["net"] + amt, 2)
        if amt >= 0:
            pos_total = round(pos_total + amt, 2)
            by_month[ym]["positive"] = round(by_month[ym]["positive"] + amt, 2)
        else:
            red_total = round(red_total + amt, 2)
            by_month[ym]["red"] = round(by_month[ym]["red"] + amt, 2)
    net_total = round(pos_total + red_total, 2)

    summary_lines = [
        f"唯一有效发票：{len(invoices)} 张（已拦截重复票号 {duplicates} 张）",
        f"正数票面合计：¥{pos_total:.2f} · 红字冲销合计：¥{red_total:.2f} · 净可报销总额：¥{net_total:.2f}",
        "",
        "按月报销汇总：",
    ]
    for ym in sorted(by_month.keys(), reverse=True):
        m = by_month[ym]
        summary_lines.append(
            f"- {ym}：{m['count']} 张，净额 ¥{m['net']:.2f}（正数 ¥{m['positive']:.2f}，红字 ¥{m['red']:.2f}）"
        )

    latest_stamp = now_iso
    for inv in sorted(invoices, key=lambda x: x["date"], reverse=True):
        if inv["date"]:
            latest_stamp = _safe_stamp(inv["date"], now_iso)
            break

    rows = [
        entry(
            "cn-invoices:summary",
            latest_stamp,
            "发票归档 · 月度报销汇总",
            "\n".join(summary_lines),
            mine=1,
        )
    ]
    for inv in invoices[:1000]:
        amt = float(inv["amount"])
        tag = "[红字冲销] " if amt < 0 else ""
        seller_label = inv["seller"] or "未知销方"
        stamp = _safe_stamp(inv["date"], now_iso)
        body_lines = [
            f"发票号码：{inv['invoice_no'] or '—'}",
            f"开票日期：{inv['date'] or '—'}",
            f"价税合计：¥{amt:.2f}" + ("（红字冲销）" if amt < 0 else ""),
            f"销售方：{inv['seller'] or '—'}" + (f"（税号 {inv['seller_tax_id']}）" if inv["seller_tax_id"] else ""),
            f"购买方：{inv['buyer'] or '—'}" + (f"（税号 {inv['buyer_tax_id']}）" if inv["buyer_tax_id"] else ""),
            f"来源文件：{inv['source_file']} ({inv['format']})",
        ]
        rows.append(
            entry(
                f"cn-invoices:inv:{inv['dedup_key']}",
                stamp,
                f"{tag}发票 ¥{amt:.2f} · {seller_label}",
                "\n".join(body_lines),
                mine=1,
            )
        )
    return rows


# ---------------------------------------------------------------------------
# Group 4.23: bilibili-shelf (B 站收藏快照 · BiliShelf 离线导入)
# ---------------------------------------------------------------------------


def bilibili_shelf_sync(scope):
    path_str = str(scope or "").strip()
    if not path_str:
        raise Failure("scope")
    file = Path(path_str)
    if file.is_symlink():
        raise Failure("size")
    if not file.exists() or not file.is_file():
        raise Failure("scope")
    if file.suffix.lower() not in (".json", ".csv", ".jsonl", ".ndjson"):
        raise Failure("format")

    now_iso = datetime.now(timezone.utc).isoformat(timespec="seconds")
    raw_items = []
    if file.suffix.lower() == ".json":
        parsed = json.loads(_read_text_file_safe(file))
        if isinstance(parsed, dict) and isinstance(parsed.get("folders"), list):
            for folder_obj in parsed["folders"]:
                if not isinstance(folder_obj, dict):
                    continue
                fname = str(folder_obj.get("title") or folder_obj.get("name") or "").strip()
                vids = folder_obj.get("medias") or folder_obj.get("items") or folder_obj.get("videos") or []
                for v in vids:
                    if isinstance(v, dict):
                        v_copy = dict(v)
                        v_copy.setdefault("folder", fname)
                        raw_items.append(v_copy)
        else:
            raw_items = _load_records_file(file)
    else:
        raw_items = _load_records_file(file)

    rows_by_key = {}
    for idx, it in enumerate(raw_items):
        if len(rows_by_key) >= 2000:
            break
        if not isinstance(it, dict):
            continue
        bvid = str(it.get("bvid") or it.get("bv") or it.get("aid") or it.get("id") or "").strip()
        title = str(it.get("title") or it.get("name") or it.get("标题") or "").strip()
        if not title and not bvid:
            continue
        upper_raw = it.get("upper") if it.get("upper") is not None else it.get("owner")
        if isinstance(upper_raw, dict):
            upper = str(upper_raw.get("name") or upper_raw.get("title") or "").strip()
        else:
            upper = str(upper_raw or it.get("author") or it.get("up") or it.get("UP主") or "").strip()
        folder = str(
            it.get("folder") or it.get("folder_title") or it.get("fav_folder") or it.get("collection") or it.get("收藏夹") or ""
        ).strip()
        intro = str(it.get("intro") or it.get("desc") or it.get("description") or it.get("简介") or "").strip()
        link = str(it.get("link") or it.get("url") or "").strip()
        if not link and bvid.upper().startswith("BV"):
            link = f"https://www.bilibili.com/video/{bvid}"
        stamp = _safe_stamp(
            it.get("fav_time") or it.get("favTime") or it.get("collected_at") or it.get("ctime") or it.get("pubtime") or it.get("收藏时间"),
            now_iso,
        )
        key = bvid or hashlib.sha256(f"{title}:{upper}:{idx}".encode("utf-8")).hexdigest()[:16]
        lines = []
        if folder:
            lines.append(f"收藏夹：{folder}")
        if upper:
            lines.append(f"UP主：{upper}")
        if bvid:
            lines.append(f"BV号：{bvid}")
        if link:
            lines.append(f"链接：{link}")
        if intro:
            lines.append(f"简介：{intro[:2000]}")
        rows_by_key[key] = entry(
            f"bilibili-shelf:{key}",
            stamp,
            f"B站收藏 · {title or bvid}",
            "\n".join(lines) or title,
            mine=1,
        )

    if not rows_by_key:
        raise Failure("empty")
    return list(rows_by_key.values())


# ---------------------------------------------------------------------------
# Group 4.24: xiaoyuzhou-podcast (小宇宙播客免登录公开单集解析)
# ---------------------------------------------------------------------------


class _MetaTagParser(HTMLParser):
    def __init__(self):
        super().__init__()
        self.meta = {}
        self._in_title = False
        self._title_parts = []

    def handle_starttag(self, tag, attrs):
        t = tag.lower()
        if t == "meta":
            amap = {k.lower(): v for k, v in attrs}
            key = (amap.get("property") or amap.get("name") or "").lower()
            val = amap.get("content", "")
            if key and val:
                self.meta[key] = val
        elif t == "title":
            self._in_title = True

    def handle_endtag(self, tag):
        if tag.lower() == "title":
            self._in_title = False

    def handle_data(self, data):
        if self._in_title:
            self._title_parts.append(data)

    @property
    def title(self):
        return "".join(self._title_parts).strip()


def _format_duration_sec(sec):
    try:
        total = int(float(sec))
    except (TypeError, ValueError):
        return ""
    if total <= 0:
        return ""
    h, rem = divmod(total, 3600)
    m, s = divmod(rem, 60)
    return f"{h:02d}:{m:02d}:{s:02d}" if h else f"{m:02d}:{s:02d}"


def _parse_xiaoyuzhou_html(html_text, episode_url):
    m_next = re.search(
        r'<script\b[^>]*\bid=["\']__NEXT_DATA__["\'][^>]*>(.*?)</script>',
        html_text,
        re.IGNORECASE | re.DOTALL,
    )
    ep = None
    page_props = {}
    if m_next:
        try:
            next_data = json.loads(m_next.group(1).strip())
            if isinstance(next_data, dict):
                page_props = (next_data.get("props") or {}).get("pageProps") or {}
                if isinstance(page_props, dict):
                    ep = page_props.get("episode")
        except ValueError:
            ep = None

    path_id = url.urlsplit(episode_url).path.rstrip("/").rsplit("/", 1)[-1]
    if isinstance(ep, dict) and (ep.get("title") or ep.get("shownotes") or ep.get("description")):
        eid = str(ep.get("eid") or ep.get("id") or path_id).strip()
        title = str(ep.get("title") or "").strip()
        podcast_obj = ep.get("podcast") if isinstance(ep.get("podcast"), dict) else {}
        podcast_title = str(podcast_obj.get("title") or ep.get("podcastTitle") or "").strip()
        duration = _format_duration_sec(ep.get("duration"))
        pub_date = str(ep.get("pubDate") or ep.get("publishedAt") or "").strip()
        shownotes = _html_to_text(ep.get("shownotes") or ep.get("description") or "")
        raw_comments = (
            ep.get("comments")
            or ep.get("featuredComments")
            or page_props.get("comments")
            or page_props.get("featuredComments")
            or []
        )
        comments = []
        if isinstance(raw_comments, list):
            for c in raw_comments[:10]:
                if isinstance(c, dict):
                    txt = str(c.get("text") or c.get("content") or "").strip()
                    author = str((c.get("author") or {}).get("nickname") if isinstance(c.get("author"), dict) else c.get("author") or "").strip()
                    if txt:
                        comments.append(f"{author}: {txt}" if author else txt)
                elif isinstance(c, str) and c.strip():
                    comments.append(c.strip())
        chapters = re.findall(r"(?m)^\s*(?:\[?\d{1,2}:\d{2}(?::\d{2})?\]?\s+[^\n]{2,120})$", shownotes)
        return {
            "ok": True,
            "eid": eid,
            "url": episode_url,
            "title": title,
            "podcast": podcast_title,
            "duration": duration,
            "pub_date": pub_date,
            "shownotes": shownotes,
            "chapters": chapters[:40],
            "comments": comments,
        }

    # Fallback: OpenGraph / meta tags
    mp = _MetaTagParser()
    mp.feed(html_text)
    mp.close()
    og_title = str(mp.meta.get("og:title") or mp.title or "").strip()
    og_desc = str(mp.meta.get("og:description") or mp.meta.get("description") or "").strip()
    if not og_title and not og_desc:
        raise Failure("format")
    return {
        "ok": True,
        "eid": path_id,
        "url": episode_url,
        "title": og_title,
        "podcast": str(mp.meta.get("og:site_name") or "小宇宙").strip(),
        "duration": "",
        "pub_date": "",
        "shownotes": og_desc,
        "chapters": [],
        "comments": [],
    }


def xiaoyuzhou_fetch_episode(episode_url, *, transport_raw=None):
    u = str(episode_url or "").strip()
    if re.fullmatch(r"[A-Za-z0-9_-]{4,64}", u):
        u = f"https://www.xiaoyuzhoufm.com/episode/{u}"
    p = _validate_uri(u)
    if p.netloc != "www.xiaoyuzhoufm.com" or not re.fullmatch(r"/episode/[A-Za-z0-9_-]{4,64}/?", p.path):
        raise Failure("destination")
    raw_fn = transport_raw or fetch_raw
    headers = {
        "User-Agent": (
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
            "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
        ),
        "Accept": "text/html,application/xhtml+xml,*/*;q=0.8",
    }
    status, resp_headers, raw = raw_fn(u, headers)
    if status == 429:
        raise Failure("rate")
    if status >= 400:
        raise Failure("api")
    raw = _maybe_gunzip(raw, resp_headers)
    html_text = raw.decode("utf-8", errors="replace")
    return _parse_xiaoyuzhou_html(html_text, u)


def xiaoyuzhou_podcast_sync(scope, *, transport_raw=None):
    now_iso = datetime.now(timezone.utc).isoformat(timespec="seconds")
    tool = _make_tool_row(
        "fetch_episode",
        "免登录解析小宇宙公开单集页的标题、节目名、时长、Shownotes 时间轴与公开评论",
        {
            "type": "object",
            "properties": {
                "url": {"type": "string", "description": "小宇宙单集链接 https://www.xiaoyuzhoufm.com/episode/<id>"},
            },
            "required": ["url"],
        },
        risk="read",
    )
    raw_scope = str(scope or "").strip()
    rows = []

    if not raw_scope:
        rows.append(
            entry(
                "xiaoyuzhou-podcast:ready",
                now_iso,
                "小宇宙播客 · 免登录公开单集解析已就绪",
                f"可用只读工具：fetch_episode [read] (sha256:{tool[3][:12]})\n在 scope 填入最多 10 条小宇宙单集 URL 或本地 JSON/JSONL 导出即可同步笔记。",
            )
        )
        return rows, [tool]

    if _looks_like_local_file(raw_scope, (".json", ".jsonl", ".ndjson")):
        items = _load_records_file(raw_scope)
        for idx, it in enumerate(items[:200]):
            eid = str(it.get("eid") or it.get("id") or f"local_{idx}")
            title = str(it.get("title") or "").strip()
            pod = str(it.get("podcast") or (it.get("podcast_title") if isinstance(it.get("podcast_title"), str) else "") or "").strip()
            shownotes = _html_to_text(it.get("shownotes") or it.get("description") or "")
            if not title and not shownotes:
                continue
            stamp = _safe_stamp(it.get("pub_date") or it.get("pubDate") or it.get("publishedAt"), now_iso)
            lines = [p for p in [f"播客：{pod}" if pod else "", shownotes] if p]
            rows.append(entry(f"xiaoyuzhou-podcast:ep:{eid}", stamp, f"播客 · {title or eid}", "\n".join(lines)))
        if not rows:
            raise Failure("empty")
        return rows, [tool]

    urls = [u.strip() for u in re.split(r"[\s,，;；]+", raw_scope) if u.strip()][:10]
    for u in urls:
        ep = xiaoyuzhou_fetch_episode(u, transport_raw=transport_raw)
        stamp = _safe_stamp(ep.get("pub_date"), now_iso)
        lines = []
        if ep["podcast"]:
            lines.append(f"播客节目：{ep['podcast']}")
        if ep["duration"]:
            lines.append(f"时长：{ep['duration']}")
        lines.append(f"链接：{ep['url']}")
        if ep["shownotes"]:
            lines.append("\nShownotes：\n" + ep["shownotes"])
        if ep["comments"]:
            lines.append("\n精选评论：\n" + "\n".join(f"- {c}" for c in ep["comments"]))
        rows.append(
            entry(
                f"xiaoyuzhou-podcast:ep:{ep['eid']}",
                stamp,
                f"小宇宙 · {ep['title'] or ep['eid']}",
                "\n".join(lines),
            )
        )
    if not rows:
        raise Failure("empty")
    return rows, [tool]


# ---------------------------------------------------------------------------
# Group 4.25: social-snapshots (豆瓣/小红书/京东/Evernote .enex/有道 Markdown 离线快照)
# ---------------------------------------------------------------------------


def _parse_enex_timestamp(raw_ts, fallback):
    s = str(raw_ts or "").strip()
    m = re.fullmatch(r"(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})Z?", s)
    if m:
        return f"{m.group(1)}-{m.group(2)}-{m.group(3)}T{m.group(4)}:{m.group(5)}:{m.group(6)}+00:00"
    return _safe_stamp(s, fallback)


def _parse_enex_file(file_path):
    raw_xml = _read_text_file_safe(file_path)
    try:
        root = ET.fromstring(raw_xml)
    except ET.ParseError:
        raise Failure("format") from None
    now_iso = datetime.now(timezone.utc).isoformat(timespec="seconds")
    rows = []
    for idx, note in enumerate(root.iter()):
        if _local_tag(note.tag) != "note":
            continue
        title = ""
        created = ""
        updated = ""
        content = ""
        tags = []
        for child in note:
            t = _local_tag(child.tag)
            txt = (child.text or "").strip()
            if t == "title":
                title = txt
            elif t == "created":
                created = txt
            elif t == "updated":
                updated = txt
            elif t == "content":
                content = txt
            elif t == "tag" and txt:
                tags.append(txt)
        plain_body = _html_to_text(content)
        if not title and not plain_body:
            continue
        stamp = _parse_enex_timestamp(updated or created, now_iso)
        lines = []
        if tags:
            lines.append("标签：" + " ".join(f"#{t}" for t in tags))
        if created:
            lines.append(f"创建：{_parse_enex_timestamp(created, now_iso)}")
        if plain_body:
            lines.append(plain_body)
        nid = hashlib.sha256(f"{title}:{created}:{idx}".encode("utf-8")).hexdigest()[:16]
        rows.append(entry(f"social-snapshots:enex:{nid}", stamp, f"印象笔记 · {title or '无标题'}", "\n".join(lines), mine=1))
    return rows


def _parse_single_md_file(fpath, base_dir):
    now_iso = datetime.now(timezone.utc).isoformat(timespec="seconds")
    if fpath.is_symlink() or not fpath.is_file() or fpath.stat().st_size > 4 * 1024 * 1024:
        return None
    raw = _read_text_file_safe(fpath, max_bytes=4 * 1024 * 1024)
    try:
        rel = str(fpath.relative_to(base_dir))
    except ValueError:
        rel = fpath.name
    title = fpath.stem
    stamp = datetime.fromtimestamp(fpath.stat().st_mtime, tz=timezone.utc).isoformat(timespec="seconds")
    body = raw.strip()

    if body.startswith("---\n"):
        end_fm = body.find("\n---", 4)
        if end_fm > 0:
            fm_text = body[4:end_fm]
            body = body[end_fm + 4 :].strip()
            m_t = re.search(r"(?m)^title\s*:\s*(.+)$", fm_text)
            if m_t:
                title = m_t.group(1).strip().strip("\"'")
            m_d = re.search(r"(?m)^(?:updated|date|created)\s*:\s*(.+)$", fm_text)
            if m_d:
                stamp = _safe_stamp(m_d.group(1).strip().strip("\"'"), stamp)

    m_h1 = re.search(r"(?m)^#\s+(.+)$", body)
    if m_h1 and title == fpath.stem:
        title = m_h1.group(1).strip()

    body_bytes = body.encode("utf-8")
    if len(body_bytes) > 12288:
        body = body_bytes[:12288].decode("utf-8", errors="ignore")
    key = hashlib.sha256(rel.encode("utf-8")).hexdigest()[:16]
    return entry(f"social-snapshots:md:{key}", stamp or now_iso, f"笔记 · {title}", f"路径：{rel}\n\n{body}", mine=1)


def _parse_markdown_dir(dir_path):
    md_files = []
    for root_dir, dirs, files in os.walk(dir_path):
        dirs[:] = sorted(d for d in dirs if not d.startswith(".") and not Path(root_dir, d).is_symlink())
        for fname in sorted(files):
            if fname.startswith("."):
                continue
            fpath = Path(root_dir) / fname
            if fpath.is_symlink() or not fpath.is_file():
                continue
            if fpath.suffix.lower() in (".md", ".markdown"):
                md_files.append(fpath)
                if len(md_files) >= 500:
                    break
        if len(md_files) >= 500:
            break

    rows = []
    for fpath in md_files[:500]:
        row = _parse_single_md_file(fpath, dir_path)
        if row is not None:
            rows.append(row)
    return rows


def _mask_order_id(oid):
    s = str(oid or "").strip()
    if len(s) >= 8 and "*" not in s:
        return s[:3] + "****" + s[-4:]
    return s


def _parse_social_records_file(file_path):
    items = _load_records_file(file_path)
    now_iso = datetime.now(timezone.utc).isoformat(timespec="seconds")
    rows = []
    for idx, it in enumerate(items[:2000]):
        if not isinstance(it, dict):
            continue
        src = str(it.get("source") or it.get("platform") or "").strip().lower()
        # 1. Douban backup
        if src == "douban" or "mark_date" in it or "douban_id" in it or ("subject" in it and ("rating" in it or "comment" in it)):
            subj = it.get("subject")
            if isinstance(subj, dict):
                stitle = str(subj.get("title") or subj.get("name") or "").strip()
                stype = str(subj.get("type") or subj.get("category") or it.get("type") or "").strip()
                surl = str(subj.get("url") or it.get("url") or "").strip()
            else:
                stitle = str(subj or it.get("title") or "").strip()
                stype = str(it.get("type") or it.get("category") or "").strip()
                surl = str(it.get("url") or "").strip()
            rating = it.get("rating")
            comment = str(it.get("comment") or it.get("short_comment") or "").strip()
            status = str(it.get("status") or "").strip()
            tags = it.get("tags") or []
            if isinstance(tags, str):
                tags = [t.strip() for t in re.split(r"[,，\s]+", tags) if t.strip()]
            stamp = _safe_stamp(it.get("mark_date") or it.get("create_time") or it.get("date"), now_iso)
            lines = [p for p in [f"类型：{stype}" if stype else "", f"状态：{status}" if status else "", f"评分：{rating}" if rating is not None else "", ("标签：" + " ".join(f"#{t}" for t in tags)) if tags else "", f"短评：{comment}" if comment else "", f"链接：{surl}" if surl else ""] if p]
            did = str(it.get("douban_id") or it.get("id") or hashlib.sha256(f"db:{stitle}:{idx}".encode()).hexdigest()[:16])
            rows.append(entry(f"social-snapshots:douban:{did}", stamp, f"豆瓣 · {stitle or did}", "\n".join(lines) or stitle, mine=1))
            continue

        # 2. Xiaohongshu passive favorites
        if src in ("xhs", "xiaohongshu") or "note_id" in it or "xhs_id" in it:
            nid = str(it.get("note_id") or it.get("xhs_id") or it.get("id") or f"xhs_{idx}").strip()
            title = str(it.get("title") or "").strip()
            desc = str(it.get("desc") or it.get("content") or "").strip()
            author = str((it.get("author") or {}).get("nickname") if isinstance(it.get("author"), dict) else it.get("author") or it.get("user") or "").strip()
            tags = it.get("tags") or []
            if isinstance(tags, str):
                tags = [t.strip() for t in re.split(r"[,，#\s]+", tags) if t.strip()]
            link = str(it.get("url") or it.get("link") or "").strip()
            stamp = _safe_stamp(it.get("collected_at") or it.get("time") or it.get("created_at"), now_iso)
            lines = [p for p in [f"作者：{author}" if author else "", ("标签：" + " ".join(f"#{t}" for t in tags)) if tags else "", f"链接：{link}" if link else "", desc] if p]
            rows.append(entry(f"social-snapshots:xhs:{nid}", stamp, f"小红书 · {title or nid}", "\n".join(lines) or title, mine=1))
            continue

        # 3. JD masked orders
        if src == "jd" or ("order_id" in it and any(k in it for k in ("sku", "sku_name", "price", "order_time", "products"))):
            oid = _mask_order_id(it.get("order_id"))
            sku = str(it.get("sku_name") or it.get("sku") or it.get("title") or it.get("product") or "").strip()
            price = it.get("price") if it.get("price") is not None else it.get("amount")
            shop = str(it.get("shop") or it.get("store") or "").strip()
            status = str(it.get("status") or "").strip()
            stamp = _safe_stamp(it.get("order_time") or it.get("time") or it.get("date"), now_iso)
            lines = [
                f"脱敏订单号：{oid}",
                f"商品：{sku or '—'}",
            ]
            if price is not None:
                lines.append(f"金额：¥{price}")
            if shop:
                lines.append(f"店铺：{shop}")
            if status:
                lines.append(f"状态：{status}")
            jkey = hashlib.sha256(f"jd:{it.get('order_id')}:{sku}:{idx}".encode()).hexdigest()[:16]
            rows.append(entry(f"social-snapshots:jd:{jkey}", stamp, f"京东订单 · {sku or oid}", "\n".join(lines), mine=1))
            continue

        # 4. Generic record snapshot
        title = str(it.get("title") or it.get("name") or "").strip()
        body = str(it.get("body") or it.get("content") or it.get("text") or it.get("desc") or "").strip()
        if not title and not body:
            continue
        stamp = _safe_stamp(it.get("timestamp") or it.get("time") or it.get("date") or it.get("updated_at"), now_iso)
        gid = str(it.get("id") or hashlib.sha256(f"gen:{title}:{idx}".encode()).hexdigest()[:16])
        rows.append(entry(f"social-snapshots:rec:{gid}", stamp, title or gid, body or title, mine=1))
    return rows


def social_snapshots_sync(scope):
    path_str = str(scope or "").strip()
    if not path_str:
        raise Failure("scope")
    target = Path(path_str)
    if target.is_symlink():
        raise Failure("size")
    if not target.exists():
        raise Failure("scope")

    rows = []
    if target.is_dir():
        rows = _parse_markdown_dir(target)
        if not rows:
            for child in sorted(target.iterdir()):
                if child.is_symlink() or not child.is_file():
                    continue
                suf = child.suffix.lower()
                if suf == ".enex":
                    rows.extend(_parse_enex_file(child))
                elif suf in (".json", ".jsonl", ".ndjson", ".csv"):
                    rows.extend(_parse_social_records_file(child))
    elif target.suffix.lower() == ".enex":
        rows = _parse_enex_file(target)
    elif target.suffix.lower() in (".json", ".jsonl", ".ndjson", ".csv"):
        rows = _parse_social_records_file(target)
    elif target.suffix.lower() in (".md", ".markdown"):
        one = _parse_single_md_file(target, target.parent)
        rows = [one] if one is not None else []
    else:
        raise Failure("format")

    if not rows:
        raise Failure("empty")
    return rows


# ---------------------------------------------------------------------------
# Group 4.26: rss-feeds (通用 RSS 2.0 / Atom 1.0 订阅 · 兼容私有 RSSHub)
# ---------------------------------------------------------------------------


def _parse_rss_or_atom(raw_bytes, feed_url):
    try:
        root = ET.fromstring(raw_bytes)
    except ET.ParseError:
        raise Failure("format") from None
    now_iso = datetime.now(timezone.utc).isoformat(timespec="seconds")
    root_tag = _local_tag(root.tag).lower()
    rows = []

    if root_tag in ("rss", "rdf"):
        channel = next((el for el in root if _local_tag(el.tag) == "channel"), root)
        feed_title = ""
        for ch in channel:
            if _local_tag(ch.tag) == "title" and ch.text:
                feed_title = ch.text.strip()
                break
        items = [el for el in channel.iter() if _local_tag(el.tag) == "item"]
        for idx, item in enumerate(items[:30]):
            title = ""
            link = ""
            pub = ""
            desc = ""
            encoded = ""
            guid = ""
            author = ""
            for ch in item:
                t = _local_tag(ch.tag)
                txt = (ch.text or "").strip()
                if t == "title" and not title:
                    title = txt
                elif t == "link" and not link:
                    link = txt
                elif t in ("pubDate", "date") and not pub:
                    pub = txt
                elif t == "encoded":
                    encoded = txt
                elif t == "description" and not desc:
                    desc = txt
                elif t == "guid" and not guid:
                    guid = txt
                elif t in ("author", "creator") and not author:
                    author = txt
            body_text = _html_to_text(encoded or desc)
            if not title and not body_text:
                continue
            stamp = _parse_rfc_or_iso_date(pub, now_iso)
            lines = []
            if feed_title:
                lines.append(f"订阅源：{feed_title}")
            if author:
                lines.append(f"作者：{author}")
            if link:
                lines.append(f"链接：{link}")
            if body_text:
                lines.append(body_text)
            key = hashlib.sha256(f"{feed_url}:{guid or link or title or idx}".encode("utf-8")).hexdigest()[:20]
            rows.append(
                entry(
                    f"rss-feeds:{key}",
                    stamp,
                    f"{feed_title} · {title}" if feed_title else (title or link),
                    "\n".join(lines),
                )
            )
    elif root_tag == "feed":
        feed_title = ""
        for ch in root:
            if _local_tag(ch.tag) == "title" and ch.text:
                feed_title = ch.text.strip()
                break
        entries_el = [el for el in root if _local_tag(el.tag) == "entry"]
        for idx, ent in enumerate(entries_el[:30]):
            title = ""
            link = ""
            updated = ""
            published = ""
            summary = ""
            content = ""
            eid = ""
            author = ""
            for ch in ent:
                t = _local_tag(ch.tag)
                txt = (ch.text or "").strip()
                if t == "title" and not title:
                    title = txt
                elif t == "link":
                    href = ch.attrib.get("href", "").strip()
                    rel = ch.attrib.get("rel", "alternate").strip().lower()
                    if href and (not link or rel == "alternate"):
                        link = href
                elif t == "updated" and not updated:
                    updated = txt
                elif t == "published" and not published:
                    published = txt
                elif t == "summary" and not summary:
                    summary = txt
                elif t == "content" and not content:
                    content = txt
                elif t == "id" and not eid:
                    eid = txt
                elif t == "author":
                    for sub in ch:
                        if _local_tag(sub.tag) == "name" and sub.text:
                            author = sub.text.strip()
            body_text = _html_to_text(content or summary)
            if not title and not body_text:
                continue
            stamp = _parse_rfc_or_iso_date(updated or published, now_iso)
            lines = []
            if feed_title:
                lines.append(f"订阅源：{feed_title}")
            if author:
                lines.append(f"作者：{author}")
            if link:
                lines.append(f"链接：{link}")
            if body_text:
                lines.append(body_text)
            key = hashlib.sha256(f"{feed_url}:{eid or link or title or idx}".encode("utf-8")).hexdigest()[:20]
            rows.append(
                entry(
                    f"rss-feeds:{key}",
                    stamp,
                    f"{feed_title} · {title}" if feed_title else (title or link),
                    "\n".join(lines),
                )
            )
    else:
        raise Failure("format")
    return rows


def rss_feeds_sync(scope, *, transport_raw=None):
    raw_scope = str(scope or "").strip()
    if not raw_scope:
        raise Failure("scope")
    urls = [u.strip() for u in re.split(r"[\s,，;；]+", raw_scope) if u.strip()][:20]
    if not urls:
        raise Failure("scope")
    for u in urls:
        _validate_local_or_lan_uri(u, allow_public_https=True)

    raw_fn = transport_raw or (
        lambda u, h, b=None, m=None: fetch_local_raw(u, h, b, m, allow_public_https=True)
    )
    headers = {
        "User-Agent": "Oddot/1.0 (+RSS)",
        "Accept": "application/rss+xml, application/atom+xml, application/xml, text/xml, */*",
    }
    rows_by_id = {}
    for u in urls:
        status, resp_headers, raw = raw_fn(u, headers)
        if status in (401, 403):
            raise Failure("auth")
        if status == 429:
            raise Failure("rate")
        if status >= 400:
            raise Failure("api")
        raw = _maybe_gunzip(raw, resp_headers)
        for row in _parse_rss_or_atom(raw, u):
            rows_by_id[row[0]] = row
    if not rows_by_id:
        raise Failure("empty")
    return list(rows_by_id.values())


# ---------------------------------------------------------------------------
# Group 4.27: finance-local (本地合规多源行情 · FinanceMCP / AKShare-One MCP)
# ---------------------------------------------------------------------------


def finance_local_sync(scope, secret="", *, transport_raw=None):
    endpoint = str(scope or "").strip()
    if not endpoint:
        raise Failure("scope")
    _validate_local_or_lan_uri(endpoint, allow_public_https=False)
    headers = _optional_bearer_headers(secret)
    cat_row, mcp_tools = _mcp_local_handshake_and_catalog(
        "finance-local", endpoint, headers, "本地合规行情 MCP", transport_raw=transport_raw
    )
    return [cat_row], mcp_tools


# ---------------------------------------------------------------------------
# Group 4.28: state-grid (国网电费 · 本地离线用电快照与余额汇总)
# ---------------------------------------------------------------------------


def _mask_last4(val):
    digits = re.findall(r"\d", str(val or ""))
    if not digits:
        return ""
    return "****" + "".join(digits[-4:])


def _parse_float_opt(val):
    if val is None or isinstance(val, bool):
        return None
    s = re.sub(r"[¥￥元度kWhKWH\s,，]", "", str(val).strip())
    if not s:
        return None
    try:
        n = float(s)
    except ValueError:
        return None
    if n != n or n == float("inf") or n == float("-inf"):
        return None
    return round(n, 2)


def state_grid_sync(scope):
    path_str = str(scope or "").strip()
    if not path_str:
        raise Failure("scope")
    file = Path(path_str)
    if file.is_symlink():
        raise Failure("size")
    if not file.exists() or not file.is_file():
        raise Failure("scope")
    if file.suffix.lower() not in (".csv", ".json", ".jsonl", ".ndjson"):
        raise Failure("format")

    items = _load_records_file(file)
    now_iso = datetime.now(timezone.utc).isoformat(timespec="seconds")
    def _pick(rec, exact_keys, substr_keys):
        for ek in exact_keys:
            if ek in rec and rec[ek] not in (None, ""):
                return rec[ek]
        for k, v in rec.items():
            if v in (None, ""):
                continue
            kl = str(k).lower()
            if any(sk in kl for sk in substr_keys):
                return v
        return None

    parsed_rows = []
    for it in items:
        if not isinstance(it, dict):
            continue
        date_s = str(
            _pick(
                it,
                ("date", "day", "month", "bill_month", "日期", "用电日期", "账单月份", "时间"),
                ("日期", "月份", "date", "month"),
            )
            or ""
        ).strip()
        kwh = _parse_float_opt(
            _pick(
                it,
                ("kwh", "usage", "electricity", "power", "用电量", "电量", "用电量(kWh)", "电量(kWh)", "用电量(度)"),
                ("用电量", "电量", "kwh"),
            )
        )
        cost = _parse_float_opt(
            _pick(
                it,
                ("cost", "amount", "fee", "电费", "电费金额", "电费(元)", "金额"),
                ("电费", "cost", "fee", "金额"),
            )
        )
        balance = _parse_float_opt(
            _pick(
                it,
                ("balance", "remaining", "账户余额", "余额", "剩余电费"),
                ("余额", "balance"),
            )
        )
        acct = _mask_last4(
            _pick(
                it,
                ("account_last4", "account", "户号后四位", "户号"),
                ("户号", "account"),
            )
        )
        if not date_s and kwh is None and cost is None and balance is None:
            continue
        # Normalize YYYY-MM to YYYY-MM-01 for timestamp parsing
        ts_cand = date_s + "-01" if re.fullmatch(r"\d{4}-\d{2}", date_s) else date_s
        stamp = _safe_stamp(ts_cand, now_iso)
        parsed_rows.append(
            {
                "date": date_s or now_iso[:10],
                "ym": date_s[:7] if re.match(r"\d{4}-\d{2}", date_s) else now_iso[:7],
                "stamp": stamp,
                "ts_ms": millis(stamp),
                "kwh": kwh,
                "cost": cost,
                "balance": balance,
                "acct": acct,
            }
        )

    if not parsed_rows:
        raise Failure("empty")

    parsed_rows.sort(key=lambda r: r["ts_ms"], reverse=True)
    total_kwh = round(sum(r["kwh"] for r in parsed_rows if r["kwh"] is not None), 2)
    total_cost = round(sum(r["cost"] for r in parsed_rows if r["cost"] is not None), 2)
    kwh_cnt = sum(1 for r in parsed_rows if r["kwh"] is not None)
    avg_kwh = round(total_kwh / kwh_cnt, 2) if kwh_cnt else 0.0
    latest_balance = next((r["balance"] for r in parsed_rows if r["balance"] is not None), None)
    latest_acct = next((r["acct"] for r in parsed_rows if r["acct"]), "")

    by_month = defaultdict(lambda: {"kwh": 0.0, "cost": 0.0, "days": 0})
    for r in parsed_rows:
        by_month[r["ym"]]["days"] += 1
        if r["kwh"] is not None:
            by_month[r["ym"]]["kwh"] = round(by_month[r["ym"]]["kwh"] + r["kwh"], 2)
        if r["cost"] is not None:
            by_month[r["ym"]]["cost"] = round(by_month[r["ym"]]["cost"] + r["cost"], 2)

    summary_lines = [
        f"记录条数：{len(parsed_rows)} 条 · 总用电量：{total_kwh:.2f} kWh（平均 {avg_kwh:.2f} kWh/条） · 总电费：¥{total_cost:.2f}",
    ]
    if latest_acct:
        summary_lines.append(f"脱敏户号：{latest_acct}")
    if latest_balance is not None:
        summary_lines.append(f"最新账户余额：¥{latest_balance:.2f}")
    summary_lines.append("\n按月用电汇总：")
    for ym in sorted(by_month.keys(), reverse=True):
        m = by_month[ym]
        summary_lines.append(f"- {ym}（{m['days']} 条）：{m['kwh']:.2f} kWh · 电费 ¥{m['cost']:.2f}")

    rows = [
        entry(
            "state-grid:summary",
            str(parsed_rows[0]["ts_ms"]),
            "国网电费 · 用电与余额汇总",
            "\n".join(summary_lines),
            mine=1,
        )
    ]
    for idx, r in enumerate(parsed_rows[:500]):
        lines = [f"日期：{r['date']}"]
        if r["acct"]:
            lines.append(f"脱敏户号：{r['acct']}")
        if r["kwh"] is not None:
            lines.append(f"用电量：{r['kwh']:.2f} kWh")
        if r["cost"] is not None:
            lines.append(f"电费：¥{r['cost']:.2f}")
        if r["balance"] is not None:
            lines.append(f"账户余额：¥{r['balance']:.2f}")
        title_parts = [f"用电 {r['date']}"]
        if r["kwh"] is not None:
            title_parts.append(f"{r['kwh']:.2f} kWh")
        if r["cost"] is not None:
            title_parts.append(f"¥{r['cost']:.2f}")
        rows.append(
            entry(
                f"state-grid:rec:{r['date']}:{idx}",
                str(r["ts_ms"]),
                " · ".join(title_parts),
                "\n".join(lines),
                mine=1,
            )
        )
    return rows


def commit(folder,rows,*,account=None,mcp_tools=None):
    directory=Path(folder)
    directory.mkdir(parents=True,mode=0o700,exist_ok=True)
    if directory.is_symlink():raise Failure("destination")
    fd,temp=tempfile.mkstemp(dir=directory)
    os.close(fd)
    try:
        with closing(sqlite3.connect(temp)) as db:
            db.execute("CREATE TABLE events(id TEXT PRIMARY KEY,ts INTEGER,mine INTEGER,title TEXT,body TEXT)")
            db.executemany("INSERT OR REPLACE INTO events VALUES(?,?,?,?,?)",rows)
            db.execute("CREATE INDEX event_time ON events(ts)")
            if account is not None:
                db.execute("CREATE TABLE binding(account TEXT NOT NULL)")
                db.execute("INSERT INTO binding VALUES(?)", (account,))
            if mcp_tools is not None:
                db.execute(
                    "CREATE TABLE mcp_tools(name TEXT PRIMARY KEY, description TEXT, schema_json TEXT, digest TEXT, risk TEXT)"
                )
                db.executemany("INSERT OR REPLACE INTO mcp_tools VALUES(?,?,?,?,?)", mcp_tools)
            db.commit()
        os.replace(temp,directory/"snapshot.sqlite3")
    finally:
        Path(temp).unlink(missing_ok=True)


def main():
    os.umask(0o077)
    data=json.load(sys.stdin)
    kind=data["kind"]
    if kind not in SERVICES:raise Failure("source")
    action = data.get("action")
    if action=="oauth":
        print(json.dumps(oauth_login(kind,data)))
        return
    if kind == "weread" and action == "weread_import":
        print(
            json.dumps(
                weread_import(
                    data.get("secret", ""),
                    data.get("title", ""),
                    data.get("content", ""),
                    data.get("format", "md"),
                    data.get("scope", ""),
                ),
                ensure_ascii=False,
            )
        )
        return
    if kind == "rail-12306" and action == "query_tickets":
        cache_dir = Path(data["root"]) / kind if data.get("root") else None
        print(
            json.dumps(
                rail_12306_query_tickets(
                    _arg(data, "from_station"),
                    _arg(data, "to_station"),
                    _arg(data, "date"),
                    cache_dir=cache_dir,
                ),
                ensure_ascii=False,
            )
        )
        return
    if kind == "kuaidi100" and action == "parse_parcel_sms":
        print(json.dumps(parse_parcel_sms(_arg(data, "text")), ensure_ascii=False))
        return
    if kind == "ctrip-wendao" and action == "query_travel":
        print(
            json.dumps(
                ctrip_wendao_query(data.get("secret", ""), _arg(data, "query")),
                ensure_ascii=False,
            )
        )
        return
    if kind == "qweather" and action == "query_weather":
        print(
            json.dumps(
                qweather_query(data.get("secret", ""), data.get("scope", ""), _arg(data, "location")),
                ensure_ascii=False,
            )
        )
        return
    if kind == "zhihu-open" and action == "search_zhihu":
        print(
            json.dumps(
                zhihu_open_search(data.get("secret", ""), _arg(data, "query")),
                ensure_ascii=False,
            )
        )
        return
    if kind == "cubox" and action == "save_bookmark":
        print(
            json.dumps(
                cubox_save_bookmark(
                    data.get("secret", ""),
                    url_str=_arg(data, "url"),
                    content=_arg(data, "content"),
                    bm_type=_arg(data, "type"),
                    title=_arg(data, "title"),
                    description=_arg(data, "description"),
                    tags=_arg(data, "tags", None),
                    folder=_arg(data, "folder"),
                    scope=data.get("scope", ""),
                ),
                ensure_ascii=False,
            )
        )
        return
    if kind == "xiaoyuzhou-podcast" and action == "fetch_episode":
        print(json.dumps(xiaoyuzhou_fetch_episode(_arg(data, "url")), ensure_ascii=False))
        return
    if kind in (ALL_REMOTE_MCP + LOCAL_MCP_BRIDGES) and action == "mcp_call":
        print(
            json.dumps(
                mcp_call_tool(
                    kind,
                    data.get("secret", ""),
                    _arg(data, "tool"),
                    data.get("arguments") or {},
                    scope=data.get("scope", ""),
                ),
                ensure_ascii=False,
            )
        )
        return
    updated=None
    account=None
    mcp_tools=None
    if kind in ALL_REMOTE_MCP:
        rows, mcp_tools = _mcp_handshake_and_catalog(kind, data["secret"], data.get("scope", ""))
    elif kind == "ctrip-wendao":
        rows, mcp_tools = ctrip_wendao_sync(data.get("secret", ""), data.get("scope", ""))
    elif kind == "qweather":
        rows, mcp_tools = qweather_sync(data.get("secret", ""), data.get("scope", ""))
    elif kind == "zhihu-open":
        rows, mcp_tools = zhihu_open_sync(data.get("secret", ""), data.get("scope", ""))
    elif kind == "cubox":
        rows, mcp_tools = cubox_sync(data.get("secret", ""), data.get("scope", ""))
    elif kind in CLOUD:
        rows, updated = collect(kind, data.get("secret", ""), data.get("scope", ""))
    elif kind=="wecom":
        runtime=Path(__file__).resolve().parents[1]/"Connector"
        sys.path.insert(0,str(runtime/"modules"))
        from oddot_connectors.wecom import Problem, snapshot
        try:
            rows,account=snapshot(runtime,Path(data["root"]),data["scope"])
        except Problem as error:
            raise Failure(str(error)) from None
    elif kind=="wechat-export":
        if action == "list_chats":
            print(json.dumps({"chats": archive(data["scope"], list_chats=True)}, ensure_ascii=False))
            return
        if "wechatScope" in data and data["wechatScope"] is None:
            raise Failure("wechat_scope")
        rows=archive(data["scope"], scope=data.get("wechatScope"))
    elif kind == "cn-bills":
        rows = cn_bills_sync(data.get("scope", ""))
    elif kind == "rail-12306":
        rows, mcp_tools = rail_12306_sync(data.get("scope", ""))
    elif kind == "home-assistant":
        rows, mcp_tools = home_assistant_sync(data.get("scope", ""), data.get("secret", ""))
    elif kind == "ezbookkeeping":
        rows, mcp_tools = ezbookkeeping_sync(data.get("scope", ""), data.get("secret", ""))
    elif kind == "health-phr":
        rows, mcp_tools = health_phr_sync(data.get("scope", ""), data.get("secret", ""))
    elif kind == "webdav-drives":
        rows = webdav_drives_sync(data.get("scope", ""), data.get("secret", ""))
    elif kind == "cn-invoices":
        rows = cn_invoices_sync(data.get("scope", ""))
    elif kind == "bilibili-shelf":
        rows = bilibili_shelf_sync(data.get("scope", ""))
    elif kind == "xiaoyuzhou-podcast":
        rows, mcp_tools = xiaoyuzhou_podcast_sync(data.get("scope", ""))
    elif kind == "social-snapshots":
        rows = social_snapshots_sync(data.get("scope", ""))
    elif kind == "rss-feeds":
        rows = rss_feeds_sync(data.get("scope", ""))
    elif kind == "finance-local":
        rows, mcp_tools = finance_local_sync(data.get("scope", ""), data.get("secret", ""))
    elif kind == "state-grid":
        rows = state_grid_sync(data.get("scope", ""))
    elif kind=="apple-weather" and "rows" not in data:rows=weather_city(data.get("scope",""))
    else:rows=[entry(r["id"],r["time"],r["title"],r["body"]) for r in data["rows"]]
    commit(Path(data["root"])/kind,rows,account=account,mcp_tools=mcp_tools)
    print(json.dumps({"count":len(rows),"updated":updated}))


if __name__=="__main__":
    try:main()
    except Failure as error: print(json.dumps({"error":str(error)}))
    except (TimeoutError, OSError): print('{"error":"network"}')
    except Exception: print('{"error":"format"}')

