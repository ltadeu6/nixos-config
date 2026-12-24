#!/usr/bin/env python3
"""nc-tarefa: tarefas enviadas pelo Nextcloud para um agente Claude.

  nc-tarefa vigiar                      laço do serviço (systemd --user nc-tarefas)
  nc-tarefa iniciar [--desde DATA]      marca o estado atual do NC como visto
                                        (com --desde, o que mudou depois de DATA
                                        fica pendente; DATA = "AAAA-MM-DD HH:MM")
  nc-tarefa estado                      pendências e tarefas
  nc-tarefa visto CAMINHO...            marca arquivos do NC escritos pelo agente
                                        como vistos (não viram tarefa nova)
  nc-tarefa entregar ARQ PASTA [NOME]   sobe ARQ para files/PASTA no NC (a versão
                                        anterior vem para ARQUIVO_LOCAL/arquivo-versoes)
  nc-tarefa arquivar CAMINHO            tira um arquivo de files/ e guarda em
                                        ARQUIVO_LOCAL/arquivo-tarefas/<data>/
  nc-tarefa perguntar ID ARQ.txt        põe a pergunta em Claude/Perguntas no NC e
                                        espera a resposta (bloqueia; imprime a resposta)
  nc-tarefa concluir ID [resumo]        marca a tarefa como concluída e avisa
  nc-tarefa repassar ID DESTINO "motivo"
                                        o agente que recebeu a tarefa por engano manda para o certo;
                                        DESTINO = id do agente no quadro, ou "novo" (--forcar: a pedido
                                        do usuário, de fora da conversa que está com a tarefa)
  nc-tarefa agentes                     quadro: cada agente, se está aberto, do que cuidou e quem usa a VM

CAMINHO é relativo a files/ do usuário no NC (ex.: "OEE Dissolução/x.xlsm").
ARQUIVO_LOCAL: $NC_TAREFA_ARQUIVO ou ~/Projetos/Documentos/Nextcloud - arquivo do servidor.
Versões antigas não ficam no servidor: só nesta máquina.
O envio grava num temporário fora de files/ e só troca o arquivo se chegou inteiro
(disco cheio no servidor não corta o arquivo do usuário).

Detecção: compara (inode, tamanho, mtime) de cada arquivo com o último estado visto.
Não confia só no mtime: o Nextcloud preserva o mtime do cliente, então um arquivo com
data antiga chega com mtime antigo; mas todo upload grava um arquivo novo (inode novo).
Não usa ctime: chown/chmod mudam o ctime de arquivos que ninguém alterou.

Encaminhamento: a triagem escolhe também o destino da tarefa. Se ela continua o trabalho de um
agente anterior (ou o texto pede esse agente), vai para ele: por mensagem, se a sessão está aberta;
retomando a conversa (claude --resume), se está fechada. Senão, abre um agente novo.
"""
import datetime
import fcntl
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import time
import uuid
import zipfile

HOST = os.environ.get("NC_TAREFA_HOST", "root@tadix.dev")
NC_DATA = "/var/lib/nextcloud/data/ltadeu6"
NC_FILES = NC_DATA + "/files"
HOME = os.path.expanduser("~")
STATE_DIR = os.path.join(os.environ.get("XDG_STATE_HOME", HOME + "/.local/state"), "nc-tarefas")
STATE = os.path.join(STATE_DIR, "estado.json")
TASKS = os.environ.get("NC_TAREFA_DIR", HOME + "/Tarefas/NC")
INSTRUCOES = os.environ.get("NC_TAREFA_INSTRUCOES", os.path.join(os.path.dirname(os.path.abspath(__file__)), "instrucoes-agente.md"))
# explícito porque --resume mantém o modelo antigo da conversa, não o do settings.json
MODELO = os.environ.get("NC_TAREFA_MODELO", "claude-opus-5-6")
POLL = int(os.environ.get("NC_TAREFA_POLL", "60"))
PERGUNTAS = "Claude/Perguntas"
ARQUIVO_LOCAL = os.environ.get("NC_TAREFA_ARQUIVO", HOME + "/Projetos/Documentos/Nextcloud - arquivo do servidor")
ACORDAR_DIR = "/var/lib/acordar-pc"
TMP_REMOTO = NC_DATA + "/.nc-tarefa-tmp"
SSH_OPTS = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=20", "-o", "ServerAliveInterval=15"]


def log(*a):
    print(datetime.datetime.now().strftime("%F %T"), *a, flush=True)


def die(msg):
    print(msg, file=sys.stderr)
    sys.exit(1)


def ssh(cmd, **kw):
    return subprocess.run(["ssh", *SSH_OPTS, HOST, "bash -c " + shlex.quote(cmd)], **kw)


def notify(title, body=""):
    subprocess.run(["notify-send", "-a", "nc-tarefa", title, body], capture_output=True)


# ---------- estado (com trava, o serviço e os comandos do agente escrevem nele)

class Estado:
    def __enter__(self):
        os.makedirs(STATE_DIR, exist_ok=True)
        self.lock = open(STATE + ".lock", "w")
        fcntl.flock(self.lock, fcntl.LOCK_EX)
        try:
            with open(STATE) as f:
                self.d = json.load(f)
        except FileNotFoundError:
            self.d = None
        return self

    def __exit__(self, *exc):
        if self.d is not None and exc[0] is None:
            tmp = STATE + ".tmp"
            with open(tmp, "w") as f:
                json.dump(self.d, f, ensure_ascii=False, indent=1)
            os.replace(tmp, STATE)
        fcntl.flock(self.lock, fcntl.LOCK_UN)
        self.lock.close()


def listar(caminhos=None):
    """{caminho: [ctime, tamanho, mtime, inode]} dos arquivos em files/ (ou só dos caminhos dados)."""
    if caminhos:
        alvo = " ".join(shlex.quote(NC_FILES + "/" + c) for c in caminhos)
        # %P fica vazio quando o próprio arquivo é o ponto de partida: usa %p e corta o prefixo
        cmd = f"find {alvo} -type f -printf '%C@\\t%s\\t%T@\\t%i\\t%p\\0' 2>/dev/null; true"
    else:
        cmd = f"find {NC_FILES} -type f -printf '%C@\\t%s\\t%T@\\t%i\\t%P\\0'"
    r = ssh(cmd, capture_output=True, timeout=120)
    if r.returncode != 0:
        raise RuntimeError("listagem falhou: " + r.stderr.decode(errors="replace")[-300:])
    out = {}
    for item in r.stdout.decode("utf-8", errors="surrogateescape").split("\0"):
        if not item:
            continue
        ct, sz, mt, ino, p = item.split("\t", 4)
        if p.startswith(NC_FILES + "/"):
            p = p[len(NC_FILES) + 1:]
        out[p] = [round(float(ct), 3), int(sz), round(float(mt), 3), int(ino)]
    return out


VERSAO = 2  # formato de "vistos"; versão diferente = refaz a linha de base


def chave(v):
    return [v[3], v[1], v[2]]


def ignorado(p):
    base = os.path.basename(p)
    return (p.startswith("Claude/") or ".ocTransferId" in p or base.endswith(".part")
            or base.startswith(".~lock.") or base.startswith("~$") or base == ".DS_Store")


def marcar_vistos(caminhos):
    snap = listar(caminhos)
    with Estado() as e:
        if e.d is None:
            die("estado não iniciado (nc-tarefa iniciar)")
        for c in caminhos:
            if c in snap:
                e.d["vistos"][c] = chave(snap[c])
            else:
                e.d["vistos"].pop(c, None)
            e.d["pendentes"].pop(c, None)
    publicar_vistos()
    return snap


_publicado = None


def publicar_vistos():
    """Manda ao servidor a lista do que já foi visto: com o PC desligado, é por ela que o
    acordar-pc (NixOracle) sabe que chegou coisa nova e liga o PC. Falha aqui não atrapalha a tarefa."""
    global _publicado
    try:
        with Estado() as e:
            if e.d is None:
                return
            dados = json.dumps({"versao": e.d.get("versao"), "vistos": e.d["vistos"]}).encode()
        if dados == _publicado:
            return
        # chmod: quem lê é o usuário acordar-pc; 3 = o servidor ainda não tem o serviço
        r = ssh(f"cd {ACORDAR_DIR} 2>/dev/null || exit 3; t=$(mktemp vistos.XXXXXX) && cat > $t && chmod 644 $t && mv -f $t vistos.json",
                input=dados, capture_output=True, timeout=60)
        if r.returncode == 0:
            _publicado = dados
        elif r.returncode != 3:
            log("lista de vistos não publicada:", r.stderr.decode(errors="replace")[-200:])
    except Exception as ex:  # noqa: BLE001
        log("lista de vistos não publicada:", ex)


# ---------- tarefas

def slug(s):
    s = re.sub(r"[^\w.-]+", "-", s, flags=re.UNICODE).strip("-")
    return s[:40] or "tarefa"


def nome_zip(info):
    n = info.filename
    if not info.flag_bits & 0x800:
        try:
            n = n.encode("cp437").decode("cp850")
        except (UnicodeEncodeError, UnicodeDecodeError):
            pass
    return n


def manifesto(tdir, arquivos):
    linhas = []
    for c, v in arquivos.items():
        local = os.path.join(tdir, "entrada", c)
        mt = datetime.datetime.fromtimestamp(v[2]).strftime("%F %T")
        ct = datetime.datetime.fromtimestamp(v[0]).strftime("%F %T")
        linhas.append(f"## {c}\n- no NC: {NC_FILES}/{c}\n- cópia local: {local}\n"
                      f"- tamanho: {v[1]} bytes; chegou ao servidor em {ct} (mtime {mt}, pode ser antigo)\n")
        if zipfile.is_zipfile(local):
            with zipfile.ZipFile(local) as z:
                linhas.append("- conteúdo do zip:")
                for i in z.infolist():
                    linhas.append(f"    {i.file_size:>10}  {nome_zip(i)}")
                for i in z.infolist():
                    if nome_zip(i).lower().endswith((".txt", ".md")) and i.file_size < 20000:
                        txt = z.read(i).decode("utf-8", errors="replace")
                        linhas.append(f"\n### texto de {nome_zip(i)}\n```\n{txt}\n```")
        elif c.lower().endswith((".txt", ".md")) and v[1] < 20000:
            with open(local, encoding="utf-8", errors="replace") as f:
                linhas.append(f"\n### texto\n```\n{f.read()}\n```")
        linhas.append("")
    return "\n".join(linhas)


# ---------- agentes (cada um é a sessão do Claude de uma tarefa; pode receber outras depois)

PROJETOS = HOME + "/.claude/projects"
SESSOES = HOME + "/.claude/sessions"
WINVM = HOME + "/.claude/skills/windows-vm/bin/winvm"
MAX_REPASSES = 2
DIAS_AGENTE = int(os.environ.get("NC_TAREFA_DIAS_AGENTE", "45"))


def sessoes_abertas():
    """{sessionId: dados} das sessões interativas do Claude abertas nesta máquina."""
    out = {}
    try:
        nomes = os.listdir(SESSOES)
    except OSError:
        return out
    for n in nomes:
        if not n.endswith(".json"):
            continue
        try:
            with open(os.path.join(SESSOES, n)) as f:
                d = json.load(f)
            with open(f"/proc/{d['pid']}/stat") as f:
                inicio = f.read().rsplit(")", 1)[1].split()[19]
            if d.get("kind") == "interactive" and str(d.get("procStart", inicio)) == inicio:
                out[d["sessionId"]] = d
        except (OSError, ValueError, KeyError, IndexError):
            continue
    return out


def sessao_da_tarefa(meta):
    """Id da sessão do agente da tarefa. As antigas não guardavam: é a maior conversa da pasta
    que não seja a da triagem (claude -p roda na mesma pasta)."""
    proj = os.path.join(PROJETOS, re.sub(r"[^A-Za-z0-9]", "-", meta["dir"]))
    if meta.get("sessao"):
        return meta["sessao"] if os.path.exists(os.path.join(proj, meta["sessao"] + ".jsonl")) else None
    melhor = None
    try:
        for n in os.listdir(proj):
            c = os.path.join(proj, n)
            if not n.endswith(".jsonl"):
                continue
            with open(c, encoding="utf-8", errors="replace") as f:
                if "Você faz a triagem de arquivos" in f.read(60000):
                    continue
            if melhor is None or os.path.getsize(c) > melhor[0]:
                melhor = (os.path.getsize(c), n[:-6])
    except OSError:
        pass
    return melhor and melhor[1]


def tarefas():
    out = {}
    for t in sorted(os.listdir(TASKS)) if os.path.isdir(TASKS) else []:
        try:
            with open(os.path.join(TASKS, t, "tarefa.json")) as f:
                m = json.load(f)
            out[m["id"]] = m
        except (OSError, ValueError, KeyError):
            pass
    return out


def agentes():
    """{id da tarefa que abriu o agente: {sessao, aberta, dir, trabalhos}}; trabalhos = tarefas que ele já recebeu."""
    ts, abertas, out = tarefas(), sessoes_abertas(), {}
    corte = (datetime.datetime.now() - datetime.timedelta(days=DIAS_AGENTE)).strftime("%Y-%m-%d")
    for tid, m in ts.items():
        if m["status"] in ("ignorada", "lancar") or m.get("agente"):
            continue
        sid = sessao_da_tarefa(m)
        if sid:
            out[tid] = {"sessao": sid, "aberta": abertas.get(sid), "dir": m["dir"], "trabalhos": [m]}
    for m in ts.values():
        if m.get("agente") in out and m["status"] != "lancar":
            out[m["agente"]]["trabalhos"].append(m)
    return {tid: a for tid, a in out.items() if a["aberta"] or a["trabalhos"][-1]["id"] >= corte}


def quadro(ags):
    linhas = []
    for tid, a in sorted(ags.items(), key=lambda x: x[1]["trabalhos"][-1]["id"], reverse=True):
        s = a["aberta"]
        linhas.append(f"- {tid} [{'ABERTO, ' + s.get('status', '?') if s else 'fechado'}]" + (f" \"{s.get('name', '')}\"" if s else ""))
        for m in a["trabalhos"]:
            linhas.append(f"    {m['id'][:15]} ({m['status']}) {m['triagem'].get('titulo', '')}"
                          + (f". Entrega: {m['resumo'][:260]}" if m.get("resumo") else ""))
    return "\n".join(linhas)


def comando_nc():
    """Como o agente deve chamar este programa: pelo nome, se o instalado é este mesmo; senão, pelo caminho."""
    aqui = os.environ.get("NC_TAREFA_BIN")
    inst = shutil.which("nc-tarefa")
    if not aqui or (inst and os.path.realpath(inst) == os.path.realpath(aqui)):
        return "nc-tarefa"
    return aqui


def erros_de_triagem():
    """Repasses recentes, para a triagem não repetir o erro."""
    linhas = [f"- \"{m['triagem'].get('titulo', '')}\": foi para {r['de']}, o certo era {r['para']}. Motivo: {r['motivo']}"
              for m in tarefas().values() for r in m.get("repasses", [])]
    return "\n".join(linhas[-10:])


def mandar_mensagem(sessao, texto):
    """Entrega texto a uma sessão aberta. Só um processo do Claude fala com outra sessão, daí o claude -p.
    Usa o socket da sessão como endereço: o nome pode se repetir (quem repassou e quem recebeu têm o mesmo título)."""
    nome = "uds:" + sessao["messagingSocketPath"] if sessao.get("messagingSocketPath") else sessao["name"]
    prompt = ("Chame a ferramenta SendMessage uma única vez, com os valores deste JSON exatamente como estão, "
              "e não faça mais nada:\n" + json.dumps({"to": nome, "message": texto}, ensure_ascii=False))
    # chamado de dentro de um agente (repassar), não pode herdar a identidade da sessão dele
    env = {k: v for k, v in os.environ.items() if not k.startswith("CLAUDE")}
    try:
        r = subprocess.run(["claude", "-p", "--model", "haiku", "--tools", "SendMessage", "--permission-mode",
                            "bypassPermissions", "--no-session-persistence", "--output-format", "stream-json",
                            "--verbose", prompt], cwd=HOME, env=env, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=180)
    except Exception as ex:  # noqa: BLE001
        log("mensagem falhou:", ex)
        return False
    for linha in r.stdout.splitlines():
        try:
            o = json.loads(linha)
        except ValueError:
            continue
        if o.get("type") == "user" and '\\"success\\":true' in json.dumps(o["message"]["content"]):
            return True
    log("mensagem não entregue:", r.stdout[-500:], r.stderr[-300:])
    return False


def triar(tdir, man, ags):
    prompt = f"""Você faz a triagem de arquivos que o usuário (Lucas) acabou de subir no Nextcloud dele.
Ele usa o Nextcloud para mandar tarefas para um agente Claude (em geral um zip com um TODO.txt ou
README com instruções e os arquivos de trabalho, mas pode ser qualquer arquivo com instruções).
Também pode ser só um arquivo sincronizado/atualizado que não pede nada (ex.: ele salvou uma
planilha numa das pastas de trabalho). Os arquivos estão em ./entrada; o manifesto está abaixo.
Se precisar, leia os arquivos. Não execute nada, não altere nada.

Decida:
- "tarefa": há um pedido de trabalho claro para o agente;
- "duvida": parece um pedido, mas não dá para saber o que fazer;
- "nao": não é pedido (atualização de arquivo, backup, etc.).

Escolha também o destino (quem faz):
- o id de um agente da lista abaixo, se o texto pedir um agente que já existe ("o agente que está rodando",
  "o que mexeu por último em X") ou se a tarefa for continuação, correção ou resposta direta de uma entrega dele.
  Para "o último que mexeu em X", vale a data do trabalho mais recente em X;
- "novo" nos outros casos. Mesmo assunto geral não basta: precisa ser o mesmo arquivo ou a mesma entrega.
  Na dúvida, "novo", a não ser que o texto peça para não criar agente novo; aí escolha o mais provável.
O destino não muda a decisão acima.

AGENTES (id, situação, tarefas que já fez)
{quadro(ags) or "(nenhum)"}

ERROS ANTERIORES DA TRIAGEM (corrigidos pelo agente que recebeu)
{erros_de_triagem() or "(nenhum)"}

Responda na ÚLTIMA linha só com JSON:
{{"decisao": "tarefa|duvida|nao", "titulo": "título curto em pt-BR", "motivo": "uma frase", "destino": "novo|id do agente", "motivo_destino": "uma frase"}}

MANIFESTO
{man}"""
    try:
        r = subprocess.run(["claude", "-p", "--model", "sonnet", "--tools", "Read,Glob,Grep",
                            "--permission-mode", "bypassPermissions", prompt],
                           cwd=tdir, capture_output=True, text=True, timeout=900)
        for linha in reversed(r.stdout.strip().splitlines()):
            linha = linha.strip().strip("`")
            if linha.startswith("{"):
                d = json.loads(linha)
                if d.get("decisao") in ("tarefa", "duvida", "nao"):
                    return d
        log("triagem sem JSON:", r.stdout[-500:], r.stderr[-500:])
    except Exception as ex:  # noqa: BLE001
        log("triagem falhou:", ex)
    return {"decisao": "duvida", "titulo": "arquivos novos no Nextcloud", "motivo": "triagem automática falhou"}


def nova_tarefa(arquivos):
    agora = datetime.datetime.now()
    principal = sorted(arquivos)[0]
    tid = agora.strftime("%Y-%m-%d_%H%M") + "-" + slug(os.path.splitext(os.path.basename(principal))[0])
    tdir = os.path.join(TASKS, tid)
    os.makedirs(os.path.join(tdir, "entrada"), exist_ok=True)
    for c in arquivos:
        local = os.path.join(tdir, "entrada", c)
        os.makedirs(os.path.dirname(local), exist_ok=True)
        with open(local, "wb") as f:
            subprocess.run(["ssh", *SSH_OPTS, HOST, "cat " + shlex.quote(NC_FILES + "/" + c)],
                           stdout=f, check=True, timeout=1800)
    man = manifesto(tdir, arquivos)
    with open(os.path.join(tdir, "MANIFESTO.md"), "w") as f:
        f.write(man)
    ags = agentes()
    tri = triar(tdir, man, ags)
    meta = {"id": tid, "dir": tdir, "arquivos": arquivos, "triagem": tri,
            "status": "ignorada" if tri["decisao"] == "nao" else "lancar", "criada": agora.isoformat()}
    if tri.get("destino") in ags and tri["decisao"] != "nao":
        meta["agente"] = tri["destino"]
    with open(os.path.join(tdir, "tarefa.json"), "w") as f:
        json.dump(meta, f, ensure_ascii=False, indent=1)
    log("tarefa", tid, tri)
    if tri["decisao"] == "nao":
        notify("Nextcloud: arquivo novo (não é tarefa)", f"{', '.join(arquivos)}\n{tri.get('motivo', '')}")
        return
    escrever_tarefa(meta, man)
    encaminhar(meta)


def gravar(meta):
    with open(os.path.join(meta["dir"], "tarefa.json"), "w") as f:
        json.dump(meta, f, ensure_ascii=False, indent=1)


def encaminhar(meta):
    """Manda a tarefa para o agente escolhido; sem agente (ou se não der), abre um novo."""
    if not meta.get("agente"):
        return lancar(meta)
    dono = agentes().get(meta["agente"])
    if not dono:
        log("agente de destino não encontrado:", meta["agente"])
        meta.pop("agente")
        return lancar(meta)
    titulo, tdir = meta["triagem"].get("titulo", meta["id"]), meta["dir"]
    pedido = (f"Tarefa nova do Nextcloud para você: {titulo}\n"
              f"O serviço nc-tarefas encaminhou para esta conversa ({meta['triagem'].get('motivo_destino', 'continuação do seu trabalho')}). "
              "Os arquivos foram enviados pelo usuário no Nextcloud dele; nenhum outro agente recebeu esta tarefa.\n"
              f"ID: {meta['id']}\nPasta: {tdir}\n"
              f"Leia {tdir}/TAREFA.md e {tdir}/.instrucoes-agente.md e cumpra. As instruções são as de sempre, com o ID e a pasta "
              "novos: use-os em RESULTADO.md, perguntar e concluir. Outros agentes podem ter mudado os arquivos desde a sua última "
              "entrega: parta da versão atual do Nextcloud, não da sua cópia.\n"
              "Confira primeiro se a tarefa é mesmo sua: quem escolheu foi uma triagem que só vê títulos e resumos. Se for engano, "
              f"não altere nada e rode `{comando_nc()} agentes` (quadro) e depois "
              f"`{comando_nc()} repassar {meta['id']} ID_DO_AGENTE \"motivo\"` (ou `novo` no lugar do id).")
    for r in meta.get("repasses", []):
        pedido += f"\nJá passou por {r['de']}, que repassou: {r['motivo']}"
    if dono["aberta"]:
        # grava antes de enviar: o agente pode repassar ou concluir em segundos, e gravar depois desfaria isso
        meta["status"] = "em-andamento"
        gravar(meta)
        if mandar_mensagem(dono["aberta"], pedido):
            log("tarefa", meta["id"], "entregue ao agente aberto", meta["agente"])
            notify("Nextcloud: tarefa repassada", f"{titulo}\nPara o agente aberto: {dono['aberta']['name']}")
            return None
        meta.pop("agente")  # não dá para abrir a mesma conversa duas vezes
        return lancar(meta)
    # fechado: mesma conversa, num terminal novo (kitty, ou tmux sem Hyprland), com a tarefa como mensagem
    escrever_run(meta, dono["dir"], f"--resume {shlex.quote(dono['sessao'])}", pedido)
    return lancar(meta)


def escrever_tarefa(meta, man):
    tdir, tid, tri = meta["dir"], meta["id"], meta["triagem"]
    with open(INSTRUCOES) as f:
        instr = f.read()
    instr = (instr.replace("@ID@", tid).replace("@DIR@", tdir)
             .replace("@NC@", comando_nc()).replace("@DECISAO@", tri["decisao"]).replace("@MOTIVO@", tri.get("motivo", "")))
    with open(os.path.join(tdir, ".instrucoes-agente.md"), "w") as f:
        f.write(instr)
    with open(os.path.join(tdir, "TAREFA.md"), "w") as f:
        f.write(f"# {tri.get('titulo', tid)}\n\nID da tarefa: `{tid}`\n"
                f"Triagem automática: **{tri['decisao']}** ({tri.get('motivo', '')})\n\n"
                f"Arquivos que chegaram no Nextcloud (cópias em ./entrada):\n\n{man}\n")
    run_novo(meta)


def run_novo(meta):
    tdir = meta["dir"]
    meta["sessao"] = str(uuid.uuid4())
    gravar(meta)
    escrever_run(meta, tdir, "--session-id " + meta["sessao"],
                 "Chegou uma tarefa pelo Nextcloud. Leia TAREFA.md e cumpra seguindo as instruções de sistema.")


def escrever_run(meta, cwd, sessao, pedido):
    tdir = meta["dir"]
    run = os.path.join(tdir, "run.sh")
    titulo = ("NC: " + meta["triagem"].get("titulo", meta["id"]))[:60]
    with open(run, "w") as f:
        f.write(f"""#!/usr/bin/env bash
cd {shlex.quote(cwd)}
claude --model {MODELO} --dangerously-skip-permissions {sessao} --name {shlex.quote(titulo)} \\
  --remote-control={shlex.quote(titulo)} \\
  --append-system-prompt-file {shlex.quote(tdir + '/.instrucoes-agente.md')} \\
  {shlex.quote(pedido)}
echo; echo "Sessão do agente encerrada. Retomar: cd {shlex.quote(cwd)} && claude --resume {sessao.split()[-1]}"
exec "${{SHELL:-bash}}"
""")
    os.chmod(run, 0o755)


TMUX_SOCK = "nc-tarefas"   # tmux -L nc-tarefas: agentes abertos sem Hyprland
TMUX_SESSAO = "nc"


def _rodar(cmd, timeout=15):
    """subprocess.run que trata comando ausente e timeout como falha (rc 127/124)."""
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    except FileNotFoundError as ex:
        return subprocess.CompletedProcess(cmd, 127, "", str(ex))
    except subprocess.TimeoutExpired:
        return subprocess.CompletedProcess(cmd, 124, "", f"timeout: {cmd[0]}")


def lancar_kitty(titulo, run):
    cmd = f"[workspace 5 silent] kitty --class nc-tarefa --title {shlex.quote(titulo)} {shlex.quote(run)}"
    r = _rodar(["hyprctl", "-i", "0", "dispatch", "exec", cmd])
    return r.returncode == 0 and "ok" in r.stdout, (r.stdout + r.stderr).strip()


def lancar_tmux(janela, run, cwd):
    """Abre run.sh numa janela da sessão `nc` do `tmux -L nc-tarefas`. Sem sessão, cria uma num scope
    próprio do systemd, para que reiniciar o serviço nc-tarefas não mate os agentes."""
    tm = ["tmux", "-L", TMUX_SOCK]
    if _rodar(tm + ["has-session", "-t", TMUX_SESSAO]).returncode == 0:
        r = _rodar(tm + ["new-window", "-d", "-t", TMUX_SESSAO + ":", "-n", janela, "-c", cwd, run])
    else:
        unit = "nc-tarefas-tmux-" + uuid.uuid4().hex[:8]
        r = _rodar(["systemd-run", "--user", "--scope", "--quiet", "--collect", "--unit", unit] +
                   tm + ["new-session", "-d", "-s", TMUX_SESSAO, "-n", janela, "-c", cwd, run])
    return r.returncode == 0, (r.stdout + r.stderr).strip()


def lancar(meta):
    tdir = meta["dir"]
    titulo = ("NC: " + meta["triagem"].get("titulo", meta["id"]))[:60]
    run = tdir + "/run.sh"
    ok, saida = lancar_kitty(titulo, run)
    onde = "num kitty no workspace 5"
    if not ok:
        log("kitty/Hyprland indisponível, abrindo no tmux:", saida)
        ok, saida2 = lancar_tmux(meta["id"], run, tdir)
        onde = f"no tmux (tmux -L {TMUX_SOCK} attach -t {TMUX_SESSAO}, janela {meta['id']})"
        saida = saida + " | tmux: " + saida2
    meta["status"] = "em-andamento" if ok else "lancar"
    gravar(meta)
    if ok:
        log("agente lançado", onde, meta["id"], "retomando " + meta["agente"] if meta.get("agente") else "novo")
        notify("Nextcloud: tarefa recebida", f"{meta['triagem'].get('titulo', '')}\nAgente aberto {onde} (Remote Control ligado)")
    else:
        log("sem Hyprland nem tmux, tentando depois:", saida)


def relancar_pendentes():
    for meta in tarefas().values():
        if meta.get("status") == "lancar" and os.path.exists(os.path.join(meta["dir"], "run.sh")):
            encaminhar(meta)


# ---------- comandos

def cmd_iniciar(a):
    desde = None
    if a[:1] == ["--desde"]:
        desde = datetime.datetime.strptime(a[1], "%Y-%m-%d %H:%M").timestamp()
    snap = listar()
    with Estado() as e:
        e.d = {"versao": VERSAO, "pendentes": {},
               "vistos": {p: chave(v) for p, v in snap.items() if desde is None or v[0] < desde}}
        n = len(snap) - len(e.d["vistos"])
    print(f"{len(snap)} arquivos; {n} ficam para o vigia tratar")


def cmd_vigiar(a):
    log("vigiando", HOST, NC_FILES, f"a cada {POLL}s")
    while True:
        try:
            ciclo()
        except Exception as ex:  # noqa: BLE001
            log("erro:", ex)
        publicar_vistos()
        time.sleep(POLL)


def ciclo():
    relancar_pendentes()
    snap = listar()
    with Estado() as e:
        if e.d is None or e.d.get("versao") != VERSAO:
            e.d = {"versao": VERSAO, "vistos": {p: chave(v) for p, v in snap.items()}, "pendentes": {}}
            log("estado iniciado com", len(snap), "arquivos")
            return
        vistos, pend = e.d["vistos"], e.d["pendentes"]
        for p in list(vistos):
            if p not in snap:
                del vistos[p]
        mudou = {p: v for p, v in snap.items() if vistos.get(p) != chave(v) and not ignorado(p)}
        # pronto quando nada mudou desde o ciclo anterior (upload terminou)
        estavel = bool(mudou) and set(mudou) == set(pend) and all(chave(mudou[p]) == pend[p] for p in mudou)
        if not estavel:
            e.d["pendentes"] = {p: chave(v) for p, v in mudou.items()}
            if mudou:
                log("mudanças, aguardando estabilizar:", list(mudou))
            return
        for p, v in mudou.items():
            vistos[p] = chave(v)
        e.d["pendentes"] = {}
    nova_tarefa(mudou)


def cmd_estado(a):
    with Estado() as e:
        if e.d:
            print("pendentes:", json.dumps(e.d["pendentes"], ensure_ascii=False))
            print("vistos:", len(e.d["vistos"]))
    for tid, m in tarefas().items():
        print(f"{m['status']:13} {tid}  {m['triagem'].get('titulo', '')}" + (f"  -> {m['agente']}" if m.get("agente") else ""))


def cmd_repassar(a):
    forcar = "--forcar" in a
    a = [x for x in a if x != "--forcar"]
    if len(a) < 3 or not " ".join(a[2:]).strip():
        die('uso: nc-tarefa repassar ID DESTINO "motivo"   (DESTINO: id do agente em `nc-tarefa agentes`, ou novo)')
    tid, destino, motivo = a[0], a[1], " ".join(a[2:]).strip()
    with open(os.path.join(STATE_DIR, "repassar.lock"), "w") as trava:
        fcntl.flock(trava, fcntl.LOCK_EX)
        repassar(tid, destino, motivo, forcar)


def repassar(tid, destino, motivo, forcar):
    ts, ags = tarefas(), agentes()
    meta = ts.get(tid) or die("tarefa não encontrada: " + tid)
    if meta["status"] != "em-andamento":
        die(f"a tarefa está \"{meta['status']}\"; só dá para repassar uma em andamento")
    atual = meta.get("agente") or tid
    if any(m.get("agente") == tid for m in ts.values()):
        die("este agente já recebeu outras tarefas por esta; não dá para repassar a que o abriu")
    dono = ts.get(atual)
    sid_dono = sessao_da_tarefa(dono) if dono else None
    quem = os.environ.get("CLAUDE_CODE_SESSION_ID")
    if not forcar and quem and quem != sid_dono:
        die(f"a tarefa está com {atual}, não com esta conversa; nada foi feito")
    reps = meta.setdefault("repasses", [])
    if len(reps) >= MAX_REPASSES and not forcar:
        die(f"já foi repassada {len(reps)} vezes. Fique com ela; se não der para fazer, use `nc-tarefa perguntar`")
    if destino == atual:
        die("a tarefa já está com esse agente")
    if destino != "novo" and destino not in ags:
        die("agente não encontrado (veja `nc-tarefa agentes`): " + destino)
    if not forcar and (destino in [r["de"] for r in reps] or (destino == "novo" and (atual == tid or any(r["de"] == tid for r in reps)))):
        die("esse destino já teve a tarefa e repassou; escolha outro ou fique com ela")
    reps.append({"de": atual, "para": destino, "motivo": motivo, "quando": datetime.datetime.now().isoformat(timespec="seconds")})
    meta["triagem"]["motivo_destino"] = "repassada por outro agente: " + motivo
    with open(os.path.join(meta["dir"], "TAREFA.md"), "a") as f:
        f.write(f"\n## Repassada de {atual} para {destino}\n\n{motivo}\n")
    meta.pop("agente", None)
    if destino != "novo":
        meta["agente"] = destino
    meta["status"] = "repassando"  # o vigia só mexe em "lancar": evita entregar duas vezes
    if forcar and quem != sid_dono and sid_dono in sessoes_abertas():
        mandar_mensagem(sessoes_abertas()[sid_dono], f"A tarefa {tid} saiu desta conversa a pedido do usuário e foi para "
                        f"{destino} ({motivo}). Pare o que estiver fazendo nela, não entregue nada dela e não a conclua.")
    try:
        run_novo(meta)  # refaz o run.sh; encaminhar troca se o destino for um agente fechado
        encaminhar(meta)
    except BaseException:
        meta["status"] = "lancar"
        gravar(meta)
        raise
    foi = meta.get("agente") or "um agente novo"
    print(f"repassada para {foi} ({meta['status']}). A tarefa não é mais sua: não altere nada dela, não a conclua e encerre.")


def cmd_agentes(a):
    print(quadro(agentes()) or "nenhum agente")
    if os.path.exists(WINVM):
        r = subprocess.run([WINVM, "uso"], capture_output=True, text=True)
        print("\nVM Windows: " + (r.stdout + r.stderr).strip().replace("\n", "\n            "))


def cmd_visto(a):
    if not a:
        die("uso: nc-tarefa visto CAMINHO...")
    for c, v in marcar_vistos([c.strip("/") for c in a]).items():
        print("visto:", c)


def remoto_tamanho(caminho):
    r = ssh(f"stat -c %s {shlex.quote(caminho)} 2>/dev/null", capture_output=True, text=True)
    return int(r.stdout) if r.returncode == 0 and r.stdout.strip().isdigit() else None


def puxar_para_local(remoto, local):
    """Copia um arquivo do servidor para esta máquina e confere o tamanho. Não apaga nada."""
    tam = remoto_tamanho(remoto)
    if tam is None:
        return False
    os.makedirs(os.path.dirname(local), exist_ok=True)
    with open(local + ".part", "wb") as f:
        subprocess.run(["ssh", *SSH_OPTS, HOST, "cat " + shlex.quote(remoto)], stdout=f, check=True)
    if os.path.getsize(local + ".part") != tam:
        os.remove(local + ".part")
        die(f"cópia local incompleta de {remoto}; nada foi alterado no servidor")
    os.replace(local + ".part", local)
    return True


def cmd_entregar(a):
    if len(a) < 2:
        die("uso: nc-tarefa entregar ARQ PASTA_NC [NOME]")
    arq, pasta = a[0], a[1].strip("/")
    nome = a[2] if len(a) > 2 else os.path.basename(arq)
    if not os.path.isfile(arq):
        die("arquivo não encontrado: " + arq)
    rel = (pasta + "/" + nome).strip("/")
    dest = NC_FILES + "/" + rel
    hoje, hora = datetime.date.today().isoformat(), datetime.datetime.now().strftime("%H%M")
    # 1) versão anterior vem para esta máquina (o servidor não guarda versões)
    local = os.path.join(ARQUIVO_LOCAL, "arquivo-versoes", hoje, pasta, f"{hora} {nome}")
    if puxar_para_local(dest, local):
        print("versão anterior ->", local)
    # 2) sobe para um temporário fora de files/ e confere o tamanho
    tmp = f"{TMP_REMOTO}/{os.getpid()}-{nome}"
    ssh(f"mkdir -p {shlex.quote(TMP_REMOTO)} {shlex.quote(os.path.dirname(dest))}", check=True)
    with open(arq, "rb") as f:
        r = subprocess.run(["ssh", *SSH_OPTS, HOST, "cat > " + shlex.quote(tmp)], stdin=f)
    if r.returncode != 0 or remoto_tamanho(tmp) != os.path.getsize(arq):
        ssh(f"rm -f {shlex.quote(tmp)}; rmdir {shlex.quote(TMP_REMOTO)} 2>/dev/null; true")
        die("envio incompleto (disco cheio no servidor?); o arquivo do Nextcloud não foi alterado")
    # 3) troca de uma vez (mesmo disco: mv é atômico)
    ssh(f"mv -f {shlex.quote(tmp)} {shlex.quote(dest)} && rmdir {shlex.quote(TMP_REMOTO)} 2>/dev/null; true", check=True)
    scan(os.path.dirname(rel), rel)
    marcar_vistos([rel])
    print("entregue:", rel)


def scan(rel_dir, rel_arq=None):
    # chown só na pasta de topo do que foi escrito (inclui pastas novas criadas como root)
    alvo = ("ltadeu6/files/" + rel_dir).rstrip("/")
    topo = (rel_arq or rel_dir).strip("/").split("/")[0]
    ssh(f"chown -R nextcloud:nextcloud {shlex.quote(NC_FILES + '/' + topo)} 2>/dev/null; "
        f"nextcloud-occ files:scan --path={shlex.quote(alvo)} >/dev/null 2>&1", check=False)


def cmd_arquivar(a):
    if not a:
        die("uso: nc-tarefa arquivar CAMINHO")
    rel = a[0].strip("/")
    remoto = NC_FILES + "/" + rel
    local = os.path.join(ARQUIVO_LOCAL, "arquivo-tarefas", datetime.date.today().isoformat(), os.path.basename(rel))
    if not puxar_para_local(remoto, local):
        die("não encontrado no NC: " + rel)
    ssh(f"rm -f {shlex.quote(remoto)}", check=True)
    scan(os.path.dirname(rel))
    with Estado() as e:
        e.d["vistos"].pop(rel, None)
    print("arquivado em", local)


def cmd_perguntar(a):
    if len(a) < 2:
        die("uso: nc-tarefa perguntar ID ARQ.txt")
    tid, arq = a[0], a[1]
    with open(arq, encoding="utf-8") as f:
        texto = f.read().rstrip()
    rel = f"{PERGUNTAS}/{tid} - pergunta.txt"
    corpo = (f"{texto}\n\n"
             "------------------------------------------------------------\n"
             "Para responder: escreva abaixo da linha RESPOSTA e salve este arquivo\n"
             f"(ou suba um arquivo \"{tid} - resposta.txt\" nesta pasta).\n"
             "RESPOSTA:\n\n")
    ssh(f"mkdir -p {shlex.quote(NC_FILES + '/' + PERGUNTAS)} && cat > {shlex.quote(NC_FILES + '/' + rel)}",
        input=corpo.encode(), check=True)
    scan(PERGUNTAS, rel)
    base = listar([rel])[rel]
    notify("Agente perguntou no Nextcloud", f"{rel}")
    print(f"pergunta em {rel}; aguardando resposta...", flush=True)
    ultimo, quieto = None, 0
    resp = f"{PERGUNTAS}/{tid} - resposta"
    while True:
        time.sleep(60)
        try:
            snap = {p: v for p, v in listar().items() if p.startswith(PERGUNTAS + "/")}
        except Exception:  # noqa: BLE001
            continue
        alvo = {p: v for p, v in snap.items() if p.startswith(resp) or (p == rel and chave(v) != chave(base))}
        if not alvo:
            continue
        estado = sorted((p, chave(v)) for p, v in alvo.items())
        quieto = quieto + 1 if estado == ultimo else 0
        ultimo = estado
        if quieto >= 2:  # sem mudança por ~2 min: terminou de escrever
            break
    for p, _ in ultimo:
        r = ssh("cat " + shlex.quote(NC_FILES + "/" + p), capture_output=True)
        print(f"===== {p}\n" + r.stdout.decode(errors="replace"))


def cmd_concluir(a):
    if not a:
        die("uso: nc-tarefa concluir ID [resumo]")
    p = os.path.join(TASKS, a[0], "tarefa.json")
    with open(p) as f:
        m = json.load(f)
    m["status"] = "concluida"
    m["resumo"] = " ".join(a[1:])
    with open(p, "w") as f:
        json.dump(m, f, ensure_ascii=False, indent=1)
    notify("Tarefa do Nextcloud concluída", m["resumo"] or a[0])
    print("concluída:", a[0])


def main(a):
    if not a or a[0] in ("-h", "--help", "help"):
        print(__doc__)
        return
    c = {"vigiar": cmd_vigiar, "iniciar": cmd_iniciar, "estado": cmd_estado, "visto": cmd_visto,
         "entregar": cmd_entregar, "arquivar": cmd_arquivar, "perguntar": cmd_perguntar,
         "concluir": cmd_concluir, "agentes": cmd_agentes, "repassar": cmd_repassar}.get(a[0])
    if not c:
        die("comando desconhecido: " + a[0])
    c(a[1:])


if __name__ == "__main__":
    main(sys.argv[1:])
