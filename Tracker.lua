-- Formwise's form tracking, lifted from Formwise Core.lua (MIT, kragtenb) without its UI: the Energy
-- Cat Form was left with, the shift into each form, the Furor rank (set, detected, or learned from
-- real shifts) and the forms' Mana costs. No frames; Module.lua draws it.
local _, ns = ...
local Model, Player = ns.Model, ns.Player

local T = {}
ns.Tracker = T

T.CHECK_TIMEOUT = 0.5 -- seconds to wait for a shift's power update before reading it anyway
T.TOLERANCE = 2
T.ENERGY_TICK = 20    -- Cat Form's regen can land in one lump before a check is read
T.CAT_REGEN = 10      -- Energy per second in Cat Form
T.GRANT_WINDOW = 0.2  -- Furor's grant comes with the shift
T.LOG_SIZE = 20

local function print(fmt, ...) ns.Compat.Print(fmt, ...) end

function T:Init(char)
    char.log = type(char.log) == "table" and char.log or {}
    char.manaSpells = type(char.manaSpells) == "table" and char.manaSpells or {}
    self.char = char
    self.costs = type(char.costs) == "table" and char.costs or {}
    local away = char.savedAt and (GetServerTime() - char.savedAt) or 0
    self.energy = Model.Restore(char.energy, GetTime(), away)
    self.kind, self.lastEnergy = nil, 0
    self:ReadSpells()
    self:OnFormChanged()
end

local function changed()
    if T.onChange then T.onChange() end
end

-- Furor --------------------------------------------------------------------------------------

-- Rank in use: the player's override, else the detected talent, else one learned from shifts.
function T:FurorRank()
    if self.char.furorOverride then return self.char.furorOverride end
    if self.detectedFuror then return self.detectedFuror end
    return self.char.learnedFuror or 0
end

-- nil returns to automatic.
function T:SetFurorOverride(rank)
    self.char.furorOverride = rank
    changed()
end

function T:LearningFuror()
    return not self.char.furorOverride and self.detectedFuror == nil and self.char.learnedFuror == nil
end

-- Client state -------------------------------------------------------------------------------

-- A read the client won't answer (nil, in combat) keeps the last answer.
local function keep(value, previous)
    if value == nil then return previous end
    return value
end

function T:ReadSpells()
    local detected = Player.DetectFurorRank()
    if detected ~= nil then
        self.char.learnedFuror, self.furorCandidate = nil, nil
        self.talentsRead = true
    end
    self.detectedFuror = keep(detected, self.detectedFuror or self.char.detectedFuror)
    self.char.detectedFuror = self.detectedFuror
    self.knowsCat = keep(Player.KnowsCat(), self.knowsCat)
    self.bearForm = keep(Player.BearForm(), self.bearForm)
    self.knowsTravel = keep(Player.Knows(Player.TRAVEL_FORM), self.knowsTravel)
    self.knowsMoonkin = keep(Player.Knows(Player.MOONKIN_FORM), self.knowsMoonkin)
    self.knowsShiftingPower = keep(Player.Knows(Player.SHIFTING_POWER), self.knowsShiftingPower)
    self:ReadCosts()
end

local function readCost(spellID, last, talentsRead)
    if spellID == false and talentsRead and not InCombatLockdown() then
        return nil
    end
    return Player.ManaCost(spellID) or last
end

function T:ReadCosts()
    local costs, read = self.costs, self.talentsRead
    costs.cat = readCost(self.knowsCat and Player.CAT_FORM, costs.cat, read)
    costs.bear = readCost(self.bearForm, costs.bear, read)
    costs.travel = readCost(self.knowsTravel and Player.TRAVEL_FORM, costs.travel, read)
    costs.moonkin = readCost(self.knowsMoonkin and Player.MOONKIN_FORM, costs.moonkin, read)
    costs.shiftingPower = readCost(self.knowsShiftingPower and Player.SHIFTING_POWER, costs.shiftingPower, read)
    self.char.costs = costs
    -- a shift costs Mana whether or not it has been cast yet (for the five-second rule)
    local spells = { cat = Player.CAT_FORM, bear = self.bearForm, travel = Player.TRAVEL_FORM,
        moonkin = Player.MOONKIN_FORM, shiftingPower = Player.SHIFTING_POWER }
    for form, spellID in pairs(spells) do
        if spellID and (costs[form] or 0) > 0 then self.char.manaSpells[spellID] = true end
    end
end

-- Five-second rule (Formwise Core.lua OnSpellCast): whether this cast spent Mana. Costs can be secret
-- in combat, so each spell's last readable answer is kept; once a spell has cost Mana it stays known
-- as costing, so one free cast (Clearcasting) doesn't unlearn it. Returns true when the window starts.
function T:OnSpellCast(spellID)
    spellID = Player.Plain(spellID)
    if not spellID then return false end
    local known = self.char.manaSpells
    local spent = Player.CostsMana(spellID)
    if spent == nil then
        spent = known[spellID]
    else
        known[spellID] = known[spellID] or spent
    end
    if spent then
        self.manaSpentAt = GetTime()
        return true
    end
    return false
end

-- A shift icon's cost and icon (nil: the form's own). In Cat Form, Cat's icon counts Shifting Power.
T.SHIFTING_POWER_ICON = 538514
function T:ShiftCostAndIcon(form)
    if form == "cat" and self.kind == "cat" and (self.costs.shiftingPower or 0) > 0 then
        return self.costs.shiftingPower, T.SHIFTING_POWER_ICON
    end
    return self.costs[form]
end

-- Shifts -------------------------------------------------------------------------------------

function T:SampleEnergy()
    if Player.FormKind() == "cat" then
        self.lastEnergy = Player.Power(Player.ENERGY)
    end
end

function T:OnFormChanged()
    local kind = Player.FormKind()
    if not kind or kind == self.kind then return end
    local now = GetTime()
    self:ResolveCheck()
    if self.kind then self:StartCheck(kind, now) end
    Model.Transition(self.energy, self.kind, kind, now, self.lastEnergy)
    self.kind = kind
    self:SampleEnergy()
    changed()
end

function T:StartCheck(kind, now)
    if InCombatLockdown() then return end
    local rank = self:FurorRank()
    if kind == "cat" and self.knowsCat then
        local max = Player.MaxPower(Player.ENERGY)
        local prediction = Model.PredictEnergy(self.energy, rank, now, max)
        if prediction.value and not Player.IsSecret(self.energy.base) then
            local before = { base = self.energy.base, accrued = Model.SecondsOutside(self.energy, now) }
            self.check = { kind = kind, power = Player.ENERGY, token = "ENERGY", expected = { prediction.value },
                rank = rank, before = before, max = max, at = now }
        end
    elseif kind == "bear" then
        local rage = Model.PredictRage(rank, Player.MaxPower(Player.RAGE))
        self.check = { kind = kind, power = Player.RAGE, token = "RAGE", expected = { rage.guaranteed, rage.possible },
            rank = rank, at = now }
    end
    if self.check then
        local check = self.check
        C_Timer.After(T.CHECK_TIMEOUT, function()
            if self.check == check then self:ResolveCheck() end
        end)
    end
end

local function matches(expected, observed, slack)
    for _, value in ipairs(expected) do
        if observed >= value - T.TOLERANCE and observed <= value + T.TOLERANCE + slack then
            return true
        end
    end
    return false
end

function T:OnPowerUpdate(token)
    if token == "ENERGY" then self:SampleEnergy() end
    local check = self.check
    if not check or token ~= check.token then return end
    local observed = Player.Plain(Player.Power(check.power))
    if not observed or observed <= 0 then return end
    if not check.first and GetTime() - check.at <= T.GRANT_WINDOW then
        check.first = observed
    end
    if matches({ check.expected[#check.expected] }, observed, 0) then
        self:ResolveCheck()
    end
end

function T:ResolveCheck()
    local check = self.check
    self.check = nil
    if not check or Player.FormKind() ~= check.kind then return end
    local observed = Player.Plain(Player.Power(check.power))
    if not observed then return end
    local slack = check.kind == "cat" and T.ENERGY_TICK or 0
    local ok = matches(check.expected, observed, slack)
    local learning = self:LearningFuror()
    local log = self.char.log
    log[#log + 1] = { form = check.kind, expected = check.expected, observed = observed, rank = check.rank,
        ok = ok, learning = learning, at = GetServerTime() }
    while #log > T.LOG_SIZE do table.remove(log, 1) end
    if check.kind == "cat" then self:LearnFuror(check, observed) end
end

local function granted(check, observed)
    if check.first then return check.first end
    if observed <= T.CAT_REGEN * T.CHECK_TIMEOUT + T.TOLERANCE then return 0 end
    return nil
end

-- While the talent tree can't be read, two Cat Form entries in a row that only one rank explains teach it.
function T:LearnFuror(check, observed)
    if self.char.furorOverride or self.detectedFuror ~= nil then return end
    local grant = granted(check, observed)
    local state = { base = check.before.base, accrued = check.before.accrued }
    local candidate = self.furorCandidate
    self.furorCandidate = nil
    if not grant or math.abs(grant - T.ENERGY_TICK) <= T.TOLERANCE then return end
    local ranks = Model.RanksMatchingEnergy(state, 0, check.max, grant, T.TOLERANCE)
    local rank = #ranks == 1 and ranks[1] or nil
    self.furorCandidate = rank
    if rank and rank == candidate and rank ~= self.char.learnedFuror then
        self.char.learnedFuror = rank
        print("Furor rank %d worked out from your shifts into Cat Form.", rank)
        changed()
    end
end

-- In Cat Form the stored Energy is stale; save what Cat Form would be left with instead.
function T:OnLogout()
    if not self.energy then return end
    local snapshot = Model.Snapshot(self.energy, GetTime())
    if self.kind == "cat" then
        snapshot.base, snapshot.seconds = Player.Plain(self.lastEnergy) or 0, 0
    end
    self.char.energy = snapshot
    self.char.savedAt = GetServerTime()
end
