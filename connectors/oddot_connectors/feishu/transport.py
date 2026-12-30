"""Read-only Feishu IM transport. No dependency on the desktop assistant."""

import json
import re
import subprocess
import threading
import time
from collections.abc import Callable
from pathlib import Path
from typing import Protocol
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode
from urllib.request import HTTPRedirectHandler, Request, build_opener

from .. import accounts, runtime_env

DEFAULT_HOME = accounts.root() / "feishu"
SCOPES = (
    "im:chat:read",
    "im:message:readonly",
    "im:message.p2p_msg:get_as_user",
    "im:message.group_msg:get_as_user",
    "contact:user.base:readonly",
    "im:chat.members:read",
)


# A permanent refusal only applies to the credential which received it. Never
# include provider error bodies or identifiers in sync state or UI results.
TERMINAL = frozenset(
    {
        "feishu_refresh_revoked",
        "feishu_refresh_expired",
        "feishu_reauth_required",
        "feishu_client_invalid",
    }
)
SYNC_AUTH_ERRORS = TERMINAL | {"feishu_token_error", "feishu_oauth_network"}


class Problem(Exception):
    """Safe operational error. Never include credentials or response bodies."""


class Transport(Protocol):
    def identity(self) -> tuple[str, str, str]: ...
    def get(self, path: str, **params) -> dict: ...


def route(path):
    if not re.fullmatch(r"chats|chats/[\w-]+/members|messages|messages/[\w-]+", path):
        raise Problem("unsupported_route")
    return "/open-apis/im/v1/" + path


class OfficialCLI:
    def __init__(self, home=DEFAULT_HOME):
        self.home = Path(home)
        binary = self.home / "lark-cli"
        profile = runtime_env.FEISHU_PROFILE
        if accounts.provider == "feishu":
            # Reuse the installed executable, never the original login.
            binary = runtime_env.data_home() / "feishu/lark-cli"
            profile += "-" + accounts.active
        self.cli = [str(binary), "--profile", profile]

    def call(self, *args):
        rate_hits = 0
        reason = "cli_error"
        for attempt in range(3):
            rate_limited = False
            retry_after = 0
            try:
                p = subprocess.run(
                    [*self.cli, *args],
                    check=False,
                    capture_output=True,
                    timeout=65,
                    cwd=self.home,
                )
                x = json.loads(p.stdout or p.stderr)
                if not isinstance(x, dict):
                    raise ValueError("invalid_cli_json")
                if not p.returncode and x.get("ok", True):
                    return x
                e = x.get("error", {})
                if not isinstance(e, dict):
                    e = {}
                raw_kind = str(e.get("subtype", "cli_error"))
                raw_code = str(e.get("code", x.get("code", "")))
                if raw_code == "21001":
                    raise Problem("doubao_account_blocked")
                rate_limited = (
                    raw_code == "429"
                    or "rate" in raw_kind.lower()
                    or "too_many_requests" in raw_kind.lower()
                )
                raw_retry = e.get("retry_after")
                if isinstance(raw_retry, (int, float)) and raw_retry > 0:
                    retry_after = int(raw_retry)
                kind = raw_kind
                code = raw_code
                if not re.fullmatch(r"[a-z_0-9]+", kind + code):
                    kind, code = "error", ""
                reason = kind + " " + code
                if kind in ("missing_scope", "not_configured") or code in (
                    "99991679",
                    "99991403",
                    "99991672",
                    "99991663",
                    "99991668",
                ):
                    break
            except FileNotFoundError:
                raise Problem("install_cli_first") from None
            except (subprocess.TimeoutExpired, ValueError, OSError):
                reason = "timeout_or_cli"
            if attempt == 2:
                break
            if rate_limited:
                rate_hits += 1
                if rate_hits > 2:
                    break
                delay = min(8, max(2 ** (attempt + 1), retry_after))
                time.sleep(delay)
            else:
                time.sleep(2**attempt)
        raise Problem(reason.strip())

    def identity(self):
        data = self.call("whoami")
        user = data.get("onBehalfOf") or {}
        if (
            data.get("brand") != "feishu"
            or data.get("identity") != "user"
            or not user.get("openId")
            or not data.get("appId")
        ):
            raise Problem("login_required")
        return data["appId"], user["openId"], user.get("userName") or "我"

    def get(self, path, **params):
        resp = self.call(
            "api", "GET", route(path), "--as", "user", "--params", json.dumps(params)
        )
        if resp.get("identity") != "user":
            raise Problem("invalid_identity")
        return resp["data"]


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


class _CannotForceRefresh(Exception):
    pass


_FEISHU_AUTH_RETRY_CODES = frozenset({99991663, 99991668, 99991677})
_FEISHU_TRANSIENT_HTTP = frozenset({429, 502, 503, 504})


def _retry_delay(headers, attempt, cap=3.0):
    if headers is not None:
        raw = headers.get("Retry-After")
        if raw is not None:
            try:
                val = float(str(raw).strip())
                if val >= 0:
                    return min(cap, val)
            except ValueError:
                pass
    return min(cap, 0.5 * (2**attempt))


class UserTokenHTTP:
    """Host owns OAuth and refresh. Bind a single user token to one sync run."""

    def __init__(self, app_id: str, token_provider: Callable[..., str]):
        self.app_id = app_id
        self.provider = token_provider
        self._token = None
        self._lock = threading.Lock()
        self._open = build_opener(NoRedirect()).open

    def _refresh_token(self, stale_token: str) -> str:
        with self._lock:
            if self._token and self._token != stale_token:
                return self._token
            try:
                fresh = self.provider(force_refresh=True)
            except TypeError:
                raise _CannotForceRefresh() from None
            if not fresh:
                raise Problem("login_required")
            self._token = fresh
            return fresh

    def _read(self, endpoint, params):
        if not self._token:
            raise Problem("login_required")
        url = "https://open.feishu.cn" + endpoint
        if params:
            url += "?" + urlencode(params)
        refreshed = False
        transient = 0
        while True:
            used_token = self._token
            req = Request(url, headers={"Authorization": "Bearer " + used_token})
            try:
                with self._open(req, timeout=45) as response:
                    x = json.load(response)
            except HTTPError as e:
                code = e.code
                headers = getattr(e, "headers", None)
                try:
                    e.close()
                except Exception:
                    pass
                if code == 401 and not refreshed:
                    try:
                        self._refresh_token(used_token)
                    except _CannotForceRefresh:
                        raise Problem("http_401") from None
                    refreshed = True
                    continue
                if code in _FEISHU_TRANSIENT_HTTP and transient < 2:
                    delay = _retry_delay(headers, transient, cap=3.0)
                    transient += 1
                    time.sleep(delay)
                    continue
                raise Problem("http_" + str(code)) from None
            except (URLError, OSError):
                if transient < 2:
                    delay = _retry_delay(None, transient, cap=3.0)
                    transient += 1
                    time.sleep(delay)
                    continue
                raise Problem("network_or_response") from None
            except ValueError:
                raise Problem("network_or_response") from None
            if not isinstance(x, dict):
                raise Problem("feishu_response")
            fcode = x.get("code")
            if (
                isinstance(fcode, int)
                and fcode in _FEISHU_AUTH_RETRY_CODES
                and not refreshed
            ):
                try:
                    self._refresh_token(used_token)
                except _CannotForceRefresh:
                    raise Problem("feishu_" + str(fcode)) from None
                refreshed = True
                continue
            if fcode != 0 or not isinstance(x.get("data"), dict):
                raise Problem(
                    "feishu_" + (str(fcode) if isinstance(fcode, int) else "response")
                )
            return x["data"]

    def identity(self):
        self._token = self.provider()
        d = self._read("/open-apis/authen/v1/user_info", {})
        if not self.app_id or not d.get("open_id"):
            raise Problem("login_required")
        return self.app_id, d["open_id"], d.get("name") or "我"

    def get(self, path, **params):
        return self._read(route(path), params)
