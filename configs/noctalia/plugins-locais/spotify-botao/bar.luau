--!nonstrict
-- Mesma condicao do hide_when_no_media: com player ativo quem aparece e capa + media.
local shown = nil

function update()
  noctalia.setUpdateInterval(1000)
  local show = noctalia.mediaPlayer() == nil
  if show == shown then return end
  shown = show
  barWidget.setVisible(show)
end

barWidget.setGlyph("brand-spotify")
barWidget.setTooltip("Spotify")
update()
