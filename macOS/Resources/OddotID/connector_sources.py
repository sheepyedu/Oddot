"""Fixed, read-only provider adapters. Only the app's signed copy runs. Input from stdin."""
import base64
import csv
import hashlib
import io
import json
import os
import re
import secrets
import sqlite3
import ssl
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
)
LIVE_MCP = (
    "tencent-docs",
    "amap-maps",
    "caiyun-weather",
    "mcdonalds",
    "variflight",
    "rollinggo-hotel",
)
APPLE = ("apple-reminders", "apple-notes", "apple-weather")
SERVICES = APPLE + CLOUD + ("wechat-export", "wecom", "cn-bills", "rail-12306")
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
}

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
    if p.scheme != "https" or p.netloc not in HOSTS or p.fragment:
        raise Failure("destination")
    return p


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


def _mcp_endpoint(kind, token):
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
):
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
    if frame.get("error"):
        err = frame["error"]
        code = err.get("code") if isinstance(err, dict) else None
        msg = str(err.get("message", "") if isinstance(err, dict) else err).lower()
        if code in (-32001, 401, 403) or "unauth" in msg or "invalid token" in msg or "forbidden" in msg:
            raise Failure("auth")
        if code == 429 or "rate" in msg:
            raise Failure("rate")
        raise Failure("api")
    return frame.get("result"), new_session


_MCP_WRITE_RE = re.compile(
    r"(?:^|[_-])(create|update|edit|write|delete|remove|drop|destroy|insert|append|replace|"
    r"set|put|post|send|submit|order|pay|book|buy|claim|redeem|cancel|share|grant|revoke|upload|import)(?:$|[_-])",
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
    if _MCP_WRITE_RE.search(name):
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
    if kind not in LIVE_MCP:
        raise Failure("source")
    endpoint, headers = _mcp_endpoint(kind, token)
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


def mcp_call_tool(kind, token, tool_name, arguments=None, *, transport_raw=None):
    if kind not in LIVE_MCP:
        raise Failure("source")
    tool_name = str(tool_name or "").strip()
    if not tool_name:
        raise Failure("format")
    endpoint, headers = _mcp_endpoint(kind, token)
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
    result, _ = _mcp_rpc(
        endpoint,
        headers,
        "tools/call",
        params={"name": tool_name, "arguments": arguments if isinstance(arguments, dict) else {}},
        session_id=session_id,
        transport_raw=raw_fn,
        request_id=2,
    )
    return {"ok": True, "result": result}


def collect(kind, token, scope, transport=fetch, *, transport_raw=None):
    if kind not in CLOUD: raise Failure("source")
    if kind in LIVE_MCP:
        rows, _ = _mcp_handshake_and_catalog(
            kind, token, scope, transport_raw=_as_raw_transport(transport, transport_raw)
        )
        return rows, None
    token, renewed = renew(kind, token.strip(), transport)
    if not re.fullmatch(r"[!-~]{6,16384}", token): raise Failure("auth")
    if kind == "weread":
        rows = _collect_weread(token, scope, raw_transport=_as_raw_transport(transport, transport_raw))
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
                    data.get("from_station", ""),
                    data.get("to_station", ""),
                    data.get("date", ""),
                    cache_dir=cache_dir,
                ),
                ensure_ascii=False,
            )
        )
        return
    if kind in LIVE_MCP and action == "mcp_call":
        print(
            json.dumps(
                mcp_call_tool(
                    kind,
                    data.get("secret", ""),
                    data.get("tool", ""),
                    data.get("arguments") or {},
                ),
                ensure_ascii=False,
            )
        )
        return
    updated=None
    account=None
    mcp_tools=None
    if kind in LIVE_MCP:
        rows, mcp_tools = _mcp_handshake_and_catalog(kind, data["secret"], data.get("scope", ""))
    elif kind in CLOUD:
        rows, updated = collect(kind, data["secret"], data.get("scope", ""))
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
    elif kind=="apple-weather" and "rows" not in data:rows=weather_city(data.get("scope",""))
    else:rows=[entry(r["id"],r["time"],r["title"],r["body"]) for r in data["rows"]]
    commit(Path(data["root"])/kind,rows,account=account,mcp_tools=mcp_tools)
    print(json.dumps({"count":len(rows),"updated":updated}))


if __name__=="__main__":
    try:main()
    except Failure as error: print(json.dumps({"error":str(error)}))
    except (TimeoutError, OSError): print('{"error":"network"}')
    except Exception: print('{"error":"format"}')

