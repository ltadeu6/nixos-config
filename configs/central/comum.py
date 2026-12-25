"""O que os outros arquivos daqui usam em comum."""

import json
import os
import subprocess
from pathlib import Path

AMBIENTE = {**os.environ, "LC_ALL": "C"}
ESTADO = Path(os.environ.get("CENTRAL_ESTADO", Path.home() / ".local/state/central-pc"))


class Erro(Exception):
    def __init__(self, codigo, texto, **extra):
        super().__init__(texto)
        self.codigo, self.corpo = codigo, {"erro": texto, **extra}


def rodar(*cmd, espera=5):
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=espera, env=AMBIENTE)
    if r.returncode:
        raise Erro(502, f"{cmd[0]} falhou")
    return r.stdout


def ambiente_sessao():
    """Ambiente atual da sessao: o servico pode ter subido antes do Hyprland."""
    env = json.loads(rodar("systemctl", "--user", "show-environment", "--output=json"))
    # com ele alguns programas carregam a glibc errada
    env.pop("LD_LIBRARY_PATH", None)
    return env


def avisar(titulo, texto, *extra):
    """Notificacao no PC. Devolve a acao escolhida, se houver; sem sessao aberta, nada."""
    try:
        return subprocess.run(["notify-send", "-a", "Central do PC", *extra, "--", titulo, texto],
                              capture_output=True, text=True, timeout=120, env=ambiente_sessao()).stdout.strip()
    except (Erro, OSError, ValueError, subprocess.TimeoutExpired):
        return ""
