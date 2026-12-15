"""Servidor falso da API do Dokploy para testar dokploy-deploy.sh.

uso: python3 -I fake_dokploy.py <cenario.json> <arquivo-da-porta>

Campos do cenário:
  api_key, compose_id, app_name, env       o compose que o servidor guarda
  response_app_name                        appName devolvido (simula outro compose)
  deploy_results   resultado de cada deployment, em ordem; depois do fim, "done"
  running_polls    consultas em "running" antes do resultado
  hang             o deployment nunca termina
  bad_tags         tags que sobem quebradas (contêiner unhealthy, /api/health 500)
  health_pattern   respostas de /api/health para tags boas, em ciclo:
                   "200", "502", "drop" (fecha sem responder) ou "sleep" (demora 2 s)
  bad_health       resposta de /api/health para tags ruins (padrão "500")
  containers       "ok" (padrão), "403" ou "missing" (lista sem o serviço)
  starting_polls   consultas em "health: starting" depois de o contêiner subir
  not_recreated    o deploy não recria o contêiner (mesmo containerId e uptime)
  empty_polls      consultas de contêineres com lista vazia logo depois de recriar
  crash_seq        para tags ruins, sequência (em ciclo) de leituras do contêiner:
                   "restarting", "starting" (Up 1 second, health: starting) ou
                   "up:<segundos>" (mesmo containerId, health: starting)
  mutate_after_update  quantas gravações são seguidas de uma edição no painel
  appear_delay     segundos entre o compose.deploy e o registro do deployment
                   (fila do worker do Dokploy); o compose fica em "running" na fila
                   só se queued_running for true
  unreachable      nenhuma requisição recebe resposta (runner sem rota até o painel)
  faults           [{method, path, nth: [1, 2] ou "all", action}] com action:
                   "drop", "502" (sem aplicar) ou "apply_then_drop", "apply_then_502"
GET /_state devolve o estado para os testes.
"""
import json
import re
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

scenario = json.load(open(sys.argv[1]))
lock = threading.Lock()
TAG_RE = re.compile(r"^[ \t]*IMAGE_TAG[ \t]*=[ \t]*[\"']?([^\"'\r\n]*)[\"']?\r?$", re.M)
APP = scenario.get("app_name", "documenso-prod-test")


def env_tag(env):
    m = TAG_RE.search(env)
    return m.group(1).strip() if m else None


state = {
    "env": scenario["env"],
    "deployed_tag": env_tag(scenario["env"]),
    "container_started": time.time() - 7200,
    "container_gen": 1,
    "since_recreate": 0,
    "container_polls": 0,
    "deployments": [],
    "deploy_calls": 0,
    "updates": [],
    "requests": [],
    "counts": {},
    "health_calls": 0,
    "polls": {},
}


def uptime(seconds):
    s = int(seconds)
    if s < 60:
        return f"{s} seconds"
    if s < 120:
        return "About a minute"
    if s < 3600:
        return f"{s // 60} minutes"
    if s < 7200:
        return "About an hour"
    return f"{s // 3600} hours"


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"

    def log_message(self, *args):
        pass

    def send(self, code, body):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def drop(self):
        self.close_connection = True

    def fault(self, method, path):
        key = f"{method} {path}"
        n = state["counts"].get(key, 0) + 1
        state["counts"][key] = n
        for f in scenario.get("faults", []):
            if f["method"] == method and f["path"] == path and (f["nth"] == "all" or n in f["nth"]):
                return f["action"]
        return None

    def authed(self):
        if self.headers.get("x-api-key") != scenario["api_key"]:
            # Corpo com dado sensível: o script não pode imprimir corpos de erro.
            self.send(401, {"message": "Unauthorized", "leak": scenario.get("error_body_secret", "")})
            return False
        return True

    def health(self):
        bad = state["deployed_tag"] in scenario.get("bad_tags", [])
        if bad:
            action = scenario.get("bad_health", "500")
        else:
            pattern = scenario.get("health_pattern", ["200"])
            action = pattern[state["health_calls"] % len(pattern)]
            state["health_calls"] += 1
        return action

    def containers(self):
        mode = scenario.get("containers", "ok")
        if mode == "403":
            return self.send(403, {"message": "forbidden"})
        db = {"containerId": "db1", "name": f"{APP}-database-1", "state": "running",
              "status": "Up 3 hours (healthy)"}
        if mode == "missing":
            return self.send(200, [db])
        state["since_recreate"] += 1
        if state["since_recreate"] <= scenario.get("empty_polls", 0):
            return self.send(200, [])
        up = time.time() - state["container_started"]
        state["container_polls"] += 1
        bad = state["deployed_tag"] in scenario.get("bad_tags", [])
        cid = f"app{state['container_gen']}"
        name = f"{APP}-documenso-1"
        seq = scenario.get("crash_seq")
        if bad and seq:
            item = seq[(state["container_polls"] - 1) % len(seq)]
            if item == "restarting":
                app = {"containerId": cid, "name": name, "state": "restarting",
                       "status": "Restarting (1) 2 seconds ago"}
            elif item == "starting":
                app = {"containerId": cid, "name": name, "state": "running",
                       "status": "Up 1 second (health: starting)"}
            else:
                app = {"containerId": cid, "name": name, "state": "running",
                       "status": f"Up {item.split(':')[1]} seconds (health: starting)"}
            return self.send(200, [db, app])
        if state["container_polls"] <= scenario.get("starting_polls", 0):
            health = "health: starting"
        else:
            health = "unhealthy" if bad else "healthy"
        app = {"containerId": cid, "name": name, "state": "running",
               "status": f"Up {uptime(up)} ({health})"}
        return self.send(200, [db, app])

    def compose_status(self):
        for d in state["deployments"]:
            if d["status"] == "running" and (d["visible"] or scenario.get("queued_running")):
                return "running"
        return "done"

    def refresh_visibility(self):
        delay = scenario.get("appear_delay", 0)
        for d in state["deployments"]:
            if not d["visible"] and time.time() - d["posted"] >= delay:
                d["visible"] = True

    def do_GET(self):
        url = urlparse(self.path)
        q = parse_qs(url.query)
        with lock:
            if url.path == "/_state":
                return self.send(200, state)
            if scenario.get("unreachable"):
                state["requests"].append(["GET", url.path])
                return self.drop()
            if url.path == "/api/health":
                action = self.health()
        if url.path == "/api/health":
            if action == "drop":
                return self.drop()
            if action == "sleep":
                time.sleep(2)
                action = "200"
            return self.send(int(action), {"status": "ok" if action == "200" else "error"})
        with lock:
            state["requests"].append(["GET", url.path])
            action = self.fault("GET", url.path)
            if action == "drop":
                return self.drop()
            if action == "502":
                return self.send(502, {"message": "bad gateway"})
            if not self.authed():
                return
            if url.path == "/api/docker.getContainersByAppNameMatch":
                if q.get("appName") != [APP] or q.get("appType") != ["docker-compose"]:
                    return self.send(200, [])
                return self.containers()
            if q.get("composeId") != [scenario["compose_id"]]:
                return self.send(404, {"message": "not found"})
            self.refresh_visibility()
            if url.path == "/api/compose.one":
                return self.send(200, {
                    "composeId": scenario["compose_id"],
                    "name": "assinaturas",
                    "appName": scenario.get("response_app_name", APP),
                    "composeStatus": self.compose_status(),
                    "env": state["env"],
                    "composeFile": "services: {}",
                })
            if url.path == "/api/deployment.allByCompose":
                for d in state["deployments"]:
                    if d["status"] != "running" or d["final"] == "hang" or not d["visible"]:
                        continue
                    n = state["polls"].get(d["deploymentId"], 0) + 1
                    state["polls"][d["deploymentId"]] = n
                    if n > scenario.get("running_polls", 1):
                        d["status"] = d["final"]
                        if d["final"] == "done":
                            if not scenario.get("not_recreated"):
                                state["container_started"] = time.time()
                                state["container_polls"] = 0
                                state["container_gen"] += 1
                                state["since_recreate"] = 0
                            state["deployed_tag"] = d["tag"]
                visible = [
                    {k: d[k] for k in ("deploymentId", "status", "createdAt", "title")}
                    for d in state["deployments"] if d["visible"]
                ]
                return self.send(200, sorted(visible, key=lambda d: d["createdAt"], reverse=True))
            return self.send(404, {"message": "no route"})

    def do_POST(self):
        url = urlparse(self.path)
        length = int(self.headers.get("content-length") or 0)
        raw = self.rfile.read(length)
        with lock:
            state["requests"].append(["POST", url.path])
            if scenario.get("unreachable"):
                return self.drop()
            action = self.fault("POST", url.path)
            if action == "drop":
                return self.drop()
            if action == "502":
                return self.send(502, {"message": "bad gateway"})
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
                if state.setdefault("mutations", 0) < scenario.get("mutate_after_update", 0):
                    # Alguém edita o env no painel logo depois da gravação.
                    state["mutations"] += 1
                    state["env"] = state["env"].rstrip("\n") + "\nEDITED_IN_PANEL=1\n"
                result = {"composeId": scenario["compose_id"]}
            elif url.path == "/api/compose.deploy":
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
                    "posted": time.time(),
                    "visible": scenario.get("appear_delay", 0) == 0,
                })
                result = True
            else:
                return self.send(404, {"message": "no route"})
            if action == "apply_then_drop":
                return self.drop()
            if action == "apply_then_502":
                return self.send(502, {"message": "bad gateway"})
            return self.send(200, result)


server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
with open(sys.argv[2], "w") as f:
    f.write(str(server.server_address[1]))
server.serve_forever()
