--!nonstrict
-- clique: escolher regiao; direito: tela inteira. Fecha o menu antes para ele nao sair no print.
local function shot(cmd)
  noctalia.runAsync("noctalia msg panel-close; sleep 0.4; noctalia msg " .. cmd)
end
function update()
  noctalia.setUpdateInterval(60000)
  shortcut.setIcon("screenshot")
  shortcut.setLabel("Print")
  shortcut.setActive(false)
  shortcut.setEnabled(true)
end
function onClick() shot("screenshot-region") end
function onRightClick() shot("screenshot-fullscreen") end
update()
