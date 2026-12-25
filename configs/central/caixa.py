"""O que vai do PC para o celular: `central-pc enviar` guarda aqui e o app vem buscar.

O PC so toca a campainha do celular (uma conexao TCP sem conteudo, numa porta que o app
escuta). Quem busca e o app, com a senha de sempre. Se o celular nao atender, o servico
toca de novo a cada minuto, ate alguem buscar ou o prazo vencer.
"""

import json
import os
import re
import secrets
import shutil
import socket
import subprocess
import sys
import time
from pathlib import Path

from comum import ESTADO, Erro, ambiente_sessao

CAIXA = ESTADO / "caixa"
CELULAR = ESTADO / "celular.json"
PRAZO_S = 7 * 86400
TEXTO_MAX = 200_000
LINK = re.compile(r"https?://\S+")
ID = re.compile(r"[0-9]{13}-[0-9a-f]{12}")


def itens():
    """Os que esperam o celular, do mais velho para o mais novo."""
    lista = []
    for arq in sorted(CAIXA.glob("*.json")):
        try:
            lista.append(json.loads(arq.read_text()))
        except (OSError, ValueError):
            pass
    return lista


def buscar(ip, porta):
    """Quem busca e escuta uma porta e o celular a chamar da proxima vez."""
    if porta.isdecimal() and 1024 <= int(porta) <= 65535:
        novo = json.dumps({"ip": ip, "porta": int(porta)})
        if not CELULAR.exists() or CELULAR.read_text() != novo:
            ESTADO.mkdir(parents=True, exist_ok=True, mode=0o700)
            CELULAR.write_text(novo)
    return {"itens": itens()}


def conteudo(id_):
    """O arquivo de um item, aberto, e o tamanho."""
    try:
        if not ID.fullmatch(id_):
            raise FileNotFoundError
        f = open(CAIXA / f"{id_}.dados", "rb")
    except FileNotFoundError:
        raise Erro(404, "não está mais na caixa")
    return f, os.fstat(f.fileno()).st_size


def tirar(id_):
    (CAIXA / f"{id_}.json").unlink(missing_ok=True)
    (CAIXA / f"{id_}.dados").unlink(missing_ok=True)


def chegou(p):
    id_ = p.get("id")
    if not isinstance(id_, str) or not ID.fullmatch(id_):
        raise Erro(400, "pedido inválido")
    tirar(id_)
    return {}


def tocar():
    try:
        c = json.loads(CELULAR.read_text())
        with socket.create_connection((c["ip"], c["porta"]), 4):
            return True
    except (OSError, ValueError, KeyError):
        return False


def insistir():
    """Roda no servico: toca de novo enquanto houver algo esperando."""
    while True:
        time.sleep(60)
        try:
            limite = time.time() - PRAZO_S
            for arq in CAIXA.glob("*"):
                if arq.stat().st_mtime < limite:
                    arq.unlink(missing_ok=True)
            if any(CAIXA.glob("*.json")):
                tocar()
        except OSError as e:
            print(f"caixa: {e!r}", file=sys.stderr, flush=True)


# ── central-pc enviar ────────────────────────────────────────────────────────

def por(item, origem=None):
    CAIXA.mkdir(parents=True, exist_ok=True, mode=0o700)
    id_ = f"{time.time_ns() // 10**6}-{secrets.token_hex(6)}"
    dados, meta = CAIXA / f"{id_}.dados", CAIXA / f"{id_}.json"
    try:
        if origem:
            # copia: o original pode mudar ou sumir antes de o celular buscar
            shutil.copyfile(origem, dados)
            item["tamanho"] = dados.stat().st_size
        parte = CAIXA / f"{id_}.parte"
        with open(os.open(parte, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as f:
            json.dump({"id": id_, **item}, f, ensure_ascii=False)
        parte.rename(meta)
    except BaseException:
        dados.unlink(missing_ok=True)
        raise
    return id_


def escolher(args):
    """Transforma o que foi digitado em pares (item, arquivo de origem)."""
    arquivos = [Path(a) for a in args]
    if args and all(a.exists() for a in arquivos):
        for a in arquivos:
            if not a.is_file():
                sys.exit(f"{a} não é um arquivo. Para mandar uma pasta, compacte antes.")
        falta = sum(a.stat().st_size for a in arquivos)
        CAIXA.mkdir(parents=True, exist_ok=True, mode=0o700)
        if shutil.disk_usage(CAIXA).free < falta + (1 << 30):
            sys.exit("Sem espaço no PC para guardar a cópia até o celular buscar.")
        return [({"tipo": "arquivo", "nome": a.resolve().name}, a) for a in arquivos]
    if args:
        for a, arq in zip(args, arquivos):
            if arq.exists() and len(args) > 1 and arq.is_file():
                sys.exit("Alguns desses arquivos não existem. Não enviei nada.")
            # nome de arquivo digitado errado nao deve virar um texto no celular
            if not LINK.fullmatch(a) and re.fullmatch(r"\S*/\S*|\S+\.\w{1,5}", a) and len(args) == 1:
                sys.exit(f"Não achei o arquivo {a}. Para mandar como texto: echo '{a}' | central-pc enviar")
        t = " ".join(args)
    elif not sys.stdin.isatty():
        t = sys.stdin.read()
    else:
        r = subprocess.run(["wl-paste", "--no-newline", "--type", "text"], capture_output=True, text=True, timeout=5, env=ambiente_sessao())
        t = r.stdout if r.returncode == 0 else ""
        if t:
            print("Enviando o texto copiado.")
    t = t.strip()
    if not t:
        sys.exit("Nada para enviar.")
    if len(t) > TEXTO_MAX:
        sys.exit("Texto grande demais. Mande como arquivo.")
    return [({"tipo": "link" if LINK.fullmatch(t) else "texto", "texto": t}, None)]


def enviar(args):
    if not CELULAR.exists():
        sys.exit("Nenhum celular recebe ainda. Na Central do PC, ligue \"Receber do PC\".")
    ids = [por(item, origem) for item, origem in escolher(args)]
    if not tocar():
        print("O celular não atendeu. Está guardado e chega quando ele voltar à rede (até 7 dias).")
        return
    fim = time.monotonic() + (120 if args else 10)
    try:
        while time.monotonic() < fim:
            if not any((CAIXA / f"{i}.json").exists() for i in ids):
                print("Chegou no celular.")
                return
            time.sleep(0.2)
    except KeyboardInterrupt:
        pass
    print("Ainda não terminou de chegar, mas continua sozinho.")
