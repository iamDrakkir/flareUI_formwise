-- The FlareUI module: Formwise's predicted Energy and Rage as extra rows at the bottom of FlareUI's
-- player frame (which grows to hold them), plus the shift icons as their own Edit Mode frame.
-- Settings live in the FlareUI profile at profile.formwise (so FlareUI's profiles, copies and resets
-- carry them); the Furor override is per character (FlareUI_FormwiseCharDB), as in Formwise.
-- Values may be secret in combat: they only reach StatusBar:SetValue/SetMinMaxValues and
-- string.format, as in Formwise's Bars.lua.
--
-- How the frame "grows" without touching FlareUI's files: the rows sit on a panel hung under the
-- player frame, FlareUI's own border frame (f.Border) is stretched over frame + panel, and FlareUI's
-- below-the-frame offset (UFRing.PlateDrop, which its cast bar and auras already honour) is raised by
-- the panel's height. The player frame is secure, so all of this happens out of combat only; the row
-- count follows the form out of combat; in combat only what each row shows changes (see RES_ORDER).
local _, ns = ...
local Compat = ns.Compat
local Model, Player, T = ns.Model, ns.Player, ns.Tracker

--------------------------------------------------
-- SETTINGS STORE (also used by Settings.lua)
--------------------------------------------------
ns.DEFAULTS = {
    enabled = true,
    textMode = "value", -- "value", "currentMax" or "none"
    mana = { enabled = true },
    markers = { enabled = true },
    energy = { enabled = true },
    rage = { enabled = true },
    icons = { enabled = true, size = 24, spacing = 2, bear = true, cat = true, travel = true, moonkin = true,
        follow = true }, -- follow: fade and hide with the player frame
    layouts = {},
}

local function fill(target, defaults)
    for k, v in pairs(defaults) do
        if type(v) == "table" then
            if type(target[k]) ~= "table" then target[k] = {} end
            fill(target[k], v)
        elseif target[k] == nil then
            target[k] = v
        end
    end
    return target
end

-- Section resets read FlareUI's defaults table, so ours goes in it too.
if Compat.ok then
    local d = Compat.F.defaults
    if type(d) == "table" and type(d.profile) == "table" and d.profile.formwise == nil then
        d.profile.formwise = fill({}, ns.DEFAULTS)
    end
end

-- The profile's Formwise table, filled with defaults; nil before FlareUI's database exists.
function ns.Profile()
    local db = Compat.F and Compat.F.db
    local p = db and db.profile
    if not p then return nil end
    if type(p.formwise) ~= "table" then p.formwise = {} end
    return fill(p.formwise, ns.DEFAULTS)
end

if not Compat.ok then return end

local F, K, LEM = Compat.F, Compat.K, Compat.LEM
local M = {}
ns.Module = M
-- FlareUI starts every module in F.modules at login; profile["formwise"].enabled == false skips it.
F.modules.Formwise = M

--------------------------------------------------
-- CONSTANTS
--------------------------------------------------
local PLAYER_FRAME = "FlareUI_UF_Player"
local BORDER = "FlareUI Thin" -- for the panel's own border (Forever Style's plate only)
local CHANCE_ALPHA = 0.35     -- Furor's chance-based Rage, drawn faint
local NEVER = 1e9
local DEFAULT_ROW_HEIGHT = 8
local BARS = {
    mana = { token = "MANA", power = Player.MANA, fallback = { 0, 0.44, 0.87 } },
    energy = { token = "ENERGY", power = Player.ENERGY, fallback = { 1, 1, 0 } },
    rage = { token = "RAGE", power = Player.RAGE, fallback = { 1, 0, 0 } },
}
-- The rows under the power bar show the resources the power bar doesn't: in caster form Energy and
-- Rage, in Cat Form Mana and Rage, in Bear Form Mana and Energy. So there are never more than two,
-- and the count doesn't change with the form (the frame can't grow in combat).
local RES_ORDER = { "mana", "energy", "rage" }
local KIND_RES = { caster = "mana", cat = "energy", bear = "rage" }
local MAX_ROWS = 2
local FSR_SECONDS = 5
local FSR_SPARK = "Interface\\CastingBar\\UI-CastingBar-Spark"
local ICONS_DEFAULT = { point = "CENTER", x = 0, y = -252 }
local SHIFT_FORMS = { "bear", "cat", "travel", "moonkin" }
local SHIFT_ICON = {
    bear = "Interface\\Icons\\Ability_Racial_BearForm",
    cat = "Interface\\Icons\\Ability_Druid_CatForm",
    travel = "Interface\\Icons\\Ability_Druid_TravelForm",
    moonkin = "Interface\\Icons\\Spell_Nature_ForceOfNature",
}
local LAYER_HEADROOM, LAYER_CAP = 2, 20
local FALLBACK_FONT = { face = "Friz Quadrata TT", size = 12, flags = "OUTLINE" }

local panel        -- the frame hung under the player frame
local rows = {}    -- "energy", "rage" -> row
local icons        -- the shift icons' frame
local drop = 0     -- how far the panel reaches below the player frame
local pendingLayout

local function PlayerFrame() return _G[PLAYER_FRAME] end
local function Cfg(key) local p = ns.Profile() return p and p[key] end

--------------------------------------------------
-- LOOK (FlareUI's)
--------------------------------------------------
local function BarColor(key)
    local info = BARS[key]
    local ok, r, g, b = pcall(F.PowerColor, info.token, info.power)
    if ok and r then return r, g, b end
    return unpack(info.fallback)
end

-- The player frame's Power Text font, so the rows read like the power bar above them
local function BarFont()
    if type(K.Font) == "function" then
        local ok, font = pcall(K.Font, "player", "power")
        if ok and type(font) == "table" then return font end
    end
    return FALLBACK_FONT
end

local function ValueText(value, max)
    local p = ns.Profile()
    if p and p.textMode == "currentMax" then return string.format("%d / %d", value, max) end
    return string.format("%d", value)
end
local function TextOn()
    local p = ns.Profile()
    return p and p.textMode ~= "none"
end

local function NewStatusBar(parent, level)
    local bar = CreateFrame("StatusBar", nil, parent)
    bar:SetFrameLevel(level)
    bar:SetMinMaxValues(0, 1)
    bar:SetValue(0)
    return bar
end

local function PlaceText(fs, row)
    fs:ClearAllPoints()
    fs:SetPoint("RIGHT", row, "RIGHT", -(K.TEXT_INSET or 4), 0)
    fs:SetJustifyH("RIGHT")
end

--------------------------------------------------
-- ROWS
--------------------------------------------------
local function CreateRow(key)
    local h = CreateFrame("Frame", nil, panel)
    h.key = key
    local level = panel:GetFrameLevel()
    -- the empty bar (Background Opacity), Furor's chance, the fill, and a secret base's parts
    h.Bg = K.CreateBar(h, level + 1)
    h.Bg:SetAllPoints()
    h.Possible = NewStatusBar(h, level + 2)
    h.Possible:SetAllPoints()
    h.Possible:SetAlpha(CHANCE_ALPHA)
    h.Fill = NewStatusBar(h, level + 3)
    h.Fill:SetAllPoints()
    h.Clip = CreateFrame("Frame", nil, h)
    h.Clip:SetFrameLevel(level + 3)
    h.Clip:SetClipsChildren(true)
    h.Clip:SetPoint("TOPLEFT")
    h.Clip:SetPoint("BOTTOMLEFT")
    h.Base = NewStatusBar(h.Clip, level + 3)
    h.Base:SetPoint("TOPLEFT", h.Clip, "TOPLEFT")
    h.Base:SetPoint("BOTTOMLEFT", h.Clip, "BOTTOMLEFT")
    h.Gain = NewStatusBar(h.Clip, level + 3)
    h.Gain:SetValue(1)
    h.Gain:SetPoint("TOPLEFT", h.Base:GetStatusBarTexture(), "TOPRIGHT")
    h.Gain:SetPoint("BOTTOMLEFT", h.Base:GetStatusBarTexture(), "BOTTOMRIGHT")
    -- text and the dividing line above the player frame's border (FlareUI puts its texts there too)
    h.Overlay = CreateFrame("Frame", nil, h)
    h.Overlay:SetAllPoints()
    h.Separator = h.Overlay:CreateTexture(nil, "ARTWORK")
    h.Separator:SetTexture(K.SEPARATOR_TEXTURE or "Interface\\Common\\UI-TooltipDivider-Transparent")
    h.Separator:SetVertexColor(1, 1, 1, 1)
    h.Text = h.Overlay:CreateFontString(nil, "OVERLAY")
    h.Text:SetWordWrap(false)
    -- stands in for the text while the stored Energy is secret (ShowEnergy)
    h.Number = CreateFrame("Frame", nil, h.Overlay)
    h.Number:SetAllPoints()
    h.Number.steps = {}
    h.Number:Hide()
    -- the five-second rule's spark, on whichever row shows Mana (as FlareUI's on its power bar)
    h.SparkHolder = CreateFrame("Frame", nil, h)
    h.SparkHolder:SetAllPoints()
    h.SparkHolder:SetFrameLevel(level + 5)
    h.SparkHolder:Hide()
    h.Spark = h.SparkHolder:CreateTexture(nil, "OVERLAY")
    h.Spark:SetTexture(FSR_SPARK)
    h.Spark:SetBlendMode("ADD")
    h.SparkHolder:SetScript("OnUpdate", function(self)
        local part
        if F.EditPreviewing() then
            part = 0.4
        else
            local elapsed = T.manaSpentAt and GetTime() - T.manaSpentAt
            if not elapsed or elapsed >= FSR_SECONDS then self:Hide() return end
            part = elapsed / FSR_SECONDS
        end
        h.Spark:SetPoint("CENTER", h, "LEFT", (h.width or 0) * part, 0)
    end)
    return h
end

-- Which resource a row shows; its colour follows
local function SetRowKey(h, key)
    if h.key == key and h.colored then return end
    h.key, h.colored = key, true
    local r, g, b = BarColor(key)
    for _, bar in ipairs({ h.Possible, h.Fill, h.Base, h.Gain }) do bar:SetStatusBarColor(r, g, b) end
end

-- texture, colours, font and text level, taken from the player frame's power bar
local function StyleRow(h, f, width)
    local texture
    local power = f and f.Power
    if power and power.GetStatusBarTexture and power:GetStatusBarTexture() then
        texture = power:GetStatusBarTexture():GetTexture()
    end
    texture = texture or K.GetBarTexture(nil)
    h.Bg:SetStatusBarTexture(texture)
    h.Bg.bg:SetTexture(texture)
    if power and power.bg then
        local br, bg, bb, ba = power.bg:GetVertexColor()
        h.Bg.bg:SetVertexColor(br, bg, bb, ba)
        h.Bg.bg:SetAlpha(power.bg:GetAlpha())
    else
        K.SetBarBackground(h.Bg, nil)
    end
    for _, bar in ipairs({ h.Possible, h.Fill, h.Base, h.Gain }) do
        bar:SetStatusBarTexture(texture)
    end
    h.colored = nil -- SetRowKey colours it again
    h.Spark:SetSize(math.max(h:GetHeight(), 8), math.max(h:GetHeight() * 2.2, 18))
    h.Clip:SetHeight(h:GetHeight())
    h.width = width
    local border = f and f.Border
    h.Overlay:SetFrameLevel(math.max(panel:GetFrameLevel() + 4, (border and border:GetFrameLevel() or 0) + 1))

    local font = BarFont()
    K.ApplyFont(h.Text, font)
    PlaceText(h.Text, h)
    for _, step in pairs(h.Number.steps) do
        if step.text then K.ApplyFont(step.text, font) end
    end
    h.Text:SetShown(TextOn())
end

local function PlainFill(h, value, max)
    h.Fill:SetMinMaxValues(0, max)
    h.Fill:SetValue(value)
    h.Fill:Show()
    h.Clip:Hide()
end

local function ShowLive(h, value, max)
    PlainFill(h, value, max)
    h.Possible:Hide()
    h.Number:Hide()
    h.Text:SetText(ValueText(value, max))
end

local function ShowRage(h, rage, max)
    PlainFill(h, rage.guaranteed, max)
    h.Possible:SetShown(rage.possible > rage.guaranteed)
    h.Possible:SetMinMaxValues(0, max)
    h.Possible:SetValue(rage.possible)
    h.Number:Hide()
    h.Text:SetText(ValueText(rage.guaranteed, max))
end

-- A secret base can't be added to, so its number is drawn by steps, one per Energy value: an
-- invisible StatusBar that fills once the base reaches the value's least base, and the value's text
-- in a window from the next step's fill end to this one's (Formwise Bars.lua).
local function NumberStep(h, value)
    local steps = h.Number.steps
    if not steps[value + 1] then
        local threshold = NewStatusBar(h.Number, h.Number:GetFrameLevel())
        threshold:SetAllPoints(h)
        threshold:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
        threshold:GetStatusBarTexture():SetAlpha(0)
        steps[value + 1] = { threshold = threshold }
    end
    return steps[value + 1]
end

local function NumberWindow(h, value, max)
    local step, above = NumberStep(h, value), NumberStep(h, value + 1)
    if not step.window then
        step.window = CreateFrame("Frame", nil, h.Number)
        step.window:SetClipsChildren(true)
        step.window:SetPoint("TOPLEFT", above.threshold:GetStatusBarTexture(), "TOPRIGHT")
        step.window:SetPoint("BOTTOMRIGHT", step.threshold:GetStatusBarTexture(), "BOTTOMRIGHT")
        step.text = step.window:CreateFontString(nil, "OVERLAY")
        K.ApplyFont(step.text, BarFont())
        PlaceText(step.text, h)
    end
    step.text:SetText(ValueText(value, max))
    return step.window
end

local function ShowNumber(h, prediction, max)
    local exact = prediction.value ~= nil
    h.Text:SetText(exact and ValueText(prediction.value, max) or "")
    h.Number:SetShown(not exact and TextOn())
    if not h.Number:IsShown() then return end
    for value = 0, math.max(prediction.cap + 1, #h.Number.steps - 1) do
        local step = NumberStep(h, value)
        local least = Model.LeastBase(prediction, value) or NEVER
        step.threshold:SetMinMaxValues(least - 1, least)
        step.threshold:SetValue(prediction.base)
        if value <= prediction.cap then
            NumberWindow(h, value, max):Show()
        elseif step.window then
            step.window:Hide()
        end
    end
end

local function ShowEnergy(h, prediction, max)
    h.Possible:Hide()
    ShowNumber(h, prediction, max)
    if prediction.value then
        PlainFill(h, prediction.value, max)
        return
    end
    local width = h.width or 200
    h.Fill:Hide()
    h.Clip:SetWidth(math.max(1, width * prediction.cap / max))
    h.Clip:Show()
    h.Base:SetWidth(width)
    h.Base:SetMinMaxValues(0, max / prediction.fraction)
    h.Base:SetValue(prediction.base)
    local gainWidth = width * prediction.gain / max
    h.Gain:SetShown(gainWidth > 0)
    h.Gain:SetWidth(math.max(gainWidth, 1))
end

--------------------------------------------------
-- COST MARKS: on a Mana bar (the player frame's power bar in caster form, our Mana row in a form), a
-- tick where Mana pays for a shift (Cat and Bear Form cost the same; the dearer one if not). Mana may
-- be secret, so the tick isn't
-- coloured by comparing: it is a thin StatusBar that fills (lights up) once Mana reaches the cost,
-- over a dim copy of itself.
--------------------------------------------------
local MARK_FORMS = { "cat", "bear" }
local MARK_COLOR = { 1, 1, 1 }
local MARK_WIDTH = 1
local MARK_DIM = 0.35

local function CreateMark(holder)
    local m = CreateFrame("Frame", nil, holder)
    m:SetFrameLevel(holder:GetFrameLevel())
    m:SetWidth(MARK_WIDTH + 2)
    -- a dark edge so the tick reads on any fill
    m.Edge = m:CreateTexture(nil, "BACKGROUND")
    m.Edge:SetAllPoints()
    m.Edge:SetColorTexture(0, 0, 0, 0.5)
    local r, g, b = unpack(MARK_COLOR)
    m.Dim = m:CreateTexture(nil, "ARTWORK")
    m.Dim:SetPoint("TOPLEFT", 1, 0)
    m.Dim:SetPoint("BOTTOMRIGHT", -1, 0)
    m.Dim:SetColorTexture(r, g, b, MARK_DIM)
    m.Lit = CreateFrame("StatusBar", nil, m)
    m.Lit:SetFrameLevel(m:GetFrameLevel() + 1)
    m.Lit:SetAllPoints(m.Dim)
    m.Lit:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
    m.Lit:SetStatusBarColor(r, g, b, 1)
    m.Lit:SetMinMaxValues(0, 1)
    m.Lit:SetValue(0)
    return m
end

-- The marks' holder on a bar, made on first use; level: above the bar's fill
local function MarkHolder(bar, level)
    if not bar.fwMarks then
        local holder = CreateFrame("Frame", nil, bar)
        holder:SetAllPoints(bar)
        holder.marks = { shift = CreateMark(holder) }
        bar.fwMarks = holder
    end
    bar.fwMarks:SetFrameLevel(level)
    for _, m in pairs(bar.fwMarks.marks) do
        m:SetFrameLevel(level)
        m.Lit:SetFrameLevel(level + 1)
    end
    return bar.fwMarks
end

local function MarksOn()
    local cfg = Cfg("markers")
    return cfg and cfg.enabled
end

-- The Mana a shift into the form costs from here (nil: no mark). In Cat Form, Cat's mark is
-- Shifting Power's cost; otherwise the current form gets none.
local function MarkCost(form)
    local cost, override = T:ShiftCostAndIcon(form)
    if T.kind == form and not override then return nil end
    if form == "cat" and T.knowsCat == false then return nil end
    if form == "bear" and T.bearForm == false then return nil end
    return cost
end

-- Places and lights a bar's mark; costs: { shift = Mana } (plain), max: the bar's max (plain)
local function ShowMarks(holder, costs, mana, max)
    local bar = holder:GetParent()
    local width = Player.Plain(bar:GetWidth())
    local reverse = bar.GetReverseFill and bar:GetReverseFill()
    local height = Player.Plain(bar:GetHeight()) or 8
    for form, m in pairs(holder.marks) do
        local cost = costs[form]
        local shown = cost and cost > 0 and width and width > 0 and max and max > 0 and cost < max
        m:SetShown(shown and true or false)
        if shown then
            local x = width * cost / max
            if reverse then x = width - x end
            x = math.floor(x + 0.5)
            if m.x ~= x or m.h ~= height then
                m.x, m.h = x, height
                m:ClearAllPoints()
                m:SetPoint("CENTER", bar, "LEFT", x, 0)
                m:SetHeight(height)
            end
            m.Lit:SetMinMaxValues(cost - 1, cost)
            m.Lit:SetValue(mana)
        end
    end
    holder:Show()
end

local function HideMarks(bar)
    if bar and bar.fwMarks then bar.fwMarks:Hide() end
end

--------------------------------------------------
-- THE PANEL UNDER THE PLAYER FRAME
--------------------------------------------------
local function CreatePanel(f)
    panel = CreateFrame("Frame", "FlareUI_Formwise_PlayerBars", f)
    panel:SetFrameLevel(f:GetFrameLevel())
    -- Forever Style's plate draws no border on the frame, so there the panel brings its own
    panel.OwnBorder = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    panel.OwnBorder:SetAllPoints()
    panel.OwnBorder:SetFrameLevel(panel:GetFrameLevel() + 4)
    panel.OwnBorder:Hide()
    panel:Hide()
    for i = 1, MAX_ROWS do rows[i] = CreateRow(nil) end
end

-- A resource that may get a row: turned on, and its form known (Mana always)
local function ResOn(key)
    local cfg = Cfg(key)
    if not (cfg and cfg.enabled) then return false end
    if key == "energy" then return F.EditPreviewing() or T.knowsCat ~= false end
    if key == "rage" then return F.EditPreviewing() or T.bearForm ~= false end
    return true
end

-- The resources for the rows in a form, top to bottom
local function RowKeys(kind)
    local current, list = KIND_RES[kind or "caster"] or "mana", {}
    for _, key in ipairs(RES_ORDER) do
        if key ~= current and ResOn(key) then list[#list + 1] = key end
    end
    return list
end

-- Rows to make room for. Out of combat: the current form's (no empty row). The frame can't change in
-- combat, so a shift there keeps the rows it has until combat ends (Mana first if one is short).
-- Edit Mode: the most any form would show.
local laidCount = 0
local function RowCount()
    if not F.EditPreviewing() then return math.min(#RowKeys(T.kind), MAX_ROWS) end
    local most = #RowKeys("caster")
    if F.EditPreviewing() or T.knowsCat ~= false then most = math.max(most, #RowKeys("cat")) end
    if F.EditPreviewing() or T.bearForm ~= false then most = math.max(most, #RowKeys("bear")) end
    return math.min(most, MAX_ROWS)
end

-- Fills the laid-out rows for the current form (in combat too: only their contents change)
local function AssignRows()
    local keys = RowKeys(F.EditPreviewing() and "caster" or T.kind)
    for i = 1, MAX_ROWS do
        local h = rows[i]
        local key = h and h.laidOut and keys[i] or nil -- not false: SetShown(false ~= nil) shows it
        if h then
            h:SetShown(key ~= nil)
            if key then SetRowKey(h, key) end
        end
    end
end

-- FlareUI's own offset below the frame (Forever Style's second slot), without ours
local origDrop
local function BaseDrop(f)
    if not origDrop then return 0 end
    local ok, value = pcall(origDrop, f)
    return ok and type(value) == "number" and value or 0
end

local function RestoreBorder(f)
    if f.Border and f.fwStretched then
        f.Border:ClearAllPoints()
        f.Border:SetAllPoints(f)
        f.fwStretched = nil
    end
end

-- The bars' left and right insets in the player frame (portrait space included), from its power bar
local function Insets(f)
    local bar = (f.Power and f.Power:IsShown() and f.Power) or f.Health
    local fl, fr = Player.Plain(f:GetLeft()), Player.Plain(f:GetRight())
    local bl, br = bar and Player.Plain(bar:GetLeft()), bar and Player.Plain(bar:GetRight())
    if fl and fr and bl and br then return bl - fl, fr - br end
end

function M:LayoutPanel()
    local f = PlayerFrame()
    if not (f and panel) then return end
    if InCombatLockdown() then pendingLayout = true return end
    pendingLayout = false

    local shown = {}
    local count = RowCount()
    for i = 1, MAX_ROWS do
        rows[i].laidOut = i <= count
        laidCount = count
        if i <= count then shown[#shown + 1] = rows[i] else rows[i]:Hide() end
    end
    local inset = K.INSET or 4
    local left, right = Insets(f)
    if not left then
        -- not laid out yet (login): try again next frame
        self.retries = (self.retries or 0) + 1
        if not self.retry and self.retries <= 50 then
            self.retry = true
            C_Timer.After(0.1, function() self.retry = nil M:LayoutPanel() end)
        end
        left, right = inset, inset
    end
    local rowHeight = f.Power and f.Power:IsShown() and Player.Plain(f.Power:GetHeight())
    if not rowHeight or rowHeight < 3 then rowHeight = DEFAULT_ROW_HEIGHT end
    local width = (Player.Plain(f:GetWidth()) or 220) - left - right

    local newDrop = 0
    panel:ClearAllPoints()
    if #shown == 0 then
        panel:Hide()
        RestoreBorder(f)
    else
        local plate = not (f.Border and f.Border:IsShown())
        local top
        if plate then
            -- a bordered box of its own under the plate (and its second slot)
            local gap = BaseDrop(f) + 2
            local height = #shown * rowHeight + 2 * inset
            panel:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 0, -gap)
            panel:SetPoint("TOPRIGHT", f, "BOTTOMRIGHT", 0, -gap)
            panel:SetHeight(height)
            K.ApplyBorderStyle(panel.OwnBorder, K.GetBorderFile(BORDER), height)
            panel.OwnBorder:Show()
            RestoreBorder(f)
            top, left, right = -inset, inset, inset
            width = (Player.Plain(f:GetWidth()) or 220) - 2 * inset
            newDrop = gap + height
        else
            -- the frame's own bottom padding becomes the panel's: the rows start where the frame's
            -- lowest bar ends, and the frame's border is stretched around both
            local height = #shown * rowHeight + inset
            panel:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 0, inset)
            panel:SetPoint("TOPRIGHT", f, "BOTTOMRIGHT", 0, inset)
            panel:SetHeight(height)
            panel.OwnBorder:Hide()
            f.Border:ClearAllPoints()
            f.Border:SetPoint("TOPLEFT", f, "TOPLEFT")
            f.Border:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT")
            f.fwStretched = true
            top = 0
            newDrop = height - inset
        end
        for i, h in ipairs(shown) do
            local y = top - (i - 1) * rowHeight
            h:ClearAllPoints()
            h:SetPoint("TOPLEFT", panel, "TOPLEFT", left, y)
            h:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -right, y)
            h:SetHeight(rowHeight)
            StyleRow(h, f, width)
            -- the dividing line on each row's top edge, as between FlareUI's health and power bars
            local sepHeight = K.SEPARATOR_HEIGHT or 2
            h.Separator:ClearAllPoints()
            h.Separator:SetPoint("TOPLEFT", h, "TOPLEFT", 0, sepHeight / 2)
            h.Separator:SetPoint("TOPRIGHT", h, "TOPRIGHT", 0, sepHeight / 2)
            h.Separator:SetHeight(sepHeight)
            h.Separator:SetShown(not (plate and i == 1))
        end
        panel:Show()
    end
    AssignRows()

    -- the cast bar and auras under the frame make room (they read UFRing.PlateDrop)
    if newDrop ~= drop then
        drop = newDrop
        if not self.refreshing and F.UnitFrames and F.UnitFrames.Refresh then
            self.refreshing = true
            pcall(F.UnitFrames.Refresh, F.UnitFrames)
            self.refreshing = false
        end
    end
end

-- UFRing.PlateDrop(frame): how far FlareUI's below-the-frame things (cast bar, auras) step down.
-- Wrapped, never replaced: the player frame gets the panel's height on top of FlareUI's own.
local function HookDrop()
    local R = F.UFRing
    if not (R and type(R.PlateDrop) == "function") or R.fwDropWrapped then return end
    origDrop = R.PlateDrop
    R.PlateDrop = function(frame, ...)
        local base = origDrop(frame, ...) or 0
        if drop > 0 and frame == PlayerFrame() then return base + drop end
        return base
    end
    R.fwDropWrapped = true
end

--------------------------------------------------
-- SHIFT ICONS: for each form, how many shifts your Mana pays for. Mana may be secret, so it is never
-- divided: a layer per count, each a StatusBar whose fill is the icon, full once Mana reaches that
-- many shifts' cost (Formwise Bars.lua).
--------------------------------------------------
local function IconFont(size)
    local font = BarFont()
    return { face = font.face, size = math.max(6, math.floor(size * 0.6)), flags = "OUTLINE",
        enableShadow = font.enableShadow, shadowX = font.shadowX, shadowY = font.shadowY }
end

local function ShiftLayer(slot, shifts)
    local layer = slot.layers[shifts + 1]
    if not layer then
        layer = CreateFrame("StatusBar", nil, slot)
        layer:SetAllPoints()
        layer:SetFrameLevel(slot:GetFrameLevel() + 1 + 2 * shifts)
        layer:SetStatusBarTexture(slot.icon)
        if shifts == 0 then
            layer:GetStatusBarTexture():SetDesaturated(true)
            layer:SetAlpha(0.6)
        end
        layer.window = CreateFrame("Frame", nil, layer)
        layer.window:SetFrameLevel(layer:GetFrameLevel() + 1)
        layer.window:SetClipsChildren(true)
        layer.window:SetPoint("TOPLEFT", layer, "TOPLEFT")
        layer.window:SetPoint("BOTTOMRIGHT", layer:GetStatusBarTexture(), "BOTTOMRIGHT")
        layer.text = layer.window:CreateFontString(nil, "OVERLAY")
        layer.text:SetPoint("CENTER", layer)
        K.ApplyFont(layer.text, IconFont(slot.size or 24))
        slot.layers[shifts + 1] = layer
    end
    return layer
end

local function ShowShifts(slot, mana, plainMax, cost, icon)
    icon = icon or SHIFT_ICON[slot.form]
    if slot.icon ~= icon then
        slot.icon = icon
        for _, layer in ipairs(slot.layers) do layer:GetStatusBarTexture():SetTexture(icon) end
    end
    local most = -1
    if cost and cost > 0 then
        most = math.max(LAYER_CAP, plainMax and math.floor(plainMax / cost) + LAYER_HEADROOM or 0)
    end
    for shifts = 0, math.max(most, #slot.layers - 1) do
        local layer = ShiftLayer(slot, shifts)
        layer:SetShown(shifts <= most)
        if shifts <= most then
            layer.text:SetText(shifts == most and shifts .. "+" or tostring(shifts))
            layer:SetMinMaxValues(shifts * cost - 1, shifts * cost)
            layer:SetValue(mana)
        end
    end
end

local function CreateIcons()
    local h = CreateFrame("Frame", "FlareUI_Formwise_icons", UIParent)
    h.key = "icons"
    h:SetFrameStrata("MEDIUM")
    h:SetClampedToScreen(true)
    h.editModeName = "FlareUI Formwise Shift Icons"
    h.slots = {}
    for _, form in ipairs(SHIFT_FORMS) do
        local slot = CreateFrame("Frame", nil, h)
        slot.form, slot.layers, slot.icon = form, {}, SHIFT_ICON[form]
        h.slots[form] = slot
    end
    return h
end

-- Which icons show: on, and the form's cost known (in Edit Mode every ticked one, to place the row)
local function IconShown(form)
    local cfg = Cfg("icons")
    if not (cfg and cfg.enabled and cfg[form]) then return false end
    return F.EditPreviewing() or (T.costs[form] or 0) > 0
end

-- The player frame's fade holder (FlareUI's Visibility fades it), else the frame itself
local function FadeHost()
    local UF = F.UnitFrames
    if UF and type(UF.GetFadeFrame) == "function" then
        local ok, holder = pcall(UF.GetFadeFrame, UF, "player")
        if ok and holder then return holder end
    end
    return PlayerFrame()
end

-- With Follow on, the icons are parented to the player frame's fade holder: they fade with it, and
-- hide with it (or with the frame's own show/hide rules). Edit Mode always shows them.
local function IconsVisible()
    local cfg = Cfg("icons")
    if not (cfg and cfg.enabled) then return false end
    if F.EditPreviewing() or not cfg.follow then return true end
    local f = PlayerFrame()
    return f == nil or f:IsShown()
end

local function ParentIcons(h)
    local cfg = Cfg("icons")
    local parent = (cfg and cfg.follow and FadeHost()) or UIParent
    if h:GetParent() ~= parent then
        h:SetParent(parent)
        h:SetFrameStrata("MEDIUM")
    end
    -- keep the size it has on UIParent whatever the holder's scale
    local ps, us = Player.Plain(parent:GetEffectiveScale()), Player.Plain(UIParent:GetEffectiveScale())
    if ps and us and ps > 0 then h:SetScale(us / ps) end
end

local function LayoutIcons(h)
    local cfg = Cfg("icons")
    if not cfg then return end
    local size, spacing, x = cfg.size or 24, cfg.spacing or 2, 0
    for _, form in ipairs(SHIFT_FORMS) do
        local slot = h.slots[form]
        local shown = IconShown(form)
        slot:SetShown(shown)
        if shown then
            slot:ClearAllPoints()
            slot:SetPoint("TOPLEFT", h, "TOPLEFT", x, 0)
            slot:SetSize(size, size)
            if slot.size ~= size then
                slot.size = size
                for _, layer in ipairs(slot.layers) do K.ApplyFont(layer.text, IconFont(size)) end
            end
            x = x + size + spacing
        end
    end
    h:SetSize(math.max(size, x - spacing), size)
    ParentIcons(h)
    h:SetShown(IconsVisible())
end

-- the icons' place, per Edit Mode layout (as FlareUI's resource bars)
local function LayoutStore(layoutName)
    local p = ns.Profile()
    if not p then return nil end
    layoutName = layoutName or LEM:GetActiveLayoutName() or "Modern"
    return F.LayoutHome(p.layouts, layoutName)
end

local function ApplyIconPosition(layoutName)
    local store = LayoutStore(layoutName)
    local pos = (store and store.icons) or ICONS_DEFAULT
    icons:ClearAllPoints()
    icons:SetPoint(pos.point or "CENTER", UIParent, pos.point or "CENTER", pos.x or 0, pos.y or 0)
end

local function OnIconsMoved(_, layoutName, point, x, y)
    local store = LayoutStore(layoutName)
    if not store then return end
    store.icons = { point = point, x = math.floor(x + 0.5), y = math.floor(y + 0.5) }
end

local function IconSettings()
    local function slider(name, field, min, max)
        local default = ns.DEFAULTS.icons[field]
        return { name = name, kind = LEM.SettingType.Slider, default = default, minValue = min, maxValue = max,
            valueStep = 1,
            get = function() local c = Cfg("icons") return c and c[field] or default end,
            set = function(_, value) local c = Cfg("icons") if c then c[field] = value M:Refresh() end end }
    end
    return { slider("Icon Size", "size", 12, 64), slider("Spacing", "spacing", 0, 20) }
end

--------------------------------------------------
-- UPDATE
--------------------------------------------------
local SAMPLE = { mana = 70, energy = 40, rage = 10 } -- Edit Mode's samples

-- the spark shows while the player frame's Five-Second Rule is on and a mana spend's window runs
local function FsrOn()
    local p = F.db and F.db.profile
    local u = p and p.unitframes and p.unitframes.units and p.unitframes.units.player
    return u and u.fsr == true
end

local function UpdateSparks()
    local running = FsrOn() and (F.EditPreviewing()
        or (T.manaSpentAt and GetTime() - T.manaSpentAt < FSR_SECONDS))
    for _, h in ipairs(rows) do
        h.SparkHolder:SetShown(running and h:IsShown() and h.key == "mana" or false)
    end
end
M.UpdateSparks = UpdateSparks

local MARK_SAMPLE = { shift = 35 } -- Edit Mode's sample costs (of 100)

-- Cost marks on whichever bar shows Mana: our Mana row in a form, the power bar in caster form
local function UpdateMarks()
    local f = PlayerFrame()
    local power = f and f.Power
    local on = MarksOn()
    local preview = F.EditPreviewing()
    local costs, mana, max
    if on and not preview then
        local most
        for _, form in ipairs(MARK_FORMS) do
            local cost = MarkCost(form)
            if cost and cost > (most or 0) then most = cost end
        end
        costs = { shift = most }
        mana, max = Player.Power(Player.MANA), Player.KnownMaxPower(Player.MANA)
    end
    for _, h in ipairs(rows) do
        if on and h:IsShown() and h.key == "mana" then
            local holder = MarkHolder(h, h.Fill:GetFrameLevel() + 1)
            if preview then ShowMarks(holder, MARK_SAMPLE, SAMPLE.mana, 100)
            else ShowMarks(holder, costs, mana, max) end
        else
            HideMarks(h)
        end
    end
    local res = KIND_RES[T.kind or "caster"] or "mana"
    if on and power and not preview and res == "mana" then
        ShowMarks(MarkHolder(power, power:GetFrameLevel() + 2), costs, mana, max)
    else
        HideMarks(power)
    end
end

function M:Update()
    UpdateMarks()
    if F.EditPreviewing() then
        for _, h in ipairs(rows) do
            if h:IsShown() and h.key then ShowLive(h, SAMPLE[h.key], 100) end
        end
        if icons then
            for _, form in ipairs(SHIFT_FORMS) do
                local slot = icons.slots[form]
                if slot:IsShown() then ShowShifts(slot, 3, 4, 1) end
            end
        end
        return
    end
    local rank = T:FurorRank()
    for _, h in ipairs(rows) do
        if h:IsShown() then
            if h.key == "mana" then
                ShowLive(h, Player.Power(Player.MANA), Player.RawMaxPower(Player.MANA))
            elseif h.key == "energy" then
                local max = Player.MaxPower(Player.ENERGY)
                ShowEnergy(h, Model.PredictEnergy(T.energy, rank, GetTime(), max), max)
            elseif h.key == "rage" then
                local max = Player.MaxPower(Player.RAGE)
                ShowRage(h, Model.PredictRage(rank, max), max)
            end
        end
    end
    if icons then icons:SetShown(IconsVisible()) end
    if icons and icons:IsShown() then
        local mana, manaMax = Player.Power(Player.MANA), Player.KnownMaxPower(Player.MANA)
        for _, form in ipairs(SHIFT_FORMS) do
            local slot = icons.slots[form]
            if slot:IsShown() then
                local cost, icon = T:ShiftCostAndIcon(form)
                ShowShifts(slot, mana, manaMax, cost, icon)
            end
        end
    end
end

-- Layout, look and visibility again (settings, palette, fonts, the player frame re-laid)
function M:Refresh()
    if not self.initialized then return end
    self:LayoutPanel()
    if icons then LayoutIcons(icons) end
    UpdateSparks()
    self:Update()
end

--------------------------------------------------
-- INIT (called by FlareUI at login)
--------------------------------------------------
function M:ShouldLoad()
    ns.Profile() -- fill the defaults before FlareUI reads profile.formwise.enabled
    return Player.IsDruid()
end

local EVENTS = { "UPDATE_SHAPESHIFT_FORM", "SPELLS_CHANGED", "LEARNED_SPELL_IN_TAB", "PLAYER_TALENT_UPDATE",
    "CHARACTER_POINTS_CHANGED", "TRAIT_CONFIG_UPDATED", "TRAIT_CONFIG_LIST_UPDATED", "ACTIVE_COMBAT_CONFIG_CHANGED",
    "PLAYER_REGEN_ENABLED", "PLAYER_LOGOUT", "PLAYER_ENTERING_WORLD" }

-- Re-lay after FlareUI has laid the player frame out (its size is set at the start of that)
local queued
local function QueueRefresh()
    if queued then return end
    queued = true
    C_Timer.After(0, function() queued = false M:Refresh() end)
end

local function AttachToPlayerFrame()
    local f = PlayerFrame()
    if not f or panel then return f ~= nil end
    CreatePanel(f)
    hooksecurefunc(f, "SetSize", QueueRefresh)
    f:HookScript("OnShow", QueueRefresh)
    return true
end

function M:Init()
    if self.initialized then return end
    self.initialized = true
    FlareUI_FormwiseCharDB = type(FlareUI_FormwiseCharDB) == "table" and FlareUI_FormwiseCharDB or {}
    T:Init(FlareUI_FormwiseCharDB)
    HookDrop()

    -- the player frame is made by FlareUI's UnitFrames module, which may start after this one
    if not AttachToPlayerFrame() then
        local tries = 0
        C_Timer.NewTicker(0.5, function(ticker)
            tries = tries + 1
            if AttachToPlayerFrame() then
                ticker:Cancel()
                M:Refresh()
            elseif tries >= 20 then
                ticker:Cancel()
                Compat.Print("found no FlareUI player frame (is FlareUI's Player frame turned off?). Only the shift icons show.")
            end
        end)
    end

    icons = CreateIcons()
    LEM:AddFrame(icons, OnIconsMoved, ICONS_DEFAULT, icons.editModeName)
    LEM:AddFrameSettings(icons, IconSettings())
    ApplyIconPosition()

    if type(LEM.RegisterCallback) == "function" then
        LEM:RegisterCallback("layout", function(layoutName) ApplyIconPosition(layoutName) end)
        LEM:RegisterCallback("enter", QueueRefresh)
        LEM:RegisterCallback("exit", QueueRefresh)
    end
    F.OnEditFight(QueueRefresh)
    -- follow FlareUI's palette, font and frame changes
    if F.UnitFrames and type(F.UnitFrames.Refresh) == "function" then
        hooksecurefunc(F.UnitFrames, "Refresh", function() if not M.refreshing then QueueRefresh() end end)
    end

    -- a shift moves the resources between the rows; a mana spend starts the spark
    T.onChange = function()
        if RowCount() ~= laidCount and not InCombatLockdown() then M:LayoutPanel() end
        AssignRows()
        UpdateSparks()
        M:Update()
    end

    local events = CreateFrame("Frame")
    for _, event in ipairs(EVENTS) do pcall(events.RegisterEvent, events, event) end
    events:RegisterUnitEvent("UNIT_DISPLAYPOWER", "player")
    events:RegisterUnitEvent("UNIT_POWER_UPDATE", "player")
    events:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
    events:SetScript("OnEvent", function(_, event, _, token, spellID)
        if event == "UPDATE_SHAPESHIFT_FORM" or event == "UNIT_DISPLAYPOWER" then
            T:OnFormChanged()
        elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
            if T:OnSpellCast(spellID) then UpdateSparks() end
        elseif event == "UNIT_POWER_UPDATE" then
            T:OnPowerUpdate(token)
        elseif event == "PLAYER_LOGOUT" then
            T:OnLogout()
        elseif event == "PLAYER_ENTERING_WORLD" then
            QueueRefresh()
        else
            -- spells and talents (re-read after combat, where they may be unreadable); a layout that
            -- waited for combat to end runs too
            T:ReadSpells()
            QueueRefresh()
        end
    end)
    C_Timer.NewTicker(0.1, function()
        T:SampleEnergy()
        M:Update()
    end)
    self:Refresh()
end
