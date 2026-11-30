-- Everything Formwise reads from the client about the player, in one place, so a moved or
-- changed API is a one-file fix.
local _, ns = ...

local Player = {}
ns.Player = Player

local POWER = Enum and Enum.PowerType or {}
Player.MANA = POWER.Mana or 0
Player.RAGE = POWER.Rage or 1
Player.ENERGY = POWER.Energy or 3

Player.CAT_FORM = 768
Player.BEAR_FORMS = { 9634, 5487 } -- Dire Bear Form first: its cost is the one that applies
Player.TRAVEL_FORM = 783
Player.MOONKIN_FORM = 24858
Player.SHIFTING_POWER = 1322605
-- Forever's Furor is one talent spell whose values scale with the talent's rank (client data,
-- build 1.60.1); Classic's per-rank spells don't exist.
Player.FUROR = 17056
-- Poised: the druid passive 1328829 grants aura 1328827, which makes the next Energy cost 10 lower.
Player.POISED = 1328827
-- Ranks 1-6, low to high (1328618 is Forever's R1).
Player.BITE_RANKS = { 1328618, 22568, 22827, 22828, 22829, 31018 }
Player.RIP_RANKS = { 1079, 9492, 9493, 9752, 9894, 9896 }

local KIND_BY_POWER = { [Player.ENERGY] = "cat", [Player.RAGE] = "bear" }

local function isSecret(value)
    return issecretvalue ~= nil and issecretvalue(value)
end
Player.IsSecret = isSecret

-- A plain number, or nil for a secret or missing value.
function Player.Plain(value)
    if isSecret(value) or type(value) ~= "number" then
        return nil
    end
    return value
end

-- Power as a percent (0-100) through the client's own curve, so it reads even while secret (it may
-- be one); nil where the client lacks UnitPowerPercent or its curves.
function Player.PowerPercent(powerType)
    if not (UnitPowerPercent and CurveConstants and CurveConstants.ScaleTo100) then
        return nil
    end
    return UnitPowerPercent("player", powerType, false, CurveConstants.ScaleTo100)
end

-- A read as true or false: nil when the client won't say (a secret, or no such function). A nil value
-- is false, as old clients return nil for "no".
local function readBool(read, ...)
    if not read then
        return nil
    end
    local value = read(...)
    if isSecret(value) then
        return nil
    end
    return not not value
end

-- The reasons for "Hide when idle" to stay shown: each is true when it holds, and also when the client
-- won't say, so a reading Formwise can't see never hides it. The exception is IsProwling.
function Player.InCombat()
    return readBool(UnitAffectingCombat, "player") ~= false
end

-- Only a living target the player can attack counts; a friendly or dead one doesn't.
function Player.HasAttackableTarget()
    local exists = readBool(UnitExists, "target")
    if exists == false then
        return false
    end
    if exists == nil then
        return true
    end
    return readBool(UnitCanAttack, "player", "target") ~= false and readBool(UnitIsDead, "target") ~= true
end

-- Whether a power is full, as the client says it: by percent, else plain power against its max.
-- False when it can't be read, so a secret counts as not full.
local function isFull(powerType)
    local percent = Player.PowerPercent(powerType)
    if percent ~= nil then
        percent = Player.Plain(percent)
        return percent ~= nil and percent >= 100
    end
    local value, max = Player.Plain(Player.Power(powerType)), Player.Plain(Player.RawMaxPower(powerType))
    return value ~= nil and max ~= nil and max > 0 and value >= max
end

-- Whether Mana, or the power the current form shows (Energy in Cat Form, Rage in Bear Form), is off
-- its resting level: Mana and Energy below full, Rage above 0. Another form's power isn't read.
function Player.ResourceNotAtRest()
    if not isFull(Player.MANA) then
        return true
    end
    local kind = Player.FormKind()
    if kind == nil then
        return true
    elseif kind == "cat" then
        return not isFull(Player.ENERGY)
    elseif kind == "bear" then
        local rage = Player.Plain(Player.Power(Player.RAGE))
        return rage == nil or rage > 0
    end
    return false
end

-- In Prowl. A client without IsStealthed never says so.
function Player.IsProwling()
    return IsStealthed ~= nil and readBool(IsStealthed) ~= false
end

function Player.IsDruid()
    local _, class = UnitClass("player")
    return class == "DRUID"
end

-- Whether Mana is the player's power now (classes that never shapeshift keep it for good).
function Player.PrimaryIsMana()
    return UnitPowerType("player") == Player.MANA
end

-- "cat", "bear" or "caster", from the power the player's bar shows (readable in combat).
function Player.FormKind()
    local powerType = UnitPowerType("player")
    if isSecret(powerType) then
        return nil
    end
    return KIND_BY_POWER[powerType] or "caster"
end

-- The reads below return nil when the client won't say (a secret), so callers can keep what they
-- knew rather than take it as "no".
local function knows(spellID)
    local unreadable = false
    if IsPlayerSpell then
        local known = IsPlayerSpell(spellID)
        if isSecret(known) then
            unreadable = true
        elseif known == true then
            return true
        end
    end
    if C_SpellBook and C_SpellBook.IsSpellKnown then
        local ok, known = pcall(C_SpellBook.IsSpellKnown, spellID)
        if not ok or isSecret(known) then
            unreadable = true
        elseif known == true then
            return true
        end
    end
    if unreadable then
        return nil
    end
    return false
end
Player.Knows = knows -- true, false, or nil while unreadable

function Player.KnowsCat()
    return knows(Player.CAT_FORM)
end

-- The ID of the Bear Form the player would shift into, false if none, nil if unreadable.
function Player.BearForm()
    for _, spellID in ipairs(Player.BEAR_FORMS) do
        local known = knows(spellID)
        if known == nil then
            return nil
        elseif known then
            return spellID
        end
    end
    return false
end

-- Highest known spell ID in an ordered rank list (low to high); false if none, nil if unreadable.
function Player.HighestKnownRank(ranks)
    if type(ranks) ~= "table" then
        return nil
    end
    for i = #ranks, 1, -1 do
        local known = knows(ranks[i])
        if known == nil then
            return nil
        elseif known then
            return ranks[i]
        end
    end
    return false
end

-- Plain spell description, or nil when unreadable/missing (requests spell data when empty).
function Player.SpellDescription(spellID)
    if isSecret(spellID) or type(spellID) ~= "number" or not (C_Spell and C_Spell.GetSpellDescription) then
        return nil
    end
    local ok, desc = pcall(C_Spell.GetSpellDescription, spellID)
    if not ok or isSecret(desc) then
        return nil
    end
    if type(desc) ~= "string" or desc == "" then
        if C_Spell.RequestLoadSpellData then
            pcall(C_Spell.RequestLoadSpellData, spellID)
        end
        return nil
    end
    return desc
end

-- A trait API result as a plain table, or nil if the call fails or returns a secret.
local function readTrait(fn, ...)
    local ok, result = pcall(fn, ...)
    if not ok or isSecret(result) or type(result) ~= "table" then
        return nil
    end
    return result
end

-- Furor's rank from its talent node, read the way Forever's talent frame does (C_Traits): the
-- applied rank, including granted ranks (activeRank). 0 if no node holds Furor, nil if the
-- talents aren't loaded yet or any part of the tree can't be read.
function Player.DetectFurorRank()
    if not (C_ClassTalents and C_ClassTalents.GetActiveConfigID and C_Traits) then
        return nil
    end
    local ok, activeConfig = pcall(C_ClassTalents.GetActiveConfigID)
    local configID = ok and Player.Plain(activeConfig)
    if configID and C_ClassTalents.IsConfigPopulated then
        local populated
        ok, populated = pcall(C_ClassTalents.IsConfigPopulated, configID)
        if not ok or populated ~= true then
            return nil
        end
    end
    local config = configID and readTrait(C_Traits.GetConfigInfo, configID)
    if not (config and type(config.treeIDs) == "table") then
        return nil
    end
    local unreadable = #config.treeIDs == 0
    for _, treeID in ipairs(config.treeIDs) do
        local nodeIDs = readTrait(C_Traits.GetTreeNodes, treeID)
        unreadable = unreadable or nodeIDs == nil
        for _, nodeID in ipairs(nodeIDs or {}) do
            local node = readTrait(C_Traits.GetNodeInfo, configID, nodeID)
            -- A node not loaded yet comes back as a placeholder with no entries.
            local entryIDs = node and type(node.entryIDs) == "table" and node.entryIDs or {}
            unreadable = unreadable or node == nil or #entryIDs == 0
            for _, entryID in ipairs(entryIDs) do
                local entry = readTrait(C_Traits.GetEntryInfo, configID, entryID)
                local definition = entry and readTrait(C_Traits.GetDefinitionInfo, entry.definitionID)
                local spellID = definition and Player.Plain(definition.spellID)
                unreadable = unreadable or spellID == nil
                if spellID == Player.FUROR then
                    return Player.Plain(node.activeRank) or Player.Plain(node.ranksPurchased)
                end
            end
        end
    end
    -- Not finding Furor only means "no Furor" if the whole tree could be read.
    if unreadable then
        return nil
    end
    return 0
end

-- Current power; a secret in combat. Displayed or stored as is, compared only after Player.Plain.
function Player.Power(powerType)
    return UnitPower("player", powerType)
end

-- Combo points on the target, as the client reports them; may be a secret in combat, so only for
-- display, and never tested or compared, not even against nil.
function Player.ComboPoints()
    return GetComboPoints("player", "target")
end

-- The nameplate shown for a unit token ("target", "nameplate3"), or nil.
function Player.Plate(unit)
    return C_NamePlate and C_NamePlate.GetNamePlateForUnit(unit)
end

-- Target health and max health (may be secret in combat), or nil, nil without a target.
function Player.TargetHealth()
    if not (UnitHealth and UnitHealthMax) or readBool(UnitExists, "target") == false then
        return nil, nil
    end
    return UnitHealth("target"), UnitHealthMax("target")
end

local function isAccessible(frame)
    if isSecret(frame) or type(frame) ~= "table" then
        return false
    end
    if frame.IsForbidden then
        local ok, forbidden = pcall(frame.IsForbidden, frame)
        if not ok or isSecret(forbidden) or forbidden then
            return false
        end
    end
    return true
end

-- Nameplate's healthBar child when present and unforbidden; nil on churn or forbidden frames.
function Player.PlateHealthBar(plate)
    if not isAccessible(plate) then
        return nil
    end
    local uf = plate.UnitFrame
    if not isAccessible(uf) then
        return nil
    end
    local bar = uf.healthBar
    if not bar and isAccessible(uf.HealthBarsContainer) then
        bar = uf.HealthBarsContainer.healthBar
    end
    if not isAccessible(bar) then
        return nil
    end
    return bar
end

-- Named global frame/region when accessible and frame-like; nil when blank, missing or forbidden.
function Player.NamedFrame(name)
    if type(name) ~= "string" then
        return nil
    end
    name = name:match("^%s*(.-)%s*$")
    if name == "" then
        return nil
    end
    local frame = _G[name]
    if not isAccessible(frame) or not (frame.GetObjectType or frame.GetEffectiveAlpha)
        or not (frame.GetWidth and frame.GetHeight and frame.GetLeft and frame.GetTop and frame.GetEffectiveScale) then
        return nil
    end
    return frame
end

-- A shown region's bottom and top edges in screen units; nil when missing, hidden, forbidden, flat or
-- unreadable.
local function shownEdges(region)
    if not isAccessible(region) or not (region.IsShown and region.GetTop and region.GetHeight
        and region.GetEffectiveScale) then
        return nil
    end
    local shown = region:IsShown()
    if isSecret(shown) or not shown then
        return nil
    end
    local top, height = Player.Plain(region:GetTop()), Player.Plain(region:GetHeight())
    local scale = Player.Plain(region:GetEffectiveScale())
    if not (top and height and scale) or height <= 0 then
        return nil
    end
    return (top - height) * scale, top * scale
end

-- The lowest on screen of a unit frame's shown parts, and whether it is the power bar (which wins a
-- tie); nil with neither bar. The names are oUF's and EllesmereUI's. A text bar counts only against the
-- lower bar's bottom edge: a detached one can be anywhere.
local TEXT_BAR_REACH = 2
function Player.LowestUnitPart(frame)
    local power, health = shownEdges(frame.Power), shownEdges(frame.Health)
    local isPower = power ~= nil and (not health or power <= health)
    local bottom = isPower and power or health
    if not bottom then
        return nil, false
    end
    local _, textTop = shownEdges(frame.BottomTextBar)
    if textTop and math.abs(textTop - bottom) <= TEXT_BAR_REACH then
        return frame.BottomTextBar, false
    end
    return isPower and frame.Power or frame.Health, isPower
end

-- Whether a region is a status bar rather than a whole frame.
function Player.IsStatusBar(region)
    local kind = region.GetObjectType and region:GetObjectType()
    return not isSecret(kind) and kind == "StatusBar"
end

-- Whether the target is friendly; nil when the client keeps the answer secret. A secret can't even
-- be tested for truth, so it is checked first.
function Player.TargetIsFriend()
    local friend = UnitIsFriend("player", "target")
    if isSecret(friend) then
        -- An attackable target is hostile, whatever the secret says.
        local attackable = UnitCanAttack and UnitCanAttack("player", "target")
        if not isSecret(attackable) and attackable then
            return false
        end
        return nil
    end
    return friend and true or false
end

-- A stock bar's width and height as UIParent sees them (its own scale and its parents' included), or
-- nil with no bar or no readable size.
function Player.StockBarSize(bar)
    if not (bar and bar.GetWidth and bar.GetHeight and bar.GetEffectiveScale) then
        return nil
    end
    local width, height = Player.Plain(bar:GetWidth()), Player.Plain(bar:GetHeight())
    local scale = Player.Plain(bar:GetEffectiveScale())
    local parentScale = Player.Plain(UIParent:GetEffectiveScale())
    if not (width and height and scale and parentScale and width > 0 and height > 0 and parentScale > 0) then
        return nil
    end
    return width * scale / parentScale, height * scale / parentScale
end

-- Max power as the client reports it; may be a secret in combat. Only for display.
function Player.RawMaxPower(powerType)
    return UnitPowerMax("player", powerType)
end

-- Max power as a plain number for maths: the last readable value, since it can be secret in
-- combat; nil until one is seen.
local knownMax = {}
function Player.KnownMaxPower(powerType)
    local max = Player.Plain(UnitPowerMax("player", powerType))
    if max and max > 0 then
        knownMax[powerType] = max
    end
    return knownMax[powerType]
end

-- As KnownMaxPower, with 100 standing in until a max is seen (Energy and Rage max out there).
function Player.MaxPower(powerType)
    return Player.KnownMaxPower(powerType) or 100
end

-- Mana a spell costs, including talents such as Natural Shapeshifter; nil if unreadable.
function Player.ManaCost(spellID)
    if not (spellID and C_Spell and C_Spell.GetSpellPowerCost) then
        return nil
    end
    local costs = C_Spell.GetSpellPowerCost(spellID)
    if isSecret(costs) or type(costs) ~= "table" then
        return nil
    end
    for _, cost in ipairs(costs) do
        if Player.Plain(cost.type) == Player.MANA then
            return Player.Plain(cost.cost)
        end
    end
    return nil
end

-- Whether Poised is up: true, false, or nil when the client won't say (no aura API, or a secret in combat).
function Player.HasPoised()
    if not (C_UnitAuras and C_UnitAuras.GetUnitAuraBySpellID) then
        return nil
    end
    local aura = C_UnitAuras.GetUnitAuraBySpellID("player", Player.POISED)
    if isSecret(aura) then
        return nil
    end
    return aura ~= nil
end

-- Whether a spell costs some of the wanted power: true, false, or nil while its cost is unreadable.
local function spends(spellID, wanted)
    if not (C_Spell and C_Spell.GetSpellPowerCost) then
        return nil
    end
    local costs = C_Spell.GetSpellPowerCost(spellID)
    if isSecret(costs) then
        return nil
    end
    for _, cost in ipairs(type(costs) == "table" and costs or {}) do
        local powerType, amount = Player.Plain(cost.type), Player.Plain(cost.cost)
        if powerType == nil or amount == nil then
            return nil
        elseif powerType == wanted and amount > 0 then
            return true
        end
    end
    return false
end

function Player.CostsMana(spellID)
    return spends(spellID, Player.MANA)
end

function Player.CostsEnergy(spellID)
    return spends(spellID, Player.ENERGY)
end

return Player
