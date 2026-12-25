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

function pd.deviceWillLock()
    -- The puzzle timer does not count the time the device is locked.
    if crankken_game then crankken_game:hold_timer() end
end

function pd.deviceDidUnlock()   -- unlocking does not go through resume
    if crankken_game then crankken_game:release_timer() end
    pd.gameWillResume()
end

function pd.gameWillTerminate()
    if crankken_game then crankken_game:save_puzzle() end
end
pd.deviceWillSleep = pd.gameWillTerminate

-- Initialize the game
crankken_game = CranKen()
if not crankken_game:resume_puzzle() then crankken_game:show_size_selection() end
