-- Everything this companion uses from FlareUI, checked once. FlareUI's internals are not a public
-- API, so an update may rename one: then the companion stays off and says which, instead of erroring.
local _, ns = ...

local Compat = { missing = {} }
ns.Compat = Compat

local function need(ok, what)
    if not ok then Compat.missing[#Compat.missing + 1] = what end
end
local function isFn(v) return type(v) == "function" end

local F = _G.FlareUI
need(type(F) == "table", "FlareUI global")
if type(F) == "table" then
    need(type(F.modules) == "table", "FlareUI.modules")
    need(type(F.Settings) == "table" and isFn(F.Settings.Module) and isFn(F.Settings.Row), "FlareUI.Settings:Module/Row")
    need(type(F.Copy) == "table" and type(F.Copy.rows) == "table" and type(F.Copy.modules) == "table", "FlareUI.Copy")
    need(isFn(F.LayoutHome), "FlareUI.LayoutHome")
    need(isFn(F.EditPreviewing) and isFn(F.OnEditFight), "FlareUI.EditPreviewing")
    local K = F.UnitFrames and F.UnitFrames.Kit
    need(type(K) == "table", "FlareUI.UnitFrames.Kit")
    if type(K) == "table" then
        for _, name in ipairs({ "CreateBar", "GetBarTexture", "SetBarBackground", "ApplyFont", "ApplyBorderStyle",
            "GetBorderFile", "BorderFit" }) do
            need(isFn(K[name]), "Kit." .. name)
        end
        need(K.BACKDROP_FILE ~= nil and K.INSET ~= nil, "Kit constants")
    end
end
local LEM = LibStub and LibStub("FlareEditMode", true)
need(LEM and isFn(LEM.AddFrame) and isFn(LEM.AddFrameSettings) and isFn(LEM.GetActiveLayoutName), "FlareEditMode")

Compat.ok = #Compat.missing == 0
Compat.F, Compat.LEM = F, LEM
Compat.K = Compat.ok and F.UnitFrames.Kit or nil

function Compat.Print(fmt, ...)
    DEFAULT_CHAT_FRAME:AddMessage("|cffff8800FlareUI Formwise|r " .. string.format(fmt, ...))
end

if not Compat.ok then
    local f = CreateFrame("Frame")
    f:RegisterEvent("PLAYER_LOGIN")
    f:SetScript("OnEvent", function()
        Compat.Print("is off: this FlareUI version changed %s. Update FlareUI_Formwise or turn it off.",
            table.concat(Compat.missing, ", "))
    end)
end
