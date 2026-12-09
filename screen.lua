local _dir = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"
local function lrequire(name)
    local key = _dir .. name
    if not package.loaded[key] then
        package.loaded[key] = assert(loadfile(_dir .. name .. ".lua"))()
    end
    return package.loaded[key]
end

local Device          = require("device")
local FrameContainer  = require("ui/widget/container/framecontainer")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan  = require("ui/widget/horizontalspan")
local Size            = require("ui/size")
local UIManager       = require("ui/uimanager")
local VerticalGroup   = require("ui/widget/verticalgroup")
local VerticalSpan    = require("ui/widget/verticalspan")
local _               = require("i18n")
local T               = require("ffi/util").template

local DailySeed            = require("daily_seed")
local PuzzleStats          = require("puzzle_stats")
local ScreenBase           = require("screen_base")
local MenuHelper           = require("menu_helper")
local KeyboardWidget        = lrequire("common/keyboard_widget")
local WordLadderBoard       = lrequire("board")
local WordLadderBoardWidget = lrequire("board_widget")

local DeviceScreen = Device.screen

-- ---------------------------------------------------------------------------
-- WordLadderScreen
-- ---------------------------------------------------------------------------

local GAME_RULES_EN = _([[
Word Ladder — Rules

Change the start word into the target word, one step at a time.

Each step must:
• Change exactly one letter.
• Still be a real word.

Use the on-screen keyboard to enter each next word. Press ↵ to submit, ⌫ to delete.
Use "Hint" to reveal the next word on a shortest solution path, or "Undo" to take back your last step.

Daily Challenge: the same 4-letter Medium ladder for everyone today (in the game's language).
]])

local GAME_RULES_FR = [[
Mot en Échelle — Règles

Transformez le mot de départ en mot cible, une étape à la fois.

Chaque étape doit :
• Changer exactement une lettre.
• Rester un mot valide.

Utilisez le clavier à l'écran pour saisir chaque mot suivant. Appuyez sur ↵ pour valider, sur ⌫ pour effacer.
Utilisez "Indice" pour révéler le mot suivant d'une solution optimale, ou "Annuler" pour revenir en arrière.

Défi du jour : la même échelle de 4 lettres, niveau Moyen, pour tout le monde aujourd'hui (dans la langue du jeu).
]]

-- A wider landscape side panel than the fleet default: the keyboard is the
-- whole control, and its ten keys a row need the width (common/screen_base).
local WordLadderScreen = ScreenBase:extend{
    landscape_controls_ratio = 0.5,
}

local WORD_LENGTH_LABELS = { [3] = "3", [4] = "4", [5] = "5" }
local DIFFICULTY_LABELS  = { easy = _("Easy"), medium = _("Medium"), hard = _("Hard") }
local DIFFICULTY_ORDER   = { "easy", "medium", "hard" }

function WordLadderScreen:init()
    local state       = self.plugin:loadState()
    local word_length = self.plugin:getSetting("word_length", WordLadderBoard.DEFAULT_WORD_LENGTH)
    local difficulty  = self.plugin:getSetting("difficulty", WordLadderBoard.DEFAULT_DIFFICULTY)
    local lang         = self.plugin:getLang({ "fr", "en" })
    self.board = WordLadderBoard:new{ word_length = word_length, difficulty = difficulty, lang = lang }
    if not self.board:load(state) then
        self.board:newPuzzle()
    end
    ScreenBase.init(self)
end

function WordLadderScreen:serializeState()
    return self.board:serialize()
end

-- Saves the game. A Daily Challenge is also kept apart ("daily_state"), so
-- that starting another game and coming back to today's challenge resumes
-- it instead of dealing it again.
function WordLadderScreen:_save()
    local data = self.board:serialize()
    self.plugin:saveState(data)
    if self.board.daily then self.plugin:saveSetting("daily_state", data) end
end

function WordLadderScreen:buildLayout()
    local is_landscape = self:isLandscape()

    local title_bar = self:buildTitleBar(_("Word Ladder"), function()
        return {
            { text = _("New game"),             callback = function() self:onNewPuzzle() end },
            self:makeDailyButtonConfig(),
            { text = self:_difficultyLabel(),   callback = function() self:openDifficultyMenu() end },
            { text = self:_langLabel(),         callback = function() self:openLangMenu() end },
            { text = self:_wordLengthLabel(),   callback = function() self:openWordLengthMenu() end },
            self:makeRulesButtonConfig(GAME_RULES_EN, GAME_RULES_FR),
        }
    end)

    local controls_w = self:getControlsWidth()
    self.status_text:setMaxWidth(controls_w)
    self.keyboard_widget = KeyboardWidget.build{
        width      = controls_w,
        key_height = DeviceScreen:scaleBySize(52),
        backspace  = true,
        enter      = true,
        onKey      = function(k) self:onVirtualKey(k) end,
    }
    local controls = VerticalGroup:new{
        align = "center",
        self.status_text,
        VerticalSpan:new{ width = Size.span.vertical_large },
        self.keyboard_widget,
        VerticalSpan:new{ width = Size.span.vertical_default },
        self:buildActionBar({
            { text = _("Hint"), callback = function() self:onHint() end },
            { text = _("Undo"), callback = function() self:onUndo() end },
        }),
    }

    local frame_pad   = Size.padding.default
    local frame_extra = 2 * (frame_pad + Size.border.window)
    local budget_w, budget_h = self:getBoardBudget(title_bar, controls)
    self.board_widget = WordLadderBoardWidget:new{
        board  = self.board,
        width  = math.max(budget_w - frame_extra, 100),
        height = math.max(budget_h - frame_extra, 120),
    }

    local board_frame = FrameContainer:new{
        padding = frame_pad,
        margin  = 0,
        self.board_widget,
    }

    if is_landscape then
        local content = HorizontalGroup:new{
            align = "center",
            board_frame,
            HorizontalSpan:new{ width = self:getGutter() },
            controls,
        }
        self:buildLandscapeLayout(title_bar, content)
    else
        self:buildPortraitLayout(title_bar, board_frame,
            VerticalGroup:new{ align = "center", controls, VerticalSpan:new{ width = self:getGutter() } })
    end
    self:updateStatus()
end

-- Records (game-common's puzzle_stats.lua): ladders the player completed
-- without a hint, per level; a Daily Challenge completed is reported to the
-- Dashboard. New ladders start from several menus, not onNewGame: the start
-- and end words tell one from the next.
function WordLadderScreen:solveRecord()
    local b = self.board
    if not b:isSolved() then return nil end
    return {
        level    = b.difficulty,
        assisted = (b.hints_used or 0) > 0,
        daily    = b.daily and PuzzleStats.dayOfSeed(b.daily) or false,
    }
end

function WordLadderScreen:puzzleKey()
    local b = self.board
    return tostring(b.lang) .. ":" .. tostring(b.start_word) .. ">" .. tostring(b.end_word)
end

-- Every move that can end or reopen the round (submit, Undo, new puzzle)
-- rebuilds the layout, so the bar follows without a refreshActionBar call.
function WordLadderScreen:isRoundOver()
    return self.board:isSolved()
end

function WordLadderScreen:getRoundOverButtons()
    return { { text = _("New game"), callback = function() self:onNewPuzzle() end } }
end

function WordLadderScreen:onVirtualKey(key)
    if key == "↵" then
        local result = self.board:submit()
        if result == "invalid_length" then
            self:updateStatus(_("Not enough letters!"))
            return
        elseif result == "not_one_letter_diff" then
            self:updateStatus(_("Change exactly one letter!"))
            return
        elseif result == "not_in_dictionary" then
            self:updateStatus(_("Not a real word!"))
            return
        elseif result == "already_used" then
            self:updateStatus(_("Already used that word!"))
            return
        end
        self:buildLayout()
        UIManager:setDirty(self, function() return "ui", self.dimen end)
        self:_save()
    elseif key == "⌫" then
        self.board:deleteLetter()
        self.board_widget:refresh()
        self:updateStatus()
    else
        self.board:typeLetter(key)
        self.board_widget:refresh()
        self:updateStatus()
    end
end

-- The player's length and level (a Daily Challenge left on the board has
-- its own).
function WordLadderScreen:_lengthSetting()
    return self.plugin:getSetting("word_length", WordLadderBoard.DEFAULT_WORD_LENGTH)
end

function WordLadderScreen:_difficultySetting()
    return self.plugin:getSetting("difficulty", WordLadderBoard.DEFAULT_DIFFICULTY)
end

function WordLadderScreen:onNewPuzzle()
    self.board:newPuzzle(self:_lengthSetting(), self:_difficultySetting())
    self:_save()
    self:buildLayout()
    UIManager:setDirty(self, function() return "ui", self.dimen end)
end

-- Today's ladder in the game's language (WordLadderBoard:newDailyGame).
-- Today's challenge already played -- on screen, or put aside by a game
-- started since -- is resumed where it was, never dealt again.
function WordLadderScreen:onDailyGame()
    local lang  = self.plugin:getLang({ "fr", "en" })
    local today = DailySeed.today()
    local board = self.board
    if not (board.daily == today and board.lang == lang) then
        self:newPuzzle()  -- records: another puzzle than the one on screen
        local wins  = board.wins  -- the running count is today's, not the save's
        local saved = self.plugin:getSetting("daily_state")
        if not (type(saved) == "table" and tonumber(saved.daily) == today
                and saved.lang == lang and board:load(saved)) then
            board.lang = lang
            board:newDailyGame()
        end
        board.wins = wins
        self:_save()
    end
    self:buildLayout()
    UIManager:setDirty(self, function() return "ui", self.dimen end)
end

function WordLadderScreen:onHint()
    local hint = self.board:getHint()
    if hint then
        self:updateStatus(T(_("Hint: %1"), hint:upper()))
    else
        self:updateStatus(_("No hint available."))
    end
    self:_save()
end

function WordLadderScreen:onUndo()
    local ok = self.board:undoLastWord()
    self:buildLayout()
    UIManager:setDirty(self, function() return "ui", self.dimen end)
    if ok then
        self:updateStatus(_("Last word undone."))
    else
        self:updateStatus(_("Nothing to undo."))
    end
    self:_save()
end

function WordLadderScreen:openLangMenu()
    local items = {
        { id = "en", text = _("English") },
        { id = "fr", text = _("Français") },
    }
    MenuHelper.openPickerMenu{
        title      = _("Language"),
        items      = items,
        current_id = self.plugin:getLang({ "fr", "en" }),
        parent     = self,
        on_select  = function(lang)
            self.plugin:setLang(lang)
            self.board = WordLadderBoard:new{ word_length = self:_lengthSetting(), difficulty = self:_difficultySetting(), lang = lang }
            self.board:newPuzzle()
            self:_save()
            self:buildLayout()
            UIManager:setDirty(self, function() return "ui", self.dimen end)
        end,
    }
end

function WordLadderScreen:openWordLengthMenu()
    local items = {}
    local suffix = _(" letters")
    for _, len in ipairs(WordLadderBoard.WORD_LENGTHS) do
        items[#items + 1] = { id = len, text = WORD_LENGTH_LABELS[len] .. suffix }
    end
    MenuHelper.openPickerMenu{
        title      = _("Length"),
        items      = items,
        current_id = self:_lengthSetting(),
        parent     = self,
        on_select  = function(len)
            self.plugin:saveSetting("word_length", len)
            self.board = WordLadderBoard:new{ word_length = len, difficulty = self:_difficultySetting(), lang = self.board.lang }
            self.board:newPuzzle()
            self:_save()
            self:buildLayout()
            UIManager:setDirty(self, function() return "ui", self.dimen end)
        end,
    }
end

function WordLadderScreen:openDifficultyMenu()
    local items = {}
    for _, id in ipairs(DIFFICULTY_ORDER) do
        items[#items + 1] = { id = id, text = DIFFICULTY_LABELS[id] }
    end
    MenuHelper.openPickerMenu{
        title      = _("Difficulty"),
        items      = items,
        current_id = self:_difficultySetting(),
        parent     = self,
        on_select  = function(id)
            self.plugin:saveSetting("difficulty", id)
            self.board:newPuzzle(self:_lengthSetting(), id)
            self:_save()
            self:buildLayout()
            UIManager:setDirty(self, function() return "ui", self.dimen end)
        end,
    }
end

function WordLadderScreen:updateStatus(msg)
    local status
    if msg then
        status = msg
    elseif self.board.status == "won" then
        status = T(_("Solved in %1 steps! Wins: %2"), #self.board.chain - 1, self.board.wins)
    elseif self.board.status == "no_puzzle" then
        status = _("No puzzle available for this word length.")
    else
        -- The board already shows the target and every word so far; the
        -- line stays short enough for the landscape side panel.
        status = self:joinStatus(
            self.board.daily and _("Daily Challenge") or DIFFICULTY_LABELS[self.board.difficulty],
            T(_("Steps: %1"), #self.board.chain - 1))
    end
    ScreenBase.updateStatus(self, status)
end

function WordLadderScreen:_langLabel()
    local lang = self.plugin:getLang({ "fr", "en" })
    return T(_("Language: %1"), lang == "fr" and "FR" or "EN")
end

function WordLadderScreen:_wordLengthLabel()
    return T(_("Length: %1"), self:_lengthSetting())
end

function WordLadderScreen:_difficultyLabel()
    return T(_("Difficulty: %1"), DIFFICULTY_LABELS[self:_difficultySetting()])
end

-- The word lists are only needed while a game is open: drop them when the
-- screen closes (the next game reads its language's list again).
function WordLadderScreen:onCloseWidget()
    WordLadderBoard.release()
end

return WordLadderScreen
