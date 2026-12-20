"use strict";

// Destravar Excel — remove proteções NÃO criptografadas de arquivos OOXML.
// Tudo roda no navegador; nada é enviado para servidor algum.

const dropEl = document.getElementById("drop");
const fileEl = document.getElementById("file");
const pickEl = document.getElementById("pick");
const resultEl = document.getElementById("result");

// --- UI de entrada ---------------------------------------------------------
pickEl.addEventListener("click", (e) => { e.stopPropagation(); fileEl.click(); });
dropEl.addEventListener("click", () => fileEl.click());
dropEl.addEventListener("keydown", (e) => {
  if (e.key === "Enter" || e.key === " ") { e.preventDefault(); fileEl.click(); }
});
fileEl.addEventListener("change", () => { if (fileEl.files[0]) handleFile(fileEl.files[0]); });

["dragenter", "dragover"].forEach((ev) =>
  dropEl.addEventListener(ev, (e) => { e.preventDefault(); dropEl.classList.add("dragover"); }));
["dragleave", "drop"].forEach((ev) =>
  dropEl.addEventListener(ev, (e) => { e.preventDefault(); dropEl.classList.remove("dragover"); }));
dropEl.addEventListener("drop", (e) => {
  const f = e.dataTransfer.files[0];
  if (f) handleFile(f);
});

// --- Núcleo ----------------------------------------------------------------
const ZIP_MAGIC = [0x50, 0x4b, 0x03, 0x04];        // "PK\x03\x04"
const OLE_MAGIC = [0xd0, 0xcf, 0x11, 0xe0];        // .xls / .doc antigos (compound file)

async function handleFile(file) {
  dropEl.classList.add("busy");
  resultEl.hidden = true;
  try {
    const buf = new Uint8Array(await file.arrayBuffer());

    if (matches(buf, OLE_MAGIC)) {
      return showError(file.name,
        "Este é um arquivo <code>.xls</code> antigo (formato binário pré-2007), não um ZIP. " +
        "Abra no Excel e salve como <code>.xlsx</code>, depois use aqui.");
    }
    if (!matches(buf, ZIP_MAGIC)) {
      return showError(file.name,
        "Não parece ser um arquivo Excel moderno válido (<code>.xlsx</code>/<code>.xlsm</code>).");
    }

    const zip = await JSZip.loadAsync(buf);
    const report = await stripProtections(zip);

    if (report.changes.filter((c) => c.kind === "done").length === 0) {
      return showNone(file.name, report);
    }

    // Reempacota preservando compressão.
    const isMacro = /\.xl(sm|tm)$/i.test(file.name) || zip.file("xl/vbaProject.bin") != null;
    const mime = isMacro
      ? "application/vnd.ms-excel.sheet.macroEnabled.12"
      : "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet";
    const outBlob = await zip.generateAsync({
      type: "blob",
      mimeType: mime,
      compression: "DEFLATE",
      compressionOptions: { level: 6 },
    });

    showSuccess(file.name, report, outBlob);
  } catch (err) {
    console.error(err);
    showError(file.name, "Erro ao processar o arquivo: " + (err && err.message ? err.message : err));
  } finally {
    dropEl.classList.remove("busy");
    fileEl.value = "";
  }
}

// Remove sheetProtection, workbookProtection e fileSharing dos XMLs do pacote.
async function stripProtections(zip) {
  const changes = [];
  let sheetsUnlocked = 0;

  // 1) Proteção de cada planilha (abas normais e abas de gráfico)
  const sheetPaths = Object.keys(zip.files).filter((p) =>
    /^xl\/(worksheets|chartsheets)\/[^/]+\.xml$/i.test(p) && !zip.files[p].dir);
  for (const path of sheetPaths) {
    let xml = await zip.file(path).async("string");
    const stripped = xml.replace(/<(\w+:)?sheetProtection\b[^>]*\/>/g, "");
    if (stripped !== xml) {
      zip.file(path, stripped);
      sheetsUnlocked++;
    }
  }
  if (sheetsUnlocked > 0) {
    changes.push({ kind: "done", text: `Proteção de planilha removida`,
      sub: `${sheetsUnlocked} aba(s) desprotegida(s)` });
  } else {
    changes.push({ kind: "skip", text: "Nenhuma planilha estava protegida" });
  }

  // 2) Proteção da pasta de trabalho + 3) senha de modificação (fileSharing)
  const wbFile = zip.file("xl/workbook.xml");
  if (wbFile) {
    let xml = await wbFile.async("string");
    const before = xml;

    let hadWbProt = /<(\w+:)?workbookProtection\b[^>]*\/>/.test(xml);
    xml = xml.replace(/<(\w+:)?workbookProtection\b[^>]*\/>/g, "");

    let hadFileSharing = /<(\w+:)?fileSharing\b[^>]*\/>/.test(xml);
    xml = xml.replace(/<(\w+:)?fileSharing\b[^>]*\/>/g, "");

    if (xml !== before) zip.file("xl/workbook.xml", xml);

    changes.push(hadWbProt
      ? { kind: "done", text: "Proteção da pasta de trabalho removida", sub: "estrutura / janelas" }
      : { kind: "skip", text: "Pasta de trabalho sem proteção de estrutura" });
    changes.push(hadFileSharing
      ? { kind: "done", text: "Senha de modificação removida", sub: '"somente leitura" / senha para gravar' }
      : { kind: "skip", text: "Sem senha de modificação" });
  }

  // 4) Senha do projeto VBA (xl/vbaProject.bin é um arquivo OLE/CFB)
  const vba = zip.file("xl/vbaProject.bin");
  if (vba && typeof CFB !== "undefined") {
    try {
      const bytes = await vba.async("uint8array");
      const r = vbaUnlock(bytes);
      if (r.changed && r.hadPwd) {
        zip.file("xl/vbaProject.bin", r.bin);
        changes.push({ kind: "done", text: "Senha do projeto VBA removida",
          sub: "macros preservadas" });
      } else {
        changes.push({ kind: "skip", text: "Projeto VBA sem senha" });
      }
    } catch (e) {
      changes.push({ kind: "warn", text: "Projeto VBA: não foi possível remover a senha",
        sub: String(e && e.message ? e.message : e) + " — o resto do arquivo foi destravado." });
    }
  } else if (vba) {
    changes.push({ kind: "warn", text: "Projeto VBA presente, mas o módulo de leitura não carregou",
      sub: "recarregue a página e tente de novo." });
  }

  return { changes };
}

// --- Helpers de bytes ------------------------------------------------------
function matches(buf, magic) {
  return magic.every((b, i) => buf[i] === b);
}
const b2h = (a) => Array.from(a, (b) => b.toString(16).padStart(2, "0").toUpperCase()).join("");
const h2b = (h) => { const a = []; for (let i = 0; i < h.length; i += 2) a.push(parseInt(h.substr(i, 2), 16)); return a; };

// --- VBA: ofuscação MS-OVBA §2.4.3 (reversível, sem chave secreta) ----------
function ovbaEncrypt(data, projKey, seed) {
  if (seed == null) seed = Math.floor(Math.random() * 256);
  const versionEnc = seed ^ 2, projKeyEnc = seed ^ projKey;
  const out = [seed, versionEnc, projKeyEnc];
  let u1 = projKey, e1 = projKeyEnc, e2 = versionEnc;
  const push = (p) => { const e = (p ^ ((e2 + u1) & 0xff)) & 0xff; out.push(e); e2 = e1; e1 = e; u1 = p; };
  const ignored = (seed & 6) >> 1;
  for (let i = 0; i < ignored; i++) push(Math.floor(Math.random() * 256));
  const n = data.length;
  push(n & 0xff); push((n >> 8) & 0xff); push((n >> 16) & 0xff); push((n >> 24) & 0xff);
  for (const b of data) push(b & 0xff);
  return out;
}
function ovbaDecrypt(enc) {
  const seed = enc[0], versionEnc = enc[1], projKeyEnc = enc[2];
  if ((seed ^ versionEnc) !== 2) throw new Error("versão OVBA inesperada");
  let u1 = seed ^ projKeyEnc, e1 = projKeyEnc, e2 = versionEnc, i = 3;
  const pull = () => { const e = enc[i++]; const p = (e ^ ((e2 + u1) & 0xff)) & 0xff; e2 = e1; e1 = e; u1 = p; return p; };
  const ignored = (seed & 6) >> 1;
  for (let k = 0; k < ignored; k++) pull();
  let n = 0; for (let k = 0; k < 4; k++) n += pull() * Math.pow(256, k);
  const data = []; for (let k = 0; k < n; k++) data.push(pull());
  return data;
}

// Reescreve CMG/DPB/GC do stream PROJECT para o estado "sem proteção".
// Entra/sai Uint8Array do vbaProject.bin. Usa o global CFB (cfb.js).
function vbaUnlock(binU8) {
  const cfb = CFB.read(binU8, { type: "array" });
  const proj = CFB.find(cfb, "PROJECT") || CFB.find(cfb, "/PROJECT");
  if (!proj) return { changed: false };
  let txt = Array.from(proj.content, (b) => String.fromCharCode(b)).join("");

  const idm = txt.match(/\bID="(\{[0-9A-Fa-f-]+\})"/);
  if (!idm) return { changed: false };
  const projKey = Array.from(idm[1], (c) => c.charCodeAt(0)).reduce((s, c) => s + c, 0) & 0xff;

  // Estado alvo "sem proteção" (confirmado contra o Excel): CMG=0, DPB=none, GC=visível
  const targets = { CMG: [0, 0, 0, 0], DPB: [0x00], GC: [0xff] };

  // Só reescreve se havia proteção de fato (CMG != 0 ou DPB != 00).
  let hadPwd = false;
  for (const key of ["CMG", "DPB"]) {
    const m = txt.match(new RegExp(key + '="([0-9A-Fa-f]*)"'));
    if (!m) continue;
    try {
      const dec = b2h(ovbaDecrypt(h2b(m[1])));
      if ((key === "DPB" && dec !== "00") || (key === "CMG" && dec !== "00000000")) hadPwd = true;
    } catch (e) { /* valor ilegível: trata como protegido */ hadPwd = true; }
  }
  if (!hadPwd) return { changed: false, hadPwd: false };

  for (const key of ["CMG", "DPB", "GC"]) {
    const re = new RegExp("(^|\\r\\n)" + key + '="[0-9A-Fa-f]*"');
    txt = txt.replace(re, (full, pre) => pre + key + '="' + b2h(ovbaEncrypt(targets[key], projKey)) + '"');
  }

  const newContent = Uint8Array.from(txt, (c) => c.charCodeAt(0) & 0xff);
  CFB.utils.cfb_add(cfb, proj.name, newContent);
  const out = CFB.write(cfb, { type: "array" });
  return { changed: true, hadPwd: true, bin: out instanceof Uint8Array ? out : Uint8Array.from(out) };
}

// --- Renderização de resultado --------------------------------------------
function renderChanges(report) {
  return `<ul class="changes">${report.changes.map((c) =>
    `<li class="${c.kind}">${c.text}${c.sub ? `<small>${c.sub}</small>` : ""}</li>`).join("")}</ul>`;
}

function showSuccess(name, report, blob) {
  const url = URL.createObjectURL(blob);
  const outName = name.replace(/(\.[^.]+)$/, "-destravado$1");
  resultEl.className = "result";
  resultEl.innerHTML = `
    <div class="card ok">
      <h2>✅ Pronto</h2>
      <p class="fname">${escapeHtml(name)}</p>
      ${renderChanges(report)}
      <div class="btn-row">
        <a class="btn" href="${url}" download="${escapeHtml(outName)}">⬇️ Baixar arquivo destravado</a>
        <button class="btn secondary" id="again">Outro arquivo</button>
      </div>
    </div>`;
  resultEl.hidden = false;
  document.getElementById("again").addEventListener("click", resetUI);
  resultEl.scrollIntoView({ behavior: "smooth", block: "nearest" });
}

function showNone(name, report) {
  resultEl.className = "result";
  resultEl.innerHTML = `
    <div class="card none">
      <h2>ℹ️ Nada para remover</h2>
      <p class="fname">${escapeHtml(name)}</p>
      <p>Não encontrei nenhuma proteção removível neste arquivo.</p>
      ${renderChanges(report)}
      <div class="btn-row"><button class="btn secondary" id="again">Outro arquivo</button></div>
    </div>`;
  resultEl.hidden = false;
  document.getElementById("again").addEventListener("click", resetUI);
}

function showError(name, msg) {
  resultEl.className = "result";
  resultEl.innerHTML = `
    <div class="card err">
      <h2>⚠️ Não deu</h2>
      <p class="fname">${escapeHtml(name)}</p>
      <p>${msg}</p>
      <div class="btn-row"><button class="btn secondary" id="again">Outro arquivo</button></div>
    </div>`;
  resultEl.hidden = false;
  dropEl.classList.remove("busy");
  document.getElementById("again").addEventListener("click", resetUI);
}

function resetUI() { resultEl.hidden = true; fileEl.value = ""; }

function escapeHtml(s) {
  return s.replace(/[&<>"']/g, (c) =>
    ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
}
