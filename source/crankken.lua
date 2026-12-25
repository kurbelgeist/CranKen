import "CoreLibs/graphics"
import "CoreLibs/sprites"
import "CoreLibs/ui"
import "puzzle_generator"
import "best_times"
import "game_input"
import "game_ui"

local pd <const> = playdate
local gfx <const> = pd.graphics

class("CranKen").extends()

-- An unfinished puzzle survives leaving the game (one slot).
local SAVE_KEY = "savedpuzzle"

-- Game states
local STATE_SIZE_SELECTION = 1
local STATE_PLAYING = 2
local STATE_COMPLETED = 3
local STATE_LOADING = 4  -- showing "Generating…" while a puzzle is built

function CranKen:init()
    -- Initialize game state
    self.state = STATE_SIZE_SELECTION
    self.selected_size = 5  -- Start with 5x5 as middle option
    self.pending_size = nil -- size being generated during STATE_LOADING
    self.gen_coroutine = nil -- incremental puzzle-generation coroutine
    self.loading_frames = 0 -- frame counter for the loading splash animation
    self.puzzle = nil
    self.player_grid = nil
    self.selected_cell = {x = 1, y = 1}
    self.cell_size = 33  -- Default value, will be recalculated in start_game
    self.quit_button_selected = false
    
    -- Timer tracking
    self.puzzle_start_time = 0
    self.completion_time = 0
    
    -- Initialize modules
    self.puzzle_generator = PuzzleGenerator()
    self.best_times = BestTimes()
    self.input = GameInput()
    self.ui = GameUI()
    
    -- Grid positioning (calculated in start_game)
    self.grid_offset_x = 0
    self.grid_offset_y = 0
end

function CranKen:update()
    if self.state == STATE_SIZE_SELECTION then
        self:update_size_selection()
    elseif self.state == STATE_LOADING then
        self:update_loading()
    elseif self.state == STATE_PLAYING then
        self:update_game()
    elseif self.state == STATE_COMPLETED then
        self:update_completed()
    end
end

function CranKen:update_size_selection()
    local new_size, size_changed = self.input:handle_size_selection(self.selected_size)
    
    if size_changed then
        self.selected_size = new_size
        self:show_size_selection()
    end
    
    if pd.buttonJustPressed(pd.kButtonA) then
        self:begin_loading(self.selected_size)
    end
end

--- Enter STATE_LOADING and kick off incremental puzzle generation.
-- Generation runs inside a coroutine that the solver yields out of once per
-- frame (see PuzzleGenerator yield_enabled), so update() never blocks even on
-- large grids and the device stays responsive.
function CranKen:begin_loading(size)
    self.pending_size = size
    self.state = STATE_LOADING
    self.loading_frames = 0

    local generator = self.puzzle_generator
    generator.yield_enabled = true
    self.gen_coroutine = coroutine.create(function()
        return generator:generate_puzzle(size)
    end)

    self.ui:draw_loading(size, 0)
end

function CranKen:update_loading()
    if pd.buttonJustPressed(pd.kButtonB) then
        self.puzzle_generator.yield_enabled = false
        self.gen_coroutine = nil
        self:show_size_selection()
        return
    end

    self.loading_frames += 1

    -- Give the generator a fresh per-frame time budget, then run one slice.
    self.puzzle_generator.frame_start = pd.getCurrentTimeMilliseconds()
    local ok, result = coroutine.resume(self.gen_coroutine)

    if not ok then
        -- Generation errored: fall back to a direct build so the player still
        -- gets a game rather than a stuck screen.
        print("CranKen: incremental generation failed: " .. tostring(result))
        self.puzzle_generator.yield_enabled = false
        self.gen_coroutine = nil
        self:start_game(self.pending_size)
        self:draw_game()
        return
    end

    if coroutine.status(self.gen_coroutine) == "dead" then
        -- Done: `result` is the finished, guaranteed-unique puzzle.
        self.puzzle_generator.yield_enabled = false
        self.gen_coroutine = nil
        self:start_game(self.pending_size, result)
        self:draw_game()
    else
        -- Still working; keep the animated splash up.
        self.ui:draw_loading(self.pending_size, self.loading_frames)
    end
end

function CranKen:update_game()
    local new_cell, new_quit_selected, moved, action = self.input:handle_game_input(
        self.selected_cell, 
        self.puzzle.size, 
        self.quit_button_selected
    )
    
    -- Update game state
    self.selected_cell = new_cell
    self.quit_button_selected = new_quit_selected
    if not new_quit_selected then self.ui.quit_armed = false end
    
    -- Handle actions
    if action then
        if action == "quit" then
            -- Quit sits right below the grid, and A also types digits: one A
            -- too many must not throw the puzzle away.
            if self.ui.quit_armed then
                self.ui.quit_armed = false
                pd.datastore.delete(SAVE_KEY)
                self:show_size_selection()
                return
            end
            self.ui.quit_armed = true
        elseif action == "increment" or action == "decrement" or action == "clear" then
            self:handle_cell_action(action)
            moved = true
        end
    end
    
    -- Always redraw to keep timer updated
    self:draw_game()
    
    if moved and self:check_completion() then
        self:handle_puzzle_completion()
    end
end

function CranKen:handle_cell_action(action)
    local current_value = self.player_grid[self.selected_cell.x][self.selected_cell.y]
    
    if action == "increment" then
        current_value = (current_value + 1) % (self.puzzle.size + 1)
    elseif action == "decrement" then
        current_value = current_value - 1
        if current_value < 0 then
            current_value = self.puzzle.size
        end
    elseif action == "clear" then
        current_value = 0
    end
    
    self.player_grid[self.selected_cell.x][self.selected_cell.y] = current_value
end

function CranKen:handle_puzzle_completion()
    -- Calculate completion time
    self.completion_time = pd.getCurrentTimeMilliseconds() - self.puzzle_start_time
    
    -- Update best time if this is a new record
    self.best_times:update_best_time(self.puzzle.size, self.completion_time)
    pd.datastore.delete(SAVE_KEY)
    
    self.state = STATE_COMPLETED
    self.completed_frames = 0
    self:draw_game()  -- Redraw the game first
    self.ui:draw_completion_popup(self.completion_time)  -- Then draw popup overlay
end

function CranKen:update_completed()
    -- A types digits too: ignore it for a moment, or the time flashes past
    self.completed_frames += 1
    if self.completed_frames > 20 and pd.buttonJustPressed(pd.kButtonA) then
        self:show_size_selection()
    end
end

--- Keep the puzzle on the board. Called when the game closes or sleeps.
function CranKen:save_puzzle()
    if self.state ~= STATE_PLAYING then return end
    local cages = {}
    for i, cage in ipairs(self.puzzle.cages) do
        cages[i] = { cells = cage.cells, operation = cage.operation, target = cage.target }
    end
    local elapsed = 0
    if self.held_elapsed then
        elapsed = self.held_elapsed
    elseif self.puzzle_start_time ~= 0 then
        elapsed = pd.getCurrentTimeMilliseconds() - self.puzzle_start_time
    end
    pd.datastore.write({
        size = self.puzzle.size, solution = self.puzzle.solution, cages = cages,
        grid = self.player_grid, elapsed = elapsed,
        x = self.selected_cell.x, y = self.selected_cell.y,
    }, SAVE_KEY)
end

--- Stop the puzzle clock. Called when the device locks.
function CranKen:hold_timer()
    if self.state ~= STATE_PLAYING or self.puzzle_start_time == 0 or self.held_elapsed then return end
    self.held_elapsed = pd.getCurrentTimeMilliseconds() - self.puzzle_start_time
end

--- Let the puzzle clock run on from where it was held.
function CranKen:release_timer()
    if not self.held_elapsed then return end
    if self.state == STATE_PLAYING and self.puzzle_start_time ~= 0 then
        self.puzzle_start_time = pd.getCurrentTimeMilliseconds() - self.held_elapsed
        if self.puzzle_start_time == 0 then self.puzzle_start_time = -1 end -- 0 means "not started"
    end
    self.held_elapsed = nil
end

--- Put a saved puzzle back on the board.
-- @return boolean: true if there was one
function CranKen:resume_puzzle()
    local saved = pd.datastore.read(SAVE_KEY)
    if not saved or not saved.size or not saved.cages or not saved.grid then return false end
    local size = math.floor(saved.size)
    for x = 1, size do
        if not saved.grid[x] or #saved.grid[x] ~= size then return false end
    end
    self.selected_size = size
    self:start_game(size, { size = size, solution = saved.solution, cages = saved.cages })
    for x = 1, size do
        for y = 1, size do self.player_grid[x][y] = math.floor(saved.grid[x][y]) end
    end
    self.selected_cell = { x = math.floor(saved.x or 1), y = math.floor(saved.y or 1) }
    self.puzzle_start_time = pd.getCurrentTimeMilliseconds() - (saved.elapsed or 0)
    if self.puzzle_start_time == 0 then self.puzzle_start_time = -1 end -- 0 means "not started"
    self:draw_game()
    return true
end

function CranKen:show_size_selection()
    self.state = STATE_SIZE_SELECTION
    self.input:resync()
    self.ui:draw_size_selection(self.selected_size, self.best_times)
end

function CranKen:start_game(size, puzzle)
    self.state = STATE_PLAYING
    -- Use a pre-generated puzzle (from incremental loading) when provided;
    -- otherwise generate synchronously (fallback / safety path).
    self.puzzle = puzzle or self:generate_puzzle(size)
    self.player_grid = {}
    
    -- Timer will be started when puzzle is first drawn
    self.puzzle_start_time = 0
    
    -- Reset quit button selection
    self.quit_button_selected = false
    self.input:resync()
    
    -- Calculate dynamic cell size to fit on screen (with margins for UI elements)
    local max_grid_width, max_grid_height
    
    if size == 9 then
        -- Use more of the screen for 9x9 puzzles
        max_grid_width = 399   -- Use almost full width for 9x9
        max_grid_height = 230  -- Use even more height for 9x9
    else
        max_grid_width = 360   -- Leave room for timer and quit button
        max_grid_height = 200  -- Leave room for timer at top
    end
    
    local max_cell_size_for_width = math.floor(max_grid_width / size)
    local max_cell_size_for_height = math.floor(max_grid_height / size)
    self.cell_size = math.min(max_cell_size_for_width, max_cell_size_for_height, 33)  -- Cap at 33 for small grids
    
    -- Calculate centered grid position
    local grid_width = size * self.cell_size
    local grid_height = size * self.cell_size
    self.grid_offset_x = (400 - grid_width) / 2
    self.grid_offset_y = (240 - grid_height) / 2
    
    -- Initialize empty player grid
    for x = 1, size do
        self.player_grid[x] = {}
        for y = 1, size do
            self.player_grid[x][y] = 0
        end
    end
    
    self.selected_cell = {x = 1, y = 1}
end

function CranKen:generate_puzzle(size)
    return self.puzzle_generator:generate_puzzle(size)
end

function CranKen:draw_game()
    -- Start timer on first draw
    if self.puzzle_start_time == 0 then
        self.puzzle_start_time = pd.getCurrentTimeMilliseconds()
    end
    
    self.ui:draw_game(
        self.puzzle,
        self.player_grid,
        self.selected_cell,
        self.quit_button_selected,
        self.puzzle_start_time,
        self.grid_offset_x,
        self.grid_offset_y,
        self.cell_size
    )
end

function CranKen:check_completion()
    -- Check if all cells are filled
    for x = 1, self.puzzle.size do
        for y = 1, self.puzzle.size do
            if self.player_grid[x][y] == 0 then
                return false
            end
        end
    end
    
    -- Check row and column constraints
    for i = 1, self.puzzle.size do
        local row_values = {}
        local col_values = {}
        for j = 1, self.puzzle.size do
            local row_val = self.player_grid[i][j]
            local col_val = self.player_grid[j][i]
            
            if row_values[row_val] or col_values[col_val] then
                return false
            end
            row_values[row_val] = true
            col_values[col_val] = true
        end
    end
    
    -- Check cage constraints
    for _, cage in ipairs(self.puzzle.cages) do
        if not self:check_cage(cage) then
            return false
        end
    end
    
    return true
end

function CranKen:check_cage(cage)
    local values = {}
    for _, cell in ipairs(cage.cells) do
        table.insert(values, self.player_grid[cell[1]][cell[2]])
    end
    
    if cage.operation == "=" then
        return values[1] == cage.target
    elseif cage.operation == "+" then
        local sum = 0
        for _, v in ipairs(values) do
            sum += v
        end
        return sum == cage.target
    elseif cage.operation == "x" then
        local product = 1
        for _, v in ipairs(values) do
            product *= v
        end
        return product == cage.target
    elseif cage.operation == "-" then
        if #values == 2 then
            return math.abs(values[1] - values[2]) == cage.target
        end
    elseif cage.operation == "/" then
        if #values == 2 then
            return math.max(values[1], values[2]) / math.min(values[1], values[2]) == cage.target
        end
    end
    
    return false
end