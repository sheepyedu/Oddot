#!/usr/bin/python3 -I
"""HTTPS loopback receiver and isolated CLI double for check-assistant.sh --routing-only."""
import http.client
import http.server
import json
import os
from pathlib import Path
import re
import ssl
import subprocess
import sys
import threading
import urllib.parse

folder = Path(__file__).resolve().parent
cert = folder / "test.pem"
key = folder / "test.key"
calls = []


class Receiver(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        assert self.path == "/approved/v1/responses"
        assert self.headers.get("Authorization") == "Bearer route-fixture-token"
        assert body["model"] == "route-fixture-model"
        marker = re.search(r"ROUTE_[A-Z]+", body["input"]).group()
        assert body["web"] == ("live" if marker == "ROUTE_WEB" else "disabled")
        calls.append(marker)
        self.send_response(200)
        self.end_headers()
        self.wfile.write(json.dumps({"output_text": "received " + marker}).encode())


def serve():
    assert folder == Path(os.environ["ODDOT_PROJECT_ROOT"]).resolve()
    assert (folder / "profile").resolve() == Path(os.environ["HOME"]).resolve()
    config = folder / "test.cnf"
    config.write_text("[req]\ndistinguished_name=dn\nx509_extensions=ext\n[dn]\n[ext]\nsubjectAltName=IP:127.0.0.1\n")
    subprocess.run(["/usr/bin/openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes",
                    "-subj", "/CN=127.0.0.1", "-days", "1", "-keyout", key, "-out", cert,
                    "-config", config], check=True, stderr=subprocess.DEVNULL)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(cert, key)
    with http.server.HTTPServer(("127.0.0.1", 0), Receiver) as server:
        server.socket = context.wrap_socket(server.socket, server_side=True)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        env = dict(os.environ, ODDOT_ROUTE_BASE=f"https://127.0.0.1:{server.server_port}/approved/v1")
        subprocess.run(sys.argv[2:], check=True, env=env, timeout=60)
        server.shutdown()
    assert calls == ["ROUTE_PERSON", "ROUTE_REVIEW", "ROUTE_GUIDE", "ROUTE_CHAT", "ROUTE_WEB", "ROUTE_TASKS"], calls
    print("PASS loopback HTTPS captured exactly six approved requests, including path, key, model and web scope")


def cli(args):
    assert args[0] == "exec" and args[-1] == "-" and "--ignore-user-config" in args
    prompt = sys.stdin.read()
    model = args[args.index("--model") + 1]
    settings = dict(args[i + 1].split("=", 1) for i, arg in enumerate(args) if arg == "-c")
    if prompt.strip() in ("ROUTE_LOGIN", "ROUTE_WORK"):
        assert "ODDOT_RESPONSES_KEY" not in os.environ and "model_provider" not in settings
        assert model == "gpt-6.3-astra"
        text = "local"
    else:
        assert "route-fixture-token" not in " ".join(args)
        assert settings["model_provider"] == '"oddot_api"'
        assert settings["model_providers.oddot_api.wire_api"] == '"responses"'
        assert settings["model_providers.oddot_api.env_key"] == '"ODDOT_RESPONSES_KEY"'
        assert settings["shell_environment_policy.exclude"] == '["ODDOT_RESPONSES_KEY"]'
        base = urllib.parse.urlsplit(json.loads(settings["model_providers.oddot_api.base_url"]))
        assert base.scheme == "https" and base.hostname == "127.0.0.1" and base.port
        conn = http.client.HTTPSConnection("127.0.0.1", base.port, timeout=5, context=ssl.create_default_context(cafile=cert))
        payload = dict(model=model, input=prompt, web=json.loads(settings["web_search"]))
        conn.request("POST", base.path + "/responses", json.dumps(payload),
                     {"Authorization": "Bearer " + os.environ["ODDOT_RESPONSES_KEY"]})
        text = json.load(conn.getresponse())["output_text"]
    print(json.dumps({"type": "item.completed", "item": {"type": "agent_message", "text": text}}))


if __name__ == "__main__":
    if sys.argv[1] == "--serve":
        serve()
    else:
        cli(sys.argv[1:])
