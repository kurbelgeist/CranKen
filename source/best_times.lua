-- Best times management for CranKen puzzle game
-- Handles persistent storage of best completion times using Playdate datastore

local pd <const> = playdate

class("BestTimes").extends()

-- Constants
local DATASTORE_KEY = "besttimes"
local DEFAULT_TIME_DISPLAY = "--:--"
local MILLISECONDS_PER_SECOND = 1000
local SECONDS_PER_MINUTE = 60

function BestTimes:init()
    -- Load best times from datastore. Saved files use string keys ("3".."9")
    -- because JSON object keys are always strings; older saves read back the
    -- same way, so accept both string and number keys.
    self.times = {}
    local stored = pd.datastore.read(DATASTORE_KEY) or {}
    for key, time_ms in pairs(stored) do
        local size = tonumber(key)
        if size and type(time_ms) == "number" then
            self.times[size] = time_ms
        end
    end
end

--- Get the best time for a specific puzzle size
-- @param size number: The puzzle size (3, 4, 5, 6, 7, 8, or 9)
-- @return number|nil: Best time in milliseconds, or nil if no record exists
function BestTimes:get_best_time(size)
    return self.times[size]
end

--- Update best time if the new time is better
-- @param size number: The puzzle size (3, 4, 5, 6, 7, 8, or 9)
-- @param completion_time number: Completion time in milliseconds
-- @return boolean: true if new record was set, false otherwise
function BestTimes:update_best_time(size, completion_time)
    if not self.times[size] or completion_time < self.times[size] then
        self.times[size] = completion_time
        self:_save()
        return true
    end
    return false
end

--- Format time in milliseconds to MM:SS display format
-- @param time_ms number|nil: Time in milliseconds
-- @return string: Formatted time string (MM:SS or "--:--")
function BestTimes:format_time(time_ms)
    if not time_ms then
        return DEFAULT_TIME_DISPLAY
    end
    
    local seconds = math.floor(time_ms / MILLISECONDS_PER_SECOND)
    local minutes = math.floor(seconds / SECONDS_PER_MINUTE)
    local remaining_seconds = seconds % SECONDS_PER_MINUTE
    
    return string.format("%02d:%02d", minutes, remaining_seconds)
end

--- Save current times to datastore (private method)
function BestTimes:_save()
    -- Write string keys: a JSON round trip turns integer keys into strings.
    local out = {}
    for size, time_ms in pairs(self.times) do
        out[tostring(size)] = time_ms
    end
    pd.datastore.write(out, DATASTORE_KEY)
end