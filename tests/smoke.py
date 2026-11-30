# SPDX-License-Identifier: GPL-3.0-or-later
import sys, os

# usage: smoke.py <addon dir> [--easyframes] [--no-template | --bare]
#   --easyframes: an EasyFrames health bar is present
#   --no-template: the client has no SettingsCheckboxTemplate; --bare: no client atlases either
# pytest runs the combinations through test_smoke.py.
EASY = "--easyframes" in sys.argv
CLIENT = "bare" if "--bare" in sys.argv else "notemplate" if "--no-template" in sys.argv else "native"
from lupa.lua51 import LuaRuntime

lua = LuaRuntime(unpack_returned_tuples=True)
lua.globals().EASY = EASY  # the Lua below reads these
lua.globals().CLIENT = CLIENT
lua.execute(r"""
local now = 0
function GetTime() return now end
function issecretvalue(v) return v == "SECRET" end
function UnitHealthMax() return 1000 end
function GetCursorPosition() return 500, 500 end
function tinsert(t, v) table.insert(t, v) end
function wipe(t) for k in pairs(t) do t[k] = nil end return t end
function UnitExists() return true end
function IsMouseButtonDown() return false end
function UnitName() return "Sparkleshell Borer" end
function CreateColor(r,g,b,a) return {r,g,b,a} end
sounds = {}
SOUNDKIT = { IG_CHARACTER_INFO_TAB = 3, IG_MAINMENU_OPTION_CHECKBOX_ON = 856, IG_MAINMENU_OPTION_CHECKBOX_OFF = 857 }
function PlaySound(k) sounds[#sounds+1] = k end
math.atan2 = math.atan2 or function(y,x) return math.atan(y,x) end
bit = { band = function(a,b) local r,p=0,1 while a>0 and b>0 do if a%2==1 and b%2==1 then r=r+p end a=math.floor(a/2) b=math.floor(b/2) p=p*2 end return r end }
local timers = {}
TICKERS = {}
C_Timer = { After = function(_, f) timers[#timers+1] = f end,
  NewTicker = function(_, f) local t = { f = f, live = true } t.Cancel = function(s) s.live = false end
    TICKERS[#TICKERS + 1] = t return t end }
function GetMouseFoci() return { FOCUS } end
SlashCmdList = {} UISpecialFrames = {}
shown = 0
local noop = function() end
-- permissive objects: known methods implemented, anything else is a no-op
local function obj(o)
  return setmetatable(o or {}, { __index = function(t, k) return noop end })
end
local frames = {}
TEXTURES = {}
FSTRINGS = {}
PLAYS, STOPS = 0, 0
local function newTex()
  local t = obj({ v = false, GetObjectType = function() return "Texture" end, GetWidth = function() return 60 end })
  t.Show = function(s) if not s.v then shown = shown + 1 end s.v = true end
  t.Hide = function(s) if s.v then shown = shown - 1 end s.v = false end
  t.SetTexture = function(s, f) s.file = f end
  t.SetAtlas = function(s, a) s.atlas = a end
  t.SetAlpha = function(s, a) s.a = a end
  t.SetPoint = function(s, _, _, _, x, y) s.px, s.py = x, y end
  t.SetSize = function(s, w, h) s.w, s.h = w, h end
  t.SetVertexColor = function(s, r, g, b) s.r, s.g, s.b = r, g, b end
  TEXTURES[#TEXTURES + 1] = t
  return t
end
function CreateFrame(kind, name, parent, template)
  local f = obj({ scripts = {}, ev = {}, kind = kind, isShown = true, val = 0 })
  if template == "BrokenTemplate" then error("no template") end
  if template == "SettingsCheckboxTemplate" and CLIENT ~= "native" then error("no template") end
  f.template = template
  f.SetStatusBarTexture = function(s, x) s.fillArt = x end
  f.CreateTexture = function() return newTex() end
  f.CreateMaskTexture = function() return obj({}) end
  -- anchoring to the health fill (or to a frame anchored to it) makes geometry secret
  local function taint(self, rel) if rel and (rel == _G.FILL_TEX or (type(rel) == "table" and rawget(rel, "tainted"))) then self.tainted = true end end
  f.SetPoint = function(self, _, rel) taint(self, rel) end
  f.SetAllPoints = function(self, rel) taint(self, rel) end
  f.ClearAllPoints = function(self) self.tainted = false end
  local function g(v) return function(self) if rawget(self, "tainted") then return "SECRET" end return v end end
  f.GetHeight = g(12) f.GetLeft = g(100) f.GetRight = g(300) f.GetWidth = g(140) f.GetTop = g(200) f.GetBottom = g(188)
  f.SetText = function(s, x) s.txt = x end
  f.CreateFontString = function() local fs = obj({ SetTextColor = function(s, r, g, b) s.col = { r, g, b } end,
    GetText = function(s) return s.txt end, SetText = function(s, x) s.txt = x end,
    CreateAnimationGroup = function()
      return obj({ Play = function() PLAYS = PLAYS + 1 end, Stop = function() STOPS = STOPS + 1 end,
        CreateAnimation = function() return obj({ SetOffset = function(s, x, y) s.y = y end }) end })
    end })
    FSTRINGS[#FSTRINGS + 1] = fs
    return fs end
  -- a dropdown keeps its menu builder, so a test can open it
  f.SetupMenu = function(s, fn) s.setup = fn end
  if template == "ButtonFrameTemplate" then f.CloseButton = CreateFrame("Button") f.CloseButton.isClose = true end
  f.SetScript = function(s, k, fn) s.scripts[k] = fn end
  f.GetScript = function(s, k) return s.scripts[k] end
  f.RegisterEvent = function(s, e) s.ev[e] = true end
  f.RegisterUnitEvent = function(s, e) s.ev[e] = true end
  f.GetSize = function() return 232, 100 end
  f.GetCenter = function() return 100, 100 end
  f.GetEffectiveScale = function() return 1 end
  -- strata and level are real state: PlayerFrame is toplevel and gets raised over us when clicked
  f.GetFrameStrata = function(s) return rawget(s, "strata") or "LOW" end
  f.SetFrameStrata = function(s, v) assert(not issecretvalue(v), "secret strata") s.strata = v end
  f.GetFrameLevel = function(s) return rawget(s, "lvl") or 2 end
  f.SetFrameLevel = function(s, v) assert(v >= 0 and v <= 10000, "level out of range " .. v) s.lvl = v end
  f.IsVisible = function() return true end
  f.Show = function(s) s.isShown = true if s.scripts.OnShow then s.scripts.OnShow(s) end end
  f.Hide = function(s) local was = s.isShown s.isShown = false if was and s.scripts.OnHide then s.scripts.OnHide(s) end end
  f.IsShown = function(s) return s.isShown end
  f.SetShown = function(s, v) if v then s:Show() else s:Hide() end end
  f.GetChecked = function(s) return s.checked end
  f.SetChecked = function(s, v) s.checked = v end
  f.SetEnabled = function(s, v) s.enabled = v and true or false end
  f.SetValue = function(s, v) s.val = v if s.scripts.OnValueChanged then s.scripts.OnValueChanged(s, v) end end
  f.GetValue = function(s) return s.val end
  f.GetName = function() return name end
  frames[#frames+1] = f
  if name then _G[name] = f end
  return f
end
if CLIENT ~= "bare" then C_Texture = { GetAtlasInfo = function() return {} end } end
UIParent = CreateFrame("Frame") PlayerFrame = CreateFrame("Frame", "PlayerFrame")
-- one coherent layout, scale 1: the portrait 100..160 x 140..200; every frame reads left 100, right 300, top 200
local function box(o, l, r, t, b)
  o.GetLeft = function() return l end o.GetRight = function() return r end o.GetTop = function() return t end
  o.GetBottom = function() return b end o.GetEffectiveScale = function() return 1 end
  o.GetCenter = function() return (l + r) / 2, (t + b) / 2 end
end
PlayerFrame.portrait = newTex() box(PlayerFrame.portrait, 100, 160, 200, 140)
local hb = CreateFrame("StatusBar") local fillTex = newTex() FILL_TEX = fillTex hb.GetStatusBarTexture = function() return fillTex end
function PlayerFrame_GetHealthBar() return hb end
local mana = CreateFrame("StatusBar") mana.GetBottom = function() return 176 end
function PlayerFrame_GetManaBar() return mana end
-- Blizzard's frame: the visible health bar is its 15-tall container; the level badge is measurable art
local hbc = CreateFrame("Frame") hbc.GetTop = function() return 195 end hbc.GetBottom = function() return 180 end
hbc.GetHeight = function() return 15 end hbc.GetWidth = function() return 124 end
function PlayerFrame_GetHealthBarContainer() return hbc end
local badge = obj({ IsShown = function() return true end, GetObjectType = function() return "Texture" end })
box(badge, 94, 124, 159, 129) -- 0.35 P left of the portrait's centre and 0.433 P below it
-- Blizzard's own glows and portrait text: plain objects (not counted in `shown`), Show/Hide tracked
local function blizz() local t = obj({ v = false }) t.Show = function(s) s.v = true end t.Hide = function(s) s.v = false end
  t.IsShown = function(s) return s.v end return t end
STATUS, FLASH, HITTEXT = blizz(), blizz(), blizz()
PlayerFrame.PlayerFrameContent = { PlayerFrameContentMain = { LevelBackgroundCircle = badge, StatusTexture = STATUS,
  HitIndicator = { HitText = HITTEXT } } }
PlayerFrame.PlayerFrameContainer = { FrameFlash = FLASH }
function hooksecurefunc(t, k, fn) local old = t[k] t[k] = function(...) local r = old(...) fn(...) return r end end
CATEGORIES = {}
Settings = { RegisterCanvasLayoutCategory = function(panel, name) return { panel = panel, name = name } end,
  RegisterAddOnCategory = function(c) CATEGORIES[#CATEGORIES + 1] = c end }
if EASY then
  local efb = CreateFrame("StatusBar") efb.GetStatusBarTexture = function() return fillTex end efb.IsShown = function() return true end
  local efm = CreateFrame("StatusBar") efm.GetBottom = function() return 172 end
  PlayerFrame.EasyFrames = { healthbar = efb, manabar = efm }
end
Minimap = CreateFrame("Frame", "Minimap")
GameTooltip = obj({})
local out = {}
function print(s) out[#out+1] = s if os.getenv("DD_DEBUG") then io.write(tostring(s), string.char(10)) end end
function RUN(chunks)
  local ns = {}
  for _, c in ipairs(chunks) do c("DynamicDamage", ns) end
  local ev
  for _, f in ipairs(frames) do if f.ev.PLAYER_LOGIN then ev = f end end
  DynamicDamageDB = { strength = 9 } -- out of range: clamped on load
  ev.scripts.OnEvent(ev, "PLAYER_LOGIN")
  local d = DynamicDamageDB
  assert(type(d.off) == "table" and next(d.off) == nil, "every school on")
  assert(d.style == "both" and d.frostStyle == "ice" and d.shade == true and d.strength == 3 and d.schema == 1, "defaults")
  assert(d.duration == 1 and d.shadowStyle == "corruption" and d.meleePulse == 0.9 and d.meleeSlash == true, "new defaults")
  -- a clean save starts with the shade on and staying: ticker running, drawn, and the layout events watched
  assert(d.shadeAlways == true and #TICKERS == 1 and TICKERS[1].live, "Always on is not the default")
  local resting = false
  for _, t in ipairs(TEXTURES) do
    if t.v and type(t.file) == "string" and t.file:find("dd%-shade") then resting = true end
  end
  assert(resting and _G.DynamicDamageRoot:IsShown() and not _G.DynamicDamageRoot.scripts.OnUpdate, "no shade at login")
  for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "EDIT_MODE_LAYOUTS_UPDATED", "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED" }) do
    assert(ev.ev[e], "not watching " .. e)
  end
  local geo = ns.fx.geo
  assert(geo.mb == (EASY and 28 or 24 + 0.06 * 60) and geo.mb > geo.bb, "frame bottom from the mana bar: " .. tostring(geo.mb))
  -- the frame look: EasyFrames keeps its numbers; Blizzard's uses the container, the name box top, the real badge
  local function near(a, b) return math.abs(a - b) < 0.01 end
  if EASY then
    assert(geo.profile == "easyframes" and geo.inner == 0.8 and geo.tt == geo.bt and geo.badgeFrom == "assumed",
      "easyframes look: " .. ns.fx.describeGeo())
  else
    assert(geo.profile == "blizzard" and geo.inner == 0.87 and geo.B == 15 and geo.bt == 5 and geo.bb == 20,
      "blizzard bar from its container: " .. ns.fx.describeGeo())
    assert(geo.tt == 5 and geo.badgeFrom == "measured" and near(geo.bx, -0.35) and near(geo.by, -0.433)
      and near(geo.br, 0.25 * 0.78), "blizzard badge: " .. ns.fx.describeGeo())
    SlashCmdList.DYNAMICDAMAGE("framelook easyframes")
    assert(geo.profile == "easyframes" and geo.inner == 0.8 and d.frameLook == "easyframes", "framelook override")
    SlashCmdList.DYNAMICDAMAGE("framelook auto")
    assert(geo.profile == "blizzard" and d.frameLook == "auto", "framelook auto")
    -- the bar and its container read as secret (anchored to a secret): the last good share stands, not the probe's
    hbc.IsAnchoringSecret = function() return true end hb.IsAnchoringSecret = function() return true end
    ns.resolve()
    assert(ns.fx.geo.from == "cached" and ns.fx.geo.B == 15, "secret bar: " .. ns.fx.describeGeo())
    hbc.IsAnchoringSecret, hb.IsAnchoringSecret = nil, nil
    ns.resolve()
    assert(ns.fx.geo.from == "box" and ns.fx.geo.B == 15, "bar readable again: " .. ns.fx.describeGeo())
  end
  SlashCmdList.DYNAMICDAMAGE("geo")
  -- /dd geo names the provider and where the bar came from, after the numbers and before "not laid out yet"
  assert(out[#out]:find(EASY and ", easyframes, bar from bar" or ", blizzard, bar from box", 1, true),
    "geo line: " .. out[#out])
  SlashCmdList.DYNAMICDAMAGE("framelook nonsense")
  assert(out[#out]:find("/dd framelook auto|blizzard|", 1, true) and out[#out]:find("|flareui-modern|", 1, true)
    and not out[#out]:find("custom", 1, true) and d.frameLook == "auto", "framelook help: " .. out[#out])
  local mm = _G.DynamicDamageMinimapButton
  assert(mm, "minimap button missing")
  mm.scripts.OnClick(mm, "LeftButton")
  local opt = _G.DynamicDamageOptions
  assert(opt and opt:IsShown(), "options not open")
  assert(sounds[#sounds] == 3, "no open sound")
  -- click every checkbox off then on, every button, move the slider
  local nChecks, nButtons, sliders = 0, 0, 0
  for _, f in ipairs(frames) do
    if f.kind == "CheckButton" then nChecks = nChecks + 1
      f.checked = false f.scripts.OnClick(f) f.checked = true f.scripts.OnClick(f) end
    if f.kind == "Button" and f.scripts.OnClick and f ~= mm and not rawget(f, "isClose") then nButtons = nButtons + 1 f.scripts.OnClick(f) end
  end
  for _, f in ipairs(frames) do
    if f.kind == "Slider" then sliders = sliders + 1 f:SetValue(1.47) end
  end
  local boxKind = { native = "SettingsCheckboxTemplate", bare = "UICheckButtonTemplate" }
  for _, f in ipairs(frames) do
    if f.kind == "CheckButton" then
      assert(rawget(f, "template") == boxKind[CLIENT], "tickbox built from " .. tostring(rawget(f, "template")))
      if CLIENT == "native" then assert(rawget(f, "scripts").OnEnter == nil, "the Settings row hover is still on") end
    end
  end
  local heard = {}
  for _, k in ipairs(sounds) do heard[k] = true end
  assert(heard[856] and heard[857], "no tickbox sounds")
  local function said(what)
    local n = 0
    for _, line in ipairs(out) do if line:find(what .. " is missing", 1, true) then n = n + 1 end end
    return n
  end
  assert(said("SettingsCheckboxTemplate") == (CLIENT == "native" and 0 or 1), "missing template line")
  assert(math.abs(DynamicDamageDB.strength - 1.5) < 1e-9, "strength " .. tostring(DynamicDamageDB.strength))
  assert(math.abs(DynamicDamageDB.duration - 1.5) < 1e-9, "duration " .. tostring(DynamicDamageDB.duration))
  assert(math.abs(DynamicDamageDB.meleePulse - 1.5) < 1e-9, "melee pulse " .. tostring(DynamicDamageDB.meleePulse))
  local nReset = 0
  for _, f in ipairs(frames) do if rawget(f, "isReset") then nReset = nReset + 1 f.scripts.OnClick(f) end end
  assert(nReset == 5 and DynamicDamageDB.shadeStrength == 1 and DynamicDamageDB.strength == 1 and DynamicDamageDB.duration == 1 and DynamicDamageDB.meleePulse == 0.9
    and DynamicDamageDB.numSize == 20, "slider resets")
  -- the tick clicking left Always on on: back to the defaults
  d.shadeAlways = false ns.UpdateShade()
  -- the Settings copy: registered at load, built on first show with the same controls as the window
  assert(#CATEGORIES == 1 and CATEGORIES[1].name == "Dynamic Damage", "no Settings category")
  local before = #frames
  CATEGORIES[1].panel:Show()
  local canvasChecks = 0
  for i = before + 1, #frames do if frames[i].kind == "CheckButton" then canvasChecks = canvasChecks + 1 end end
  assert(canvasChecks == nChecks, "Settings copy has " .. canvasChecks .. " ticks, the window " .. nChecks)
  CATEGORIES[1].panel:Hide() CATEGORIES[1].panel:Show()
  assert(#frames - before > 0 and canvasChecks > 0, "Settings copy built twice or empty")
  -- rows under a "Show" tickbox go dead while it's off: in the window and the Settings copy, and on the click itself
  local function dead()
    local n = 0
    for _, f in ipairs(frames) do if rawget(f, "enabled") == false then n = n + 1 end end
    return n
  end
  ns.RefreshOptions()
  assert(d.shade and d.numbers and dead() == 0, "rows dead with everything on: " .. dead())
  -- the boxes are refreshed, so clicking one and back again leaves its setting as it was
  local function showBox(key)
    local was = d[key]
    for _, f in ipairs(frames) do
      if f.kind == "CheckButton" then
        local before = f.checked
        f.checked = not before f.scripts.OnClick(f)
        local mine = d[key] ~= was
        f.checked = before f.scripts.OnClick(f)
        if mine then return f end
      end
    end
    error("no tickbox for " .. key)
  end
  -- shade: Always on and Intensity. numbers: two ticks, two dropdowns, a slider and Preview. Twice, for both copies
  for _, case in ipairs({ { "shade", 4 }, { "numbers", 12 } }) do
    local key, n = case[1], case[2]
    local box = showBox(key)
    box.checked = false box.scripts.OnClick(box)
    assert(d[key] == false and dead() == n, key .. " off: " .. dead() .. " dead rows, wanted " .. n)
    box.checked = true box.scripts.OnClick(box)
    assert(d[key] == true and dead() == 0, key .. " on again: " .. dead() .. " still dead")
  end
  ns.RefreshOptions()
  -- hide combat glow (on by default): the red status glow and the threat glow are hidden after Blizzard shows them;
  -- the gold resting glow stays; turned off, the combat glow comes back at once
  assert(d.hideCombatGlow == true and d.numbers == true and d.numSize == 20 and d.numOutline == "THICKOUTLINE", "number defaults")
  PlayerFrame.inCombat = 1
  STATUS:Show() FLASH:Show()
  assert(not STATUS.v and not FLASH.v, "combat glow not hidden")
  PlayerFrame.inCombat = false STATUS:Show()
  assert(STATUS.v, "resting glow hidden")
  PlayerFrame.inCombat = 1 STATUS:Hide()
  d.hideCombatGlow = false ns.UpdateCombatGlow()
  assert(STATUS.v, "combat glow not back when turned off")
  FLASH:Show() assert(FLASH.v, "threat glow still hidden when off")
  d.hideCombatGlow = true ns.UpdateCombatGlow() PlayerFrame.inCombat = false
  assert(not FLASH.v, "threat glow not hidden at once")
  -- hit numbers: ours show, Blizzard's own portrait text is hidden while ours is on
  local num = ns.numText
  ev.scripts.OnEvent(ev, "UNIT_COMBAT", "player", "WOUND", "CRITICAL", 1234, 16)
  assert(num:GetText() == "1234", "hit number " .. tostring(num:GetText()))
  HITTEXT:Show() assert(not HITTEXT.v, "Blizzard's hit text shows under ours")
  ev.scripts.OnEvent(ev, "UNIT_COMBAT", "player", "DODGE", "", 0, 1)
  assert(num:GetText() == "Dodge", "dodge " .. tostring(num:GetText()))
  ev.scripts.OnEvent(ev, "UNIT_COMBAT", "player", "WOUND", "", "SECRET", 4)
  assert(num:GetText() == "SECRET", "a secret amount should still show")
  ev.scripts.OnEvent(ev, "UNIT_COMBAT", "player", "SECRET", "", 10, 4) -- unreadable action: nothing new
  assert(num:GetText() == "SECRET", "secret action showed something")
  d.numbers = false ns.UpdateBlizzardNumbers()
  ev.scripts.OnEvent(ev, "UNIT_COMBAT", "player", "PARRY", "", 0, 1)
  assert(num:GetText() == "SECRET", "numbers off still shows")
  HITTEXT:Show() assert(HITTEXT.v, "Blizzard's hit text still hidden with ours off")
  d.numbers = true ns.UpdateBlizzardNumbers() assert(not HITTEXT.v, "Blizzard's hit text not hidden at once")
  local plays = PLAYS
  ns.PreviewNumber()
  holder = ns.numHolder
  assert(holder.scripts.OnUpdate, "number holder has no OnUpdate while showing")
  for i = 1, 120 do now = now + 1/60 if holder.scripts.OnUpdate then holder.scripts.OnUpdate(holder, 1/60) end end
  assert(holder.scripts.OnUpdate == nil, "number holder kept its OnUpdate at rest")
  assert(PLAYS == plays + 1 and STOPS > 0 and ns.numRise.y and ns.numRise.y > 0,
    "number rise: plays " .. (PLAYS - plays) .. " stops " .. STOPS)
  for _, t in ipairs(timers) do t() end
  -- school toggle respected in combat
  SlashCmdList.DYNAMICDAMAGE("log")
  ns.SetEnabled("fire", false)
  ev.scripts.OnEvent(ev, "UNIT_COMBAT", "player", "WOUND", "", 120, 4)
  ns.SetEnabled("fire", true)
  ev.scripts.OnEvent(ev, "UNIT_COMBAT", "player", "WOUND", "", 120, 16)
  ev.scripts.OnEvent(ev, "UNIT_COMBAT", "player", "WOUND", "", 400, 8)  -- big nature hit
  ev.scripts.OnEvent(ev, "UNIT_COMBAT", "player", "WOUND", "", "SECRET", "SECRET")
  ns.TestBurst("shadow") ns.Test("arcane", true)
  for _, t in ipairs(timers) do t() end
  local front = _G.DynamicDamageRoot
  local peak = 0
  for i = 1, 900 do now = now + 1/60 if not front.scripts.OnUpdate then break end front.scripts.OnUpdate(front, 1/60) if shown > peak then peak = shown end end
  assert(peak > 0, "nothing drew")
  assert(front.scripts.OnUpdate == nil and shown == 0, "did not fade out, shown=" .. shown)
  -- frost's frostbolt: forced, it draws (and ends clean) on Ice and Snow; it never comes twice in a row
  local frost = ns.byKey("frost")
  for _, style in ipairs({ "ice" }) do
    DynamicDamageDB.frostStyle = style
    ns.Test("frost", false, "bolt")
    for i = 1, 900 do now = now + 1/60 if not front.scripts.OnUpdate then break end front.scripts.OnUpdate(front, 1/60) end
    assert(frost.variant == "bolt" and front.scripts.OnUpdate == nil and shown == 0, "frostbolt on " .. style)
  end
  DynamicDamageDB.frostStyle = "ice"
  local bolts, prev, twice, turns, sameTurn, lastTurn = 0, nil, false, {}, false, nil
  for i = 1, 200 do
    ns.Test("frost") now = now + 0.5 front.scripts.OnUpdate(front, 1/60)
    if frost.variant == "bolt" then
      bolts = bolts + 1 if prev == "bolt" then twice = true end
    elseif frost.turn then
      turns[frost.turn] = true if lastTurn == frost.turn then sameTurn = true end lastTurn = frost.turn
    end
    prev = frost.variant
  end
  for i = 1, 900 do now = now + 1/60 if not front.scripts.OnUpdate then break end front.scripts.OnUpdate(front, 1/60) end
  assert(bolts > 75 and bolts < 125 and twice, "frostbolt share " .. bolts .. "/200, twice " .. tostring(twice))
  assert(turns[0] and turns[1] and turns[2] and turns[3] and sameTurn, "frost strike direction not random")
  -- arcane: one missile per hit, from the other side each time
  local arc, side = ns.byKey("arcane"), nil
  for i = 1, 6 do
    ns.Test("arcane") now = now + 0.5 front.scripts.OnUpdate(front, 1/60)
    assert(arc.mir ~= side, "arcane missile came from the same side twice") side = arc.mir
    local turn = math.atan2(arc.mirS, arc.mirC)
    assert(side > 0 and math.abs(turn) <= 0.5 or turn >= 0.25 and turn <= 0.65, "arcane missile turn " .. side .. " " .. turn)
  end
  for i = 1, 900 do now = now + 1/60 if not front.scripts.OnUpdate then break end front.scripts.OnUpdate(front, 1/60) end
  assert(front.scripts.OnUpdate == nil and shown == 0, "arcane did not end clean")
  -- the shade has one strength: five stacked hits darken no more than one
  local shades = {}
  for _, t in ipairs(TEXTURES) do if type(t.file) == "string" and t.file:find("dd%-shade") then shades[#shades + 1] = t end end
  assert(#shades == 1, "shade textures " .. #shades)
  local function shadePeak(hits)
    local top = 0
    for n = 1, hits do
      ns.Test("fire")
      for i = 1, 30 do now = now + 1/60 front.scripts.OnUpdate(front, 1/60) if shades[1].v then top = math.max(top, shades[1].a) end end
    end
    for i = 1, 900 do now = now + 1/60 if not front.scripts.OnUpdate then break end front.scripts.OnUpdate(front, 1/60) end
    return top
  end
  local one, five = shadePeak(1), shadePeak(5)
  assert(one > 0.25 and math.abs(one - five) < 0.005 and five <= 0.301, "shade stacks: " .. one .. " then " .. five)
  local peaks = {}
  for _, style in ipairs({"both", "glow", "effects"}) do
    for _, frost in ipairs({"ice", "shatter"}) do
      for _, shade in ipairs({true, false}) do
        DynamicDamageDB.style, DynamicDamageDB.frostStyle, DynamicDamageDB.shade = style, frost, shade
        peak = 0
        for _, k in ipairs({"physical","holy","fire","nature","frost","shadow","arcane"}) do ns.Test(k, k == "holy") end
        for i = 1, 900 do now = now + 1/60 if not front.scripts.OnUpdate then break end front.scripts.OnUpdate(front, 1/60) if shown > peak then peak = shown end end
        assert(front.scripts.OnUpdate == nil and shown == 0, style .. "/" .. frost .. " run did not end clean, shown=" .. shown)
        peaks[#peaks+1] = style .. "/" .. frost .. "/" .. tostring(shade) .. "=" .. peak
      end
    end
  end
  -- the hidden shadow looks, and the Duration extremes, all end clean
  DynamicDamageDB.style, DynamicDamageDB.frostStyle, DynamicDamageDB.shade = "both", "ice", true
  local lasted = {}
  for _, case in ipairs({ {"tentacles", 1}, {"grip", 1}, {"corruption", 0.5}, {"corruption", 1}, {"corruption", 2} }) do
    DynamicDamageDB.shadowStyle, DynamicDamageDB.duration = case[1], case[2]
    timers = {}
    ns.Test("shadow") ns.Test("frost") ns.Test("arcane") ns.Test("nature") ns.Test("holy")
    for _, t in ipairs(timers) do t() end
    peak = 0
    local frames = 0
    for i = 1, 900 do now = now + 1/60 if not front.scripts.OnUpdate then break end frames = i front.scripts.OnUpdate(front, 1/60) if shown > peak then peak = shown end end
    assert(peak > 0 and front.scripts.OnUpdate == nil and shown == 0, case[1] .. "/" .. case[2] .. " did not end clean")
    peaks[#peaks+1] = case[1] .. "@" .. case[2] .. "=" .. peak .. "/" .. string.format("%.2fs", frames / 60)
    if case[1] == "corruption" then lasted[#lasted+1] = frames end
  end
  -- Duration trims or extends the linger: 50% < 100% < 200%
  assert(lasted[1] < lasted[2] and lasted[2] < lasted[3], "duration does not change how long it lasts")
  DynamicDamageDB.shadowStyle, DynamicDamageDB.duration = "corruption", 1
  -- Melee pulse sets how long physical's pulse lasts (and Duration doesn't)
  local pulse = {}
  for _, case in ipairs({ {0.4, 1}, {0.9, 1}, {0.9, 2}, {2, 1} }) do
    DynamicDamageDB.meleePulse, DynamicDamageDB.duration = case[1], case[2]
    ns.Test("physical")
    local n = 0
    for i = 1, 900 do now = now + 1/60 if not front.scripts.OnUpdate then break end n = i front.scripts.OnUpdate(front, 1/60) end
    assert(front.scripts.OnUpdate == nil and shown == 0, "physical pulse did not end clean")
    pulse[#pulse+1] = n
  end
  assert(pulse[1] < pulse[2] and pulse[2] == pulse[3] and pulse[3] < pulse[4], "melee pulse lengths " .. table.concat(pulse, ","))
  peaks[#peaks+1] = "pulse(frames)=" .. table.concat(pulse, ",")
  DynamicDamageDB.meleePulse, DynamicDamageDB.duration = 0.9, 1
  -- Melee slash: on by default; off, physical draws fewer textures (no cut, no wind) and still ends clean
  local slashPeak = {}
  for _, on in ipairs({ true, false }) do
    DynamicDamageDB.meleeSlash = on
    ns.Test("physical")
    peak = 0
    for i = 1, 900 do now = now + 1/60 if not front.scripts.OnUpdate then break end front.scripts.OnUpdate(front, 1/60) if shown > peak then peak = shown end end
    assert(front.scripts.OnUpdate == nil and shown == 0, "melee slash " .. tostring(on) .. " did not end clean")
    slashPeak[#slashPeak+1] = peak
  end
  assert(slashPeak[1] > slashPeak[2], "melee slash off still draws the cut: " .. table.concat(slashPeak, ","))
  DynamicDamageDB.meleeSlash = true
  -- layering: the front sits one strata above the frame whatever the frame's level does (a toplevel raise), follows
  -- a strata change, and a secret strata keeps the last layering instead of erroring
  local fx = ns.fx
  local function frame() now = now + 1/60 front.scripts.OnUpdate(front, 1/60) end
  ns.Test("fire") frame()
  assert(front:GetFrameStrata() == "MEDIUM" and fx.back:GetFrameStrata() == "BACKGROUND", "front not above: " .. fx.describeLayers())
  assert(fx.art:GetFrameLevel() == 4 and fx.pf:GetFrameLevel() == 3, "levels: " .. fx.describeLayers())
  PlayerFrame.lvl = 9990 frame()
  assert(front:GetFrameStrata() == "MEDIUM" and fx.art:GetFrameLevel() == 4, "a raise moved us: " .. fx.describeLayers())
  local realStrata = PlayerFrame.GetFrameStrata
  PlayerFrame.GetFrameStrata = function() return "MEDIUM" end frame()
  assert(front:GetFrameStrata() == "HIGH", "did not follow the strata: " .. fx.describeLayers())
  PlayerFrame.GetFrameStrata = function() return "SECRET" end frame()
  assert(front:GetFrameStrata() == "HIGH", "secret strata changed layering")
  PlayerFrame.GetFrameStrata = realStrata PlayerFrame.lvl = nil frame()
  assert(front:GetFrameStrata() == "MEDIUM", "did not settle back: " .. fx.describeLayers())
  for i = 1, 900 do if not front.scripts.OnUpdate then break end frame() end
  SlashCmdList.DYNAMICDAMAGE("layers")
  print("peaks " .. table.concat(peaks, " "))
  -- drag, hide minimap button, toggle options closed, slash
  mm.scripts.OnDragStart(mm) mm.scripts.OnUpdate(mm, 0.1) mm.scripts.OnDragStop(mm)
  DynamicDamageDB.minimap = false ns.UpdateMinimapButton() assert(not mm:IsShown(), "minimap not hidden")
  SlashCmdList.DYNAMICDAMAGE("") assert(not opt:IsShown(), "options did not toggle closed")
  SlashCmdList.DYNAMICDAMAGE("") assert(opt:IsShown(), "options did not reopen")
  assert(opt.CloseButton.scripts.OnClick, "X keeps the template's HideUIPanel handler")
  opt.CloseButton.scripts.OnClick(opt.CloseButton) assert(not opt:IsShown(), "X did not close")
  SlashCmdList.DYNAMICDAMAGE("")
  for _, fr in ipairs(frames) do if fr.ev.PLAYER_REGEN_DISABLED then fr.scripts.OnEvent(fr, "PLAYER_REGEN_DISABLED") end end
  assert(not opt:IsShown(), "options stayed open in combat")
  assert(sounds[#sounds] == 3 and #sounds >= 4, "no close sound")
  print("combat close ok")
  for _, c in ipairs({"test fire big","test frost burst","log","test bogus","frame PlayerFrame","frame Nope","pick","help","shadowstyle tentacles","shadowstyle bogus","shadowstyle grip","froststyle shatter","froststyle snow","froststyle bogus"}) do SlashCmdList.DYNAMICDAMAGE(c) end
  assert(DynamicDamageDB.shadowStyle == "grip" and DynamicDamageDB.frostStyle == "shatter", "style slash")
  DynamicDamage_OnAddonCompartmentClick()
  -- the development probe: reads a suite's frame, survives secret values and missing methods, saves under a label
  local suite = CreateFrame("Frame", "FlareUI_UF_Player")
  suite.Health = CreateFrame("StatusBar")
  suite.Health.GetLeft = function() return "SECRET" end
  suite.Health.GetObjectType = function() return "StatusBar" end
  suite.Portrait = newTex()
  suite.GetObjectType = function() return "Frame" end
  SlashCmdList.DYNAMICDAMAGE("probe Unit")
  local dump = table.concat(DynamicDamageDB.probe.unit, string.char(10))
  assert(dump:find("== FlareUI_UF_Player", 1, true) and dump:find("Health type=StatusBar", 1, true)
    and dump:find("rect=secret", 1, true) and not dump:find("failed:", 1, true)
    and not dump:find("stopped:", 1, true), "probe: " .. dump)
  SlashCmdList.DYNAMICDAMAGE("probe")
  assert(DynamicDamageDB.probe["flare-unknown"], "probe auto label")
  _G.FlareUI_UF_Player, DynamicDamageDB.probe = nil, nil
  -- 0.13 ---------------------------------------------------------------------------------------------------
  local junk = { off = 5, frostStyle = "junk", shadowStyle = 2, numSize = "big", duration = 99 }
  ns.sanitise(junk)
  assert(type(junk.off) == "table" and junk.frostStyle == "ice" and junk.shadowStyle == "corruption"
    and junk.numSize == 20 and junk.duration == 2 and junk.schema == 1, "junk values sanitised")
  assert(junk.barFlash == false and junk.shadeAlways == true and junk.shadeStrength == 1 and junk.numScroll == true
    and junk.numColours == true, "0.13 defaults")
  local d = DynamicDamageDB
  d.style, d.frostStyle, d.shadowStyle, d.shade, d.shadeAlways, d.duration = "both", "ice", "corruption", true, false, 1
  d.numbers, d.numScroll, d.numColours = true, true, true
  local function run(frames)
    for i = 1, frames or 900 do
      now = now + 1/60
      if not front.scripts.OnUpdate then break end
      front.scripts.OnUpdate(front, 1/60)
    end
  end
  run()
  assert(front.scripts.OnUpdate == nil and shown == 0, "not idle before the 0.13 checks: " .. shown)
  -- test numbers are random, never the old 1234
  local seen, n = {}, 0
  for i = 1, 20 do
    ns.Test("fire")
    local t = ns.numText:GetText():gsub(",", "")
    assert(tonumber(t) and t ~= "1234" or i > 1, "test number " .. t)
    if not seen[t] then seen[t] = true n = n + 1 end
  end
  assert(n >= 10, "test numbers not random: " .. n)
  run()
  -- Colours off: damage is white. Scrolling off: no rise
  ns.Test("fire")
  assert(ns.numText.col[3] == 0, "fire number not tinted")
  d.numColours = false
  ns.Test("fire")
  assert(ns.numText.col[1] == 1 and ns.numText.col[2] == 1 and ns.numText.col[3] == 1, "Colours off still tints")
  d.numColours = true
  local function numberFrames()
    for i = 1, 90 do
      now = now + 1/60
      if holder.scripts.OnUpdate then holder.scripts.OnUpdate(holder, 1/60) end
    end
  end
  numberFrames()
  local before = PLAYS
  d.numScroll = false
  ns.Test("fire") numberFrames()
  assert(PLAYS == before, "Scrolling off still rises")
  d.numScroll = true
  ns.Test("fire") numberFrames()
  assert(PLAYS == before + 1, "Scrolling on does not rise")
  run()
  -- the bar flash: off by default; on, one pulse per hit, showing on the first frame even while arcane's missile or
  -- a frostbolt is still in flight, and never again as it lands
  local function find(name)
    local out = {}
    for _, t in ipairs(TEXTURES) do if type(t.file) == "string" and t.file:find(name, 1, true) then out[#out + 1] = t end end
    return out
  end
  local blinks, ticks = find("dd-blink"), find("dd-tick")
  assert(#blinks == 1 and #ticks == 7, "flash textures " .. #blinks .. " " .. #ticks)
  local function pulses(list)
    local rises, last, first = 0, 0, nil
    for i = 1, 90 do
      now = now + 1/60
      if front.scripts.OnUpdate then front.scripts.OnUpdate(front, 1/60) end
      local a = 0
      for _, t in ipairs(list) do if t.v then a = math.max(a, t.a) end end
      if a > last + 0.02 then rises = rises + 1 end
      last = a
      first = first or a
    end
    return rises, first
  end
  local function onePulse(name, list, key, look)
    ns.Test(key, false, look)
    local rises, first = pulses(list)
    assert(rises == 1 and first > 0.2, name .. ": " .. rises .. " pulses, first frame " .. first)
    run()
  end
  d.barFlash = false
  ns.Test("arcane")
  assert(pulses(blinks) == 0, "Bar flash off still blinks")
  run()
  ns.Test("fire")
  assert(pulses(ticks) == 0, "Bar flash off still ticks")
  run()
  d.barFlash = true
  onePulse("arcane blink", blinks, "arcane")
  onePulse("arcane tick", ticks, "arcane")
  onePulse("frostbolt tick", ticks, "frost", "bolt")
  onePulse("frost strike tick", ticks, "frost", "slash")
  onePulse("fire tick", ticks, "fire")
  d.barFlash = false
  -- nature's drips never reach above the frame's lower edge (dd-drip's point is 0.406 h above its centre), fall only
  -- a short way, stay solid for the first part of the fall and are gone soon after (1.3 t^2 P: t 0.45 and 0.6)
  local drips, highest, drawn = find("dd-drip"), -1e9, 0
  local deepest, solid, faded, P = 0, 0, 0, ns.fx.geo.P
  assert(#drips == 8, "drip textures " .. #drips)
  for _ = 1, 6 do
    ns.Test("nature")
    for i = 1, 240 do
      now = now + 1/60
      if not front.scripts.OnUpdate then break end
      front.scripts.OnUpdate(front, 1/60)
      for _, t in ipairs(drips) do
        if t.v then
          drawn = drawn + 1
          local tip = t.py + 0.406 * t.h
          highest = math.max(highest, tip)
          local fall = (ns.fx.botY(t.px) - tip) / P
          deepest = math.max(deepest, fall)
          if fall > 0.05 and fall < 0.25 then
            assert(t.a == 1, "a drip faded early: " .. t.a .. " at " .. fall)
            solid = solid + 1
          elseif fall > 0.36 then
            assert(t.a < 1, "a drip still solid at " .. fall)
            faded = faded + 1
          end
        end
      end
    end
    run()
  end
  assert(drawn > 0 and highest <= -ns.fx.geo.mb + 0.001, "drips reach " .. highest .. " above " .. -ns.fx.geo.mb)
  assert(deepest <= 1.3 * 0.6 ^ 2 + 0.005 and solid > 0 and faded > 0,
    "drip fall " .. deepest .. ", solid " .. solid .. ", faded " .. faded)
  run()
  -- the shade bug: measured before the bar was laid out (its right edge unreadable), then switched on
  local bar = EASY and PlayerFrame.EasyFrames.healthbar or hbc
  local realRight, width = bar.GetRight, nil
  local function unlaid() bar.GetRight = function() return nil end end
  local function laid() bar.GetRight = realRight end
  ns.fx.art.SetWidth = function(_, w) width = w end
  local function runTimers() local due = timers timers = {} for _, t in ipairs(due) do t() end end
  local function off() d.shadeAlways = false ns.UpdateShade() runTimers() end
  runTimers() run() -- leftover x5 timers from above would start hits in the middle of this
  off()
  unlaid() ns.resolve()
  assert(ns.fx.geo.provisional and width == 240, "stand-in width " .. tostring(width))
  laid() d.shadeAlways = true ns.UpdateShade()
  assert(not ns.fx.geo.provisional and width == 200, "switching it on kept the stale width " .. tostring(width))
  -- still not laid out when switched on: the next frame, the ticker and a layout event each put it right
  local retry = {
    { "next frame", false, runTimers },
    { "ticker", true, function() TICKERS[#TICKERS].f() end },
    { "layout event", true, function() ev.scripts.OnEvent(ev, "EDIT_MODE_LAYOUTS_UPDATED") runTimers() end },
  }
  for _, case in ipairs(retry) do
    local how, spendNextFrame, go = case[1], case[2], case[3]
    off()
    unlaid() d.shadeAlways = true ns.UpdateShade()
    assert(width == 240, how .. ": expected the stand-in first, got " .. tostring(width))
    if spendNextFrame then runTimers() assert(width == 240, how .. ": still not laid out") end
    laid() go()
    assert(width == 200 and not ns.fx.geo.provisional, how .. " did not correct it: " .. tostring(width))
  end
  -- the login path: nothing laid out at PLAYER_LOGIN, laid out by the next frame
  off()
  d.shadeAlways = true
  unlaid() ev.scripts.OnEvent(ev, "PLAYER_LOGIN")
  laid() runTimers()
  assert(width == 200, "login kept the stand-in width " .. tostring(width))
  -- the saved frame type: a known look stays, anything else (or the picked-frame alias) goes back to Auto
  for _, case in ipairs({ { "flareui-modern", "flareui-modern" }, { "nonsense", "auto" }, { "custom", "auto" } }) do
    d.frameLook = case[1] ev.scripts.OnEvent(ev, "PLAYER_LOGIN") runTimers()
    assert(d.frameLook == case[2], "saved frame type " .. case[1] .. " became " .. tostring(d.frameLook))
  end
  d.frameLook = "auto" ns.resolve() runTimers()
  -- a hit playing: a layout event leaves its anchors alone
  ns.Test("fire") width = nil
  ev.scripts.OnEvent(ev, "UI_SCALE_CHANGED") runTimers()
  assert(width == nil, "re-anchored in the middle of a hit")
  run()
  off()
  -- Always on: the shade stays at rest with no OnUpdate, follows the intensity and the frame, and goes when off
  local shade = find("dd-shade")[1]
  d.shadeAlways = true ns.UpdateShade()
  local ticker = TICKERS[#TICKERS]
  assert(ticker.live and shade.v and math.abs(shade.a - 0.3) < 0.001 and front:IsShown() and not front.scripts.OnUpdate,
    "resting shade " .. tostring(shade.a))
  d.shadeStrength = 2 ns.UpdateShade()
  assert(math.abs(shade.a - 0.6) < 0.001, "intensity " .. shade.a)
  d.shadeStrength = 1 ns.UpdateShade()
  ns.Test("fire")
  local low = 1
  for i = 1, 900 do
    now = now + 1/60
    if not front.scripts.OnUpdate then break end
    front.scripts.OnUpdate(front, 1/60)
    low = math.min(low, shade.v and shade.a or 0)
  end
  assert(front.scripts.OnUpdate == nil and shade.v and low > 0.299 and front:IsShown(), "shade blinked: " .. low)
  assert(shade.r == 0 and shade.g == 0 and shade.b == 0, "resting shade not black")
  assert(shown == 1, "something else left showing at rest: " .. shown)
  PlayerFrame.IsVisible = function() return false end ticker.f()
  assert(not shade.v and not front:IsShown(), "shade over a hidden frame")
  PlayerFrame.IsVisible = function() return true end
  PlayerFrame.GetEffectiveAlpha = function() return 0 end ticker.f()
  assert(not shade.v, "shade over a faded frame")
  PlayerFrame.GetEffectiveAlpha = nil
  for i = 1, 8 do ticker.f() end
  assert(shade.v, "shade not back")
  d.shadeAlways = false ns.UpdateShade()
  assert(not ticker.live and not shade.v and shown == 0, "Always on off: still there")
  -- dragging Intensity shows the shade for a moment even without Always on; only the last timer hides it
  timers = {}
  ns.PreviewShade() ns.PreviewShade()
  assert(shade.v and #timers == 2, "no intensity preview")
  timers[1]() assert(shade.v, "an earlier timer hid the preview")
  timers[2]() assert(not shade.v and shown == 0 and not front:IsShown(), "intensity preview stayed")
  -- the frame type: Auto remembers what it found; a forced one applies
  local found = ns.fx.geo.detected
  assert(found == (EASY and "easyframes" or "blizzard"), "detected " .. tostring(found))
  d.frameLook = EASY and "blizzard" or "easyframes" ns.resolve()
  assert(ns.fx.geo.profile == d.frameLook and ns.fx.geo.detected == found, "forced frame type")
  d.frameLook = "ellesmere" ns.resolve()
  assert(ns.fx.geo.profile == "ellesmere" and ns.fx.geo.detected == found, "forced EllesmereUI look")
  d.frameLook = "auto" ns.resolve()
  -- the frame type dropdown: Auto naming what was found, then every look in order
  local function menu(first)
    for _, f in ipairs(frames) do
      local setup = rawget(f, "setup")
      local items = {}
      local root = { CreateRadio = function(_, text) items[#items + 1] = text end }
      if setup and pcall(setup, f, root) and items[1] and items[1]:find(first, 1, true) == 1 then return items end
    end
  end
  local items = menu("Auto")
  assert(items and #items == 11, "frame type entries: " .. tostring(items and #items))
  assert(items[1] == (EASY and "Auto (Easy Frames)" or "Auto (Blizzard)"), "auto entry: " .. items[1])
  local names = { "Blizzard", "Easy Frames", "EllesmereUI", "EllesmereUI, Blizzard style", "EllesmereUI, Classic",
    "FlareUI", "FlareUI, Modern", "FlareUI, Modern, no portrait", "DaylightUI", "EnhanceQoL" }
  for i, name in ipairs(names) do assert(items[i + 1] == name, "entry " .. (i + 1) .. ": " .. tostring(items[i + 1])) end
  -- Hide combat glow: on for Blizzard's and EasyFrames' frames; for any other it greys out and says why
  local glow = {}
  for _, f in ipairs(frames) do
    if f.kind == "CheckButton" then
      local before, was = f.checked, d.hideCombatGlow
      f.checked = not before f.scripts.OnClick(f)
      if d.hideCombatGlow ~= was then glow[#glow + 1] = f end
      f.checked = before f.scripts.OnClick(f)
    end
  end
  assert(#glow == 2 and d.hideCombatGlow == true, "glow tickboxes (window and Settings copy): " .. #glow)
  local function glowState()
    local lines = {}
    for _, fs in ipairs(FSTRINGS) do
      local t = rawget(fs, "txt")
      if type(t) == "string" and (t:find("draws its own combat glow", 1, true) or t:find("no combat glow", 1, true)) then
        lines[#lines + 1] = t
      end
    end
    return rawget(glow[1], "enabled"), rawget(glow[2], "enabled"), lines
  end
  ns.RefreshOptions()
  local e1, e2, lines = glowState()
  assert(e1 == true and e2 == true and #lines == 0, "glow row on " .. (EASY and "EasyFrames" or "Blizzard"))
  local real = ns.fx.desc
  ns.fx.desc = { key = "flareui", provider = { key = "flareui" }, ownGlow = "FlareUI" }
  ns.RefreshOptions()
  e1, e2, lines = glowState()
  local own = "FlareUI draws its own combat glow: turn it off in FlareUI."
  assert(e1 == false and e2 == false and #lines == 2 and lines[1] == own and lines[2] == own, "glow row off for FlareUI")
  ns.fx.desc = { key = "ellesmere", provider = { key = "ellesmere" } }
  ns.RefreshOptions()
  e1, e2, lines = glowState()
  assert(e1 == false and e2 == false and #lines == 2 and lines[1] == "Your frame has no combat glow to hide.",
    "glow row off, no own glow")
  ns.fx.desc = real
  ns.RefreshOptions()
  e1, e2, lines = glowState()
  assert(e1 == true and e2 == true and #lines == 0, "glow row back on")
  -- /dd pick: the first only opens the panel; again over a frame attaches; Reset goes back
  for _, f in ipairs(frames) do if f.ev.PLAYER_REGEN_DISABLED then f.scripts.OnEvent(f, "PLAYER_REGEN_DISABLED") end end
  local other = CreateFrame("Frame", "MyUnitFrame")
  FOCUS = other
  SlashCmdList.DYNAMICDAMAGE("pick")
  local pick = _G.DynamicDamagePicker
  assert(pick and pick:IsShown() and d.frame == "PlayerFrame", "first pick should only open")
  SlashCmdList.DYNAMICDAMAGE("pick")
  assert(d.frame == "MyUnitFrame", "pick did not attach: " .. d.frame)
  assert(pick.status.txt == "No known layout: using a plain fit.", "pick status: " .. tostring(pick.status.txt))
  FOCUS = nil SlashCmdList.DYNAMICDAMAGE("pick")
  assert(d.frame == "MyUnitFrame", "pick over nothing changed the frame")
  FOCUS = PlayerFrame SlashCmdList.DYNAMICDAMAGE("pick") FOCUS = nil
  assert(pick.status.txt == "Fitted as " .. (EASY and "EasyFrames" or "Blizzard") .. ".", "pick status: " .. tostring(pick.status.txt))
  ns.SetFrame("PlayerFrame") pick:Hide()
  -- Test all: each type once, then three in a row, with its progress; it ends by itself and Stop cancels
  local hits, real = {}, ns.TestHit
  ns.TestHit = function(s, amp, big) hits[#hits + 1] = s.key .. "@" .. now real(s, amp, big) end
  ns.Test("all")
  local runner = _G.DynamicDamageTestRun
  assert(runner and runner:IsShown() and runner.scripts.OnUpdate and #hits == 1, "test all did not start")
  local kinds, secs = {}, 0
  for i = 1, 60 * 120 do
    if not runner.scripts.OnUpdate then break end
    now = now + 1/60 secs = secs + 1/60
    runner.scripts.OnUpdate(runner, 1/60)
    if front.scripts.OnUpdate then front.scripts.OnUpdate(front, 1/60) end
    if runner:IsShown() then kinds[runner.school.txt .. " " .. runner.kind.txt] = true end
  end
  assert(not runner:IsShown() and runner.scripts.OnUpdate == nil, "test all did not finish")
  assert(#hits == 28, "test all hits " .. #hits)
  local per = {}
  for _, h in ipairs(hits) do local k = h:match("^%a+") per[k] = (per[k] or 0) + 1 end
  for _, s in ipairs(ns.SCHOOLS) do assert(per[s.key] == 4, s.key .. " hits " .. tostring(per[s.key])) end
  assert(kinds["Frost Single hit"] and kinds["Frost Three hits in a row"] and kinds["Arcane Done"], "test all labels")
  run()
  hits = {}
  ns.Test("all") runner:Hide()
  assert(runner.scripts.OnUpdate == nil and #hits == 1, "Stop did not cancel")
  ns.TestHit = real
  run()
  local fill = runner.bar.fillArt
  if CLIENT == "bare" then
    assert(fill:find("UI-StatusBar", 1, true) and said("ui-castingbar-frame") == 1, "fallback bar " .. tostring(fill))
  else
    assert(fill == "ui-castingbar-filling-standard" and said("ui-castingbar-frame") == 0, "cast bar " .. tostring(fill))
  end
  local at
  runner.SetPoint = function(_, point, _, _, x, y) at = { point, x, y } end
  local function rect(o, l, r, t, b, scale)
    o.GetLeft = function() return l / scale end o.GetRight = function() return r / scale end
    o.GetTop = function() return t / scale end o.GetBottom = function() return b / scale end
    o.GetEffectiveScale = function() return scale end
  end
  UIParent.GetWidth = function() return 1366 end UIParent.GetHeight = function() return 768 end
  local function placed(scale, top, left)
    left = left or 40
    rect(PlayerFrame.portrait, left, left + 60, top, top - 60, scale)
    rect(bar, left + 65, left + 192, top - 13, top - 28, scale)
    ns.Test("all") runner:Hide()
    return at[1], at[2], at[3]
  end
  local opt = _G.DynamicDamageOptions
  opt:Hide()
  -- the default spot, top left: below, a 0.75 portrait gap under the art; a scaled frame lands in the same place
  for _, scale in ipairs({ 1, 0.8, 1.25 }) do
    local point, x, y = placed(scale, 728)
    assert(point == "BOTTOMLEFT" and near(x, 16) and near(y, 728 - 60 - 45 - 128), "below: " .. x .. " " .. y)
  end
  -- room on the left: there first, level with the frame
  local point, x, y = placed(1, 414, 600)
  assert(point == "BOTTOMLEFT" and near(x, 600 - 0.85 * 60 - 280) and near(y, (414 + 354 - 128) / 2),
    "left: " .. x .. " " .. y)
  -- against the left edge: above, far enough up to clear the tall effects
  point, x, y = placed(1, 414)
  assert(point == "BOTTOMLEFT" and near(y, 414 + 1.25 * 60), "above: " .. y)
  -- the options window over that spot: the panel goes to the other side
  opt:Show()
  rect(opt, 0, 1366, 768, 430, 1)
  point, x, y = placed(1, 414)
  assert(near(y, 414 - 60 - 45 - 128), "did not move off the options window: " .. y)
  opt:Hide()
  -- a frame that isn't showing: the old spot under the default frame
  PlayerFrame.IsVisible = function() return false end
  point, x, y = placed(1, 414)
  assert(point == "TOPLEFT" and x == 20 and y == -170, "fallback spot " .. tostring(point))
  PlayerFrame.IsVisible = function() return true end
  run()
  assert(front.scripts.OnUpdate == nil and shown == 0, "0.13 checks did not end clean: " .. shown)
  print(string.format("0.13 checks ok; test all takes %.1fs", secs))
  return nChecks, nButtons, sliders, DynamicDamageDB.minimapAngle, table.concat(out, "\n")
end
""")
d = sys.argv[1]
load = lua.eval("function(src, name) return assert(loadstring(src, name)) end")
toc = [
    l.strip()
    for l in open(os.path.join(d, "DynamicDamage.toc"))
    if l.strip() and not l.startswith("#") and l.strip().endswith(".lua")
]
chunks = lua.table(*[load(open(os.path.join(d, f), encoding="utf-8").read(), f) for f in toc])
c, b, s, ang, out = lua.globals().RUN(chunks)
print(f"files={toc} checkboxes={c} buttons={b} sliders={s} peak_textures_shown={ang}")
print(out)
