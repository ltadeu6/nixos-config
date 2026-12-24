// Gera o CSS de YouTube e WhatsApp do userContent.css do Zen a partir de uma
// paleta de home/palettes.nix. Roda so no build do tema (home/themes.nix);
// nada daqui e carregado pelo navegador.
//
// Os outros .js desta pasta sao copias sem alteracao de
// github.com/Kushal0924/noctalia-webapp-theme (MIT, commit 3d60d71).
//
// Uso: node gerar.js paleta.json '"Fonte", monospace' > saida.css
const fs = require("fs");
const path = require("path");
const vm = require("vm");

const p = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
const theme = {
  bg: p.background,
  fg: p.foreground,
  accent: p.accent,
  chrome: p.dark_background,
  colors: p,
};

// Um contexto isolado por site: carrega as cores + o pacote e devolve o
// resultado de `expr`, sem DOM nem acesso a rede ou disco.
function rodar(pacote, expr) {
  const fonte = ["noctalia-colors.js", "noctalia-surfaces.js", pacote]
    .map((f) => fs.readFileSync(path.join(__dirname, f), "utf8"))
    .join("\n");
  return vm.runInNewContext(
    `let pack; const NoctaliaTheme = { register(x) { pack = x; } };\n${fonte}\n` +
      `const s = deriveSurfaces(theme); ${expr}`,
    { theme, console }
  );
}

const vars = (mapa) =>
  "html, html * {\n" +
  Object.entries(mapa)
    .filter(([, v]) => v != null)
    .map(([k, v]) => `  ${k}: ${v} !important;`)
    .join("\n") +
  "\n}\n";

const yt = rodar(
  "youtube.js",
  "({ v: pack.cssVars(theme, s), css: ytComponentCss(theme, s, ytPalette(theme, s, ytStatus(theme))) })"
);
const wa = rodar("whatsapp.js", "pack.cssVars(theme, s)");

// Pecas que o YouTube pinta com variaveis de nome embaralhado (--t<hash>), que
// a extensao so descobre com a pagina aberta. Aqui vao pelo nome da classe; se
// o YouTube renomear alguma, ela so volta a cor original dele.
const y = rodar("youtube.js", "ytPalette(theme, s, ytStatus(theme))");
const B = ".ytSpecButtonShapeNext";
const cor = (seletores, css) => `${seletores.join(",\n")} { ${css} }\n`;
const extra =
  cor(
    ["#background.ytd-masthead", "#skip-navigation.ytd-masthead", "#guide-content.ytd-app",
     "#contentContainer.tp-yt-app-drawer"],
    `background: ${y.base} !important;`
  ) +
  cor(
    ["#video-title.ytd-video-renderer", ".title.ytd-guide-entry-renderer", ".guide-icon.ytd-guide-entry-renderer",
     "#guide-icon", "ytd-mini-guide-entry-renderer yt-icon", "ytd-mini-guide-entry-renderer .title",
     "#expander-collapser-icon", "yt-icon.ytd-topbar-menu-button-renderer",
     "yt-icon.ytd-menu-renderer", "ytd-watch-metadata h1 yt-formatted-string", "#title.ytd-ticket-shelf-renderer",
     "#info-icon.ytd-ticket-shelf-renderer", "#prominent-label-text", "#expand.ytd-text-inline-expander",
     "#expand-sizer.ytd-text-inline-expander", "yt-formatted-string.ytd-video-renderer:not(.metadata-snippet-text)",
     "#info.ytd-watch-info-text span", `${B}Text${B}Mono`, `${B}Tonal${B}Mono`],
    `color: ${y.text} !important;`
  ) +
  cor(
    [".inline-metadata-item.ytd-video-meta-block", ".metadata-snippet-text", ".metadata-snippet-text span",
     "yt-formatted-string.ytd-expandable-metadata-renderer:not(#prominent-label-text)", "#country-code",
     "#owner-sub-count", "#guide-links-primary a", "#guide-links-secondary a", "#footer.ytd-app a"],
    `color: ${y.subtext0} !important;`
  ) +
  cor(
    [`${B}Tonal${B}Mono`, "#voice-search-button.ytd-masthead", "#description.ytd-watch-metadata"],
    `background-color: ${y.surface1} !important;`
  ) +
  // Titulos de secao, descricao, comentarios, menus e cabecalho de canal.
  cor(
    ["ytd-app h2", "ytd-app h2 span:not(#subtitle)", "#title.ytd-shelf-renderer", "yt-formatted-string.content span",
     "#content-text.ytd-comment-view-model", "#content-text.ytd-comment-view-model span",
     "#count.ytd-comments-header-renderer span", "#author-text.ytd-comment-view-model span",
     "ytd-text-inline-expander .ytAttributedStringHost", "ytd-text-inline-expander #snippet-text span",
     "ytd-menu-service-item-renderer yt-formatted-string", "ytd-menu-service-item-renderer yt-icon",
     "ytd-menu-navigation-item-renderer yt-formatted-string", "ytd-menu-navigation-item-renderer yt-icon",
     "ytd-notification-topbar-button-renderer", "ytd-notification-topbar-button-renderer yt-icon",
     "ytd-notification-topbar-button-shape-renderer button", "#label.yt-dropdown-menu", "#label-icon.yt-dropdown-menu", "#icon-label.yt-dropdown-menu",
     ".animatedRollingCharacterHost", ".animatedRollingCharacterHost div",
     "yt-formatted-string.ytd-watch-info-text", "span.ytd-backstage-post-renderer:not(.more-button)",
     "#content-text.ytd-backstage-post-renderer", "#content-text.ytd-backstage-post-renderer span",
     "yt-page-header-renderer .ytAttributedStringHost > span",
     "#primary-text.ytd-ticket-event-renderer", ".ytListItemViewModelTitle", ".ytListItemViewModelHost yt-icon-shape",
     `${B}Outline${B}Mono`],
    `color: ${y.text} !important;`
  ) +
  cor(
    // Nome do canal e numeros: o link herdava o destaque so em parte dos cards.
    [".ytContentMetadataViewModelMetadataText", ".ytContentMetadataViewModelMetadataText a",
     ".ytContentMetadataViewModelMetadataText span", "#published-time-text.ytd-comment-view-model a",
     "#vote-count-middle", "yt-icon.ytd-expandable-tab-renderer", "#guide-links-more span", "#simplebox-placeholder", ".more-button.ytd-backstage-post-renderer",
     ".ytBadgeShapeMedia .ytBadgeShapeText", ".ytBadgeShapeDefault.ytBadgeShapeNoText"],
    `color: ${y.subtext0} !important;`
  ) +
  cor(["ytd-text-inline-expander a.ytAttributedStringLink:not(.ytAttributedStringLinkInheritColor)",
       "#content-text.ytd-comment-view-model a", "ytd-ticket-shelf-renderer a yt-formatted-string"],
    `color: ${y.accent} !important;`) +
  // Prateleira de ingressos (paginas de musica).
  cor([".when-date-column.ytd-ticket-shelf-renderer", "#nearest-with-location.ytd-ticket-shelf-renderer",
       "yt-icon.ytd-ticket-shelf-renderer:not(.launch-icon)", "#calendar-avatar-day-text",
       "#comment-count.ytd-comment-action-buttons-renderer"], `color: ${y.text} !important;`) +
  cor([".venue.ytd-ticket-shelf-renderer", ".dot.ytd-ticket-shelf-renderer", "#subtitle1.ytd-ticket-shelf-renderer",
       "#calendar-avatar-month-text"], `color: ${y.subtext0} !important;`) +
  cor(["a.vendor.ytd-ticket-shelf-renderer", "#view-tickets-link", ".launch-icon.ytd-ticket-shelf-renderer"],
    `color: ${y.accent} !important;`) +
  cor(["#calendar-avatar-day"], `background: ${y.surface1} !important;`) +
  // Cartao de capitulos da busca: o YouTube tira a cor de cada miniatura.
  cor(["ytd-expandable-metadata-renderer", ".arrow.ytd-horizontal-card-list-renderer",
       "ytd-button-renderer.ytd-horizontal-card-list-renderer"],
    `background: ${y.surface0} !important;`) +
  cor(["#time.ytd-macro-markers-list-item-renderer"],
    `background: ${y.surface1} !important; color: ${y.accent} !important;`) +
  // Vidro fosco atras do topo e dos filtros da pagina inicial.
  cor(["#frosted-glass.ytd-app", "#chips-wrapper.ytd-feed-filter-chip-bar-renderer", ".arrow.yt-horizontal-list-renderer",
       `${B}Outline${B}Mono`, "#show-more-button button", ".ytd-backstage-post-renderer ytd-video-renderer"],
    `background: ${y.base} !important;`) +
  cor(["ytd-menu-popup-renderer", "tp-yt-paper-listbox", "yt-sheet-view-model", ".ytContextualSheetLayoutHost",
       "ytd-multi-page-menu-renderer"],
    `background-color: ${y.surface0} !important;`) +
  // Selo de verificado sem caixa; etiquetas de texto discretas.
  cor([".ytBadgeShapeDefault.ytBadgeShapeNoText"], "background: transparent !important;") +
  cor([".ytBadgeShapeDefault:not(.ytBadgeShapeNoText)"],
    `background: ${y.surface1} !important; color: ${y.subtext1} !important;`) +
  cor([".ytBadgeShapeThumbnailSpecial"],
    `background: ${y.surface0} !important; color: ${y.accent} !important;`) +
  cor([`${B}Filled${B}Mono`], `background-color: ${y.text} !important; color: ${y.base} !important;`) +
  cor([`${B}CallToAction:not(${B}Filled)`], `color: ${y.accent} !important;`) +
  cor([`${B}CallToAction${B}Filled`], `background-color: ${y.accent} !important; color: ${y.onAccent} !important;`);

// Legendas do video ficam de fora: tem fonte escolhida no proprio player.
const fonte = process.argv[3]
  ? `html, html *:not(.ytp-caption-segment) { font-family: ${process.argv[3]} !important; }\n`
  : "";

const saida = `
/* So www.youtube.com; players embutidos em outros sites ficam de fora. */
@-moz-document regexp("https://www\\\\.youtube\\\\.com/(?!embed/).*") {
html:root, html:root[dark], body, ytd-app {
  background-color: ${p.background} !important;
  color: ${p.foreground} !important;
}
${vars(yt.v)}${yt.css}
${extra}${fonte}}

@-moz-document domain("web.whatsapp.com") {
${vars(wa)}${fonte}}
`;
if (/undefined|NaN|\[object/.test(saida)) throw new Error("CSS com valor invalido");
process.stdout.write(saida);
