"""Servidor falso da API do Dokploy para testar dokploy-deploy.sh.

uso: python3 -I fake_dokploy.py <cenario.json> <arquivo-da-porta>

O cenário define api_key, compose_id, env, deploy_results (resultado de cada
compose.deploy, em ordem; depois do fim, "done"), running_polls (consultas em
"running" antes do resultado), bad_tags (tags cuja saúde responde 500) e
hang (o deploy nunca termina). GET /_state devolve o estado para os testes.
"""
import json
import re
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

scenario = json.load(open(sys.argv[1]))
lock = threading.Lock()
TAG_RE = re.compile(r"^[ \t]*IMAGE_TAG[ \t]*=[ \t]*[\"']?([^\"'\r\n]*)[\"']?\r?$", re.M)


def env_tag(env):
    m = TAG_RE.search(env)
    return m.group(1).strip() if m else None


state = {
    "env": scenario["env"],
    "deployed_tag": env_tag(scenario["env"]),
    "deployments": [],
    "deploy_calls": 0,
    "updates": [],
    "requests": [],
    "polls": {},
}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def send(self, code, body):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def authed(self):
        if self.headers.get("x-api-key") != scenario["api_key"]:
            # Corpo com dado sensível: o script não pode imprimir corpos de erro.
            self.send(401, {"message": "Unauthorized", "leak": scenario.get("error_body_secret", "")})
            return False
        return True

    def do_GET(self):
        url = urlparse(self.path)
        q = parse_qs(url.query)
        with lock:
            if url.path == "/_state":
                return self.send(200, state)
            if url.path == "/api/health":
                ok = state["deployed_tag"] not in scenario.get("bad_tags", [])
                return self.send(200 if ok else 500, {"status": "ok" if ok else "error"})
            state["requests"].append(["GET", url.path])
            if not self.authed():
                return
            if q.get("composeId") != [scenario["compose_id"]]:
                return self.send(404, {"message": "not found"})
            if url.path == "/api/compose.one":
                return self.send(200, {
                    "composeId": scenario["compose_id"],
                    "name": "assinaturas",
                    "composeStatus": "done",
                    "env": state["env"],
                    "composeFile": "services: {}",
                })
            if url.path == "/api/deployment.allByCompose":
                for d in state["deployments"]:
                    if d["status"] != "running" or d["final"] == "hang":
                        continue
                    n = state["polls"].get(d["deploymentId"], 0) + 1
                    state["polls"][d["deploymentId"]] = n
                    if n > scenario.get("running_polls", 1):
                        d["status"] = d["final"]
                        if d["final"] == "done":
                            state["deployed_tag"] = d["tag"]
                visible = [
                    {k: d[k] for k in ("deploymentId", "status", "createdAt", "title")}
                    for d in state["deployments"]
                ]
                return self.send(200, sorted(visible, key=lambda d: d["createdAt"], reverse=True))
            return self.send(404, {"message": "no route"})

    def do_POST(self):
        url = urlparse(self.path)
        length = int(self.headers.get("content-length") or 0)
        raw = self.rfile.read(length)
        with lock:
            state["requests"].append(["POST", url.path])
            if not self.authed():
                return
            try:
                body = json.loads(raw)
            except ValueError:
                return self.send(400, {"message": "bad json"})
            if body.get("composeId") != scenario["compose_id"]:
                return self.send(404, {"message": "not found"})
            if url.path == "/api/compose.update":
                if set(body) != {"composeId", "env"}:
                    return self.send(400, {"message": "unexpected fields"})
                state["env"] = body["env"]
                state["updates"].append(env_tag(body["env"]))
                return self.send(200, {"composeId": scenario["compose_id"]})
            if url.path == "/api/compose.deploy":
                if set(body) != {"composeId"}:
                    return self.send(400, {"message": "unexpected fields"})
                results = scenario.get("deploy_results", [])
                i = state["deploy_calls"]
                final = "hang" if scenario.get("hang") else (results[i] if i < len(results) else "done")
                state["deploy_calls"] += 1
                state["deployments"].append({
                    "deploymentId": f"dep-{i + 1}",
                    "status": "running",
                    "createdAt": f"2026-12-14T00:00:{i + 10:02d}.000Z",
                    "title": "Manual deployment",
                    "final": final,
                    "tag": env_tag(state["env"]),
                })
                return self.send(200, True)
            return self.send(404, {"message": "no route"})


server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
with open(sys.argv[2], "w") as f:
    f.write(str(server.server_address[1]))
server.serve_forever()
