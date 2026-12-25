"""O que chega pelo menu Compartilhar do celular: link abre, texto e copiado, arquivo vai para Downloads."""

import os
import shutil
import subprocess
import threading
import urllib.parse
from pathlib import Path

from comum import Erro, ambiente_sessao, avisar, rodar


def sessao():
    env = ambiente_sessao()
    if "WAYLAND_DISPLAY" not in env:
        raise Erro(409, "o PC está sem sessão aberta")
    return env


def abrir(alvo):
    # unidade propria: o navegador nao pode morrer com o central-pc
    rodar("systemd-run", "--user", "--collect", "--quiet", "--", "xdg-open", alvo)


def link(p):
    url = p.get("url")
    # so web: outros esquemas abririam arquivos e programas do PC
    if not isinstance(url, str) or urllib.parse.urlsplit(url).scheme not in ("http", "https"):
        raise Erro(400, "link inválido")
    sessao()
    abrir(url)
    return {}


def texto(p):
    t = p.get("texto")
    if not isinstance(t, str) or not t:
        raise Erro(400, "texto vazio")
    # o wl-copy segue vivo em segundo plano; com a saida capturada, isto esperaria por ele
    r = subprocess.run(["wl-copy", "--type", "text/plain;charset=utf-8"], input=t.encode(), env=sessao(),
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5)
    if r.returncode:
        raise Erro(502, "não consegui copiar")
    return {}


def downloads():
    fixo = os.environ.get("CENTRAL_DOWNLOADS")
    d = Path(fixo or rodar("xdg-user-dir", "DOWNLOAD").strip())
    d.mkdir(parents=True, exist_ok=True)
    return d


def nome_seguro(pedido):
    n = urllib.parse.unquote(pedido).replace("\\", "/").rsplit("/", 1)[-1]
    n = "".join(c for c in n if c.isprintable()).strip().lstrip(".")
    base, ext = os.path.splitext(n)
    while len((base + ext).encode()) > 200 and base:
        base = base[:-1]
    n = base + ext
    return n if n and len(n.encode()) <= 200 else "arquivo"


def guardar(parte, pasta, nome):
    """Da o nome final sem nunca passar por cima de um arquivo que ja existe."""
    base, ext = os.path.splitext(nome)
    for i in range(1, 1000):
        destino = pasta / (nome if i == 1 else f"{base} ({i}){ext}")
        try:
            os.link(parte, destino)
        except FileExistsError:
            continue
        os.unlink(parte)
        return destino
    raise Erro(409, "já existem arquivos demais com esse nome")


def arquivo(entrada, tamanho, nome):
    if tamanho < 0:
        raise Erro(411, "falta o tamanho do arquivo")
    pasta, nome = downloads(), nome_seguro(nome)
    if shutil.disk_usage(pasta).free < tamanho + (1 << 30):
        raise Erro(507, "sem espaço no PC")
    parte = pasta / f".central-{os.urandom(6).hex()}.parte"
    try:
        with open(parte, "xb") as f:
            falta = tamanho
            while falta:
                b = entrada.read(min(falta, 1 << 18))
                if not b:
                    raise ConnectionError("envio interrompido")
                f.write(b)
                falta -= len(b)
        destino = guardar(parte, pasta, nome)
    finally:
        parte.unlink(missing_ok=True)
    threading.Thread(target=mostrar, args=(destino,), daemon=True).start()
    return {"nome": destino.name}


def mostrar(destino):
    if avisar("Chegou do celular", destino.name, "-A", "pasta=Abrir a pasta") == "pasta":
        abrir(str(destino.parent))
