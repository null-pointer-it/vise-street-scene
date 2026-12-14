--!strict
-- VISE Street Scene: settings (companion to street_scene.luau), GTA VI 1.0.2.1 with VISE 0.5.0
--
-- On the phone: a "Street Scene" tile on the home screen opens this page. HOME (keyboard) opens it
-- only when the tile couldn't be added (an older VISE).
--
-- The page is full screen, in the look of the game's own Settings. Up / down pick a row, left /
-- right change it, Backspace closes. The settings are saved and sent to
-- street_scene.luau, which applies them straight away.

local UI = require("ui_kit")

local OPEN_KEY = "HOME"

local function saved(key: string, default: number): number
    local v = vise.storage.get(key)
    return if type(v) == "number" then v else default
end

-- each setting is the index of its choice
local settings = {
    spots = saved("set_spots", 3),     -- Off, Rare, Normal, Often
    rivals = saved("set_rivals", 3),   -- up to 1, 2, 3 rivals at a race spot
    accept = saved("set_accept", 2),   -- Rarely, Sometimes, Often, Always
    cops = saved("set_cops", 3),       -- Off, Low, Normal, High
    rubber = vise.storage.get("set_rubber") ~= false,
    sound = saved("set_sound", 3),     -- Off, Quiet, Normal, Loud, Max
}

-- street rep, sent by street_scene.luau; shown at the top of the page. The page keeps its own
-- copies of the rows, so the text is put into those (see show_rep), not into these. They're
-- (empty) action rows, not info rows: the page can't scroll back up to rows you can't select.
local rep_text, next_text = "-", "-"
local rep_row = UI.action("Rep", nil, { badge = rep_text, desc = "Win races to earn rep. Losing costs a little." })
local next_row = UI.action("Next", nil, { badge = next_text, desc = "Each tier brings quicker rivals. At the top, a boss racer shows up every few wins." })
local page: any
local function show_rep()
    local list = if page ~= nil then page:list() else nil
    if list == nil or list.rows == nil then
        return
    end
        local keys = { ["Race Spots"] = "spots", Rivals = "rivals", ["Drivers Accept"] = "accept", Cops = "cops", Sounds = "sound" }
    for _, r in list.rows do
        if r.label == "Rep" then
            r.badge = rep_text
        elseif r.label == "Next" then
            r.badge = next_text
        elseif r.kind == "choice" and keys[r.label] ~= nil then
            r.index = (settings :: any)[keys[r.label]]
        elseif r.kind == "toggle" and r.label == "Rubber Banding" then
            r.value = settings.rubber
        end
    end
end
vise.events.on("street_race:rep", function(p: any)
    if type(p) ~= "table" then
        return
    end
    rep_text = string.format("%s  (%d)", tostring(p.tier), tonumber(p.rep) or 0)
    if p.boss then
        next_text = "A boss racer wants you"
    elseif p.next_name ~= nil and p.next_name ~= "" then
        next_text = string.format("%s at %d", tostring(p.next_name), tonumber(p.next_at) or 0)
    else
        next_text = "Top tier"
    end
    show_rep()
end)

local function send()
    vise.events.emit("street_race:settings", settings)
    for k, v in settings do
        vise.storage.set("set_" .. k, v)
    end
end

local function choice(label: string, key: string, options: { string }, desc: string): any
    return UI.choice(label, options, (settings :: any)[key], function(_, i: number)
        (settings :: any)[key] = i
        send()
    end, { desc = desc })
end

page = UI.page({
    title = "VISE Street Scene",
    tabs = {
        { name = "Settings", rows = {
            UI.header("Street Rep"),
            rep_row,
            next_row,
            UI.header("Race"),
            UI.action("Call for a Race", function()
                vise.events.emit("street_race:call", nil)
                page:close()
            end, { desc = "Racers pull up right behind you. Hold the horn to start, then choose the finish." }),
            UI.header("Race Spots"),
            choice("Race Spots", "spots", { "Off", "Rare", "Normal", "Often" },
                "How often a street race starts somewhere near you. At night they come more often."),
            choice("Rivals", "rivals", { "1", "Up to 2", "Up to 3" },
                "How many rivals at a race spot or when you call for a race."),
            UI.header("Racing"),
            choice("Drivers Accept", "accept", { "Rarely", "Sometimes", "Often", "Always" },
                "How often a driver you honk at takes the race. Same-class cars say yes more often."),
            choice("Cops", "cops", { "Off", "Low", "Normal", "High" },
                "The chance the cops notice a race and you get a wanted level."),
            UI.toggle("Rubber Banding", settings.rubber, function(on: boolean)
                settings.rubber = on
                send()
            end, { desc = "Rivals slow down when far ahead of you and speed up when behind." }),
            choice("Sounds", "sound", { "Off", "Quiet", "Normal", "Loud", "Max" },
                "How loud the countdown, race spot chime and win / lose sounds are."),
            UI.header("How To Race"),
            UI.action("Honk Races", nil, { desc = "Pull up next to a car and hold the horn. With no waypoint, you pick who sets the finish." }),
            UI.action("Race Spots", nil, { desc = "A pop-up and a map dot show where a race is starting. Drive there and pull up next to the rival." }),
            UI.action("Car Meets", nil, { desc = "Now and then your phone pings about a car meet and it shows on the map. Stop next to a parked car in your own car to race it." }),
        } },
    },
})

local GameUI_ok, GameUI = pcall(require, "game_ui")
local tile_open = false -- the tile was tapped: the page opens on the next tick

-- The home tile: registered from the tick (the phone bridge is there once the game runs), tried
-- again now and then while the bridge says no, given up after a few tries (reason in the log).
local tile: number? = nil
local tile_tries, tile_wait = 0, 0.0
local function try_tile(dt: number)
    if tile ~= nil or not GameUI_ok or tile_tries >= 5 then
        return
    end
    tile_wait -= dt
    if tile_wait > 0 then
        return
    end
    tile_tries += 1
    tile_wait = 10
    local ok, id, why = pcall(GameUI.phone.app, {
        id = "street_scene",
        label = "Street Scene",
        icon_path = "street_race/icon.png",
        on_open = function()
            tile_open = true
        end,
    })
    if ok and type(id) == "number" then
        tile = id
        vise.log("[street_scene] phone: Street Scene tile added")
    else
        vise.log("[street_scene] phone: no tile (" .. tostring(if ok then why else id) .. ")"
            .. (if tile_tries >= 5 then ", giving up" else ", trying again"))
    end
end
vise.on_unload(function()
    if tile ~= nil and GameUI_ok then
        pcall(GameUI.phone.remove, "app", tile)
    end
end)

-- (not listed on the UI kit's shared Mods page: that page opens with F10, which is VODKA's
-- overlay key, and LB + RB, which the game uses while driving)

-- the race script asks for the settings when it (re)loads
vise.events.on("street_race:hello", function()
    send()
end)
send()

local said = false
vise.on_tick(function(dt: number)
    if not said then
        said = true
        vise.log("[street_scene] settings ready: the Street Scene tile on the phone opens them")
    end
    try_tile(dt)
    if GameUI_ok then
        pcall(GameUI.update)
    end
    if tile_open then
        tile_open = false
        if not UI.is_open(page) then
            show_rep()
            page:open()
        end
    end
    -- HOME only as a fallback: when there's no tile and VISE has given up adding it
    if tile == nil and (not GameUI_ok or tile_tries >= 5) and vise.input.just_pressed(OPEN_KEY) then
        if UI.is_open(page) then
            page:close()
        else
            show_rep()
            page:open()
        end
    end
    UI.tick(dt)
end)
