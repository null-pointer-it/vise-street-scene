--!strict
-- VISE Street Scene: settings (companion to street_scene.luau), GTA VI 1.0.2.1 with VISE 0.4.0
--
-- HOME (keyboard) opens it, in the look of the game's own Settings. Up / down pick a row,
-- left / right change it, Backspace closes. The settings are saved and sent to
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
}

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

local page: any
page = UI.page({
    title = "VISE Street Scene",
    tabs = {
        { name = "Settings", rows = {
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
            UI.header("How To Race"),
            UI.action("Honk Races", nil, { desc = "Pull up next to a car and hold the horn. With no waypoint, you pick who sets the finish." }),
            UI.action("Race Spots", nil, { desc = "A pop-up and a map dot show where a race is starting. Drive there and pull up next to the rival." }),
        } },
    },
})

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
        vise.log("[street_scene] settings ready: " .. OPEN_KEY .. " opens the settings")
    end
    if vise.input.just_pressed(OPEN_KEY) then
        if UI.is_open(page) then
            page:close()
        else
            page:open()
        end
    end
    UI.tick(dt)
end)
