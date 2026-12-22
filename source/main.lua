import "CoreLibs/graphics"
import "CoreLibs/sprites"
import "CoreLibs/timer"
import "CoreLibs/ui"

import "crankken"

local pd <const> = playdate
local gfx <const> = pd.graphics

local crankken_game

function pd.update()
    if crankken_game then
        crankken_game:update()
    end
    
    pd.timer.updateTimers()
    gfx.sprite.update()
end

function pd.gameWillResume()
    -- The crank may have turned while the system menu was open.
    if crankken_game then
        crankken_game.input:resync()
    end
end

pd.deviceDidUnlock = pd.gameWillResume   -- unlocking does not go through resume

function pd.gameWillTerminate()
    -- Save game state if needed
end

-- Initialize the game
crankken_game = CranKen()
crankken_game:show_size_selection()