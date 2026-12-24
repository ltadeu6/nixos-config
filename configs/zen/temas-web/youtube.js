// YouTube pack for the Noctalia web-app theming engine.
//
// Current YouTube (2026) no longer paints from readable --yt-spec-* tokens in
// its main stylesheet. Its build compiles the semantic tokens into hashed
// custom properties (--t<hash>), defines them in :root (light) and [dark]
// (dark), and references those hashes throughout the UI. The hashes change
// between builds, so hard-coding token names would rot immediately.
//
// The pack therefore discovers the hashed tokens at runtime from the page's
// CSSOM:
//   1. scan the stylesheets for --t* definitions and usages;
//   2. classify each token by the properties that consume it (background vs
//      text vs border) and by any semantic aliases the stylesheet still
//      declares (--premium-yt-spec-base-background, --paper-menu-background-color,
//      ...);
//   3. map its computed light/dark value onto the current Noctalia surfaces
//      and palette, preserving alpha and chromatic semantics;
//   4. write the mapped values into one stylesheet on html/html * so they win
//      over YouTube's own token definitions.
//
// Old --yt-spec-* / --yt-sys-color-baseline--* tokens, live-chat tokens,
// YouTube Studio (--ytcp-*) tokens and mobile (m.youtube.com) tokens are also
// mapped declaratively, since YouTube's components still read them (and the
// semantic set is modeled after Catppuccin's YouTube userstyle).
//
// YouTube also paints a lot of surfaces with selectors and hard-coded colours
// (button shapes, the search box, menus, dialogs, switches, the player, chips,
// ...). Those are overridden with component rules built from the same Noctalia
// palette so the page reads cleanly in both dark and light modes.
//
// Light/dark: the pack pins html[dark] to the Noctalia luminance polarity and
// keeps it pinned if YouTube's own theme manager flips it. Setting YouTube's
// appearance to "Device theme" is still the smoothest option.

const YT_STYLE_ID = "noctalia-youtube-tokens";
let ytTokenInfo = null;
let ytSheetCount = -1;
let ytCurrent = null;
let ytDesiredDark = null;
let ytModeObserver = null;
let ytRefreshTimer = null;
let ytScansArmed = false;

function ytStatus(theme) {
  return statusPalette(theme.colors || {}, {
    danger: "#e1002d",
    success: "#2ba640",
    attention: "#fbc02d",
    done: "#aa09aa",
  });
}

function ytHex(color) {
  const c = hexToRgb(color);
  if (!c) return "#ffffff";
  const h = (v) => Math.max(0, Math.min(255, Math.round(v))).toString(16).padStart(2, "0");
  return `#${h(c.r)}${h(c.g)}${h(c.b)}`;
}

function ytSvgUrl(svg) {
  return `url("data:image/svg+xml,${encodeURIComponent(svg)}")`;
}

function ytSlot(theme, names, fallback) {
  const pal = theme.colors || {};
  for (const name of names) {
    const value = pal[name];
    if (typeof value === "string" && chromaOf(value) >= 12) return value;
  }
  return fallback;
}

// Build the palette roles used by both the declarative token map and the
// component CSS. Everything derives from the active Noctalia theme (never a
// hard-coded flavour) while following the role names the YouTube stylesheet
// and the Catppuccin reference use.
function ytPalette(theme, s, status) {
  const bg = s.bg;
  const fg = s.fg;
  const dir = s.dir;
  const isDark = s.isDark;
  const accent = s.accent;

  const red = status.danger;
  const green = status.success;
  const yellow = status.attention;
  const peach = status.attention;
  const blue = ytSlot(theme, ["blue", "bright_blue"], accent);
  const teal = ytSlot(theme, ["cyan", "bright_cyan"], green);
  const sky = ytSlot(theme, ["bright_cyan", "cyan"], blue);
  const sapphire = ytSlot(theme, ["blue", "bright_blue"], blue);
  const lavender = ytSlot(theme, ["bright_blue", "blue"], accent);
  const mauve = ytSlot(theme, ["magenta", "bright_magenta"], status.done);
  const pink = status.done;
  const flamingo = ytSlot(theme, ["bright_red", "red"], red);
  const maroon = ytSlot(theme, ["red", "bright_red"], red);

  return {
    isDark,
    dir,
    base: bg,
    text: fg,
    mantle: shade(bg, isDark ? -0.035 : -0.03),
    crust: shade(bg, isDark ? -0.065 : -0.06),
    surface0: shade(bg, dir * 0.06),
    surface1: shade(bg, dir * 0.1),
    surface2: shade(bg, dir * 0.15),
    overlay0: mix(bg, fg, 0.32),
    overlay1: mix(bg, fg, 0.48),
    overlay2: mix(bg, fg, 0.66),
    subtext0: s.sidebarMuted,
    subtext1: mix(bg, fg, 0.82),
    accent,
    onAccent: inkOn(accent, [bg, fg]),
    // Ink that must stay legible over video/scrims. Dark themes follow the
    // theme foreground; light themes fall back to the page background (a light
    // ink) exactly like Catppuccin Latte's @white = @base.
    videoInk: isDark ? fg : bg,
    // Dark scrim base in both polarities (@black in the reference).
    darkInk: isDark ? bg : fg,
    red,
    green,
    yellow,
    peach,
    blue,
    teal,
    sky,
    sapphire,
    lavender,
    mauve,
    pink,
    flamingo,
    maroon,
  };
}

function ytRoleOfProperty(prop) {
  if (prop === "background" || prop.startsWith("background-")) return "background";
  if (
    prop === "color" ||
    prop === "fill" ||
    prop === "stroke" ||
    prop === "-webkit-text-fill-color" ||
    prop === "-webkit-text-stroke" ||
    prop === "caret-color"
  )
    return "text";
  if (
    prop.startsWith("border") ||
    prop.startsWith("outline") ||
    prop === "scrollbar-color" ||
    prop === "text-decoration-color"
  )
    return "border";
  if (prop === "box-shadow" || prop === "text-shadow") return "shadow";
  return "other";
}

function ytScanTokenInfo() {
  const info = new Map();
  const ensure = (name) => {
    let item = info.get(name);
    if (!item) {
      item = {
        usage: { background: 0, text: 0, border: 0, shadow: 0, other: 0 },
        aliases: new Set(),
      };
      info.set(name, item);
    }
    return item;
  };

  const visitRules = (rules) => {
    for (const rule of rules) {
      if (rule.style && rule.style.cssText) {
        const decls = rule.style.cssText.split(";");
        for (const decl of decls) {
          const colon = decl.indexOf(":");
          if (colon < 0) continue;
          const prop = decl.slice(0, colon).trim();
          const val = decl.slice(colon + 1).trim();
          if (!prop || !val) continue;
          const refs = val.match(/--t[0-9a-f]+/g);
          if (prop.startsWith("--t")) ensure(prop);
          if (!refs) continue;
          const role = ytRoleOfProperty(prop);
          for (const ref of new Set(refs)) {
            const item = ensure(ref);
            if (prop.startsWith("--")) item.aliases.add(prop);
            else item.usage[role] = (item.usage[role] || 0) + 1;
          }
        }
      }
      if (rule.cssRules) visitRules(rule.cssRules);
    }
  };

  for (const sheet of document.styleSheets) {
    if (sheet.ownerNode && sheet.ownerNode.id && sheet.ownerNode.id.startsWith("noctalia-"))
      continue;
    try {
      visitRules(sheet.cssRules);
    } catch (_) {
      // cross-origin or otherwise unreadable stylesheet
    }
  }
  ytTokenInfo = info;
  ytSheetCount = document.styleSheets.length;
}

function ytEnsureTokenInfo() {
  if (!ytTokenInfo || document.styleSheets.length !== ytSheetCount) ytScanTokenInfo();
}

function ytRoleOf(info) {
  const usage = info.usage || {};
  let best = null;
  let bestCount = 0;
  for (const [role, count] of Object.entries(usage)) {
    if (count > bestCount) {
      best = role;
      bestCount = count;
    }
  }
  const aliases = [...info.aliases].join(" ").toLowerCase();
  if (bestCount >= 3) {
    const bg = usage.background || 0;
    const text = usage.text || 0;
    if (bg && text && Math.min(bg, text) > Math.max(bg, text) * 0.5) return "mixed";
    return best;
  }
  if (/shadow/.test(aliases)) return "shadow";
  if (/outline|border|divider/.test(aliases)) return "border";
  if (/text|icon|foreground|color|link|fill|stroke/.test(aliases)) return "text";
  if (/background|container|surface|menu|dialog|card|panel/.test(aliases)) return "background";
  return best;
}

function ytPaletteColor(hue, theme, s, status, aliases) {
  if (/call-to-action|paper-checkbox|paper-radio|paper-toggle|paper-spinner|paper-slider|link/.test(aliases))
    return s.accent;
  if (/themed-green|success/.test(aliases)) return status.success;
  if (/error|invalid|danger|red-indicator|brand-red/.test(aliases)) return status.danger;
  if (/warning/.test(aliases)) return status.attention;

  const pal = theme.colors || {};
  let best = null;
  let bestDist = Infinity;
  for (const [slot, value] of Object.entries(pal)) {
    if (STRUCTURAL_SLOTS.has(slot) || !value) continue;
    if (chromaOf(value) < 15) continue;
    const slotHue = hueOf(value);
    if (slotHue == null) continue;
    const dist = hueDistance(slotHue, hue);
    if (dist < bestDist) {
      best = value;
      bestDist = dist;
    }
  }
  if (best && bestDist <= 55) return best;
  if (hue < 20 || hue >= 340) return status.danger;
  if (hue < 55) return status.attention;
  if (hue < 160) return status.success;
  if (hue < 200) return pal.cyan || s.accent;
  if (hue < 260) return pal.blue || s.accent;
  if (hue < 315) return status.done;
  return status.danger;
}

function ytAlphaBase(mean, s) {
  // Translucent tokens keep the surface polarity they had in the site's own
  // light/dark theme, translated onto the target palette:
  //   - original page-background polarity (dark in dark mode, light in light
  //     mode) → target page background;
  //   - the opposite polarity (washes, scrims in the other direction) → target
  //     foreground ink.
  const origIsLight = mean >= 0.5;
  return origIsLight === !s.isDark ? s.bg : s.fg;
}

function ytSurfaceTarget(mean, alpha, s) {
  if (alpha < 0.999)
    return withAlpha(ytAlphaBase(mean, s), Math.min(0.9, Math.max(0.02, alpha)));
  const bgPole = s.isDark ? 0.06 : 1;
  const step = Math.min(0.16, Math.abs(mean - bgPole) * 0.34);
  return shade(s.bg, s.dir * step);
}

function ytTextTarget(orig, parsed, s) {
  const alpha = parsed.a == null ? 1 : parsed.a;
  if (alpha < 0.999) return withAlpha(s.fg, Math.min(0.85, Math.max(0.35, alpha)));
  const pageOrig = s.isDark ? "rgb(15, 15, 15)" : "rgb(255, 255, 255)";
  // Text that had low contrast against the page was probably sitting on a
  // brand/status fill (e.g. white label on a red button). Pick a legible ink
  // for the themed accent rather than blindly turning it into body text.
  if (contrastRatio(orig, pageOrig) < 2.5) return inkOn(s.accent, [s.bg, s.fg]);
  const mean = (parsed.r + parsed.g + parsed.b) / 765;
  const textPole = s.isDark ? 0.95 : 0.05;
  const dist = Math.abs(mean - textPole);
  if (dist < 0.3) return s.fg;
  if (dist < 0.68) return s.sidebarMuted;
  return withAlpha(s.fg, 0.55);
}

function ytReadable(color, s, alpha) {
  if (alpha < 0.999) return withAlpha(color, Math.min(0.9, Math.max(0.4, alpha)));
  if (contrastRatio(color, s.bg) >= 3.5) return color;
  for (const candidate of [mix(color, s.fg, 0.35), s.fg]) {
    if (contrastRatio(candidate, s.bg) >= 4.5) return candidate;
  }
  return s.fg;
}

function ytMapToken(name, info, theme, s, status) {
  const raw = getComputedStyle(document.documentElement).getPropertyValue(name).trim();
  if (!raw || raw === "initial" || raw.startsWith("var(")) return null;
  const parsed = cssColorToRgb(raw);
  if (!parsed) return null;

  const alpha = parsed.a == null ? 1 : parsed.a;
  const orig = `rgb(${parsed.r}, ${parsed.g}, ${parsed.b})`;
  const aliases = [...info.aliases].join(" ").toLowerCase();
  // Keep video-player/static-overlay tokens alone: they are supposed to stay
  // black/white over video content regardless of the surrounding page theme.
  if (/static-|keyboard|overlay-text|overlay-background|overlay-icon|overlay-button/.test(aliases))
    return null;

  const role = ytRoleOf(info);
  const hue = hueOf(orig);
  const chroma = chromaOf(orig);

  if (hue == null || chroma < 10) {
    const mean = (parsed.r + parsed.g + parsed.b) / 765;
    if (role === "shadow") return withAlpha("#000000", alpha);
    if (role === "border")
      return withAlpha(s.fg, Math.max(0.12, Math.min(0.5, alpha < 1 ? alpha : 0.16)));
    if (role === "text") return ytTextTarget(orig, parsed, s);
    if (role === "background") return ytSurfaceTarget(mean, alpha, s);
    if (role === "mixed") {
      if (alpha < 0.999)
        return withAlpha(ytAlphaBase(mean, s), Math.min(0.6, Math.max(0.04, alpha)));
      const bgPole = s.isDark ? 0.06 : 1;
      return Math.abs(mean - bgPole) < 0.3 ? ytSurfaceTarget(mean, alpha, s) : s.sidebarMuted;
    }
    if (alpha < 0.999)
      return withAlpha(ytAlphaBase(mean, s), Math.min(0.6, Math.max(0.04, alpha)));
    return s.sidebarMuted;
  }

  const color = ytPaletteColor(hue, theme, s, status, aliases);
  if (role === "background") {
    if (alpha < 0.999) return withAlpha(color, Math.min(0.9, Math.max(0.05, alpha)));
    if (/suggested-action/.test(aliases)) return mix(s.bg, color, s.isDark ? 0.24 : 0.18);
    return chroma > 45 ? color : mix(s.bg, color, s.isDark ? 0.24 : 0.18);
  }
  if (role === "border")
    return withAlpha(color, Math.max(0.35, Math.min(0.9, alpha < 1 ? alpha : 0.55)));
  if (role === "shadow") return withAlpha(color, alpha < 1 ? alpha : 0.25);
  return ytReadable(color, s, alpha);
}

function ytSetMode(isDark) {
  const root = document.documentElement;
  ytDesiredDark = !!isDark;
  const wantDark = !!isDark;
  if (wantDark) {
    if (!root.hasAttribute("dark")) root.setAttribute("dark", "");
    if (root.hasAttribute("light")) root.removeAttribute("light");
  } else {
    if (root.hasAttribute("dark")) root.removeAttribute("dark");
    if (!root.hasAttribute("light")) root.setAttribute("light", "");
  }
  if (!ytModeObserver && root) {
    ytModeObserver = new MutationObserver(() => {
      if (ytDesiredDark == null) return;
      if (document.documentElement.hasAttribute("dark") !== ytDesiredDark)
        ytSetMode(ytDesiredDark);
    });
    ytModeObserver.observe(root, {
      attributes: true,
      attributeFilter: ["dark", "light"],
    });
  }
}

// Component rules for surfaces YouTube paints directly (selector-based colors,
// not tokens). Roles follow the Catppuccin YouTube userstyle, translated to
// the active Noctalia palette.
function ytComponentCss(theme, s, p) {
  const backSvg = ytSvgUrl(
    `<svg xmlns="http://www.w3.org/2000/svg" width="100%" height="100%" viewBox="0 0 32 32"><path d="m19.41 20.09-4.58-4.59 4.58-4.59L18 9.5l-6 6 6 6z" fill="${ytHex(p.text)}"/></svg>`
  );
  const autonavSvg = ytSvgUrl(
    `<svg xmlns="http://www.w3.org/2000/svg" width="36" height="36" viewBox="0 0 36 36" fill="none"><path d="M12.75 4.5h-3c-.6 0-1.17.23-1.6.65-.42.43-.65 1-.65 1.6v22.5c0 .59.23 1.16.65 1.59.43.42 1 .66 1.6.66h3c.59 0 1.16-.24 1.59-.66.42-.43.66-1 .66-1.59V6.75c0-.6-.24-1.17-.66-1.6-.43-.42-1-.65-1.59-.65m13.5 0h-3c-.6 0-1.17.23-1.6.65-.42.43-.65 1-.65 1.6v22.5c0 .59.23 1.16.65 1.59.43.42 1 .66 1.6.66h3c.59 0 1.16-.24 1.59-.66.42-.43.66-1 .66-1.59V6.75c0-.6-.24-1.17-.66-1.6-.43-.42-1-.65-1.59-.65" fill="${ytHex(p.videoInk)}"/></svg>`
  );
  const autonavOnSvg = ytSvgUrl(
    `<svg xmlns="http://www.w3.org/2000/svg" width="36" height="36" viewBox="0 0 36 36" fill="none"><path d="m17 8.6-6.11-3.61c-1.5-.88-3.39.2-3.39 1.94v22.13c0 1.74 1.89 2.82 3.39 1.94L17 27.4zm0 0v18.8L33 18z" fill="${ytHex(p.darkInk)}"/></svg>`
  );
  const overlayInk = p.isDark ? p.text : p.base;
  const overlayInkAlpha = (a) => withAlpha(overlayInk, a);

  return `
/* Search box */
yt-searchbox .ytSearchboxComponentInputBox, yt-searchbox .ytSearchboxComponentInputBoxDark, .ytSearchboxComponentInputBox, .ytSearchboxComponentInputBoxDark { background-color: ${p.surface0} !important; color: ${p.text} !important; border-color: ${p.surface0} !important; box-shadow: none !important; }
yt-searchbox .ytSearchboxComponentInputBoxHasFocus, yt-searchbox .ytSearchboxComponentInputBoxHasFocusDark, .ytSearchboxComponentInputBoxHasFocus, .ytSearchboxComponentInputBoxHasFocusDark { border-color: ${p.accent} !important; }
yt-searchbox input, yt-searchbox .ytSearchboxComponentInput, .ytSearchboxComponentInput { color: ${p.text} !important; caret-color: ${p.accent} !important; }
yt-searchbox input::placeholder, .ytSearchboxComponentInput::placeholder { color: ${withAlpha(p.text, 0.6)} !important; }
yt-searchbox .ytSearchboxComponentSearchButton, yt-searchbox .ytSearchboxComponentSearchButtonDark, .ytSearchboxComponentSearchButton, .ytSearchboxComponentSearchButtonDark { background-color: ${p.surface0} !important; border-color: ${p.surface0} !important; color: ${p.text} !important; }
yt-searchbox .ytSearchboxComponentSearchButton:hover, yt-searchbox .ytSearchboxComponentSearchButtonDark:hover, .ytSearchboxComponentSearchButton:hover, .ytSearchboxComponentSearchButtonDark:hover { background-color: ${p.surface1} !important; border-color: ${p.surface1} !important; }
yt-searchbox .ytSearchboxComponentSuggestionsContainer, yt-searchbox .ytSearchboxComponentSuggestionsContainerDark, .ytSearchboxComponentSuggestionsContainer, .ytSearchboxComponentSuggestionsContainerDark { background-color: ${p.surface0} !important; border-color: ${p.surface0} !important; color: ${p.text} !important; }
.ytSearchboxComponentClearButtonIcon, .ytSearchboxComponentClearButtonIconDark { color: ${p.text} !important; }
.ytSuggestionComponentPersonalizedSuggestion { color: ${p.text} !important; }
.ytSuggestionComponentHighlighted { background: ${p.surface1} !important; }
.ytSuggestionComponentLargerRemovedText { color: ${p.overlay1} !important; }
.ytSuggestionComponentSuggestion, .ytSuggestionComponentSuggestionDark { color: ${p.text} !important; }

/* Base / skeleton / ambient */
html:root[dark], html:root[light], html:root, body, ytd-app, ytd-app[is-shorts-page] { background-color: ${p.base} !important; color: ${p.text} !important; }
html:root { color-scheme: ${p.isDark ? "dark" : "light"} !important; scrollbar-color: ${p.surface2} ${p.base}; }
#cinematics, #cinematic-container { display: none !important; }
#guide-skeleton, #home-container-skeleton, #home-chips { background-color: ${p.base} !important; }
#guide-skeleton .guide-ghost-icon, #guide-skeleton .guide-ghost-text, .masthead-skeleton-icon, #home-page-skeleton .skeleton-bg-color, .watch-skeleton .skeleton-bg-color { background-color: ${p.surface1} !important; }
ytd-topbar-logo-renderer svg, svg.ytd-consent-bump-v2-lightbox { color: ${p.text}; }

/* Masthead / chrome */
#container.ytd-masthead { --iron-icon-fill-color: ${p.text} !important; }
#background.ytd-masthead, #frosted-glass { --yt-frosted-glass-desktop: ${p.base} !important; --yt-spec-frosted-glass-desktop: ${p.base} !important; }
ytd-feed-filter-chip-bar-renderer[expand-instead-of-scroll] #chips-wrapper.ytd-feed-filter-chip-bar-renderer { --iron-icon-fill-color: ${p.text} !important; background-color: ${p.base} !important; }
#progress.yt-page-navigation-progress { background: ${p.accent} !important; }

/* Icons */
[fill="red"], [fill="#F00"], [fill="#FF0000"], [fill="#f03"], [fill="#FF0033"] { fill: ${p.accent} !important; }
[fill="white"] { fill: ${p.isDark ? p.text : p.base} !important; }
yt-icon.ytd-logo [fill="white"] { fill: ${p.crust} !important; }
.yt-spec-icon-shape [fill="#FAFAFA"], .yt-spec-icon-shape [fill="#000"], .yt-spec-icon-shape [fill="#fff"], .yt-spec-icon-shape [fill="#FFF"], .yt-spec-icon-shape [fill="#FFFFFF"] { fill: ${p.crust} !important; }
.ytSpecIconBadgeShapeStyleOverlay .ytSpecIconBadgeShapeIcon, .ytSpecIconBadgeShapeBadge { color: ${p.text} !important; }
.ytSpecIconBadgeShapeTypeNotification .ytSpecIconBadgeShapeBadge { background-color: ${p.accent} !important; color: ${p.onAccent} !important; }

/* Buttons */
.yt-spec-button-shape-next--mono.yt-spec-button-shape-next--tonal { color: ${p.text} !important; background-color: ${p.surface0} !important; }
.yt-spec-button-shape-next--mono.yt-spec-button-shape-next--tonal [fill="rgb(3,3,3)"], .yt-spec-button-shape-next--mono.yt-spec-button-shape-next--tonal [fill="rgb(0,0,0)"], .yt-spec-button-shape-next--mono.yt-spec-button-shape-next--tonal [fill="rgb(255,255,255)"] { fill: ${p.text} !important; }
.yt-spec-button-shape-next--mono.yt-spec-button-shape-next--tonal [stroke="rgb(0,0,0)"], .yt-spec-button-shape-next--mono.yt-spec-button-shape-next--tonal [stroke="rgb(255,255,255)"] { stroke: ${p.text} !important; }
.yt-spec-button-shape-next--mono.yt-spec-button-shape-next--tonal [animated-icon-type="LIKE"] g path[fill] { fill: ${p.accent} !important; }
.yt-spec-button-shape-next--mono.yt-spec-button-shape-next--tonal [animated-icon-type="LIKE"] g path[fill] + [stroke] { stroke: ${p.accent} !important; }
.yt-spec-button-shape-next--mono.yt-spec-button-shape-next--tonal:hover { background-color: ${p.surface1} !important; }
.yt-spec-button-shape-next--mono.yt-spec-button-shape-next--outline { color: ${p.text} !important; border-color: ${p.surface2} !important; }
.yt-spec-button-shape-next--mono.yt-spec-button-shape-next--outline:hover { background-color: ${p.surface2} !important; }
.yt-spec-button-shape-next--mono.yt-spec-button-shape-next--text { color: ${p.text} !important; }
.yt-spec-button-shape-next--mono.yt-spec-button-shape-next--text path[d="M3,11h3v10H3V11z M18.77,11h-4.23l1.52-4.94C16.38,5.03,15.54,4,14.38,4c-0.58,0-1.14,0.24-1.52,0.65L7,11v10h10.43 c1.06,0,1.98-0.67,2.19-1.61l1.34-6C21.23,12.15,20.18,11,18.77,11z"] { fill: ${p.accent} !important; }
.yt-spec-button-shape-next--mono.yt-spec-button-shape-next--text:hover { background-color: ${p.surface1} !important; }
.yt-spec-button-shape-next--mono.yt-spec-button-shape-next--filled { color: ${p.onAccent} !important; background-color: ${p.accent} !important; }
.yt-spec-button-shape-next--mono.yt-spec-button-shape-next--filled:hover { background-color: ${shade(p.accent, p.dir * 0.06)} !important; }
.yt-spec-button-shape-next--disabled { color: ${p.overlay1} !important; }
.yt-spec-button-shape-next--overlay.yt-spec-button-shape-next--tonal { color: ${p.text} !important; background-color: ${p.surface0} !important; }
.yt-spec-button-shape-next--overlay.yt-spec-button-shape-next--tonal:hover { background-color: ${p.surface1} !important; }
.yt-spec-button-shape-next--overlay.yt-spec-button-shape-next--text { color: ${p.text} !important; }
.yt-spec-button-shape-next--overlay.yt-spec-button-shape-next--text:hover { background-color: ${p.surface0} !important; }
.yt-spec-button-shape-next--overlay.yt-spec-button-shape-next--filled { color: ${p.onAccent} !important; background-color: ${p.accent} !important; }
.yt-spec-button-shape-next--overlay.yt-spec-button-shape-next--outline { color: ${p.text} !important; border-color: ${p.surface1} !important; }
.yt-spec-button-shape-next--overlay.yt-spec-button-shape-next--outline:hover { background: ${p.surface0} !important; }
.yt-spec-button-shape-next--call-to-action.yt-spec-button-shape-next--outline { color: ${p.accent} !important; border-color: ${p.surface2} !important; }
.yt-spec-button-shape-next--call-to-action.yt-spec-button-shape-next--outline:hover { background-color: ${withAlpha(p.accent, 0.3)} !important; color: ${p.accent} !important; }
.yt-spec-button-shape-next--call-to-action.yt-spec-button-shape-next--text { color: ${p.accent} !important; }
.yt-spec-button-shape-next--call-to-action.yt-spec-button-shape-next--text:hover { background-color: ${withAlpha(p.accent, 0.3)} !important; }
.yt-spec-button-shape-next--call-to-action.yt-spec-button-shape-next--filled { color: ${p.onAccent} !important; background-color: ${p.accent} !important; }
.yt-spec-button-shape-next--call-to-action.yt-spec-button-shape-next--filled:hover { background-color: ${shade(p.accent, p.dir * 0.06)} !important; }
.yt-spec-button-shape-next--disabled.yt-spec-button-shape-next--filled { color: ${p.subtext0} !important; background-color: ${withAlpha(p.surface1, 0.7)} !important; }

/* Video description */
ytd-watch-metadata { --yt-saturated-raised-background: ${p.surface1} !important; --yt-saturated-text-primary: ${p.text} !important; --yt-saturated-text-secondary: ${p.subtext1} !important; }
ytd-text-inline-expander .ytAttributedStringLinkInheritColor:not(.ytAttributedStringLink) { color: ${p.text} !important; }
.ytAttributedStringHighlightTextDecorator { background-color: ${p.surface2} !important; }
.ytAttributedStringLinkCallToActionColor { color: ${p.accent} !important; }
.ytwCourseProgressViewModelHostProgressTitle, .ytwCourseProgressViewModelHostProgressSubtitle { color: ${p.text} !important; }
.ytwCourseProgressViewModelHostProgressBar { background-color: ${withAlpha(p.text, 0.2)} !important; }
.ytwCourseProgressViewModelHostProgressBar .ytwCourseProgressViewModelHostProgressBarFill { background-color: ${p.text} !important; }
.ytwHowThisWasMadeSectionViewModelSectionTitle, .ytwHowThisWasMadeSectionViewModelBodyHeader { color: ${p.text} !important; }
.ytwHowThisWasMadeSectionViewModelBodyText { color: ${p.subtext0} !important; }
.ytVideoDescriptionYouchatSectionViewModelSectionTitle { color: ${p.text} !important; }
.ytVideoDescriptionYouchatSectionViewModelSubHeaderText { color: ${p.subtext0} !important; }
.ytwYouChatItemViewModelHost { color: ${p.text} !important; }
.ytwYouChatChipsDataChip { color: ${p.text} !important; border-color: ${p.surface2} !important; }
.ytwYouChatChipsDataChip:hover { background-color: ${p.surface1} !important; }
.chatInputViewModelChatDisclaimer { color: ${p.subtext0} !important; }
.ytwTimelineChapterViewModelTitle, .ytShelfHeaderLayoutTitle { color: ${p.text} !important; }
.ytwTranscriptSegmentViewModelHost { color: ${p.subtext0} !important; }
.ytwTranscriptSegmentViewModelTimestamp { background-color: ${p.surface2} !important; color: ${p.subtext1} !important; }
.ytwTranscriptSegmentViewModelTimestampActive { background-color: ${p.overlay0} !important; color: ${p.text} !important; }
.videoAttributesSectionViewModelTitle, .ytVideoAttributeViewModelTitle { color: ${p.text} !important; }
.ytVideoAttributeViewModelSubtitle, .ytVideoAttributeViewModelSecondarySubtitle { color: ${p.subtext1} !important; }

/* Playlists / chapters */
ytd-macro-markers-list-item-renderer { --ytd-macro-markers-list-item-background-color: ${p.surface0}; --ytd-macro-markers-list-item-title-color: ${p.text}; --ytd-macro-markers-list-item-secondary-color: ${p.subtext1}; --ytd-macro-markers-list-item-timestamp-background-color: ${p.surface1}; }
ytd-playlist-panel-video-renderer { --yt-lightsource-section2-color: ${p.surface1}; --yt-lightsource-section4-color: ${p.surface2}; --yt-lightsource-primary-title-color: ${p.text}; --yt-lightsource-secondary-title-color: ${p.text}; --yt-active-playlist-panel-background-color: ${p.surface0}; }
ytd-playlist-panel-renderer[collapsible][collapsed][use-color-palette] .header.ytd-playlist-panel-renderer { --iron-icon-fill-color: ${p.text}; background-color: ${p.base} !important; }
ytd-expandable-metadata-renderer { --yt-lightsource-section1-color: ${p.base}; --yt-lightsource-section2-color: ${p.surface0}; --yt-lightsource-section3-color: ${p.surface1}; --yt-lightsource-section4-color: ${p.surface2}; --yt-lightsource-primary-title-color: ${p.text}; --yt-lightsource-secondary-title-color: ${p.subtext0}; }

/* Thumbnails / badges / watch progress */
.ytp-sb-unsubscribe { background-color: ${p.surface2} !important; color: ${p.onAccent} !important; }
.ytp-sb-subscribe { background-color: ${p.accent} !important; color: ${p.onAccent} !important; }
.ytThumbnailOverlayProgressBarHostWatchedProgressBar { background-color: ${p.surface2} !important; }
.ytThumbnailOverlayProgressBarHostWatchedProgressBarSegment { background: ${p.accent} !important; }
ytd-thumbnail-overlay-resume-playback-renderer { background-color: ${p.surface2} !important; }
ytd-thumbnail-overlay-resume-playback-renderer #progress { background: ${p.accent} !important; }
ytd-rich-item-renderer.ytd-rich-item-renderer-highlight { background-color: ${withAlpha(p.accent, 0.1)} !important; box-shadow: 0 0 0 10px ${withAlpha(p.accent, 0.1)} !important; }
.ytBadgeShapeThumbnailDefaultRedesign, .yt-spec-button-shape-next--overlay-dark.yt-spec-button-shape-next--tonal[style="background-color: rgba(0, 0, 0, 0.3);"], .ytdVolumeControlsBackgroundScrim, .ytInlinePlayerControlsTopRightControlsCircleButton { background: ${withAlpha(p.darkInk, 0.6)} !important; color: ${p.videoInk} !important; }
.yt-spec-button-shape-next--overlay-dark.yt-spec-button-shape-next--filled { background: ${p.accent} !important; color: ${p.onAccent} !important; }
.ytSpecTouchFeedbackShapeHoverEffect { background-color: ${p.surface0} !important; }
.ytLockupMetadataViewModelTitle { color: ${p.text} !important; }
.ytLockupMetadataViewModelMetadata { color: ${p.subtext0} !important; }
.ytBadgeShapeThumbnailSpecial, .ytBadgeShapeDefault { color: ${p.onAccent} !important; background: ${p.accent} !important; }
.ytBadgeShapeCommerce { color: ${p.green} !important; }
.ytBadgeShapeThumbnailLive { background: ${p.accent} !important; color: ${p.onAccent} !important; }
.shortsLockupViewModelHostOutsideMetadataEndpoint { color: ${p.text} !important; }
.shortsLockupViewModelHostOutsideMetadataSubhead { color: ${p.subtext0} !important; }

/* Panels, popups, tooltips, player menus */
.ytp-tooltip-bottom-text { background: ${withAlpha(p.surface0, 0.9)} !important; color: ${p.text} !important; text-shadow: none !important; }
.ytp-popup { background: ${withAlpha(p.surface0, 0.9)} !important; text-shadow: none !important; }
.ytp-panel-menu, .ytp-panel-header, .ytp-panel-footer, .ytp-menuitem-label, .ytp-premium-label, .ytp-menuitem-content, .ytp-menuitem-label-count, .ytp-menu-label-secondary, .ytd-menu-title-renderer { color: ${p.text} !important; }
.ytp-panel-footer-content-link { color: ${p.accent} !important; }
.ytp-panel-back-button { background-image: ${backSvg} !important; }
.ytp-menuitem[aria-checked="false"] .ytp-menuitem-toggle-checkbox::after { background-color: ${p.overlay1} !important; }
.ytp-menuitem[aria-checked="true"] .ytp-menuitem-toggle-checkbox { background-color: ${p.surface2} !important; }
.ytp-menuitem[aria-checked="true"] .ytp-menuitem-toggle-checkbox::after { background-color: ${p.text} !important; }
.ytp-menuitem:not([aria-disabled="true"]):hover { background-color: ${p.surface1} !important; }

/* Video player */
yt-progress-bar .ytProgressBarLineProgressBarPlayed, yt-progress-bar .ytProgressBarPlayheadProgressBarPlayheadDot { background: ${p.accent} !important; }
yt-progress-bar .ytProgressBarLineProgressBarHovered, yt-progress-bar .ytProgressBarLineProgressBarBackground { background: ${p.text} !important; }
.html5-video-player { color: ${p.videoInk} !important; background-color: ${p.crust} !important; }
.html5-video-player .ytp-swatch-background-color, .html5-video-player .ytp-play-progress { background: ${p.accent} !important; }
.html5-video-player .ytp-svg-fill, .html5-video-player [fill="#fff"] { fill: ${p.videoInk} !important; }
.html5-video-player .ytp-volume-slider-handle, .html5-video-player .ytp-volume-slider-handle::before { background-color: ${p.videoInk} !important; }
.html5-video-player .ytp-volume-slider-handle::after { background-color: ${withAlpha(p.videoInk, 0.2)} !important; }
.html5-video-player .ytp-time-current, .html5-video-player .ytp-time-separator, .html5-video-player .ytp-time-duration { color: ${p.videoInk} !important; }
.html5-video-player .ytp-live-badge[disabled]::before { background: ${p.accent} !important; }
.html5-video-player .ytp-live-badge::before { background: ${p.overlay0} !important; }
.html5-video-player .ytp-button[aria-pressed]::after, .html5-video-player .ytp-subtitles-button[aria-pressed]::after { background-color: ${p.accent} !important; }
.html5-video-player .ytp-sfn { background: ${withAlpha(p.base, 0.8)} !important; color: ${p.text} !important; }
.html5-video-player .ytp-autonav-toggle-button { background-color: ${p.surface2} !important; }
.html5-video-player .ytp-autonav-toggle-button::after { background-image: ${autonavSvg} !important; background-color: ${p.overlay1} !important; }
.html5-video-player .ytp-autonav-toggle-button[aria-checked="true"]::after { background-image: ${autonavOnSvg} !important; background-color: ${p.videoInk} !important; }
.ytp-progress-list { background: ${withAlpha(p.surface0, 0.8)} !important; }
.ytp-load-progress { background: ${p.overlay0} !important; }
.ytp-cards-button .ytp-cards-button-icon use { fill: ${p.darkInk} !important; }
.ytp-cards-button .ytp-cards-button-icon path { fill: ${p.videoInk} !important; }
.ytp-cards-teaser .ytp-cards-teaser-box { background-color: ${p.surface2} !important; border-bottom-color: ${p.surface2} !important; }
.ytp-cards-teaser .ytp-cards-teaser-text { color: ${p.text} !important; }
.ytp-settings-button.ytp-hd-quality-badge::after, .ytp-settings-button.ytp-hdr-quality-badge::after, .ytp-settings-button.ytp-4k-quality-badge::after, .ytp-settings-button.ytp-5k-quality-badge::after, .ytp-settings-button.ytp-8k-quality-badge::after, .ytp-settings-button.ytp-3d-badge-grey::after, .ytp-settings-button.ytp-3d-badge::after { background-color: ${p.accent} !important; }

/* Shorts */
#shorts-container { --yt-spec-static-overlay-text-primary: ${p.videoInk} !important; }
#shorts-container .YtwFactoidRendererLabel { color: ${p.subtext0} !important; }
#shorts-container .YtwFactoidRendererValue { color: ${p.text} !important; }
#shorts-container ytd-reel-video-renderer:not([is-watch-while-mode]) .ytSpecButtonShapeWithLabelLabel { color: ${p.subtext1} !important; }
#shorts-container ytd-reel-video-renderer[is-watch-while-mode] .ytSpecButtonShapeWithLabelLabel { color: ${p.videoInk} !important; }
#shorts-container .ytdVolumeControlsMuteIcon { color: ${p.videoInk} !important; }
#shorts-container .YtdShortsSuggestedActionStaticHostContainer { background-color: ${withAlpha(p.darkInk, 0.6)} !important; }
#shorts-container .YtdShortsSuggestedActionStaticHostContainer .YtdShortsSuggestedActionStaticHostLeadingIcon, #shorts-container .YtdShortsSuggestedActionStaticHostContainer .YtdShortsSuggestedActionStaticHostPrimaryText { color: ${p.text} !important; }

/* Super thanks / paper progress */
#progressContainer.tp-yt-paper-progress { background-color: ${p.mantle} !important; }
#comment-chip-container.yt-pdg-comment-chip-renderer, .slider-knob-inner.tp-yt-paper-slider { background: ${p.accent} !important; }
#primaryProgress.tp-yt-paper-progress { background: linear-gradient(139deg, ${p.peach}, ${p.maroon}, ${p.red}, ${p.pink}) !important; }
#container.ytd-pdg-comment-preview-renderer { background-color: ${p.mantle} !important; }
#comment-chip-price.yt-pdg-comment-chip-renderer, yt-icon.yt-pdg-comment-chip-renderer { color: ${p.crust} !important; }

/* Avatars */
.ytSpecAvatarShapeLiveRing::after { background: ${p.accent} !important; }
.ytSpecAvatarShapeLiveBadge { background-color: ${p.accent} !important; }
.ytSpecAvatarShapeLiveBadgeText { color: ${p.onAccent} !important; }

/* Channel pages */
.ytPageHeaderViewModelHost .ytPageHeaderViewModelTitle { color: ${p.text} !important; }
.ytPageHeaderViewModelHost .ytPageHeaderViewModelContentMetadata { color: ${p.subtext0} !important; }
.ytPageHeaderViewModelHost [style$="color: rgb(255, 255, 255);"] { color: ${p.text} !important; }
.ytTruncatedTextHost { color: ${p.subtext0} !important; }
.ytAttributionViewModelSuffix .ytAttributedStringLinkCallToActionColor, .ytTruncatedTextAbsoluteButton { color: ${p.text} !important; }
.ytTabShapeTab { color: ${p.subtext1} !important; }
.ytTabShapeTabSelected { color: ${p.text} !important; }
.tabGroupShapeSlider { background-color: ${p.text} !important; }
.ytTabShapeHost:hover .ytTabShapeTabBar { background-color: ${p.subtext1} !important; }

/* Menus, dialogs, sheets */
.ytContextualSheetLayoutHost, ytd-menu-popup-renderer { background-color: ${p.mantle} !important; }
.ytListItemViewModelTappable:hover { background-color: ${p.surface0} !important; }
.ytPanelHeaderViewModelTitle, .ytListItemViewModelTitle, .ytListItemViewModelAccessory { color: ${p.text} !important; }
.ytListItemViewModelSubtitle { color: ${p.subtext1} !important; }
.ytSpecDialogLayoutHost { background-color: ${p.mantle} !important; }
.ytSpecDialogLayoutHost .ytDialogHeaderViewModelText { color: ${p.text} !important; }
.ytDropdownViewModelTitle { color: ${p.text} !important; }
.ytDropdownViewModelLabel { color: ${p.subtext0} !important; }
.ytDropdownViewModelSupportError { color: ${p.red} !important; }
.ytDropdownViewModelDropdownContainerErrorBorder { border-color: ${p.red} !important; }
.ytStandardsTextareaShapeTextareaContainerOutline:focus-within { border-color: ${p.text} !important; }

/* Toggles / switches / textareas */
.ytSwitchShapeTrack { background-color: ${p.surface2} !important; }
.ytSwitchShapeKnob { background-color: ${p.mantle} !important; }
.ytSwitchShapeTrackActive { background-color: ${p.accent} !important; }
.ytStandardsTextareaShapeTextarea { color: ${p.text} !important; }
.ytStandardsTextareaShapePlaceholder { color: ${p.subtext0} !important; }
.ytStandardsTextareaShapeTextarea::placeholder { color: transparent !important; }

/* Comments */
.ytSubThreadConnection, .ytSubThreadContinuation { border-left-color: ${p.surface1} !important; }
.ytSubThreadConnection { border-bottom-color: ${p.surface1} !important; }
.ytSubThreadHovered > .ytSubThreadThreadline .ytSubThreadConnection, .ytSubThreadHovered > .ytSubThreadThreadline .ytSubThreadContinuation { border-left-color: ${p.overlay0} !important; }
.ytSubThreadHovered > .ytSubThreadThreadline .ytSubThreadConnection { border-bottom-color: ${p.overlay0} !important; }

/* Profile card */
.ytProfileCardViewModelHost { background-color: ${p.mantle} !important; }
.ytProfileCardViewModelHost .ytProfileIdentityInfoViewModelChannelName, .ytProfileCardViewModelHost .ytProfileIdentityInfoViewModelMetadataHandleWithBoldFont { color: ${p.text} !important; }
.ytProfileCardViewModelHost .ytProfileIdentityInfoViewModelBadge { filter: grayscale(1) brightness(${p.isDark ? 1.15 : 0.7}) !important; }
.ytProfileCardViewModelHost .ytProfileIdentityInfoViewModelMetadataContent { color: ${p.subtext0} !important; }
.ytProfileCardViewModelHost .ytProfileInfoViewModelSectionTitle { color: ${p.text} !important; }
.ytProfileCardViewModelHost .ytProfileInfoViewModelSectionSubtitle { color: ${p.subtext1} !important; }
.ytProfileCardViewModelHost .ytCommentInteractionViewModelVideoTitle { color: ${p.text} !important; }
.ytProfileCardViewModelHost .ytCommentInteractionViewModelCommentContent { color: ${p.subtext1} !important; }

/* Live chat replay carousel */
.ytVideoMetadataCarouselViewModelHost, .YtVideoMetadataCarouselViewModelHost { background-color: ${p.surface0} !important; }
.ytVideoMetadataCarouselViewModelHost .ytCarouselTitleViewModelTitle, .ytVideoMetadataCarouselViewModelHost .YtCarouselTitleViewModelTitle, .ytVideoMetadataCarouselViewModelHost .yt-core-attributed-string, .ytVideoMetadataCarouselViewModelHost .yt-icon-shape, .YtVideoMetadataCarouselViewModelHost .ytCarouselTitleViewModelTitle, .YtVideoMetadataCarouselViewModelHost .yt-core-attributed-string, .YtVideoMetadataCarouselViewModelHost .yt-icon-shape { color: ${p.text} !important; }
.ytVideoMetadataCarouselViewModelHost .ytTextCarouselItemViewModelHost, .YtVideoMetadataCarouselViewModelHost .ytTextCarouselItemViewModelHost { color: ${p.subtext1} !important; }

/* Category / filter chips */
.ytChipShapeInactive { background-color: ${p.surface0} !important; color: ${p.text} !important; }
.ytChipShapeActive { background-color: ${p.accent} !important; color: ${p.onAccent} !important; }

/* Mobile (m.youtube.com) */
ytm-mobile-topbar-renderer, .mobile-topbar-header[data-mode="watch"] { background: ${p.base} !important; }
.mobile-topbar-header[data-mode="watch"] .mobile-topbar-logo, .mobile-topbar-header[data-mode="watch"] .mobile-topbar-title, .mobile-topbar-header[data-mode="watch"] .mobile-topbar-header-content { color: ${p.text} !important; }
.yt-spec-bottom-sheet-layout__bottom-sheet-renderer-container, .yt-spec-bottom-sheet-layout__bottom-sheet-content, .modern-styling { background: ${p.surface0} !important; color: ${p.text} !important; }
.yt-spec-bottom-sheet-layout__bottom-sheet-layout-header-wrapper { border-bottom-color: ${p.surface0} !important; }
.engagement-panel-container { background: ${p.mantle} !important; }
ytm-pivot-bar-renderer { background: ${p.mantle} !important; color: ${p.text} !important; border-top-color: ${p.surface0} !important; }
.chip-bar { background-color: ${p.base} !important; }
[chip-style*="STYLE_"] .chip-container { color: ${p.text} !important; background-color: ${p.surface0} !important; }
[chip-style*="STYLE_"].selected .chip-container { color: ${p.onAccent} !important; background-color: ${p.accent} !important; }
.yt-spec-touch-feedback-shape--touch-response .yt-spec-touch-feedback-shape__fill { background-color: ${p.text} !important; }
.yt-spec-touch-feedback-shape--touch-response .yt-spec-touch-feedback-shape__stroke { border-color: ${p.surface1} !important; }
.yt-spec-touch-feedback-shape--overlay-touch-response-inverse .yt-spec-touch-feedback-shape__fill { background-color: ${p.accent} !important; }
.yt-spec-touch-feedback-shape--overlay-touch-response .yt-spec-touch-feedback-shape__fill { background-color: ${p.text} !important; }

/* Overlay feedback */
.yt-spec-touch-feedback-shape--touch-response .yt-spec-touch-feedback-shape__fill:hover { opacity: 1 !important; }
`;
}

function ytRender() {
  if (!ytCurrent) return;
  const { theme, s } = ytCurrent;
  ytEnsureTokenInfo();

  const style =
    document.getElementById(YT_STYLE_ID) ||
    (() => {
      const el = document.createElement("style");
      el.id = YT_STYLE_ID;
      (document.head || document.documentElement).appendChild(el);
      return el;
    })();

  // Clear our previous overrides while reading the site's active token values;
  // otherwise getComputedStyle() would hand back last theme's mapped colors
  // and each apply would progressively collapse the palette.
  style.textContent = "";
  const status = ytStatus(theme);
  const palette = ytPalette(theme, s, status);
  const decls = [];
  for (const [name, info] of ytTokenInfo) {
    const target = ytMapToken(name, info, theme, s, status);
    if (target) decls.push(`${name}: ${target} !important;`);
  }

  // YouTube's own `html[dark]` rule has higher specificity than plain `html`
  // and sets the page background with !important, hence the :root boost.
  const baseCss = [
    `html:root[dark], html:root[light], html:root, body, ytd-app { background-color: ${s.bg} !important; color: ${s.fg} !important; }`,
    `html:root { color-scheme: ${s.isDark ? "dark" : "light"} !important; }`,
  ];
  style.textContent = [
    ...baseCss,
    ytComponentCss(theme, s, palette),
    decls.length ? `html, html * { ${decls.join(" ")} }` : "",
  ].join("\n");
}

function ytRefresh() {
  if (!ytCurrent) return;
  ytRender();
}

function ytScheduleRefresh(delay) {
  if (ytRefreshTimer) return;
  ytRefreshTimer = setTimeout(() => {
    ytRefreshTimer = null;
    ytRefresh();
  }, delay == null ? 250 : delay);
}

function ytArmScans() {
  if (ytScansArmed) return;
  ytScansArmed = true;
  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", () => ytScheduleRefresh(0), { once: true });
  }
  window.addEventListener("load", () => ytScheduleRefresh(0), { once: true });
  setTimeout(() => ytScheduleRefresh(0), 800);
  setTimeout(() => ytScheduleRefresh(0), 2500);
}

function ytCssVars(theme, s) {
  const status = ytStatus(theme);
  const p = ytPalette(theme, s, status);
  const {
    base,
    text,
    mantle,
    crust,
    surface0,
    surface1,
    surface2,
    overlay0,
    overlay1,
    overlay2,
    subtext0,
    subtext1,
    accent,
    onAccent,
    videoInk,
    darkInk,
    red,
    green,
    yellow,
    peach,
    blue,
    teal,
    sky,
    sapphire,
    lavender,
    mauve,
    pink,
    flamingo,
    maroon,
  } = p;
  const white = videoInk;
  const black = darkInk;

  return {
    // Older/paper and control chrome vars.
    "--efyt-control-bar-background-color": mantle,
    "--dimmer-text": text,
    "--primary-text-color": text,
    "--primary-background-color": base,
    "--secondary-text-color": subtext0,
    "--disabled-text-color": subtext1,
    "--divider-color": overlay0,
    "--error-color": red,
    "--primary-color": accent,
    "--light-primary-color": accent,
    "--dark-primary-color": blue,
    "--accent-color": accent,
    "--light-accent-color": accent,
    "--dark-accent-color": accent,
    "--light-theme-background-color": base,
    "--light-theme-base-color": text,
    "--light-theme-text-color": text,
    "--light-theme-secondary-color": subtext0,
    "--light-theme-disabled-color": subtext1,
    "--light-theme-divider-color": overlay0,
    "--dark-theme-background-color": base,
    "--dark-theme-base-color": text,
    "--dark-theme-text-color": text,
    "--dark-theme-secondary-color": subtext0,
    "--dark-theme-disabled-color": subtext1,
    "--dark-theme-divider-color": overlay0,

    // Newest --yt-sys-color-baseline--* semantic tokens.
    "--yt-sys-color-baseline--base-background": base,
    "--yt-sys-color-baseline--surface-container": surface0,
    "--yt-sys-color-baseline--menu-background": mantle,
    "--yt-sys-color-baseline--raised-background": surface0,
    "--yt-sys-color-baseline--inverted-background": text,
    "--yt-sys-color-baseline--inverted-background-hover": shade(text, -s.dir * 0.1),
    "--yt-sys-color-baseline--additive-background": surface0,
    "--yt-sys-color-baseline--additive-background-inverse": withAlpha(base, 0.1),
    "--yt-sys-color-baseline--wordmark-text": text,
    "--yt-sys-color-baseline--text-primary": text,
    "--yt-sys-color-baseline--text-primary-inverse": base,
    "--yt-sys-color-baseline--text-secondary": subtext0,
    "--yt-sys-color-baseline--text-secondary-inverse": withAlpha(base, 0.8),
    "--yt-sys-color-baseline--text-disabled": subtext1,
    "--yt-sys-color-baseline--text-disabled-inverse": withAlpha(base, 0.5),
    "--yt-sys-color-baseline--call-to-action": accent,
    "--yt-sys-color-baseline--call-to-action-hover": shade(accent, s.dir * 0.08),
    "--yt-sys-color-baseline--call-to-action-inverse": accent,
    "--yt-sys-color-baseline--suggested-action": withAlpha(accent, s.isDark ? 0.2 : 0.12),
    "--yt-sys-color-baseline--suggested-action-inverse": withAlpha(accent, 0.2),
    "--yt-sys-color-baseline--outline": surface0,
    "--yt-sys-color-baseline--outline-opaque": surface1,
    "--yt-sys-color-baseline--outline-inverse-opaque": overlay0,
    "--yt-sys-color-baseline--outline-inverse": withAlpha(base, 0.2),
    "--yt-sys-color-baseline--outline-wash": "transparent",
    "--yt-sys-color-baseline--overlay-background-medium-light": withAlpha(black, 0.6),
    "--yt-sys-color-baseline--overlay-background-heavy": withAlpha(black, 0.8),
    "--yt-sys-color-baseline--overlay-background-solid": crust,
    "--yt-sys-color-baseline--overlay-text-primary": text,
    "--yt-sys-color-baseline--touch-response": surface0,
    "--yt-sys-color-baseline--touch-response-inverse": accent,
    "--yt-sys-color-baseline--error-indicator": red,
    "--yt-sys-color-baseline--error-indicator-inverse": red,
    "--yt-sys-color-baseline--error-background-red": withAlpha(red, 0.2),
    "--yt-sys-color-baseline--red-indicator": accent,
    "--yt-sys-color-baseline--themed-green": green,
    "--yt-sys-color-baseline--themed-green-inverse": green,
    "--yt-sys-color-baseline--brand-red-contrast": red,
    "--yt-sys-color-baseline--button-chip-background-hover": surface1,
    "--yt-sys-color-baseline--mono-tonal-hover": surface1,
    "--yt-sys-color-baseline--frosted-glass-desktop": withAlpha(base, 0.9),
    "--yt-sys-color-baseline--frosted-glass-mobile": withAlpha(base, 0.9),

    // Legacy --yt-spec-* tokens (older YouTube builds and embedded surfaces).
    "--yt-spec-white-1": text,
    "--yt-spec-white-2": subtext0,
    "--yt-spec-white-3": subtext1,
    "--yt-spec-white-4": shade(subtext1, s.dir * 0.02),
    "--yt-spec-black-1": overlay1,
    "--yt-spec-black-2": overlay0,
    "--yt-spec-black-3": surface2,
    "--yt-spec-black-4": surface1,
    "--yt-spec-black-pure": surface0,
    "--yt-spec-grey-1": text,
    "--yt-spec-grey-2": subtext0,
    "--yt-spec-grey-3": subtext1,
    "--yt-spec-grey-4": overlay2,
    "--yt-spec-grey-5": overlay1,
    "--yt-brand-youtube-red": accent,
    "--yt-brand-medium-red": accent,
    "--yt-brand-light-red": accent,
    "--yt-spec-red-30": peach,
    "--yt-spec-red-70": red,
    "--yt-spec-red-indicator": accent,
    "--yt-spec-pale-blue": sky,
    "--yt-spec-light-blue": sky,
    "--yt-spec-dark-blue": sapphire,
    "--yt-spec-navy-blue": teal,
    "--yt-spec-light-green": green,
    "--yt-spec-dark-green": green,
    "--yt-spec-yellow": peach,
    "--yt-spec-black-pure-alpha-5": subtext0,
    "--yt-spec-black-pure-alpha-10": overlay2,
    "--yt-spec-black-pure-alpha-15": withAlpha(crust, 0.85),
    "--yt-spec-black-pure-alpha-30": withAlpha(crust, 0.7),
    "--yt-spec-black-pure-alpha-60": withAlpha(crust, 0.4),
    "--yt-spec-black-pure-alpha-80": withAlpha(crust, 0.2),
    "--yt-spec-black-1-alpha-98": withAlpha(crust, 0.02),
    "--yt-spec-black-1-alpha-95": withAlpha(crust, 0.05),
    "--yt-spec-white-1-alpha-10": withAlpha(text, 0.9),
    "--yt-spec-white-1-alpha-20": withAlpha(text, 0.8),
    "--yt-spec-white-1-alpha-25": withAlpha(text, 0.75),
    "--yt-spec-white-1-alpha-30": withAlpha(text, 0.7),
    "--yt-spec-white-1-alpha-70": withAlpha(text, 0.3),
    "--yt-spec-white-1-alpha-95": withAlpha(text, 0.05),
    "--yt-spec-white-1-alpha-98": withAlpha(text, 0.02),
    "--yt-brand-medium-red-alpha-90": withAlpha(accent, 0.1),
    "--yt-brand-medium-red-alpha-30": withAlpha(accent, 0.7),
    "--yt-brand-light-red-alpha-30": withAlpha(accent, 0.7),
    "--yt-spec-light-blue-alpha-30": withAlpha(sapphire, 0.7),
    "--yt-spec-dark-blue-alpha-30": withAlpha(sapphire, 0.7),

    "--yt-spec-base-background": base,
    "--yt-spec-raised-background": surface0,
    "--yt-spec-menu-background": mantle,
    "--yt-spec-inverted-background": text,
    "--yt-spec-additive-background": surface0,
    "--yt-spec-outline": surface0,
    "--yt-spec-shadow": withAlpha(crust, 0.75),
    "--yt-spec-text-primary": text,
    "--yt-spec-text-secondary": subtext0,
    "--yt-spec-text-disabled": subtext1,
    "--yt-spec-text-primary-inverse": crust,
    "--yt-spec-call-to-action": accent,
    "--yt-spec-call-to-action-inverse": accent,
    "--yt-spec-suggested-action": withAlpha(accent, s.isDark ? 0.2 : 0.12),
    "--yt-spec-suggested-action-inverse": text,
    "--yt-spec-icon-active-other": text,
    "--yt-spec-button-chip-background-hover": surface1,
    "--yt-spec-touch-response": surface0,
    "--yt-spec-touch-response-inverse": accent,
    "--yt-spec-brand-icon-active": accent,
    "--yt-spec-brand-button-background": accent,
    "--yt-spec-brand-link-text": sapphire,
    "--yt-spec-wordmark-text": text,
    "--yt-spec-error-indicator": red,
    "--yt-spec-themed-blue": accent,
    "--yt-spec-themed-green": green,
    "--yt-spec-ad-indicator": teal,
    "--yt-spec-themed-overlay-background": withAlpha(crust, 0.8),
    "--yt-spec-commerce-badge-background": green,
    "--yt-spec-static-brand-red": accent,
    "--yt-spec-static-brand-white": text,
    "--yt-spec-static-brand-black": base,
    "--yt-spec-static-clear-color": crust,
    "--yt-spec-static-clear-black": base,
    "--yt-spec-static-ad-yellow": peach,
    "--yt-spec-static-grey": subtext0,
    "--yt-spec-static-overlay-background-solid": crust,
    "--yt-spec-static-overlay-background-heavy": crust,
    "--yt-spec-static-overlay-background-medium": withAlpha(crust, 0.5),
    "--yt-spec-static-overlay-background-light": withAlpha(crust, 0.9),
    "--yt-spec-static-overlay-text-primary": text,
    "--yt-spec-static-overlay-text-secondary": withAlpha(subtext0, 0.3),
    "--yt-spec-static-overlay-text-disabled": withAlpha(subtext0, 0.7),
    "--yt-spec-static-overlay-call-to-action": accent,
    "--yt-spec-static-overlay-icon-active-other": crust,
    "--yt-spec-static-overlay-icon-inactive": surface1,
    "--yt-spec-static-overlay-icon-disabled": surface2,
    "--yt-spec-static-overlay-button-primary": accent,
    "--yt-spec-static-overlay-touch-response": overlay1,
    "--yt-spec-static-overlay-touch-response-inverse": surface1,
    "--yt-spec-static-overlay-background-brand": accent,
    "--yt-spec-assistive-feed-themed-gradient-1": subtext0,
    "--yt-spec-assistive-feed-themed-gradient-2": lavender,
    "--yt-spec-assistive-feed-themed-gradient-3": red,
    "--yt-spec-brand-background-solid": base,
    "--yt-spec-brand-background-primary": base,
    "--yt-spec-brand-background-secondary": mantle,
    "--yt-spec-general-background-a": base,
    "--yt-spec-general-background-b": base,
    "--yt-spec-general-background-c": crust,
    "--yt-spec-error-background": base,
    "--yt-spec-10-percent-layer": surface1,
    "--yt-spec-snackbar-background": mantle,
    "--yt-spec-snackbar-background-updated": mantle,
    "--yt-spec-badge-chip-background": s.isDark ? surface0 : crust,
    "--yt-spec-verified-badge-background": overlay0,
    "--yt-spec-call-to-action-fadeoutd": withAlpha(sapphire, 0.7),
    "--yt-spec-call-to-action-hover": accent,
    "--yt-spec-brand-button-background-hover": accent,
    "--yt-spec-brand-link-text-fadeoutd": withAlpha(accent, 0.7),
    "--yt-spec-filled-button-focus-outline": surface0,
    "--yt-spec-static-overlay-button-hover": surface1,
    "--yt-spec-mono-filled-hover": surface1,
    "--yt-spec-commerce-filled-hover": accent,
    "--yt-spec-mono-tonal-hover": surface1,
    "--yt-spec-commerce-tonal-hover": surface2,
    "--yt-spec-static-overlay-filled-hover": overlay1,
    "--yt-spec-static-overlay-tonal-hover": surface1,
    "--yt-spec-paper-tab-ink": withAlpha(text, 0.7),
    "--yt-spec-filled-button-text": text,
    "--yt-spec-selected-nav-text": text,
    "--yt-spec-overlay-text-primary": text,
    "--yt-spec-overlay-background-medium-light": withAlpha(black, 0.6),
    "--yt-spec-overlay-background-heavy": withAlpha(black, 0.8),
    "--yt-spec-overlay-background-solid": black,
    "--yt-spec-error-indicator-inverse": red,
    "--yt-spec-brand-red-contrast": red,
    "--iron-icon-fill-color": text,

    // Search box vars (legacy tops / mobile / new searchbox).
    "--ytd-searchbox-background": surface0,
    "--ytd-searchbox-text-color": text,
    "--ytd-searchbox-border-color": surface0,
    "--ytd-searchbox-legacy-border-color": surface0,
    "--ytd-searchbox-legacy-border-shadow-color": crust,
    "--ytd-searchbox-legacy-button-color": mantle,
    "--ytd-searchbox-legacy-button-border-color": surface0,
    "--ytd-searchbox-legacy-button-focus-color": accent,
    "--ytd-searchbox-legacy-button-hover-color": mantle,
    "--ytd-searchbox-legacy-button-hover-border-color": surface0,
    "--ytd-searchbox-legacy-button-icon-color": accent,

    // System icons.
    "--yt-spec-icon-inactive": text,
    "--yt-spec-icon-disabled": overlay1,
    "--yt-spec-brand-icon-inactive": overlay2,

    // Live chat.
    "--yt-live-chat-background-color": base,
    "--yt-live-chat-primary-text-color": text,
    "--yt-live-chat-action-panel-background-color": base,
    "--yt-live-chat-secondary-background-color": surface1,
    "--yt-live-chat-toast-background-color": surface2,
    "--yt-live-chat-mode-change-background-color": base,
    "--yt-live-chat-secondary-text-color": subtext0,
    "--yt-live-chat-tertiary-text-color": withAlpha(text, 0.46),
    "--yt-live-chat-text-input-field-inactive-underline-color": subtext0,
    "--yt-live-chat-text-input-field-placeholder-color": subtext0,
    "--yt-live-chat-enabled-send-button-color": text,
    "--yt-live-chat-disabled-icon-button-color": subtext1,
    "--yt-live-chat-picker-button-hover-color": accent,
    "--yt-live-chat-mention-background-color": accent,
    "--yt-live-chat-mention-text-color": text,
    "--yt-live-chat-deleted-message-color": subtext0,
    "--yt-live-chat-deleted-message-bar-color": subtext1,
    "--yt-live-chat-reconnect-message-color": text,
    "--yt-live-chat-disabled-button-background-color": overlay0,
    "--yt-live-chat-sub-panel-background-color": base,
    "--yt-live-chat-sub-panel-background-color-transparent": mantle,
    "--yt-live-chat-moderator-color": lavender,
    "--yt-live-chat-owner-color": peach,
    "--yt-live-chat-message-highlight-background-color": base,
    "--yt-live-chat-sponsor-color": green,
    "--yt-live-chat-overlay-color": withAlpha(mantle, 0.5),
    "--yt-live-chat-dialog-background-color": base,
    "--yt-emoji-picker-variant-selector-bg-color": base,
    "--yt-live-chat-moderation-mode-hover-background-color": withAlpha(mantle, 0.7),
    "--yt-grey": subtext0,
    "--yt-live-chat-text-input-field-suggestion-background-color": subtext0,
    "--yt-live-chat-text-input-field-suggestion-background-color-hover": subtext1,
    "--yt-emoji-picker-search-background-color": surface0,
    "--yt-emoji-picker-search-color": text,
    "--yt-emoji-picker-search-placeholder-color": accent,
    "--yt-live-chat-slider-active-color": accent,
    "--yt-live-chat-slider-container-color": surface0,
    "--yt-live-chat-slider-markers-color": text,
    "--yt-live-chat-banner-gradient-scrim": `linear-gradient(${mantle}, transparent)`,
    "--yt-live-chat-action-panel-gradient-scrim": `linear-gradient(to top, ${mantle}, transparent)`,
    "--yt-live-chat-automod-button-background-color-hover": withAlpha(crust, 0.5),
    "--yt-live-chat-automod-button-explanation-color": withAlpha(accent, 0.3),
    "--yt-live-chat-shimmer-background-color": withAlpha(crust, 0.6),
    "--yt-live-chat-shimmer-linear-gradient": `linear-gradient(0deg, ${withAlpha(text, 0.9)} 40%, ${withAlpha(base, 0.7)} 50%, ${withAlpha(text, 0.9)} 60%)`,
    "--yt-live-chat-vem-background-color": mantle,
    "--yt-live-chat-product-picker-icon-color": withAlpha(text, 0.5),
    "--yt-live-chat-product-picker-hover-color": overlay0,
    "--yt-live-chat-product-picker-disabled-icon-color": withAlpha(text, 0.7),

    // Paper tooltip.
    "--paper-tooltip-background": surface2,
    "--paper-tooltip-text-color": text,

    // Links.
    "--yt-endpoint-color": text,
    "--yt-endpoint-visited-color": text,
    "--yt-endpoint-hover-color": accent,

    // SponsorBlock.
    "--sb-dark-red-outline": accent,
    "--sb-main-bg-color": base,
    "--sb-main-fg-color": text,
    "--sb-grey-bg-color": base,
    "--sb-grey-fg-color": subtext0,
    "--sb-red-bg-color": accent,
    "--sb-category-sponsor": green,
    "--sb-category-selfpromo": yellow,
    "--sb-category-exclusive_access": teal,
    "--sb-category-interaction": mauve,
    "--sb-category-poi_highlight": pink,
    "--sb-category-intro": sky,
    "--sb-category-outro": blue,
    "--sb-category-preview": sapphire,
    "--sb-category-filler": lavender,
    "--sb-category-music_offtopic": peach,

    // YouTube Studio (studio.youtube.com).
    "--ytcp-text-primary": text,
    "--ytcp-text-primary-inverse": base,
    "--ytcp-static-overlay-text-primary-inverse": base,
    "--ytcp-wordmark-text": text,
    "--ytcp-text-secondary": subtext0,
    "--ytcp-text-disabled": subtext1,
    "--ytcp-overlay-text-primary": overlay2,
    "--ytcp-general-background-a": base,
    "--ytcp-general-background-b": mantle,
    "--ytcp-general-background-c": crust,
    "--ytcp-analytics-reach-background": mantle,
    "--ytcp-menu-background": surface0,
    "--ytcp-container-border-color": surface0,
    "--ytcp-container-hovered-border-color": surface0,
    "--ytcp-line-divider-solid": surface0,
    "--ytcp-container-border-color-inverse": subtext0,
    "--ytcp-line-divider-solid-inverse": subtext0,
    "--ytcp-call-to-action": accent,
    "--ytcp-call-to-action-inverse": mantle,
    "--ytcp-call-to-action-raised-background": accent,
    "--ytcp-call-to-action-raised-disabled": surface2,
    "--ytcp-call-to-action-raised-disabled-background": overlay2,
    "--ytcp-call-to-action-raised-background-inverse": base,
    "--ytcp-call-to-action-raised-disabled-inverse": surface2,
    "--ytcp-call-to-action-raised-disabled-background-inverse": overlay2,
    "--yt-compact-link-icon-color": overlay2,
    "--ytcp-icon-active": accent,
    "--ytcp-icon-inactive": overlay2,
    "--ytcp-icon-disabled": overlay0,
    "--ytcp-icon-active-inverse": overlay1,
    "--ytcp-icon-disabled-inverse": subtext1,
    "--ytcp-error-red": red,
    "--ytcp-badge-red": red,
    "--ytcp-error-red-inverse": red,
    "--ytcp-themed-red-inverse": red,
    "--ytcp-themed-red": accent,
    "--ytcp-themed-blue": accent,
    "--ytcp-badge-blue": withAlpha(accent, 0.3),
    "--ytcp-badge-blue-solid": blue,
    "--ytcp-themed-blue-inverse": blue,
    "--ytcp-themed-green": green,
    "--ytmus-genre-primary-melon": green,
    "--ytcp-themed-green-inverse": green,
    "--ytcp-analytics-pine": green,
    "--ytcp-analytics-pine-inverse": green,
    "--ytcp-analytics-parrot": green,
    "--ytcp-themed-yellow": peach,
    "--ytmus-genre-primary-gold": peach,
    "--ytcp-yellow-inverse": peach,
    "--ytcp-badge-yellow": peach,
    "--ytcp-analytics-yellow": peach,
    "--ytcp-analytics-apricot": peach,
    "--ytcp-suggested-action": teal,
    "--ytcp-analytics-overview": teal,
    "--ytcp-analytics-revenue": teal,
    "--ytcp-analytics-default-secondary": teal,
    "--ytcp-analytics-royal-blue": lavender,
    "--ytcp-analytics-reach": lavender,
    "--ytcp-analytics-audience": lavender,
    "--ytcp-analytics-engagement": pink,
    "--ytcp-analytics-revenue-secondary": pink,
    "--ytcp-analytics-bubblegum": flamingo,
    "--ytmus-genre-primary-ruby": flamingo,
    "--ytmus-genre-primary-salmon": mauve,
    "--ytmus-genre-primary-orange": maroon,
    "--ytmus-genre-primary-sky": sky,
    "--ytmus-genre-primary-sky-inverse": sky,
    "--ytcp-focus-inverse": accent,
    "--ytcp-focus": accent,
    "--ytcp-selected-item": accent,
    "--ytcp-hover-item": overlay2,
    "--ytcp-chip-active-focus": accent,
    "--ytcp-playhead": overlay2,
    "--ytcp-playhead-inverse": overlay2,
  };
}

NoctaliaTheme.register({
  id: "youtube",
  cssVars: ytCssVars,
  apply(theme, s) {
    ytCurrent = { theme, s };
    ytSetMode(s.isDark);
    ytRender();
    ytArmScans();
    ytScheduleRefresh();
  },
});
