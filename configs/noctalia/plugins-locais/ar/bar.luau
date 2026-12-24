--!nonstrict
-- Mesmo comportamento do custom/ac da Waybar, reaproveitando o air_control.py.
local SCRIPT = "~/.config/waybar/air_control.py"
local GLYPH = { cool = "snowflake", heat = "flame", dry = "droplet", fan = "wind", off = "snowflake-off", other = "air-conditioning" }
local COLOR = { cool = "primary", heat = "error", off = "on_surface_variant" }
local busy = false

local function refresh()
  if busy then return end
  busy = true
  local ok = noctalia.runAsync(SCRIPT, function(res)
    busy = false
    local good, data = pcall(noctalia.json.decode, res and res.stdout or "")
    if not good or type(data) ~= "table" then return end
    local class = data.class or "other"
    local text = data.text or ""
    local fan = string.match(text, "size='60%%'[^>]*>([^<]*)</span>")
    text = string.gsub(text, "<span.->.-</span>", "")
    text = string.gsub(text, "%s*%-%s*$", "")
    text = string.gsub(text, "^%s+", "")
    local num = tonumber(text)
    local color = COLOR[class] or "on_surface"
    barWidget.render(ui.row({ gap = 4, align = "center" }, {
      ui.glyph({ name = GLYPH[class] or GLYPH.other, size = 15, color = color }),
      ui.label({ text = num and `{text}°` or text, fontSize = 13, color = color }),
    }))
    barWidget.setTooltip({
      { "Ar", class == "off" and "desligado" or class },
      { class == "off" and "Ambiente" or "Temperatura", `{text}°C` },
      { "Ventilador", fan or "-" },
    })
  end)
  if ok == false then busy = false end
end

local function send(cmd)
  noctalia.runAsync(`{SCRIPT} {cmd}`, function() refresh() end)
end

function update()
  noctalia.setUpdateInterval(3000)
  refresh()
end
function onClick() send("toggle") end
function onRightClick() send("cycle-mode") end
function onMiddleClick() send("cycle-fan") end
function onScroll(axis, steps)
  if axis ~= "vertical" then return end
  send(steps < 0 and "up" or "down")
end
