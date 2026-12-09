-- Daily Challenge (audit 2026-12-08, idea 2): the daily ladder depends on
-- the day and the language only; today's challenge already played is
-- resumed, not dealt again; a daily ladder completed is reported as that
-- day's Daily Challenge (records, Dashboard).
-- The real screen.lua runs on top of permissive stubs for KOReader's UI.
local DIR = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"

local Stub
Stub = setmetatable({}, {
    __index = function() return Stub end,
    __call = function(_, a, b)
        local o = (a ~= Stub and type(a) == "table" and a) or (type(b) == "table" and b) or nil
        if o and getmetatable(o) == nil then return setmetatable(o, { __index = Stub }) end
        return o or Stub
    end,
    __add = function() return 0 end, __sub = function() return 0 end,
    __mul = function() return 0 end, __div = function() return 0 end,
    __idiv = function() return 0 end, __unm = function() return 0 end,
    __lt = function() return false end, __le = function() return true end,
    __concat = function() return "" end, __len = function() return 0 end,
})

local saved = {}
local stats_rows = {}

local function setup_env()
    saved.path = package.path
    saved.loaded = {}
    for k, v in pairs(package.loaded) do saved.loaded[k] = v end
    saved.preload = {}
    for k, v in pairs(package.preload) do saved.preload[k] = v end
    package.path = DIR .. "?.lua;" .. DIR .. "common/?.lua;" .. package.path
    for _i, m in ipairs({ "daily_seed", "puzzle_stats" }) do package.loaded[m] = nil end
    local i18n = setmetatable({ lang = function() return "en" end, extend = function() end },
        { __call = function(_, s) return s end })
    package.preload["i18n"] = function() return i18n end
    package.preload["ffi/util"] = function()
        return { template = function(s, ...)
            local args = { ... }
            return (tostring(s):gsub("%%(%d)", function(n) return tostring(args[tonumber(n)]) end))
        end }
    end
    package.preload["screen_base"] = function()
        local methods = {}
        local src = assert(io.open(DIR .. "common/screen_base.lua")):read("a")
        for m in src:gmatch("function ScreenBase:([%w_]+)") do methods[m] = true end
        local SB = {}
        SB.extend = function(self, o) o = o or {}; o.__index = o; return setmetatable(o, { __index = self }) end
        return setmetatable(SB, { __index = function(_, k) if methods[k] then return Stub end end })
    end
    package.loaded["stats_exporter"] = {
        get = function(_, id) return stats_rows[id] end,
        record = function(_, id, data)
            local row = stats_rows[id] or {}
            for k, v in pairs(data) do row[k] = v end
            stats_rows[id] = row
        end,
    }
    local searchers = package.searchers or package.loaders
    saved.searcher = function(name)
        if name:match("^ui/") or name:match("^ffi/") or name == "device" or name == "datastorage"
                or name == "luasettings" or name == "games_menu" or name == "settings_dialog" then
            return function() return Stub end, name
        end
        return nil
    end
    table.insert(searchers, 2, saved.searcher)
end

local function koreader(lang)
    _G.G_reader_settings = { readSetting = function(_, k) if k == "language" then return lang end end }
end

local function teardown_env()
    local searchers = package.searchers or package.loaders
    for i = #searchers, 1, -1 do
        if searchers[i] == saved.searcher then table.remove(searchers, i) end
    end
    for k in pairs(package.loaded) do package.loaded[k] = saved.loaded[k] end
    for k, v in pairs(saved.loaded) do package.loaded[k] = v end
    for k in pairs(package.preload) do package.preload[k] = saved.preload[k] end
    package.path = saved.path
    _G.G_reader_settings = nil
end

local function newPlugin(store)
    store = store or {}
    local PluginBase = require("plugin_base")
    local p = setmetatable({ name = "wordladder" }, { __index = PluginBase })
    p.settings = {
        readSetting = function(_, k) return store[k] end,
        saveSetting = function(_, k, v) store[k] = v end,
        delSetting  = function(_, k) store[k] = nil end,
        flush = function() end,
    }
    p.settings_file = "/tmp/wordladder_daily_spec.lua"
    -- PluginBase sits on stubbed KOReader classes: name the id outright.
    p.getPluginId = function() return "wordladder" end
    return p, store
end

local function newScreen(plugin)
    local Screen = dofile(DIR .. "screen.lua")
    local s = setmetatable({ plugin = plugin }, { __index = Screen })
    s.buildLayout = function() end
    s.board_widget = Stub
    s:init()
    return s
end

-- The day DailySeed reports, for the next draws.
local function setDay(day)
    require("daily_seed").today = function() return day end
end


local function setDay(day)
    require("daily_seed").today = function() return day end
end

-- Types the next word of the board's solution, then Enter.
local function step(s)
    local b = s.board
    local w = b.solution_path[#b.chain + 1]
    for ch in w:gmatch(".") do s:onVirtualKey(ch) end
    s:onVirtualKey("↵")
end

local function finish(s)
    while not s.board:isSolved() do step(s) end
end

describe("Word Ladder Daily Challenge", function()
    local Board
    setup(function()
        setup_env()
        Board = dofile(DIR .. "board.lua")
    end)
    teardown(teardown_env)

    it("builds the same ladder all day, per language, 4 letters at Medium", function()
        setDay(2026343)
        local a = Board:new{ lang = "en", word_length = 5, difficulty = "hard" }
        a:newDailyGame()
        math.randomseed(4321)
        local b = Board:new{ lang = "en" }
        b:newDailyGame()
        assert.are.equal(a.start_word, b.start_word)
        assert.are.equal(a.end_word, b.end_word)
        assert.are.equal(2026343, a.daily)
        assert.are.equal(4, #a.start_word)
        assert.are.equal("medium", a.difficulty)
        local steps = #a.solution_path - 1
        assert.is_true(steps >= 4 and steps <= 5)
        local fr = Board:new{ lang = "fr" }
        fr:newDailyGame()
        assert.are.equal(4, #fr.start_word)
    end)

    it("changes from one day to the next", function()
        local seen, n = {}, 0
        for day = 2026343, 2026349 do
            setDay(day)
            local b = Board:new{ lang = "en" }
            b:newDailyGame()
            local key = b.start_word .. ">" .. b.end_word
            if not seen[key] then n = n + 1 end
            seen[key] = true
        end
        assert.is_true(n >= 6, "a week of daily ladders should hardly repeat")
    end)

    it("today's challenge resumes where it was after another game", function()
        koreader("en")
        setDay(2026343)
        local p = newPlugin()
        local s = newScreen(p)
        s:onDailyGame()
        local start, goal = s.board.start_word, s.board.end_word
        step(s)
        assert.are.equal(2, #s.board.chain)
        s:onNewPuzzle()
        assert.is_nil(s.board.daily)
        s:onDailyGame()
        assert.are.equal(start, s.board.start_word)
        assert.are.equal(goal, s.board.end_word)
        assert.are.equal(2, #s.board.chain)
        koreader("fr")
        s:onDailyGame()
        assert.are.equal("fr", s.board.lang)
        assert.are.equal(1, #s.board.chain)
    end)

    it("a new game after the challenge goes back to the player's length and level", function()
        koreader("en")
        setDay(2026343)
        local p, store = newPlugin()
        store.word_length, store.difficulty = 3, "easy"
        local s = newScreen(p)
        s:onDailyGame()
        assert.are.equal(4, s.board.word_length)
        s:onNewPuzzle()
        assert.are.equal(3, s.board.word_length)
        assert.are.equal("easy", s.board.difficulty)
    end)

    it("a daily ladder completed is that day's Daily Challenge for the Dashboard", function()
        koreader("en")
        setDay(2026343)
        local PuzzleStats = require("puzzle_stats")
        local s = newScreen((newPlugin()))
        s:onDailyGame()
        PuzzleStats.observe(s)
        finish(s)
        local rec = s:solveRecord()
        assert.are.equal(PuzzleStats.dayOfSeed(2026343), rec.daily)
        assert.is_false(rec.assisted)
        stats_rows = {}
        PuzzleStats.observe(s)
        assert.are.equal(PuzzleStats.dayOfSeed(2026343), stats_rows.wordladder.daily_day)
    end)

    it("a daily ladder done with a hint is assisted; a regular one is no daily", function()
        koreader("en")
        setDay(2026343)
        local s = newScreen((newPlugin()))
        s:onDailyGame()
        s:onHint()
        finish(s)
        assert.is_true(s:solveRecord().assisted)
        s:onNewPuzzle()
        finish(s)
        assert.is_false(s:solveRecord().daily)
    end)
end)
