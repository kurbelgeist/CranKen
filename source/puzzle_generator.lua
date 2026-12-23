local pd <const> = playdate

-- Solver node budget: caps worst-case time proving uniqueness on the handheld.
-- A budget-hit is treated as "not proven unique" and handled by the reveal
-- fallback, so lowering this trades a few extra given cells for faster, more
-- predictable generation. Tuned by off-device profiling of 9x9 generation.
local MAX_NODES <const> = 15000

-- How many times to re-roll the cage layout looking for a naturally-unique
-- puzzle before falling back to revealing cells as givens. Failed attempts are
-- cheap (the solver early-exits as soon as it finds a 2nd solution), so a
-- generous count keeps most puzzles fallback-free with few givens.
local UNIQUE_ATTEMPTS <const> = 15

-- Node cap for the Latin-square backtracker. The search has no natural bound and
-- does not yield; over 10000 seeds 9x9 never needed more than 344 nodes, so this
-- only guards the pathological tail, which falls back to a shuffled pattern.
local LATIN_MAX_NODES <const> = 5000

class("PuzzleGenerator").extends()

function PuzzleGenerator:init()
    math.randomseed(pd.getSecondsSinceEpoch())
    -- Tunable so the off-device test harness can sweep values.
    self.max_nodes = MAX_NODES
    self.unique_attempts = UNIQUE_ATTEMPTS
    -- Cooperative yielding: when enabled, the solver yields the running coroutine
    -- once it has spent `frame_budget` ms since `frame_start`, so generation can
    -- be spread across frames and never blocks playdate.update(). The driver
    -- (CranKen:update_loading) resets frame_start before each resume.
    self.yield_enabled = false
    self.frame_start = 0
    -- ms of solver work per frame before yielding. ~16ms uses about half of a
    -- 30fps frame for generation (keeping loading time low) while leaving ample
    -- headroom under the device's long-update watchdog so update() stays
    -- responsive. Lower it if generation ever feels like it hitches the loader.
    self.frame_budget = 16
end

function PuzzleGenerator:generate_puzzle(size)
    local puzzle = {
        size = size,
        -- Generate the Latin square once; it is the ground truth. Only the cage
        -- layout is re-rolled while searching for a puzzle with a unique solution.
        solution = self:generate_latin_square(size),
        cages = {}
    }

    -- Re-roll cages until the puzzle has exactly one solution.
    local best = nil
    for _ = 1, self.unique_attempts do
        puzzle.cages = self:generate_cages(puzzle.solution, size)
        local count, sol_a, sol_b, budget_hit = self:count_solutions(puzzle, 2, self.max_nodes)
        if count == 1 and not budget_hit then
            return puzzle
        end
        best = { cages = puzzle.cages, sol_a = sol_a, sol_b = sol_b }
    end

    -- Guaranteed-termination fallback: reveal cells as givens until unique.
    puzzle.cages = best.cages
    self:force_unique_by_revealing(puzzle, best.sol_a, best.sol_b)
    return puzzle
end

function PuzzleGenerator:generate_latin_square(size)
    local grid = {}
    
    -- Initialize empty grid
    for x = 1, size do
        grid[x] = {}
        for y = 1, size do
            grid[x][y] = 0
        end
    end
    
    -- Fill the grid using backtracking (capped at LATIN_MAX_NODES)
    self.latin_nodes = 0
    if self:fill_latin_square(grid, 1, 1, size) then
        return grid
    else
        -- Fallback to a shuffled simple pattern if backtracking hits the cap
        return self:generate_shuffled_pattern(size)
    end
end

function PuzzleGenerator:fill_latin_square(grid, x, y, size)
    if y > size then
        return true -- Successfully filled the grid
    end

    self.latin_nodes = self.latin_nodes + 1
    if self.latin_nodes > LATIN_MAX_NODES then
        return false -- Give up; generate_latin_square falls back
    end
    
    local next_x, next_y = x + 1, y
    if next_x > size then
        next_x, next_y = 1, y + 1
    end
    
    -- Try each number from 1 to size
    local numbers = {}
    for i = 1, size do
        table.insert(numbers, i)
    end
    
    -- Shuffle the numbers for randomness
    for i = #numbers, 2, -1 do
        local j = math.random(i)
        numbers[i], numbers[j] = numbers[j], numbers[i]
    end
    
    for _, num in ipairs(numbers) do
        if self:is_valid_placement(grid, x, y, num, size) then
            grid[x][y] = num
            if self:fill_latin_square(grid, next_x, next_y, size) then
                return true
            end
            grid[x][y] = 0
        end
    end
    
    return false
end

function PuzzleGenerator:is_valid_placement(grid, x, y, num, size)
    -- Check row constraint
    for i = 1, size do
        if i ~= x and grid[i][y] == num then
            return false
        end
    end
    
    -- Check column constraint
    for i = 1, size do
        if i ~= y and grid[x][i] == num then
            return false
        end
    end
    
    return true
end

function PuzzleGenerator:generate_simple_pattern(size)
    local grid = {}
    for x = 1, size do
        grid[x] = {}
        for y = 1, size do
            grid[x][y] = ((x + y - 2) % size) + 1
        end
    end
    return grid
end

--- The simple cyclic pattern with rows, columns and symbols shuffled: still a
-- valid Latin square, but not the same grid every time.
function PuzzleGenerator:generate_shuffled_pattern(size)
    local function shuffled()
        local t = {}
        for i = 1, size do t[i] = i end
        for i = size, 2, -1 do
            local j = math.random(i)
            t[i], t[j] = t[j], t[i]
        end
        return t
    end
    local base = self:generate_simple_pattern(size)
    local cols, rows, symbols = shuffled(), shuffled(), shuffled()
    local grid = {}
    for x = 1, size do
        grid[x] = {}
        for y = 1, size do
            grid[x][y] = symbols[base[cols[x]][rows[y]]]
        end
    end
    return grid
end

function PuzzleGenerator:generate_cages(solution, size)
    local cages = {}
    local used = {}
    
    -- Initialize used grid
    for x = 1, size do
        used[x] = {}
        for y = 1, size do
            used[x][y] = false
        end
    end
    
    -- Create cages
    for x = 1, size do
        for y = 1, size do
            if not used[x][y] then
                local cage = self:create_cage(solution, used, x, y, size)
                if cage then
                    table.insert(cages, cage)
                end
            end
        end
    end
    
    return cages
end

function PuzzleGenerator:create_cage(solution, used, start_x, start_y, size)
    local cells = {{start_x, start_y}}
    used[start_x][start_y] = true
    
    -- Randomly decide cage size (1-4 cells), weighted toward 2-3
    local cage_size_weights = {1, 2, 2, 3, 3, 4}
    local max_cage_size = cage_size_weights[math.random(#cage_size_weights)]
    
    -- Try to add adjacent cells
    while #cells < max_cage_size do
        local added = false
        local last_cell = cells[#cells]
        local directions = {
            {0, 1}, {0, -1}, {1, 0}, {-1, 0}
        }
        
        -- Shuffle directions
        for i = #directions, 2, -1 do
            local j = math.random(i)
            directions[i], directions[j] = directions[j], directions[i]
        end
        
        for _, dir in ipairs(directions) do
            local new_x = last_cell[1] + dir[1]
            local new_y = last_cell[2] + dir[2]
            
            if new_x >= 1 and new_x <= size and new_y >= 1 and new_y <= size 
               and not used[new_x][new_y] then
                table.insert(cells, {new_x, new_y})
                used[new_x][new_y] = true
                added = true
                break
            end
        end
        
        if not added then
            break
        end
    end
    
    -- Calculate cage operation and target
    local values = {}
    for _, cell in ipairs(cells) do
        table.insert(values, solution[cell[1]][cell[2]])
    end
    
    return self:determine_cage_operation(cells, values)
end

function PuzzleGenerator:determine_cage_operation(cells, values)
    if #cells == 1 then
        return {
            cells = cells,
            operation = "=",
            target = values[1]
        }
    elseif #cells == 2 then
        local operations = {"+", "-", "*", "/"}
        local op = operations[math.random(#operations)]
        
        if op == "+" then
            return {
                cells = cells,
                operation = "+",
                target = values[1] + values[2]
            }
        elseif op == "-" then
            return {
                cells = cells,
                operation = "-",
                target = math.abs(values[1] - values[2])
            }
        elseif op == "*" then
            return {
                cells = cells,
                operation = "x",
                target = values[1] * values[2]
            }
        elseif op == "/" then
            local max_val = math.max(values[1], values[2])
            local min_val = math.min(values[1], values[2])
            if min_val > 0 and max_val % min_val == 0 then
                return {
                    cells = cells,
                    operation = "/",
                    target = max_val / min_val
                }
            else
                -- Fallback to addition if division doesn't work
                return {
                    cells = cells,
                    operation = "+",
                    target = values[1] + values[2]
                }
            end
        end
    else
        -- For larger cages, use addition or multiplication
        local op = math.random(2) == 1 and "+" or "x"
        
        if op == "+" then
            local sum = 0
            for _, v in ipairs(values) do
                sum = sum + v
            end
            return {
                cells = cells,
                operation = "+",
                target = sum
            }
        else
            local product = 1
            for _, v in ipairs(values) do
                product = product * v
            end
            -- four digits do not fit a cell: make that cage a sum
            if product > 999 then
                local sum = 0
                for _, v in ipairs(values) do sum = sum + v end
                return { cells = cells, operation = "+", target = sum }
            end
            return {
                cells = cells,
                operation = "x",
                target = product
            }
        end
    end
end

-- ============================================================================
-- Uniqueness: solution-counting solver + generate-until-unique fallback
-- ============================================================================

local function copy_grid(grid, size)
    local g = {}
    for x = 1, size do
        g[x] = {}
        for y = 1, size do
            g[x][y] = grid[x][y]
        end
    end
    return g
end

-- Build a fresh solver context for a puzzle. "=" cages are pre-assigned as
-- givens (cheap, huge pruning win); the remaining cells are collected into
-- ctx.cells and chosen dynamically at search time via MRV (see solve_recurse).
function PuzzleGenerator:build_solver_context(puzzle)
    local size = puzzle.size
    local ctx = {
        size = size,
        grid = {},
        col_has = {},   -- col_has[x][v] = true if value v already used in column x
        row_has = {},   -- row_has[y][v] = true if value v already used in row y
        cell_cage = {}, -- cell_cage[x][y] = cage index
        cages_meta = {},
        cage_state = {},
        cells = {},     -- non-given cells to assign (MRV picks among these)
    }

    for x = 1, size do
        ctx.grid[x] = {}
        ctx.col_has[x] = {}
        ctx.cell_cage[x] = {}
        for y = 1, size do ctx.grid[x][y] = 0 end
        for v = 1, size do ctx.col_has[x][v] = false end
    end
    for y = 1, size do
        ctx.row_has[y] = {}
        for v = 1, size do ctx.row_has[y][v] = false end
    end

    for i, cage in ipairs(puzzle.cages) do
        ctx.cages_meta[i] = {
            op = cage.operation,
            target = cage.target,
            total = #cage.cells,
        }
        ctx.cage_state[i] = { filled = 0, sum = 0, prod = 1, first = 0 }
        for _, c in ipairs(cage.cells) do
            ctx.cell_cage[c[1]][c[2]] = i
        end
    end

    -- Pre-assign "=" givens; collect the rest as assignable cells.
    for _, cage in ipairs(puzzle.cages) do
        if cage.operation == "=" then
            local c = cage.cells[1]
            local x, y, v = c[1], c[2], cage.target
            ctx.grid[x][y] = v
            ctx.col_has[x][v] = true
            ctx.row_has[y][v] = true
        else
            for _, c in ipairs(cage.cells) do
                ctx.cells[#ctx.cells + 1] = { c[1], c[2] }
            end
        end
    end

    return ctx
end

-- Can placing value v as the NEXT cell of cage `ci` still satisfy that cage?
-- Partial-aware: prunes on running sum/product before the cage is complete.
function PuzzleGenerator:cage_feasible(ctx, ci, v)
    local st = ctx.cage_state[ci]
    local m = ctx.cages_meta[ci]
    local op = m.op
    local rem_after = m.total - (st.filled + 1) -- empty cells left after this one

    if op == "+" then
        local newsum = st.sum + v
        if rem_after == 0 then
            return newsum == m.target
        end
        -- remaining cells contribute at least 1 and at most `size` each
        if newsum + rem_after > m.target then return false end
        if newsum + rem_after * ctx.size < m.target then return false end
        return true
    elseif op == "x" then
        local newprod = st.prod * v
        if newprod > m.target then return false end        -- product only grows
        if m.target % newprod ~= 0 then return false end    -- must divide target
        if rem_after == 0 then
            return newprod == m.target
        end
        return true
    elseif op == "-" then
        if st.filled == 0 then return true end
        return math.abs(st.first - v) == m.target
    elseif op == "/" then
        if st.filled == 0 then return true end
        local hi = math.max(st.first, v)
        local lo = math.min(st.first, v)
        return lo > 0 and hi % lo == 0 and hi // lo == m.target
    elseif op == "=" then
        return v == m.target
    end
    return false
end

-- Depth-first count of solutions with MRV (minimum-remaining-values) cell
-- selection: at each step pick the unfilled cell with the fewest legal values.
-- This gives free constraint propagation — a cell with 0 candidates prunes the
-- branch immediately, and forced (1-candidate) cells are taken first. `filled`
-- is the number of non-given cells already assigned. Returns true to signal
-- "stop unwinding" (limit reached or node budget exhausted).
function PuzzleGenerator:solve_recurse(ctx, filled, acc)
    if acc.nodes >= acc.max_nodes then
        acc.budget_hit = true
        return true
    end
    acc.nodes = acc.nodes + 1

    -- Cooperative yield: hand control back to update() when this frame's solver
    -- time budget is spent. Checked every 128 nodes to keep the clock read cheap.
    if self.yield_enabled then
        acc.check_counter = acc.check_counter + 1
        if acc.check_counter >= 128 then
            acc.check_counter = 0
            if pd.getCurrentTimeMilliseconds() - self.frame_start >= self.frame_budget then
                coroutine.yield()
            end
        end
    end

    if filled >= #ctx.cells then
        acc.count = acc.count + 1
        if acc.count == 1 then
            acc.sol_a = copy_grid(ctx.grid, ctx.size)
        elseif acc.count == 2 then
            acc.sol_b = copy_grid(ctx.grid, ctx.size)
        end
        return acc.count >= acc.limit
    end

    local size = ctx.size
    local grid = ctx.grid
    local col_has = ctx.col_has
    local row_has = ctx.row_has

    -- Find the unfilled cell with the fewest candidate values (MRV).
    local best_x, best_y, best_ci
    local best_count = size + 1
    for _, cell in ipairs(ctx.cells) do
        local x, y = cell[1], cell[2]
        if grid[x][y] == 0 then
            local ci = ctx.cell_cage[x][y]
            local ch = col_has[x]
            local rh = row_has[y]
            local cnt = 0
            for v = 1, size do
                if not ch[v] and not rh[v] and self:cage_feasible(ctx, ci, v) then
                    cnt = cnt + 1
                    if cnt >= best_count then break end -- can't beat current best
                end
            end
            if cnt == 0 then
                return false -- dead end: this cell has no legal value
            end
            if cnt < best_count then
                best_count = cnt
                best_x, best_y, best_ci = x, y, ci
                if cnt == 1 then break end -- forced move; nothing beats 1
            end
        end
    end

    local x, y, ci = best_x, best_y, best_ci
    local st = ctx.cage_state[ci]
    local ch = col_has[x]
    local rh = row_has[y]

    for v = 1, size do
        if not ch[v] and not rh[v] and self:cage_feasible(ctx, ci, v) then
            -- assign
            grid[x][y] = v
            ch[v] = true
            rh[v] = true
            local prev_first = st.first
            st.filled = st.filled + 1
            st.sum = st.sum + v
            st.prod = st.prod * v
            if st.filled == 1 then st.first = v end

            if self:solve_recurse(ctx, filled + 1, acc) then
                return true
            end

            -- undo
            st.filled = st.filled - 1
            st.sum = st.sum - v
            st.prod = st.prod // v
            st.first = prev_first
            ch[v] = false
            rh[v] = false
            grid[x][y] = 0
        end
    end

    return false
end

-- Count solutions up to `limit` (default 2). Returns:
--   count       - number of solutions found (capped at limit)
--   sol_a, sol_b - two distinct solution grids (deep copies) when count >= 2
--   budget_hit  - true if the node budget was exhausted before finishing
function PuzzleGenerator:count_solutions(puzzle, limit, max_nodes)
    local ctx = self:build_solver_context(puzzle)
    local acc = {
        count = 0,
        sol_a = nil,
        sol_b = nil,
        nodes = 0,
        max_nodes = max_nodes or self.max_nodes or MAX_NODES,
        budget_hit = false,
        limit = limit or 2,
        check_counter = 0,
    }
    self:solve_recurse(ctx, 0, acc)
    return acc.count, acc.sol_a, acc.sol_b, acc.budget_hit
end

-- Is (x,y) currently a given (single-cell "=" cage)?
function PuzzleGenerator:_is_given(puzzle, x, y)
    for _, cage in ipairs(puzzle.cages) do
        if cage.operation == "=" and cage.cells[1][1] == x and cage.cells[1][2] == y then
            return true
        end
    end
    return false
end

-- Collect a bounded batch of cells to reveal. Prefer cells where the two known
-- solutions disagree (revealing each strictly removes at least one solution).
-- Fall back to arbitrary non-given cells when no second solution was captured
-- (budget-hit path). Revealing a batch per iteration keeps the number of
-- (expensive) re-count passes small. `cap` bounds givens added per iteration so
-- the fallback doesn't over-reveal and trivialise the puzzle.
function PuzzleGenerator:_reveal_batch(puzzle, sol_a, sol_b, cap)
    local size = puzzle.size
    local batch = {}
    if sol_a and sol_b then
        for x = 1, size do
            for y = 1, size do
                if sol_a[x][y] ~= sol_b[x][y] then
                    batch[#batch + 1] = { x, y }
                    if #batch >= cap then return batch end
                end
            end
        end
    end
    if #batch == 0 then
        for x = 1, size do
            for y = 1, size do
                if not self:_is_given(puzzle, x, y) then
                    batch[#batch + 1] = { x, y }
                    if #batch >= cap then return batch end
                end
            end
        end
    end
    return batch
end

-- Convert cell (cx,cy) into a fixed given, shrinking its old cage accordingly.
function PuzzleGenerator:reveal_cell_as_given(puzzle, cx, cy)
    local ci, cell_idx
    for i, cage in ipairs(puzzle.cages) do
        for j, c in ipairs(cage.cells) do
            if c[1] == cx and c[2] == cy then
                ci, cell_idx = i, j
                break
            end
        end
        if ci then break end
    end
    if not ci then return end

    local cage = puzzle.cages[ci]
    if #cage.cells == 1 then return end -- already a given

    if cell_idx > 1 then
        for i = #cage.cells, cell_idx + 1, -1 do
            self:reveal_cell_as_given(puzzle, cage.cells[i][1], cage.cells[i][2])
        end
    end
    table.remove(cage.cells, cell_idx)

    table.insert(puzzle.cages, {
        cells = { { cx, cy } },
        operation = "=",
        target = puzzle.solution[cx][cy],
    })

    local remaining = #cage.cells
    if remaining == 1 then
        -- A 2-cell "-"/"/" (or "+"/"x") cage dropping to one cell becomes a given.
        local c = cage.cells[1]
        cage.operation = "="
        cage.target = puzzle.solution[c[1]][c[2]]
    elseif cage.operation == "+" then
        local s = 0
        for _, c in ipairs(cage.cells) do s = s + puzzle.solution[c[1]][c[2]] end
        cage.target = s
    elseif cage.operation == "x" then
        local p = 1
        for _, c in ipairs(cage.cells) do p = p * puzzle.solution[c[1]][c[2]] end
        cage.target = p
    end
end

-- Reveal cells as givens until the puzzle has a unique solution. Each revealed
-- differing cell removes at least one candidate solution, so this converges
-- (worst case: a fully-given grid, which has exactly one solution). Cells are
-- revealed in bounded batches to keep the number of re-count passes small.
function PuzzleGenerator:force_unique_by_revealing(puzzle, sol_a, sol_b)
    local cap = puzzle.size -- reveal up to `size` cells per pass
    while true do
        local batch = self:_reveal_batch(puzzle, sol_a, sol_b, cap)
        if #batch == 0 then return end -- fully given already
        for _, c in ipairs(batch) do
            self:reveal_cell_as_given(puzzle, c[1], c[2])
        end

        local count, a, b, budget_hit = self:count_solutions(puzzle, 2, self.max_nodes)
        if count <= 1 and not budget_hit then
            return
        end
        sol_a, sol_b = a, b
    end
end