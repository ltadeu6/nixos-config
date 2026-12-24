"""Roda no NixOracle: liga o PC (Wake-on-LAN pelo dongle) quando chega tarefa com ele desligado.

O nc-tarefas do PC publica aqui a lista do que ja viu (vistos.json). Arquivo do Nextcloud
fora dessa lista = trabalho novo. So com novidade parada por dois ciclos e que se pergunta
ao dongle, pelo MQTT, se o PC esta desligado; se estiver, manda o PRESS. No maximo
TENTATIVAS pedidos por lote, para nunca ficar religando um PC que o usuario desligou.
"""
import importlib.util
import json
import os
import stat
import subprocess
import time

ESTADO = os.environ.get("ACORDAR_ESTADO", "/var/lib/acordar-pc")
VISTOS = os.path.join(ESTADO, "vistos.json")
PEDIDOS = os.path.join(ESTADO, "pedidos.json")
TOPICO = os.environ.get("ACORDAR_TOPICO", "wol-dongle")
POLL = int(os.environ.get("ACORDAR_POLL", "60"))
TENTATIVAS = 3
ESPERA = int(os.environ.get("ACORDAR_ESPERA", "300"))

# mesmas regras do vigia do PC, do proprio arquivo dele
_spec = importlib.util.spec_from_file_location("nc_tarefa", os.environ["NC_TAREFA_PY"])
nc = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(nc)


def ler(caminho):
    try:
        with open(caminho) as f:
            return json.load(f)
    except (FileNotFoundError, ValueError):
        return None


def novos(vistos):
    out = {}
    for pasta, _, nomes in os.walk(nc.NC_FILES):
        for n in nomes:
            c = os.path.join(pasta, n)
            p = os.path.relpath(c, nc.NC_FILES)
            if nc.ignorado(p):
                continue
            try:
                s = os.lstat(c)
            except FileNotFoundError:
                continue
            if not stat.S_ISREG(s.st_mode):
                continue
            v = vistos.get(p)
            # folga no mtime: aqui vem do stat, no PC vem do find
            if not v or v[0] != s.st_ino or v[1] != s.st_size or abs(v[2] - s.st_mtime) > 0.01:
                out[p] = [s.st_ino, s.st_size, round(s.st_mtime, 3)]
    return out


def mqtt(programa, *args):
    # host, usuario e senha ficam em $XDG_CONFIG_HOME/<programa>, fora da linha de comando
    return subprocess.run([programa, *args], capture_output=True, text=True, timeout=30)


def pc_desligado():
    st, pc = TOPICO + "/status", TOPICO + "/binary_sensor/pc_ligado/state"
    r = mqtt("mosquitto_sub", "-v", "-C", "2", "-W", "10", "-t", st, "-t", pc)
    d = dict(x.split(" ", 1) for x in r.stdout.splitlines() if " " in x)
    if d.get(st) != "online":
        nc.log("dongle fora do ar, nao da para ligar o PC:", d or r.stderr.strip()[-200:])
        return False
    return d.get(pc) == "OFF"


def ciclo(anterior):
    e = ler(VISTOS)
    if not e or e.get("versao") != nc.VERSAO:
        return None
    n = novos(e["vistos"])
    if not n or n != anterior:  # upload ainda andando
        return n
    ped = ler(PEDIDOS) or {}
    if ped.get("lote") != n:
        ped = {"lote": n, "vezes": 0, "em": 0}
    if ped["vezes"] >= TENTATIVAS or time.time() - ped["em"] < ESPERA or not pc_desligado():
        return n
    ped["vezes"] += 1
    ped["em"] = time.time()
    # grava antes de pedir: se falhar no meio, erra para menos pedidos
    with open(PEDIDOS + ".tmp", "w") as f:
        json.dump(ped, f)
    os.replace(PEDIDOS + ".tmp", PEDIDOS)
    r = mqtt("mosquitto_pub", "-q", "1", "-t", TOPICO + "/button/ligar_pc/command", "-m", "PRESS")
    nc.log(f"PC desligado e {len(n)} arquivo(s) novo(s); pedido {ped['vezes']}/{TENTATIVAS}",
           "enviado" if r.returncode == 0 else "FALHOU: " + r.stderr.strip()[-200:])
    return n


if __name__ == "__main__":
    nc.log("vigiando", nc.NC_FILES)
    ant = None
    while True:
        try:
            ant = ciclo(ant)
        except Exception as ex:  # noqa: BLE001
            nc.log("erro:", ex)
        time.sleep(POLL)
