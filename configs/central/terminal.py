"""Terminal do PC no celular.

Quem tem a senha da central ainda nao entra aqui. O celular tem uma chave que so
assina com a digital, e o PC so aceita a chave que alguem autorizou nele com
`central-pc autorizar`. Assinando um desafio, o celular ganha um passe de poucos
minutos, que serve para reconectar sem pedir a digital a cada queda da rede.

A conversa e um tmux proprio (tmux -L central) num scope do systemd: fechar o app
ou reiniciar o servico nao encerra nada.

Quadros nos dois sentidos: 1 byte de tipo, 4 de tamanho, conteudo.
  celular -> PC   0 teclas   1 tamanho (colunas, linhas, 2 bytes cada)   2 estou aqui
                  3 sair da rolagem   4 abas (json: {"abrir": true}, {"ir": id} ou {"fechar": id})
  PC -> celular   0 tela     1 cores (json)   2 estou aqui   3 o terminal foi encerrado
                  4 abas (json, so quando mudam); cada aba e uma janela do tmux
"""

import base64
import fcntl
import hashlib
import json
import os
import pty
import re
import secrets
import select
import shutil
import socket
import struct
import subprocess
import sys
import termios
import threading
import time
from pathlib import Path

from comum import Erro, ambiente_sessao, avisar

ESTADO = Path(os.environ.get("CENTRAL_ESTADO", Path.home() / ".local/state/central-pc"))
AUTORIZADOS = ESTADO / "autorizados.json"
PENDENTE = ESTADO / "pendente.json"
SOQUETE = os.environ.get("CENTRAL_TMUX", "central")
CONF = Path(__file__).with_name("tmux.conf")
CORES = Path.home() / ".config/current-theme/kitty-colors.conf"
PREFIXO = b"central-terminal:"
PASSE_S, DESAFIO_S, PENDENTE_S = 300, 120, 600
MUDO_S = 60

trava = threading.Lock()
desafios = {}
passes = {}


# ── Quem pode entrar ─────────────────────────────────────────────────────────

def ler(arq, padrao):
    try:
        return json.loads(arq.read_text())
    except (OSError, ValueError):
        return padrao


def gravar(arq, dados):
    ESTADO.mkdir(parents=True, exist_ok=True, mode=0o700)
    novo = arq.with_suffix(f".{os.getpid()}.novo")
    with open(os.open(novo, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
        json.dump(dados, f)
    novo.replace(arq)


def codigo(chave):
    h = hashlib.sha256(base64.b64decode(chave)).hexdigest()[:12].upper()
    return " ".join(h[i:i + 4] for i in (0, 4, 8))


def carregar(chave):
    from cryptography.hazmat.primitives.asymmetric import ec
    from cryptography.hazmat.primitives.serialization import load_der_public_key
    k = load_der_public_key(base64.b64decode(chave, validate=True))
    if not isinstance(k, ec.EllipticCurvePublicKey) or not isinstance(k.curve, ec.SECP256R1):
        raise ValueError("chave de outro tipo")
    return k


def parear(p):
    chave = p.get("chave")
    if not isinstance(chave, str) or len(chave) > 1000:
        raise Erro(400, "chave inválida")
    carregar(chave)
    if chave in ler(AUTORIZADOS, []):
        return {"autorizado": True}
    antes = ler(PENDENTE, {})
    if antes.get("chave") != chave or time.time() - antes.get("hora", 0) > PENDENTE_S / 2:
        gravar(PENDENTE, {"chave": chave, "hora": time.time()})
        threading.Thread(target=avisar, daemon=True, args=(
            "O celular quer abrir o terminal", "Para liberar, rode: central-pc autorizar")).start()
    return {"autorizado": False, "codigo": codigo(chave)}


def autorizar():
    p = ler(PENDENTE, {})
    if not p or time.time() - p["hora"] > PENDENTE_S:
        sys.exit("Nenhum celular pediu acesso nos últimos minutos. Abra o terminal no app primeiro.")
    print(f"Um celular pede acesso total ao terminal deste PC.\nCódigo: {codigo(p['chave'])}")
    if input("É o mesmo código que aparece no celular? [s/N] ").strip().lower() not in ("s", "sim"):
        PENDENTE.unlink(missing_ok=True)
        sys.exit("Pedido recusado.")
    # o pedido pode ter sido trocado enquanto a pergunta estava na tela: vale o que foi mostrado
    gravar(AUTORIZADOS, [*ler(AUTORIZADOS, []), p["chave"]])
    PENDENTE.unlink(missing_ok=True)
    print("Pronto. O terminal já abre no celular.")


def esquecer():
    gravar(AUTORIZADOS, [])
    print("Nenhum celular pode mais entrar. Quem estiver conectado agora cai em instantes.")


def desafio():
    agora = time.monotonic()
    d = secrets.token_urlsafe(32)
    with trava:
        for k in [k for k, fim in desafios.items() if fim < agora]:
            del desafios[k]
        if len(desafios) >= 50:
            raise Erro(429, "pedidos demais")
        desafios[d] = agora + DESAFIO_S
    return {"desafio": d}


def entrar(p):
    from cryptography.exceptions import InvalidSignature
    from cryptography.hazmat.primitives import hashes
    from cryptography.hazmat.primitives.asymmetric import ec
    d, chave, assinatura = (p.get(k) for k in ("desafio", "chave", "assinatura"))
    if not all(isinstance(x, str) for x in (d, chave, assinatura)):
        raise Erro(400, "pedido inválido")
    with trava:
        fim = desafios.pop(d, 0)  # cada desafio vale uma vez
    if fim < time.monotonic():
        raise Erro(403, "o pedido venceu, tente de novo")
    if chave not in ler(AUTORIZADOS, []):
        raise Erro(403, "celular não autorizado")
    try:
        carregar(chave).verify(base64.b64decode(assinatura), PREFIXO + d.encode(), ec.ECDSA(hashes.SHA256()))
    except InvalidSignature:
        raise Erro(403, "assinatura inválida")
    passe = secrets.token_urlsafe(32)
    with trava:
        passes[passe] = (time.monotonic() + PASSE_S, chave)
    print("terminal: celular entrou com a digital", file=sys.stderr, flush=True)
    return {"passe": passe}


def conferir_passe(passe):
    """Confere e renova: o prazo conta desde o ultimo uso."""
    agora = time.monotonic()
    with trava:
        for k in [k for k, (fim, _) in passes.items() if fim < agora]:
            del passes[k]
        if passe not in passes:
            raise Erro(403, "precisa da digital")
        chave = passes[passe][1]
        if chave not in ler(AUTORIZADOS, []):
            del passes[passe]
            raise Erro(403, "celular não autorizado")
        passes[passe] = (agora + PASSE_S, chave)


# ── O terminal ───────────────────────────────────────────────────────────────

def ambiente():
    env = ambiente_sessao()
    env.update(TERM="xterm-256color", COLORTERM="truecolor")
    env.pop("TMUX", None)
    return env


def comando():
    # caminhos completos: o PATH da sessao pode nao ter o tmux
    return [shutil.which("systemd-run"), "--user", "--scope", "--quiet", "--collect", "--",
            shutil.which("tmux"), "-L", SOQUETE, "-f", str(CONF), "new-session", "-A", "-s", "celular", "-c", str(Path.home())]


def tmux(*args):
    """Fala com o tmux do celular; None se ele nao respondeu."""
    try:
        r = subprocess.run([shutil.which("tmux"), "-u", "-L", SOQUETE, *args], capture_output=True, text=True, timeout=5)
    except subprocess.TimeoutExpired:
        return None
    return r.stdout if r.returncode == 0 else None


def parada(pid):
    """Se o shell da aba esta so esperando: ele mesmo e quem ocupa o terminal."""
    try:
        return Path(f"/proc/{pid}/stat").read_text().rpartition(")")[2].split()[5] == pid
    except (OSError, IndexError):
        return True


def abas():
    # o caminho vem por ultimo e comeca com "/", que nome de programa nao tem
    saida = tmux("list-windows", "-t", "=celular", "-F",
                 "#{window_id} #{window_active} #{pane_pid} #{pane_current_command}#{pane_current_path}")
    if saida is None:
        return None
    lista = []
    for linha in saida.splitlines():
        janela, ativa, pid, resto = linha.split(" ", 3)
        programa, _, pasta = resto.partition("/")
        livre = parada(pid)
        pasta = Path("/" + pasta)
        # no Nix o programa pode aparecer como ".vim-wrapped"
        nome = ("~" if pasta == Path.home() else pasta.name or "/") if livre else re.sub(r"^\.(.+)-wrapped$", r"\1", programa)
        lista.append({"id": janela, "nome": nome, "ativa": ativa == "1", "ocupada": not livre})
    return lista


def mexer_abas(dados):
    try:
        p = json.loads(dados)
    except ValueError:
        return
    if not isinstance(p, dict):
        return
    ir, fechar = (x if isinstance(x, str) and re.fullmatch(r"@\d+", x) else None for x in (p.get("ir"), p.get("fechar")))
    if fechar:
        tmux("kill-window", "-t", fechar)
    elif ir or p.get("abrir") is True:
        sair_da_rolagem()  # uma aba deixada na rolagem engoliria a primeira tecla na volta
        if ir:
            tmux("select-window", "-t", ir)
        else:
            tmux("new-window", "-a", "-t", "=celular:{end}", "-c", str(Path.home()))


def sair_da_rolagem():
    tmux("send-keys", "-t", "=celular:", "-X", "cancel")


def cores():
    try:
        return dict(re.findall(r"^(\w+)\s+(#[0-9A-Fa-f]{6})\s*$", CORES.read_text(), re.M))
    except OSError:
        return {}


def quadro(tipo, dados=b""):
    return struct.pack(">BI", tipo, len(dados)) + dados


def atender(con, passe):
    con.settimeout(20)
    con.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
    fora, dentro = pty.openpty()
    try:
        # setsid -c: o tmux precisa de um terminal de controle para saber do tamanho
        proc = subprocess.Popen([shutil.which("setsid"), "-c", "-w", *comando()], stdin=dentro, stdout=dentro, stderr=dentro, env=ambiente())
    except BaseException:
        os.close(fora)
        raise
    finally:
        os.close(dentro)
    try:
        con.sendall(quadro(1, json.dumps(cores()).encode()))
        repassar(con, fora, passe)
    finally:
        # fechar o pty derruba so este cliente do tmux; a sessao continua
        os.close(fora)
        try:
            proc.wait(3)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()


def repassar(con, fora, passe):
    entrada, visto, conferido = b"", time.monotonic(), time.monotonic()
    # as abas sao relidas logo depois de algo aparecer na tela, no maximo uma vez por segundo
    mostradas, lidas, mudou = None, 0, True
    while True:
        prontos, _, _ = select.select([con, fora], [], [], 1 if mudou else 5)
        agora = time.monotonic()
        if agora - lidas > (1 if mudou else 5):
            atuais = abas()
            lidas, mudou = agora, atuais is None
            if atuais and atuais != mostradas:
                con.sendall(quadro(4, json.dumps(atuais).encode()))
                mostradas = atuais
        if agora - conferido > 15:
            conferir_passe_ou_cair(passe)
            conferido = agora
        if fora in prontos:
            try:
                saida = os.read(fora, 65536)
            except OSError:
                saida = b""
            if not saida:
                con.sendall(quadro(3))
                return
            con.sendall(quadro(0, saida))
            mudou = True
        if con in prontos:
            b = con.recv(65536)
            if not b:
                return
            visto = agora
            entrada += b
            while len(entrada) >= 5:
                tipo, n = struct.unpack(">BI", entrada[:5])
                if n > 1 << 20:
                    return
                if len(entrada) < 5 + n:
                    break
                dados, entrada = entrada[5:5 + n], entrada[5 + n:]
                if tipo == 0:
                    escrever(fora, dados)
                elif tipo == 1 and n == 4:
                    colunas, linhas = struct.unpack(">HH", dados)
                    fcntl.ioctl(fora, termios.TIOCSWINSZ, struct.pack("HHHH", max(linhas, 2), max(colunas, 2), 0, 0))
                elif tipo == 2:
                    con.sendall(quadro(2))
                elif tipo == 3:
                    # sem isto o tmux trata a proxima tecla como comando do modo de rolagem
                    sair_da_rolagem()
                elif tipo == 4:
                    mexer_abas(dados)
                    lidas, mudou = 0, True
        elif agora - visto > MUDO_S:
            return


def conferir_passe_ou_cair(passe):
    try:
        conferir_passe(passe)
    except Erro as e:
        raise ConnectionError(str(e))


def escrever(fora, dados):
    while dados:
        dados = dados[os.write(fora, dados[:1024]):]
