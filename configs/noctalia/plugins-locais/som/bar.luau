--!nonstrict
-- meio: alterna fone/monitor (switch_sink.sh da Waybar); direito: mudo; roda: volume
local READ = "pactl get-default-sink; pactl get-sink-mute @DEFAULT_SINK@; pactl get-sink-volume @DEFAULT_SINK@"
local busy, last = false, ""

local function refresh()
  if busy then return end
  busy = true
  local ok = noctalia.runAsync("LC_ALL=C; export LC_ALL; " .. READ, function(res)
    busy = false
    local out = res and res.stdout or ""
    if out == last or out == "" then return end
    local pct = string.match(out, "(%d+)%%")
    if not pct then return end
    last = out
    local monitor = string.find(out, "hdmi", 1, true) ~= nil
    local muted = string.find(out, "Mute: yes", 1, true) ~= nil
    local color = muted and "error" or "on_surface"
    barWidget.render(ui.row({ gap = 4, align = "center" }, {
      ui.glyph({ name = muted and "volume-mute" or monitor and "volume" or "headphones", size = 15, color = color }),
      ui.label({ text = `{pct}%`, fontSize = 13, color = color }),
    }))
    barWidget.setTooltip({
      { "Saída", monitor and "Monitor" or "Fone" },
      { "Volume", muted and "mudo" or `{pct}%` },
    })
  end)
  if ok == false then busy = false end
end

local function run(cmd) noctalia.runAsync(cmd, function() refresh() end) end

function update()
  noctalia.setUpdateInterval(1000)
  refresh()
end
function onRightClick() run("pactl set-sink-mute @DEFAULT_SINK@ toggle") end
function onMiddleClick() run("~/.config/waybar/switch_sink.sh") end
function onScroll(axis, steps)
  if axis ~= "vertical" then return end
  run("wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 5%" .. (steps < 0 and "+" or "-"))
end
