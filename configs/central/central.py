"""central-pc: som, musica, desligar, compartilhar e terminal para o app Central do PC (Android).

Escuta so no endereco do Tailscale e exige a senha em toda chamada. Detalhes no
AGENTS.md ("Central do celular").

  central-pc servir      o servico
  central-pc enviar ...  manda ao celular arquivos, um link ou um texto (sem nada: o texto copiado)
  central-pc senha       mostra a senha para digitar no app
  central-pc autorizar   libera o terminal para o celular que acabou de pedir
  central-pc esquecer    tira o acesso ao terminal de todos os celulares
  central-pc terminal    abre aqui o mesmo terminal do celular
"""

import hmac
import ipaddress
import json
import os
import secrets
import shutil
import socket
import subprocess
import sys
import threading
import time
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import caixa
import compartilhar
import terminal
from comum import AMBIENTE, Erro, rodar

ENDERECO = os.environ.get("CENTRAL_ENDERECO", "100.64.0.0")
PORTA = int(os.environ.get("CENTRAL_PORTA", "19780"))
SENHA = Path(os.environ.get("CENTRAL_SENHA", Path.home() / ".config/secrets/central_pc"))
SESSOES = Path(os.environ.get("CENTRAL_SESSOES", Path.home() / ".claude/sessions"))
DESLIGAR = os.environ.get("CENTRAL_DESLIGAR", "systemctl poweroff").split()
SPOTIFY = "http://127.0.0.1:19731/api/"
TAILNET = ipaddress.ip_network("100.64.0.0/10")

trava_som = threading.Lock()


# ── Som ──────────────────────────────────────────────────────────────────────

def nome_saida(s):
    n = s["name"]
    if "hdmi" in n:
        return "Monitor", "monitor"
    if ".analog" in n and ".usb-" not in n:
        return "Fone", "fone"
    p = s.get("properties", {})
    return p.get("device.product.name") or p.get("device.description") or n, "fone"


def som():
    padrao = rodar("pactl", "get-default-sink").strip()
    saidas, atual, volume, mudo = [], None, 0, False
    for s in json.loads(rodar("pactl", "-f", "json", "list", "sinks")):
        nome, tipo = nome_saida(s)
        saidas.append({"id": s["name"], "nome": nome, "tipo": tipo})
        if s["name"] == padrao:
            atual, mudo = padrao, s["mute"]
            volume = max(int(c["value_percent"].rstrip("%")) for c in s["volume"].values())
    return {"saidas": saidas, "atual": atual, "volume": volume, "mudo": mudo}


def mudar_som(p):
    with trava_som:
        s = som()
        ids = [x["id"] for x in s["saidas"]]
        nova = p.get("saida")
        if nova == "proxima" and ids:
            nova = ids[(ids.index(s["atual"]) + 1) % len(ids)] if s["atual"] in ids else ids[0]
        if nova is not None:
            if nova not in ids:
                raise Erro(400, "essa saída não existe mais")
            rodar("pactl", "set-default-sink", nova)
            for linha in rodar("pactl", "list", "short", "sink-inputs").splitlines():
                # um fluxo pode sumir ou recusar a troca; os outros seguem
                subprocess.run(["pactl", "move-sink-input", linha.split()[0], nova], capture_output=True, timeout=5)
        if "volume" in p or "passo" in p:
            v = p["volume"] if "volume" in p else s["volume"] + p["passo"]
            if type(v) is not int:
                raise Erro(400, "volume inválido")
            rodar("pactl", "set-sink-volume", "@DEFAULT_SINK@", f"{max(0, min(100, v))}%")
        if "mudo" in p:
            if type(p["mudo"]) is not bool:
                raise Erro(400, "mudo inválido")
            rodar("pactl", "set-sink-mute", "@DEFAULT_SINK@", "1" if p["mudo"] else "0")
        return som()


# ── Musica ───────────────────────────────────────────────────────────────────

def spotify(caminho, corpo=None):
    """Servico local do plugin spotify-player da barra; nao aparece no playerctl."""
    pedido = urllib.request.Request(SPOTIFY + caminho, None if corpo is None else json.dumps(corpo).encode(),
                                    {"Content-Type": "application/json"})
    with urllib.request.urlopen(pedido, timeout=4) as r:
        return json.load(r)


def tocadores():
    """Tudo que da para controlar, com o que esta tocando primeiro."""
    achados = []
    try:
        t = spotify("now-playing")
        if t.get("title"):
            achados.append({"fonte": "spotify", "nome": "Spotify", "titulo": t["title"],
                            "artista": t.get("artists") or "", "tocando": bool(t.get("isPlaying"))})
    except (OSError, ValueError):
        pass
    campos = "\x1f".join("{{%s}}" % c for c in ("playerInstance", "playerName", "status", "title", "artist"))
    r = subprocess.run(["playerctl", "-a", "metadata", "-f", campos], capture_output=True, text=True, timeout=5, env={**os.environ, "LC_ALL": "C.UTF-8"})
    for linha in r.stdout.splitlines():
        partes = linha.split("\x1f")
        # kdeconnect: e o que toca no proprio celular
        if len(partes) == 5 and partes[3] and not partes[0].startswith("kdeconnect"):
            achados.append({"fonte": partes[0], "nome": partes[1].capitalize(), "titulo": partes[3],
                            "artista": partes[4], "tocando": partes[2] == "Playing"})
    return sorted(achados, key=lambda t: not t["tocando"])


def musica():
    return next(iter(tocadores()), None)


def mudar_musica(p):
    acao = p.get("acao")
    if acao not in ("alternar", "proxima", "anterior"):
        raise Erro(400, "ação desconhecida")
    todos = tocadores()
    # a tela diz qual tocador mostrava; sem isso (widget), vale o primeiro
    t = next((t for t in todos if t["fonte"] == p.get("fonte")), todos[0] if todos else None)
    if t is None:
        raise Erro(409, "nada para tocar")
    if t["fonte"] == "spotify":
        try:
            spotify("player", {"action": {"alternar": "toggle", "proxima": "next", "anterior": "previous"}[acao]})
        except (OSError, ValueError):
            raise Erro(502, "o Spotify não respondeu")
    else:
        rodar("playerctl", "-p", t["fonte"], {"alternar": "play-pause", "proxima": "next", "anterior": "previous"}[acao])
    # o tocador leva um instante para refletir o comando
    for _ in range(6):
        time.sleep(0.25)
        novo = next((n for n in tocadores() if n["fonte"] == t["fonte"]), None)
        if novo != t:
            return novo or musica()
    return t


# ── Energia ──────────────────────────────────────────────────────────────────

def inicio(pid):
    try:
        return Path(f"/proc/{pid}/stat").read_text().rsplit(") ", 1)[1].split()[19]
    except (OSError, IndexError):
        return None


def agentes_trabalhando():
    nomes = []
    for f in SESSOES.glob("*.json"):
        try:
            s = json.loads(f.read_text())
        except (OSError, ValueError):
            continue
        ini = inicio(s.get("pid"))
        # pid reaproveitado por outro processo nao conta
        if ini is None or str(s.get("procStart") or ini) != ini:
            continue
        if s.get("status") != "idle":
            nomes.append(s.get("name") or "sessão sem nome")
    return sorted(nomes)


def vms_abertas():
    try:
        return rodar("virsh", "--connect", "qemu:///session", "list", "--name", espera=8).split()
    except (Erro, OSError, subprocess.TimeoutExpired):
        return None


def motivos():
    m = [f"{n} está trabalhando" for n in agentes_trabalhando()]
    vms = vms_abertas()
    if vms is None:
        m.append("Não consegui conferir se a VM está aberta")
    else:
        m += [f"A VM {v} está aberta" for v in vms]
    return m


def desligar(p):
    m = motivos()
    # so desliga por cima dos avisos que a pessoa viu
    novos = [x for x in m if x not in p.get("ciente", [])]
    if novos:
        raise Erro(409, "tem coisa aberta no PC", motivos=m)
    threading.Timer(1, lambda: subprocess.run(DESLIGAR)).start()
    return {"desligando": True}


# ── HTTP ─────────────────────────────────────────────────────────────────────

LER = {
    "/ola": lambda: {},
    "/estado": lambda: {"som": som(), "musica": musica()},
    "/energia": lambda: {"motivos": motivos()},
    "/terminal/desafio": terminal.desafio,
}
MUDAR = {
    "/som": mudar_som, "/musica": mudar_musica, "/desligar": desligar,
    "/link": compartilhar.link, "/texto": compartilhar.texto,
    "/terminal/parear": terminal.parear, "/terminal/entrar": terminal.entrar,
    "/caixa/chegou": caixa.chegou,
}


class Pedido(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    timeout = 20
    server_version, sys_version = "central", ""

    def log_message(self, *_):
        pass

    def responder(self, codigo, corpo):
        b = json.dumps(corpo, ensure_ascii=False).encode()
        self.send_response(codigo)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(b)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(b)
        self.close_connection = True

    def tratar(self, fazer):
        try:
            # o firewall do PC esta desligado: nada de fora do Tailscale passa daqui
            if ipaddress.ip_address(self.client_address[0]) not in TAILNET:
                raise Erro(403, "só pelo Tailscale")
            dada = self.headers.get("Authorization", "").encode()
            if not hmac.compare_digest(dada, b"Bearer " + self.server.senha):
                time.sleep(1)
                raise Erro(401, "senha errada")
            fazer()
        except Erro as e:
            self.responder(e.codigo, e.corpo)
        except (ValueError, TypeError):
            self.responder(400, {"erro": "pedido inválido"})
        except (ConnectionError, TimeoutError):
            pass
        except Exception as e:
            print(f"{self.path}: {e!r}", file=sys.stderr, flush=True)
            self.responder(500, {"erro": "erro no PC"})

    def rota(self, rotas):
        if self.path not in rotas:
            raise Erro(404, "não existe")
        return rotas[self.path]

    def ler(self):
        if self.path == "/terminal":
            # daqui em diante a conexao e do terminal, nao mais HTTP
            passe = self.headers.get("X-Passe", "")
            terminal.conferir_passe(passe)
            self.send_response(101)
            self.send_header("Upgrade", "central-terminal")
            self.send_header("Connection", "Upgrade")
            self.end_headers()
            self.close_connection = True
            return terminal.atender(self.connection, passe)
        if self.path == "/caixa":
            return self.responder(200, caixa.buscar(self.client_address[0], self.headers.get("X-Porta", "")))
        if self.path.startswith("/caixa/"):
            return self.mandar_arquivo(*caixa.conteudo(self.path.removeprefix("/caixa/")))
        self.responder(200, self.rota(LER)())

    def mandar_arquivo(self, f, tamanho):
        with f:
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Length", str(tamanho))
            self.send_header("Connection", "close")
            self.end_headers()
            self.close_connection = True
            shutil.copyfileobj(f, self.wfile, 1 << 18)

    def mudar(self):
        n = int(self.headers.get("Content-Length") or -1)
        if self.path == "/arquivo":
            return self.responder(200, compartilhar.arquivo(self.rfile, n, self.headers.get("X-Nome", "")))
        fazer = self.rota(MUDAR)
        if not 0 < n <= 1 << 20:
            raise Erro(400, "pedido inválido")
        p = json.loads(self.rfile.read(n))
        if not isinstance(p, dict):
            raise Erro(400, "pedido inválido")
        self.responder(200, fazer(p))

    def do_GET(self):
        self.tratar(self.ler)

    def do_POST(self):
        self.tratar(self.mudar)


class Servidor(ThreadingHTTPServer):
    daemon_threads = True

    def server_bind(self):
        # IP_FREEBIND: no boot o servico pode subir antes do Tailscale
        self.socket.setsockopt(socket.IPPROTO_IP, 15, 1)
        super().server_bind()


def senha():
    if not SENHA.exists():
        SENHA.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
        # sem letras que se confundem ao digitar no celular
        s = "".join(secrets.choice("abcdefghjkmnpqrstuvwxyz23456789") for _ in range(20))
        with open(os.open(SENHA, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as f:
            f.write(s + "\n")
    s = SENHA.read_text().strip()
    if len(s) < 12:
        sys.exit(f"senha curta demais em {SENHA}")
    return s


def main():
    match sys.argv[1:]:
        case ["servir"]:
            servidor = Servidor((ENDERECO, PORTA), Pedido)
            servidor.senha = senha().encode()
            threading.Thread(target=caixa.insistir, daemon=True).start()
            servidor.serve_forever()
        case ["enviar", *oque]:
            caixa.enviar(oque)
        case ["senha"]:
            print(senha())
        case ["autorizar"]:
            terminal.autorizar()
        case ["esquecer"]:
            terminal.esquecer()
        case ["terminal"]:
            os.execve(terminal.comando()[0], terminal.comando(), terminal.ambiente())
        case _:
            sys.exit(__doc__)


main()
