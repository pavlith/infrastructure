"""Bootstrap through the 3X-UI CLI/API and operate the local Compose service."""

import datetime
import fcntl
import http.client
import json
import os
from pathlib import Path
import secrets
import sqlite3
import stat
import subprocess
import sys
import tempfile
from urllib.parse import parse_qs, urlsplit
from uuid import uuid4

MARKER = Path(".bootstrap")
DB = Path("db/x-ui.db")
INBOUND = "Caddy VLESS WebSocket"
CLIENT = "stage09-test"
HOST = "Caddy public TLS"


class OperationError(Exception):
    pass


def private_json(path, value):
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as handle:
        temporary = Path(handle.name)
        try:
            json.dump(value, handle)
            handle.close()
            os.replace(temporary, path)
        finally:
            temporary.unlink(missing_ok=True)


def generate(path, panel, domain, panel_port, xray_port, ws_path, gateway, base_path=""):
    path = Path(path)
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    if path.parent.stat().st_mode & 0o077:
        raise OperationError("каталог локального состояния должен иметь режим 0700")
    parameters = dict(panel=panel, domain=domain, panel_port=int(panel_port),
                      xray_port=int(xray_port), ws_path=ws_path, gateway=gateway)
    with (path.parent / ".lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if path.exists():
            if path.is_symlink() or stat.S_IMODE(path.stat().st_mode) != 0o600:
                raise OperationError("файл локального состояния должен иметь режим 0600")
            data = json.loads(path.read_text())
            if (any(data.get(key) != value for key, value in parameters.items()) or
                    (data["base"] == "/") != (base_path == "/")):
                raise OperationError("параметры отличаются от сохранённой начальной конфигурации")
        else:
            base = base_path or f"/{secrets.token_urlsafe(24)}/"
            data = dict(parameters, base=base, panel_url=f"https://{panel}{base}",
                        username=f"operator-{secrets.token_hex(6)}",
                        password=secrets.token_urlsafe(36), client_id=str(uuid4()),
                        sub_id=secrets.token_hex(12))
            private_json(path, data)
    print(json.dumps(data))


def phase():
    if MARKER.exists():
        state = json.loads(MARKER.read_text())
        if state not in {"initializing", "prepared", "configured", "ready"}:
            raise OperationError("неизвестное состояние инициализации")
        if state != "initializing" and not DB.is_file():
            raise OperationError("не найдена база данных, требуется восстановление")
        return state
    if DB.exists():
        raise OperationError("найдена база без маркера, требуется процедура восстановления")
    return "new"


def prepare(data):
    state = phase()
    if state not in {"new", "initializing"}:
        return
    if state == "initializing" and DB.exists():
        raise OperationError("CLI ранее был прерван; проверьте базу перед повтором")
    private_json(MARKER, "initializing")
    result = subprocess.run(
        ["docker", "compose", "run", "--rm", "--no-deps", "--entrypoint", "/app/x-ui",
         "3xui", "setting", "-port", str(data["panel_port"]), "-webBasePath", data["base"],
         "-username", data["username"], "-password", data["password"]],
        capture_output=True, text=True, check=False,
    )
    if result.returncode or "Username and password updated successfully" not in result.stdout:
        raise OperationError("CLI не подтвердил создание администратора")
    os.chmod(DB, 0o600)
    private_json(MARKER, "prepared")
    print("changed")


class Panel:
    def __init__(self, data, public=False):
        self.base = data["base"]
        self.domain = data["panel"]
        self.origin = f"https://{self.domain}"
        self.connection = (http.client.HTTPSConnection(self.domain, timeout=10)
                           if public else http.client.HTTPConnection(
                               "127.0.0.1", data["panel_port"], timeout=10))
        self.cookie = ""
        self.csrf = ""
        self.secure_cookie = False
        self.public = public

    def request(self, route, payload=None):
        headers = {"Host": self.domain, "Origin": self.origin,
                   "X-Requested-With": "XMLHttpRequest", "Accept": "application/json"}
        if self.cookie:
            headers["Cookie"] = self.cookie
        if not self.public:
            headers.update({"Origin": f"http://{self.domain}", "X-Forwarded-Proto": "http"})
        method = "GET"
        if payload is not None:
            method = "POST"
            headers.update({"Content-Type": "application/json", "X-CSRF-Token": self.csrf})
        self.connection.request(method, self.base + route,
                                None if payload is None else json.dumps(payload), headers)
        response = self.connection.getresponse()
        for name, value in response.getheaders():
            if name.lower() == "set-cookie" and value.startswith("3x-ui="):
                self.cookie = value.split(";", 1)[0]
                attributes = {part.strip().lower() for part in value.split(";")[1:]}
                self.secure_cookie = {"secure", "httponly", "samesite=lax"} <= attributes
        body = response.read()
        if response.status != 200:
            raise OperationError(f"API {route}: HTTP {response.status}")
        try:
            result = json.loads(body)
        except ValueError:
            raise OperationError(f"API {route}: получен ответ без JSON") from None
        if not isinstance(result, dict) or result.get("success") is not True:
            raise OperationError(f"API {route}: запрос отклонён")
        return result.get("obj")

    def login(self, data):
        self.csrf = self.request("csrf-token")
        self.request("login", {"username": data["username"], "password": data["password"],
                               "twoFactorCode": data.get("two_factor_code", "")})
        if self.public and not self.secure_cookie:
            raise OperationError("HTTPS: у сессионной cookie отсутствуют защищённые атрибуты")
        self.csrf = self.request("csrf-token")


def share_link(panel, data):
    links = panel.request(f"panel/api/clients/links/{CLIENT}")
    if not isinstance(links, list) or len(links) != 1:
        raise OperationError("API не вернул одну клиентскую ссылку")
    link = links[0]
    endpoint = urlsplit(link)
    params = parse_qs(endpoint.query)
    if (endpoint.scheme, endpoint.username, endpoint.hostname, endpoint.port) != (
        "vless", data["client_id"], data["domain"], 443,
    ) or any(params.get(key) != [value] for key, value in {
        "type": "ws", "security": "tls", "path": data["ws_path"], "sni": data["domain"],
    }.items()):
        raise OperationError("параметры ссылки расходятся с публичным VLESS WebSocket")
    return link


def configure(data):
    if phase() == "ready":
        return
    if phase() == "configured":
        print("changed")
        return
    if phase() != "prepared":
        raise OperationError("CLI ещё не подготовил учётную запись")
    panel = Panel(data)
    panel.login(data)
    setting_route = "panel/api/setting/"
    settings = panel.request(setting_route + "all", {})
    desired = dict(webDomain=data["panel"], sessionMaxAge=60, subEnable=False,
                   trustedProxyCIDRs=f"{data['gateway']}/32")
    if any(settings.get(key) != value for key, value in desired.items()):
        panel.request(setting_route + "update", settings | desired)

    inbound_route = "panel/api/inbounds/"
    inbounds = panel.request(inbound_route + "list") or []
    if inbounds:
        if len(inbounds) != 1 or inbounds[0]["remark"] != INBOUND:
            raise OperationError("начальная конфигурация обнаружила существующие inbounds")
        inbound_id = inbounds[0]["id"]
    else:
        inbound = panel.request(inbound_route + "add", {
            "remark": INBOUND, "enable": True, "port": data["xray_port"], "protocol": "vless",
            "settings": {"decryption": "none", "encryption": "none", "clients": [
                {"id": data["client_id"], "email": CLIENT, "enable": True, "subId": data["sub_id"]},
            ]},
            "streamSettings": {"network": "ws", "security": "none",
                               "wsSettings": {"path": data["ws_path"]}},
            "sniffing": {"enabled": False},
        })
        inbound_id = inbound["id"]

    hosts = panel.request("panel/api/hosts/raw") or []
    if not any(host["inboundId"] == inbound_id and host["remark"] == HOST for host in hosts):
        panel.request("panel/api/hosts/add", {
            "inboundIds": [inbound_id], "remark": HOST, "hosts": [data["domain"]],
            "port": 443, "security": "tls", "sni": data["domain"],
            "hostHeader": data["domain"], "path": data["ws_path"],
        })
    share_link(panel, data)
    private_json(MARKER, "configured")
    print("changed")


def http_status(domain, port, path="/", tls=False, loopback=False, websocket=False):
    address = "127.0.0.1" if loopback else domain
    transport = http.client.HTTPSConnection if tls else http.client.HTTPConnection
    connection = transport(address, port, timeout=10)
    headers = {"Host": domain}
    if websocket:
        headers.update({"Connection": "Upgrade", "Upgrade": "websocket",
                        "Sec-WebSocket-Version": "13",
                        "Sec-WebSocket-Key": "dGhlIHNhbXBsZSBub25jZQ=="})
    try:
        connection.request("GET", path, headers=headers)
        return connection.getresponse().status
    finally:
        connection.close()


def loopback(panel, domain, panel_port, xray_port, ws_path, root_status="404"):
    if http_status(panel, int(panel_port), loopback=True) != int(root_status):
        raise OperationError(f"корень локальной панели должен возвращать {root_status}")
    if http_status(domain, int(xray_port), ws_path, loopback=True, websocket=True) != 101:
        raise OperationError("локальный Xray не переключил соединение на WebSocket")
    print("Панель на loopback, Xray WebSocket 101")


def probe(panel, domain, ws_path, root_status="404"):
    for name, https_status in ((panel, int(root_status)), (domain, 404)):
        if http_status(name, 80) != 404 or http_status(name, 443, tls=True) != https_status:
            raise OperationError(f"{name}: ожидались HTTP 404 и HTTPS {https_status} на корневом пути")
    if http_status(domain, 443, ws_path, tls=True, websocket=True) != 101:
        raise OperationError("публичный Xray не переключил соединение на WebSocket")
    print(f"TLS обоих доменов, HTTPS панели {root_status}, HTTP 404 и WebSocket 101")


def authenticate():
    data = json.load(sys.stdin)
    panel = Panel(data, public=True)
    panel.login(data)
    link = share_link(panel, data)
    if (http_status(data["domain"], 443, data["base"], tls=True) != 404 or
            http_status(data["panel"], 80, data["base"]) != 404):
        raise OperationError("панель доступна через клиентский домен или HTTP")
    print(json.dumps({"client_url": link}))


def backup():
    timestamp = datetime.datetime.now(datetime.UTC).strftime("%Y%m%dT%H%M%SZ")
    with tempfile.NamedTemporaryFile(prefix=".snapshot-", dir="backup", delete=False) as handle:
        temp = Path(handle.name)
    try:
        with sqlite3.connect(f"{DB.resolve().as_uri()}?mode=ro", uri=True, timeout=15) as source:
            with sqlite3.connect(temp) as destination:
                source.backup(destination)
                if destination.execute("PRAGMA quick_check").fetchall() != [("ok",)]:
                    raise OperationError("SQLite quick_check обнаружил ошибку")
        target = Path("backup") / f"x-ui-{timestamp}-{secrets.token_hex(4)}.db"
        os.replace(temp, target)
        print(target)
    finally:
        temp.unlink(missing_ok=True)


def main(action, *args):
    os.umask(0o077)
    if action == "generate":
        generate(*args)
    elif action == "phase":
        print(phase())
    elif action == "loopback":
        loopback(*args)
    elif action == "probe":
        probe(*args)
    elif action == "authenticate":
        authenticate()
    elif action == "backup":
        backup()
    elif action in {"prepare", "configure", "finish"}:
        with Path(".bootstrap.lock").open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            if action == "finish":
                if phase() == "configured":
                    private_json(MARKER, "ready")
                    print("changed")
            elif action == "prepare":
                prepare(json.load(sys.stdin))
            else:
                configure(json.load(sys.stdin))
    else:
        raise OperationError("неизвестная операция")


if __name__ == "__main__":
    try:
        main(*sys.argv[1:])
    except OperationError as error:
        sys.exit(str(error))
    except Exception as error:
        sys.exit(f"Сбой операции 3X-UI: {type(error).__name__}")
