-- lua tests/test_smoke.lua (from the project root)
local H = dofile("tests/stub.lua")
math.randomseed(7)
H.load("main", "\nGAME = crankken_game")
local g, ok = GAME, H.ok

for _ = 1, 30 do H.frame("", "", 36) end
ok(g.selected_size == 9, "the crank reaches 9x9")
local n = 0
while g.selected_size == 9 and n < 400 do H.frame("", "", -10); n = n + 10 end
ok(n <= 100, "the size dial does not wind up at its end (" .. n .. " degrees back)")

local function new(size)
	g:show_size_selection(); g.selected_size = size
	H.frame("A")
	for _ = 1, 5000 do if g.state == 2 then break end H.frame() end
	ok(g.state == 2, size .. "x" .. size .. " starts")
end
new(4)
for _ = 1, 17 do H.frame("", "", 10) end
H.frame("R")
H.frame("", "", 10)
ok(g.player_grid[2][1] == 0, "a partial turn is not carried to the next cell")

g.player_grid[1][1] = 3
H.ms = H.ms + 60000
playdate.gameWillTerminate()
local saved = H.store.savedpuzzle
ok(saved and saved.grid[1][1] == 3, "leaving keeps the puzzle")
local again = CranKen()
ok(again:resume_puzzle() and again.state == 2, "and the next start brings it back")
ok(again.player_grid[1][1] == 3 and #again.puzzle.cages == #g.puzzle.cages, "with its digits and cages")
ok(H.ms - again.puzzle_start_time >= 60000, "and its time")

local before = H.ms - g.puzzle_start_time
playdate.deviceWillLock()
H.ms = H.ms + 300000
playdate.deviceWillSleep()
ok(H.store.savedpuzzle.elapsed == before, "a save made while locked does not count the locked time")
playdate.deviceDidUnlock()
ok(H.ms - g.puzzle_start_time == before, "the timer does not run while the device is locked")
H.ms = H.ms + 1000
ok(H.ms - g.puzzle_start_time == before + 1000, "and runs on after the unlock")

for _ = 1, 5 do H.frame("D") end
ok(g.quit_button_selected, "down leads to Quit")
H.frame("A")
ok(g.state == 2 and H.shows("Quit?"), "one A on Quit only asks")
H.frame("U"); H.frame("D")
ok(H.shows("Quit") and not H.shows("Quit?"), "moving off takes the question back")
H.frame("A"); H.frame("A")
ok(g.state == 1 and not H.store.savedpuzzle, "two quit, and drop the saved puzzle")

H.frame("A"); H.frame("B")
ok(g.state == 1, "B cancels the search for a puzzle")

new(4)
for x = 1, 4 do for y = 1, 4 do g.player_grid[x][y] = g.puzzle.solution[x][y] end end
g.player_grid[1][1] = (g.puzzle.solution[1][1] - 2) % 5 + 0
g.selected_cell = { x = 1, y = 1 }
for _ = 1, 5 do if g.state == 2 then H.frame("A") end end
ok(g.state == 3 and not H.store.savedpuzzle, "a solved puzzle ends and leaves no save")

H.frame("A")
ok(g.state == 3, "one more A does not wipe the result away")
for _ = 1, 21 do H.frame() end
H.frame("A")
ok(g.state == 1, "A leads on after a moment")

-- every cage is one connected piece with its own target
local gen, split = g.puzzle_generator, 0
gen.yield_enabled = false
for _ = 1, 400 do
	for _, c in ipairs(gen:generate_puzzle(4).cages) do
		local seen, grown = { [1] = true }, true
		while grown do
			grown = false
			for i = 1, #c.cells do for j = 1, #c.cells do
				if seen[i] and not seen[j] and math.abs(c.cells[i][1] - c.cells[j][1]) + math.abs(c.cells[i][2] - c.cells[j][2]) == 1 then
					seen[j], grown = true, true
				end
			end end
		end
		for i = 1, #c.cells do if not seen[i] then split = split + 1 break end end
	end
end
ok(split == 0, "no cage is split in two (" .. split .. ")")
local widest = 0
for _ = 1, 15 do
	for _, c in ipairs(gen:generate_puzzle(9).cages) do widest = math.max(widest, c.target) end
end
ok(widest <= 999, "no target needs four digits (" .. widest .. ")")
H.fuzz(20000)
ok(true, "random input")
H.done()
