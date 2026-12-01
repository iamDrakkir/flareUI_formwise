-- The Formwise page in the FlareUI panel (Combat group, after Resource Bars). Registered at load,
-- before the panel is first built, so it shows in the left list.
local _, ns = ...
local Compat = ns.Compat
if not Compat.ok then return end

local F = Compat.F
local S = F.Settings
local Copy = F.Copy

-- TEXT -----------------------------------------------------------------------------------
Copy.modules.fw = {
    title = "Formwise",
    desc = "Druid form bars: the Energy and Rage you would have on shifting, Furor included.",
    editButton = "Edit Shift Icons in Edit Mode",
    editNote = "The bars sit at the bottom of your FlareUI player frame and take its power bar's size and look. The shift icons are placed in Edit Mode.",
    offCard = "* The Energy Cat Form would start with, and the Rage Bear Form would\n* Furor detected from your talents, or learned from your shifts\n* How many shifts your mana pays for",
}
Copy.sections = Copy.sections or {}
Copy.sections["fw.bars"] = "Bars"
Copy.sections["fw.options"] = "Options"
Copy.rows["fw.mana"] = { label = "Mana", section = "fw.bars",
    desc = "A row at the bottom of your player frame with your mana while in Cat or Bear Form (in caster form the power bar shows it). With the player frame's Five-Second Rule on, its spark runs here too." }
Copy.rows["fw.energy"] = { label = "Energy", section = "fw.bars",
    desc = "A row at the bottom of your player frame: the Energy you would have on entering Cat Form." }
Copy.rows["fw.rage"] = { label = "Rage", section = "fw.bars",
    desc = "A row at the bottom of your player frame: the Rage you would have on entering Bear Form. The faint part is Furor's chance-based Rage." }
Copy.rows["fw.markers"] = { label = "Shift Cost Mark", section = "fw.bars",
    desc = "A tick on your mana bar (the power bar in caster form, the Mana row in a form) at the mana a shift costs. It lights up while you have the mana for it." }
Copy.rows["fw.icons"] = { label = "Shift Icons", section = "fw.bars",
    desc = "How many times your mana pays for each form. In Cat Form, Cat's icon counts Shifting Power." }
Copy.rows["fw.iconsFollow"] = { label = "Icons Follow Player Frame", section = "fw.bars",
    desc = "The shift icons fade and hide with your player frame (its Show setting in Edit Mode). Off: they always show." }
Copy.rows["fw.textMode"] = { label = "Bar Text", section = "fw.options",
    choices = { "Value", "Value / Max", "None" }, desc = "The numbers on the Energy and Rage bars." }
Copy.rows["fw.furor"] = { label = "Furor Rank", section = "fw.options",
    choices = { "Auto", "0", "1", "2", "3", "4", "5" },
    desc = "Auto reads it from your talents, or works it out from your shifts into Cat Form. Saved for each character.",
    tip = "Set it by hand only if Auto gets it wrong." }

-- PAGE -----------------------------------------------------------------------------------
local function Refresh()
    if ns.Module and ns.Module.Refresh then ns.Module:Refresh() end
end


S:Module{
    key = "fw", group = "combat", order = 31, enabled = "formwise.enabled",
    editMode = function() return _G.FlareUI_Formwise_icons end,
    -- Formwise's own icon (its AddOns-list icon), in the ringed look of FlareUI's game-icon pages
    navIcon = "Interface\\Icons\\Ability_Druid_CatForm", navIconRound = "ring",
}

local function BarRow(key, kind, frame)
    S:Row{
        key = "fw." .. key, kind = kind, half = true, frame = frame,
        get = function() local p = ns.Profile() return p and p[key].enabled end,
        set = function(value) local p = ns.Profile() if p then p[key].enabled = value and true or false end end,
        apply = Refresh,
        resetValue = function() return true end,
    }
end
BarRow("mana", "toggle")
BarRow("energy", "toggle")
BarRow("rage", "toggle")
BarRow("markers", "toggle")
BarRow("icons", "frame", function() return _G.FlareUI_Formwise_icons end)

S:Row{
    key = "fw.iconsFollow", kind = "toggle", half = true,
    get = function() local c = ns.Profile() return c and c.icons.follow end,
    set = function(value) local c = ns.Profile() if c then c.icons.follow = value and true or false end end,
    apply = Refresh,
    resetValue = function() return true end,
}

S:Row{
    key = "fw.textMode", kind = "choice", half = true, choices = { "value", "currentMax", "none" },
    get = function() local p = ns.Profile() return p and p.textMode or "value" end,
    set = function(value) local p = ns.Profile() if p then p.textMode = value end end,
    apply = Refresh,
    resetValue = function() return "value" end,
}

S:Row{
    key = "fw.furor", kind = "choice", half = true, choices = { "auto", "0", "1", "2", "3", "4", "5" }, noReset = true,
    get = function()
        local rank = type(FlareUI_FormwiseCharDB) == "table" and FlareUI_FormwiseCharDB.furorOverride
        return rank and tostring(rank) or "auto"
    end,
    set = function(value)
        local rank = tonumber(value)
        if ns.Tracker and ns.Tracker.char then
            ns.Tracker:SetFurorOverride(rank)
        elseif type(FlareUI_FormwiseCharDB) == "table" then
            FlareUI_FormwiseCharDB.furorOverride = rank
        end
    end,
}
