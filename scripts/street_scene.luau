-- VISE Street Scene: street races for GTA VI 1.0.2.1 with VISE (offline single player)
-- An unofficial fan mod; not affiliated with Rockstar Games, Take-Two or the VISE project.
--
-- Free-roam street races against AI rivals.
--
--   Honk races: pull up next to a car with a driver and hold the horn for a second. If they
--   accept, race them to your waypoint; with no waypoint set, pick who chooses the finish.
--   Race spots: now and then a pop-up and a map dot show a street race starting near you.
--   Drive there, pull up next to the rival and accept: it picks the finish. 1-3 rivals.
--   Hold the horn during a race to cancel it.
--   Street rep: wins earn rep and losses cost a little. Higher tiers bring quicker rivals; at the
--   top tier a boss racer shows up every few wins.
--
-- Settings (race spots, rivals, acceptance, cops, rubber banding) are on the HOME screen,
-- in street_scene_settings.luau.

-- Honk next to a car: the game's own yes/no question asks if you want to race that driver
local UI = require("ui_kit")
-- real time in seconds (for telling when the game was paused): VISE 0.5.0's vise.perf.now_ms;
-- nil on an older VISE
local perf: any = (vise :: any).perf
local clock: (() -> number)? = if type(perf) == "table" and type(perf.now_ms) == "function"
    then function(): number
        return perf.now_ms() / 1000
    end
    else nil
local asking = false
-- Not everyone races: the chance a driver takes the challenge, higher when their car is the same
-- class as yours (they think they can win). A driver who said no won't be asked again.
local ACCEPT_CHANCE = 0.30
local ACCEPT_CHANCE_SAME_CLASS = 0.55
local declined: { [string]: boolean } = {}

local DECLINE_LINES = {
    "The driver ignores you.",
    "The driver shakes their head. Not today.",
    "The driver flips you off and looks away.",
    "The driver locks the doors and stares straight ahead.",
    "\"Grow up.\" They're not interested.",
    "The driver laughs at your car. No race.",
}
local GameUI = require("game_ui")
local RIVAL_BLIP_COLOUR = 0x333FC632 -- COLOR_RED
local HORN_HOLD_S = 1.0
local CHALLENGE_RADIUS_M = 25.0
local FINISH_RADIUS_M = 30.0
-- Driving style flags (GTA V's bit layout; bit 10 = reverse is confirmed for 1.0.2.1).
-- 2883621 drove fine but has bit 0 "stop for cars" set, so the rival queued behind traffic.
-- This is the same value without bit 0, plus 512 "drive into oncoming lanes". (A bigger set of
-- unconfirmed bits made the rival sit still, so only these.)
--   4 swerve around cars, 32 steer around objects, 512 oncoming lanes, 262144 shortcuts,
--   524288 change lanes around traffic, 2097152 use switched-off roads; no "stop at lights"
local RIVAL_STYLE = 2883621 - 1 + 512
local MAX_RIVALS = 3     -- at a race spot: 1 to this many rivals
local COPS_CHANCE = 0.25          -- chance per race that the cops notice
local COPS_AFTER_S = { 8, 25 }    -- seconds into the race when they do
local COPS_ESCALATE_S = 45        -- a second star if the race is still on this much later
local COPS_MAX_STARS = 2
-- The race's route to the finish: drawn like a mission's (VISE 0.5.0's VISE::_START_GPS_ROUTE) in
-- a GPS slot of our own, in yellow, instead of your waypoint
local GPS_SLOT = 2
local GPS_COLOUR = 0x96085F9C      -- COLOR_YELLOW
local NO_ENTITY = string.rep("\0", 16)

-- More rivals at a race spot: empty cars like the main rival, each with its own place on the route.
-- Progress watch for any rival: if its distance to the finish hasn't dropped by 20 m in 5 s,
-- it's stalled (wedged, crawling, gone the wrong way)
type Progress = { t: number, left: number, stalls: number }

type ExtraJob = { x: number, y: number, model: string, t: number, asked: boolean, found: boolean,
    dropped: boolean }

type Extra = { veh: string, cp: number, ap_x: number, ap_y: number, check_t: number, left: number,
    done: boolean, blip: number?, blip_t: number, kick_t: number, stops: number, off_t: number,
    slow_t: number, warp_t: number, prog: Progress }

type Race = {
    phase: string,            -- "countdown" | "racing" | "done"
    t: number,                -- seconds in this phase
    rival_veh: string,
    rival_ped: string,
    fx: number, fy: number, fz: number,
    shown: number,            -- last countdown number shown
    check_t: number,          -- seconds since the task was given
    log_t: number?,
    blip: number?,            -- the rival's map blip
    meet: boolean?,           -- a race spot: the rival waits there and picks the finish
    ask_cool: number?, far_t: number?, pick_tries: number?,
    off_t: number?, warp_t: number?,
    map_wall: number?, map_paused: boolean?,
    cops: boolean?, cops_at: number?, cops_stars: number?, boss: boolean?, bet: number?,
    bet_asked: boolean?, bet_waiting: boolean?, bet_pick: number?,
    line_wait: number?, cover_hold: number?, spot_blip: number?,
    extras: { Extra }?, extra_jobs: { ExtraJob }?,
    cum: { number }?, my_cp: number?, start_x: number?, start_y: number?, start_z: number?,
    finished_n: number?, main_done: boolean?, called: boolean?,
    asked_finish: boolean?, leave_t: number?, prog: Progress?, far_kick_t: number?, far_stop: number?,
    out_t: number?, block_t: number?,
    lined: boolean?, pre_route: { { x: number, y: number, z: number } }?, my_veh: string?,
    blip_tries: number?, blip_t: number?,
    route: { { x: number, y: number, z: number } }, -- targets for the rival, the finish last
    car_model: string,        -- u64 model hashes for the spawn
    ap_x: number, ap_y: number, -- the autopilot's current target
    ap_speed: number,
    sx: number, sy: number, sz: number, sh: number, -- where the rival car goes, and its heading
    spawn_t: number,          -- seconds in the current spawn step
    cp: number,               -- the checkpoint the rival is driving to
    cp_left: number,          -- rival's distance to that checkpoint
    result: string?,
    me_left: number, rival_left: number,
}

local race: Race? = nil
local call_pending = false
local horn_held = 0.0
local horn_fired = false
local hud_lines: { string } = {}
-- the big result banner: text, colour, seconds left
local banner: { text: string, sub: string, r: number, g: number, b: number, left: number }? = nil
local BANNER_S = 6.0

-- the black screen over the line-up (drawn by the UI kit, so it shows without VISE's overlay)
local cover_alpha, cover_target = 0, 0
local COVER_SPEED = 3.5 -- per second: about 0.3 s to black and back
UI.hud(function(_dt: number)
    if cover_alpha > 0 then
        UI.draw.rect(0, 0, UI.width(), UI.height(), { 0, 0, 0, cover_alpha })
    end
end)

local function call(name: string, sig: string, ...: any): (boolean, ...any)
    return pcall(vise.native.call, name, sig, ...)
end

local function say(text: string, ms: number)
    local words = buffer.create(#text + 1)
    buffer.writestring(words, 0, text)
    local ok, id = call("VISE::_SHOW_OBJECTIVE", "buf,i32->u32", words, ms)
    if not ok or id == 0 then
        vise.log("[street_scene] " .. text)
    end
end

-- Sounds (scripts\street_race\sounds, made for this mod): the countdown, a race spot appearing,
-- winning and losing. Missing files or an older VISE: silent.
-- Played with play_at for its volume (this script never sets a listener, so they play centred, like
-- a plain sound); SOUND_VOLUME from the settings page, 0 = off.
local SOUND_VOLUME = 0.35
local function sound(name: string)
    if SOUND_VOLUME <= 0 then
        return
    end
    local vol = SOUND_VOLUME
    pcall(function()
        (vise :: any).audio.play_at("street_race/sounds/" .. name .. ".wav", 0, 0, 0, { volume = vol })
    end)
end

-- A story mission is on (VISE 0.5.0's vise.gameui.mission_flag): no race spots, honk races or
-- called races then. Older VISE: never.
local function in_mission(): boolean
    local ok, on = pcall(function()
        return (vise :: any).gameui.mission_flag()
    end)
    return ok and on == true
end

-- Map dots of our own colour (VISE 0.5.0's map styles): the game's waypoint dot, yellow for a
-- race spot and red for rivals. Made once from the tick; nil (VISE's plain dot with a colour, as
-- before) when the map styles aren't there.
local spot_style: number? = nil
local rival_style: number? = nil
local styles_tried = false
local function make_styles()
    if styles_tried then
        return
    end
    styles_tried = true
    local WAYPOINT_STYLE = 0x85C4987B -- BLIP_STYLE_WAYPOINT, the dot VISE's blips use
    local ok1, a, why1 = pcall(GameUI.map.style, "race_spot", { parent = WAYPOINT_STYLE, sprite_color = 0xFFC814 })
    local ok2, b, why2 = pcall(GameUI.map.style, "race_rival", { parent = WAYPOINT_STYLE, sprite_color = 0xE03228 })
    spot_style = if ok1 and type(a) == "number" then a else nil
    rival_style = if ok2 and type(b) == "number" then b else nil
    vise.log(string.format("[street_scene] map dots: race spot %s, rivals %s",
        if spot_style then "yellow" else "plain (" .. tostring(if ok1 then why1 else a) .. ")",
        if rival_style then "red" else "plain (" .. tostring(if ok2 then why2 else b) .. ")"))
end

-- A blip with our style and a name on the map, falling back to the plain coloured dot
local function race_blip(x: number, y: number, z: number, style: number?, colour: number, name: string): (number?, string?)
    if style ~= nil then
        local id = GameUI.blip({ coords = { x = x, y = y, z = z }, style = style, text = name })
        if id then
            return id, nil
        end
        id = GameUI.blip({ coords = { x = x, y = y, z = z }, style = style })
        if id then
            return id, nil
        end
    end
    return GameUI.blip({ coords = { x = x, y = y, z = z }, color = colour })
end

local function coords(entity: string): (number?, number?, number?)
    local ok, x, y, z = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", entity, true)
    if ok then
        return x, y, z
    end
    return nil, nil, nil
end

-- The ground's height at x, y: probed downward from a few heights above `hint` (the game's
-- collision there is asked for first). nil when there is no ground there yet (not streamed in).
-- GPS route points are not on the ground (they can be metres above or below the road), so cars are
-- put at this height wherever it can be had.
local function ground_at(x: number, y: number, hint: number): number?
    call("STREAMING::REQUEST_COLLISION_AT_COORD", "v3->", x, y, hint)
    local out_z, out_n = buffer.create(4), buffer.create(16)
    for _, up in { 3, 15, 50, 150 } do
        local ok, hit = call("MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD", "v3,buf,buf->b", x, y, hint + up, out_z, out_n)
        if ok and hit == true then
            local gz = buffer.readf32(out_z, 0)
            if gz == gz and gz > -200 and gz < 3000 then
                return gz
            end
        end
    end
    return nil
end

-- A spawned car that has come into range: onto the ground if it's floating (or sunk) by more than
-- half a metre
local function settle(veh: string, what: string)
    local x, y, z = coords(veh)
    if x == nil then
        return
    end
    local gz = ground_at(x :: number, y :: number, z :: number)
    if gz ~= nil and math.abs((z :: number) - gz) > 0.5 then
        call("ENTITY::SET_ENTITY_COORDS", "h,v3,b,b,b,f32->", veh, x, y, gz + 0.3, false, false, false, 0.0)
        -- (vise.log: `log` is declared further down)
        vise.log(string.format("[street_scene] %s was at height %.1f, the ground at %.1f: put on it", what, z :: number, gz))
    end
    call("VEHICLE::SET_VEHICLE_ON_GROUND_PROPERLY", "h,f32->b", veh, 5.0)
end

local function dist2d(ax: number, ay: number, bx: number, by: number): number
    return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
end

local function exists(entity: string): boolean
    if not vise.native.handle_valid(entity) then
        return false
    end
    local ok, e = call("ENTITY::DOES_ENTITY_EXIST", "h->b", entity)
    return ok and e
end

local function log(text: string)
    vise.log("[street_scene] " .. text)
end

-- Street rep: wins earn it, losses cost a little. Each tier brings quicker rivals and drivers
-- who turn you down more often unless your car is in their class. At the top tier, every few
-- wins a boss racer waits at the next race spot: one fast car, no easing off, big rep.
local REP_TIERS = {
    { at = 0, name = "Nobody", speed = 0.92, accept = 1.0 },
    { at = 50, name = "Known", speed = 1.0, accept = 0.9 },
    { at = 150, name = "Respected", speed = 1.07, accept = 0.75 },
    { at = 300, name = "Feared", speed = 1.14, accept = 0.6 },
}
local BOSS_EVERY = 3     -- wins at the top tier before a boss shows up
local BOSS_SPEED = 1.25
local BOSS_REP = 40
local REP_LOSS = 3

local function stored_number(key: string): number
    local v = vise.storage.get(key)
    return if type(v) == "number" then v else 0
end
local rep = stored_number("rep")
local top_wins = stored_number("rep_top_wins")
local boss_due = vise.storage.get("rep_boss_due") == true

local function tier_of(points: number): number
    local t = 1
    for i, tier in REP_TIERS do
        if points >= tier.at then
            t = i
        end
    end
    return t
end

local function send_rep()
    local t = tier_of(rep)
    local nxt = REP_TIERS[t + 1]
    vise.events.emit("street_race:rep", {
        rep = rep, tier = REP_TIERS[t].name, boss = boss_due,
        next_name = if nxt then nxt.name else "", next_at = if nxt then nxt.at else 0,
    })
end

-- Rep goes with the story save (VISE 0.5.0's save_get / save_set): each save keeps the rep you had
-- when it was made, and loading it brings that back. vise.storage keeps a copy too (older VISE,
-- and the start for a save made before this: it takes the rep you have when you first load it).
local SAVE_NAME = "VISE Street Scene"
local save_gen = -1 -- the story save generation the rep is from (-1: not looked yet)

local function encode_rep(): string
    return string.format("1|%d|%d|%d", rep, top_wins, if boss_due then 1 else 0)
end

local function save_rep()
    vise.storage.set("rep", rep)
    vise.storage.set("rep_top_wins", top_wins)
    vise.storage.set("rep_boss_due", boss_due)
    if save_gen >= 0 then
        local gen = save_gen
        pcall(function()
            (vise :: any).gameui.save_set(SAVE_NAME, gen, encode_rep())
        end)
    end
    send_rep()
end

-- From the tick: a story save was loaded (or this is the first look): take its rep
local function save_sync()
    local ok, gen, payload, why = pcall(function()
        return (vise :: any).gameui.save_get(SAVE_NAME)
    end)
    if not ok or type(gen) ~= "number" or gen == save_gen then
        return
    end
    save_gen = gen
    if type(payload) == "string" then
        local v, r, tw, b = string.match(payload, "^(%d+)|(%d+)|(%d+)|(%d+)$")
        if v ~= nil then
            rep, top_wins, boss_due = tonumber(r) or 0, tonumber(tw) or 0, b == "1"
            vise.storage.set("rep", rep)
            vise.storage.set("rep_top_wins", top_wins)
            vise.storage.set("rep_boss_due", boss_due)
            vise.log(string.format("[street_scene] rep from your story save: %d", rep))
        end
    elseif why == "not_read" then
        vise.log("[street_scene] rep: the story save couldn't be read, keeping " .. rep)
    else
        -- a save from before: it starts with the rep you have now
        pcall(function()
            (vise :: any).gameui.save_set(SAVE_NAME, gen, encode_rep())
        end)
        vise.log(string.format("[street_scene] rep: this story save had none, it starts at %d", rep))
    end
    send_rep()
end

-- Money on a race (VISE 0.5.0's VISE::_ADD_CASH, the wallet): each racer puts in the bet, the
-- winner takes it all. You win the bet once per rival you beat to the line in first place, and
-- lose your bet otherwise (a cancelled race costs nothing). A boss race is double. You pick it at
-- the start line, before the countdown, from what your wallet holds ("No bet" is always there).
local WALLET = 0x96F2DE61 -- PATHSET_PLAYER_CURRENCY
local BETS_ON = true
local BET_STEPS = { 500, 1000, 5000, 10000 }

local function money(n: number): string
    local s = tostring(math.floor(math.abs(n)))
    local out = ""
    while #s > 3 do
        out = "," .. string.sub(s, -3) .. out
        s = string.sub(s, 1, -4)
    end
    return "$" .. s .. out
end

-- The vehicle autopilot (found by testing on 1.0.2.1): after _ALLOW_AUTOPILOT_FOR_VEHICLE + _SET_AUTOPILOT_ACTIVE,
-- _TASK_VEHICLE_AUTOPILOT_TO_COORD(car, mode, point, speed, flags) drives the car to the point
-- when flags is 0. Mode 1 went straight at it (~30 km/h), mode 3 faster (~70 km/h, most of the
-- way toward it); a driving style in flags, or extra destination calls, stopped it.
local AUTOPILOT_MODE = 3
local AUTOPILOT_SPEED = 45.0
-- Rubber banding: the rival's autopilot speed by how far it leads (+) or trails (-) you, in metres
-- of race distance. Close races stay close; a big lead or deficit gets evened out.
local RUBBER_BAND = {
    { lead = 200, speed = 22.0 },   -- way ahead: ease off a lot
    { lead = 100, speed = 30.0 },   -- clearly ahead
    { lead = -60, speed = 45.0 },   -- close race: normal
    { lead = -150, speed = 60.0 },  -- behind: push
    { lead = -math.huge, speed = 75.0 }, -- far behind: flat out
}
local RUBBER_ON = true
local function rubber_band_speed(lead: number): number
    local cur = race
    if cur and cur.boss then
        -- a boss never eases off, only pushes when behind
        local speed = AUTOPILOT_SPEED
        if RUBBER_ON then
            for _, step in RUBBER_BAND do
                if lead >= step.lead then
                    speed = math.max(step.speed, AUTOPILOT_SPEED)
                    break
                end
            end
        end
        return speed * BOSS_SPEED
    end
    local mult = REP_TIERS[tier_of(rep)].speed
    if not RUBBER_ON then
        return AUTOPILOT_SPEED * mult
    end
    for _, step in RUBBER_BAND do
        if lead >= step.lead then
            return step.speed * mult
        end
    end
    return AUTOPILOT_SPEED * mult
end

-- Rep for a race that ended: place 1 = won, a higher place = beat some, nil = lost. Returns the
-- line for the result banner.
local function race_rep(r: Race, place: number?, total: number): string
    local before = tier_of(rep)
    local delta = 0
    if r.boss then
        if place == 1 then
            delta = BOSS_REP
            boss_due = false
        else
            delta = -REP_LOSS -- the boss stays due: it's at the next race spot again
        end
    elseif place == 1 then
        delta = 10 * total + (if (r.cops_stars or 0) > 0 then 5 else 0)
        if before == #REP_TIERS and not boss_due then
            top_wins += 1
            if top_wins >= BOSS_EVERY then
                top_wins, boss_due = 0, true
                pcall(UI.notify, "Word is out. A boss racer wants you: watch for the next race spot.",
                    { title = "Street Race" })
            end
        end
    elseif place ~= nil then
        delta = 4 * (total + 1 - place)
    else
        delta = -REP_LOSS
    end
    rep = math.max(0, rep + delta)
    save_rep()
    local now = tier_of(rep)
    log(string.format("rep %+d -> %d (%s)%s", delta, rep, REP_TIERS[now].name, if r.boss then ", boss race" else ""))
    if now > before then
        pcall(UI.notify, "You're " .. REP_TIERS[now].name .. " now. Rivals get quicker.", { title = "Street Rep" })
    elseif now < before then
        pcall(UI.notify, "Your rep dropped to " .. REP_TIERS[now].name .. ".", { title = "Street Rep" })
    end
    if place == 1 then
        sound("win")
    elseif place == nil then
        sound("lose")
    end
    return string.format("%s%d rep", if delta >= 0 then "+" else "", delta)
end

-- The bet's money for a race that ended (place as race_rep); the line for the result banner
local function race_cash(r: Race, place: number?, total: number): string
    local bet = r.bet or 0
    if bet <= 0 then
        return ""
    end
    r.bet = 0 -- paid once
    local delta = if place == 1 then bet * total else -bet
    local ok, balance = call("VISE::_ADD_CASH", "u32,i64->i64", WALLET, delta)
    log(string.format("bet %s%s: wallet now %s", if delta >= 0 then "+" else "-", money(delta),
        if ok and type(balance) == "number" then money(balance) else tostring(balance)))
    if not ok or type(balance) ~= "number" or balance < 0 then
        return ""
    end
    return "   " .. (if delta >= 0 then "+" else "-") .. money(delta)
end
local AUTOPILOT_AHEAD_M = 70.0      -- target this far ahead along your route
local AUTOPILOT_RETARGET_M = 35.0   -- new target once the car is this close to the old one
local OFF_ROUTE_M = 90.0            -- this far from the route for 3 s: the rival is lost
local WARP_OFF_ROUTE_M = 120.0      -- this far, and far from you: put it back on the route

-- Whether a lost or stuck rival may be put back on the route: when it's well away from you (being
-- "on screen" counts for nothing then: a car 300 m off is on screen and still too small to see
-- jump), or out of view and not right next to you
local function can_warp(veh: string, me_x: number, me_y: number): boolean
    local vx, vy = coords(veh)
    if vx == nil then
        return false
    end
    local d = dist2d(me_x, me_y, vx :: number, vy :: number)
    if d > 150 then
        return true
    end
    local _, seen = call("ENTITY::IS_ENTITY_ON_SCREEN", "h->b", veh)
    return not seen and d > 60
end

local function route_ahead(r: Race, metres: number): (number, number, number)
    local k, walked = r.cp, 0
    while k < #r.route and walked < metres do
        walked += dist2d(r.route[k].x, r.route[k].y, r.route[k + 1].x, r.route[k + 1].y)
        k += 1
    end
    local t = r.route[k]
    return t.x, t.y, t.z
end

local function give_autopilot(r: Race): boolean
    local tx, ty, tz = route_ahead(r, AUTOPILOT_AHEAD_M)
    call("VEHICLE::_ALLOW_AUTOPILOT_FOR_VEHICLE", "h,b->", r.rival_veh, true)
    call("VEHICLE::_SET_AUTOPILOT_ACTIVE", "h,b->", r.rival_veh, true)
    call("TASK::_REQUEST_AUTOPILOT_DRIVE_FLAG", "h,b->", r.rival_veh, true)
    local speed = rubber_band_speed(r.me_left - r.rival_left)
    local ok, err = call("TASK::_TASK_VEHICLE_AUTOPILOT_TO_COORD", "h,i32,v3,f32,u32->",
        r.rival_veh, AUTOPILOT_MODE, tx, ty, tz, speed, 0)
    r.ap_speed = speed
    if not ok then
        log("autopilot refused: " .. tostring(err))
        return false
    end
    r.ap_x, r.ap_y = tx, ty
    return true
end

local function extra_autopilot(r: Race, e: Extra)
    local k, walked = e.cp, 0
    while k < #r.route and walked < AUTOPILOT_AHEAD_M do
        walked += dist2d(r.route[k].x, r.route[k].y, r.route[k + 1].x, r.route[k + 1].y)
        k += 1
    end
    local t = r.route[k]
    call("VEHICLE::_ALLOW_AUTOPILOT_FOR_VEHICLE", "h,b->", e.veh, true)
    call("VEHICLE::_SET_AUTOPILOT_ACTIVE", "h,b->", e.veh, true)
    call("TASK::_REQUEST_AUTOPILOT_DRIVE_FLAG", "h,b->", e.veh, true)
    call("TASK::_TASK_VEHICLE_AUTOPILOT_TO_COORD", "h,i32,v3,f32,u32->", e.veh, AUTOPILOT_MODE,
        t.x, t.y, t.z, rubber_band_speed(r.me_left - e.left), 0)
    e.ap_x, e.ap_y, e.check_t = t.x, t.y, 0
end

-- The rival's orders: the autopilot to the next stretch of the route, and (for a traffic car with
-- a driver) the driver made a racer
local function give_rival_task(r: Race)
    give_autopilot(r)
    if exists(r.rival_ped) then
        call("PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", r.rival_ped, true)
        call("PED::SET_DRIVER_ABILITY", "h,f32->", r.rival_ped, 1.0)
        call("PED::SET_DRIVER_AGGRESSIVENESS", "h,f32->", r.rival_ped, 1.0)
        call("PED::SET_DRIVER_RACING_MODIFIER", "h,f32->", r.rival_ped, 1.0)
        call("TASK::SET_DRIVE_TASK_DRIVING_STYLE", "h,u32->", r.rival_ped, RIVAL_STYLE)
    end
    r.check_t = 0
end

-- Rivals from finished races: autopilot off and handed back to the game's traffic (the driver's
-- normal routine takes over, which is what kept stealing them during races), then car and driver
-- are removed once they're 150 m from you (or after 3 minutes, in case they never get that far).
local leaving: { { veh: string, ped: string, t: number, deleting: boolean?, del_t: number? } } = {}

-- Before the countdown: both cars side by side at the start of the route, facing along it, held
-- still until GO. Only when the start is close (no teleporting across town).
local LINE_UP_MAX_M = 60.0
local LINE_UP_GAP_M = 2.6        -- each car this far to the side of the route's middle

local function hold(veh: string, on: boolean)
    call("ENTITY::FREEZE_ENTITY_POSITION", "h,b->", veh, on)
end

-- Distance left to the finish along the route from (x, y), near route point cp; a straight line
-- to the finish before the route is known
local function route_left(r: Race, cp: number, x: number, y: number): number
    local cum = r.cum
    if cum == nil or r.route[cp] == nil or cum[cp] == nil then
        return dist2d(x, y, r.fx, r.fy)
    end
    return dist2d(x, y, r.route[cp].x, r.route[cp].y) + cum[cp]
end

-- A stalled rival: first a nudge (aim again, a push); from the second stall on, if it's away from
-- you (can_warp), it's put a few checkpoints on along the route
local function unstall(r: Race, veh: string, cp: number, p: Progress, me_x: number, me_y: number,
    aim: (number) -> ()): number
    p.stalls += 1
    if p.stalls >= 2 and can_warp(veh, me_x, me_y) and #r.route > cp + 3 then
        local k = math.min(#r.route - 2, cp + 2)
        local a, b = r.route[k], r.route[k + 1]
        call("ENTITY::SET_ENTITY_COORDS", "h,v3,b,b,b,f32->", veh, a.x, a.y, (ground_at(a.x, a.y, a.z) or a.z) + 0.5,
            false, false, false, 0.0)
        call("ENTITY::SET_ENTITY_HEADING", "h,f32->", veh, math.atan2(-(b.x - a.x), b.y - a.y))
        call("VEHICLE::SET_VEHICLE_ON_GROUND_PROPERLY", "h,f32->b", veh, 5.0)
        aim(k)
        call("VEHICLE::SET_VEHICLE_FORWARD_SPEED", "h,f32,b->", veh, 20.0, false)
        log(string.format("a rival stalled (%d): put back on the route at checkpoint %d", p.stalls, k))
        return k
    end
    aim(cp)
    call("VEHICLE::SET_VEHICLE_FORWARD_SPEED", "h,f32,b->", veh, 12.0, false)
    log(string.format("a rival stalled (%d) at checkpoint %d: nudged", p.stalls, cp))
    return cp
end

local function watch(p: Progress, left: number, dt: number): boolean
    p.t += dt
    if p.t < 5 then
        return false
    end
    local stalled = p.left - left < 20
    p.t, p.left = 0, left
    if not stalled then
        p.stalls = 0
    end
    return stalled
end

local function release_line(r: Race)
    if r.my_veh and exists(r.my_veh :: string) then
        hold(r.my_veh :: string, false)
    end
    for _, e in r.extras or {} do
        if exists(e.veh) then
            hold(e.veh, false)
        end
    end
    if exists(r.rival_veh) then
        hold(r.rival_veh, false)
    end
end

local function stop_race(reason: string?)
    local r = race
    if r == nil then
        return
    end
    release_line(r)
    if exists(r.rival_veh) and r.meet then
        call("ENTITY::FREEZE_ENTITY_POSITION", "h,b->", r.rival_veh, false)
    end
    if exists(r.rival_veh) then
        -- drive on like traffic: autopilot mode 4 just cruises around (with the race
        -- target gone it just keeps driving), at a calm speed
        local vx, vy, vz = coords(r.rival_veh)
        call("TASK::_TASK_VEHICLE_AUTOPILOT_TO_COORD", "h,i32,v3,f32,u32->", r.rival_veh, 4,
            vx or r.fx, vy or r.fy, vz or r.fz, 15.0, 0)
        if exists(r.rival_ped) then
            call("PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", r.rival_ped, false)
            -- calm driving again: normal skill, no aggression
            call("PED::SET_DRIVER_AGGRESSIVENESS", "h,f32->", r.rival_ped, 0.0)
            call("PED::SET_DRIVER_RACING_MODIFIER", "h,f32->", r.rival_ped, 0.0)
        end
        if r.car_model == "" then
            -- a traffic car: it was already in the world, so it stays. Give it back to the game,
            -- which removes it on its own like any other traffic when it's out of the way.
            for _, e in { r.rival_ped, r.rival_veh } do
                if exists(e) then
                    local b = buffer.create(16)
                    buffer.writestring(b, 0, e)
                    call("ENTITY::SET_ENTITY_AS_NO_LONGER_NEEDED", "buf->", b)
                end
            end
            log("race over (" .. tostring(reason) .. "): traffic rival released back to the game")
        else
            -- a car we spawned: removed once it's far from you
            table.insert(leaving, { veh = r.rival_veh, ped = r.rival_ped, t = 0 })
            log("race over (" .. tostring(reason) .. "): spawned rival handed back to traffic")
        end
    end
    for _, e in r.extras or {} do
        if exists(e.veh) then
            local vx, vy, vz = coords(e.veh)
            call("TASK::_TASK_VEHICLE_AUTOPILOT_TO_COORD", "h,i32,v3,f32,u32->", e.veh, 4,
                vx or r.fx, vy or r.fy, vz or r.fz, 15.0, 0)
            table.insert(leaving, { veh = e.veh, ped = NO_ENTITY, t = 0 })
        end
        if e.blip then
            GameUI.remove_blip(e.blip)
        end
    end
    call("PATH::_STOP_ROUTE_IN_GPS_SLOT", "i32->", GPS_SLOT)
    -- the finish waypoint and its route go too (only if the waypoint is still the race's finish)
    local _, wp_on = call("MAP::IS_WAYPOINT_ACTIVE", "->b")
    if wp_on then
        local _, wx, wy = call("MAP::_GET_WAYPOINT_COORDS", "->v3")
        if wx ~= nil and dist2d(wx, wy, r.fx, r.fy) < 150 then
            call("MAP::CLEAR_GPS_PLAYER_WAYPOINT", "->")
            call("MAP::SET_WAYPOINT_OFF", "->")
            log("finish waypoint cleared")
        end
    end
    if r.blip then
        GameUI.remove_blip(r.blip)
    end
    if r.spot_blip then
        GameUI.remove_blip(r.spot_blip :: number)
    end
    if exists(r.rival_ped) then
        -- hand the driver back to the game's traffic
        call("TASK::CLEAR_PED_TASKS", "h,b,b->", r.rival_ped, false, false)
    end
    if reason then
        say(reason, 6000)
    end
    race = nil
    hud_lines = {}
end

-- The game's "vehicles near this ped" list (the call vise-menu uses): it writes the address of a
-- managed array into our buffer; the array holds a count at +0x10 and 16-byte handles from +0x28.
local function nearby_vehicles(me: string): { string }
    local out = {}
    local box = buffer.create(64)
    local ok = call("PED::GET_PED_NEARBY_VEHICLES", "h,buf->", me, box)
    if not ok then
        return out
    end
    local lo, hi = buffer.readu32(box, 0), buffer.readu32(box, 4)
    if hi == 0 and lo < 0x10000 then
        return out
    end
    local addr = string.format("0x%08X%08X", hi, lo)
    local head = vise.memory.read(addr, 0x28)
    if head == nil then
        return out
    end
    local count = buffer.readu32(head, 0x10)
    if count == 0 or count > 256 then
        return out
    end
    local items = vise.memory.read(addr, 0x28 + count * 16)
    if items == nil then
        return out
    end
    for i = 0, count - 1 do
        local h = buffer.readstring(items, 0x28 + i * 16, 16)
        if vise.native.handle_valid(h) then
            table.insert(out, h)
        end
    end
    return out
end

-- Clears traffic (and parked cars) round the start line while the screen is dark, so nobody
-- crashes into a stranger at GO. The race cars are the script's own (mission) cars, which the
-- clear leaves alone; checked after anyway.
local CLEAR_START_M = 45.0
local function clear_start(r: Race, me: string)
    local x, y, z = r.start_x, r.start_y, r.start_z
    if x == nil then
        local mx, my, mz = coords(me)
        x, y, z = mx, my, mz
    end
    if x == nil then
        return
    end
    local before = 0
    for _ in nearby_vehicles(me) do
        before += 1
    end
    local ok = call("MISC::CLEAR_AREA", "v3,f32,u64->", x, y, z, CLEAR_START_M, "0x0000000000000000")
    local after = 0
    for _ in nearby_vehicles(me) do
        after += 1
    end
    local ours = exists(r.rival_veh)
    for _, e in r.extras or {} do
        ours = ours and exists(e.veh)
    end
    log(string.format("start line cleared (%s): cars around %d -> %d, race cars all still there: %s",
        if ok then "ok" else "refused", before, after, tostring(ours)))
end



-- Your waypoint's GPS route (slot 0 is the player's waypoint): the rival drives it checkpoint by
-- checkpoint, so you both race the same roads.
-- _GET_POINT_OF_ROUTE_IN_GPS_SLOT is (slot, &index, &point) as far as two crashes tell: nobody had
-- used it before. The call is logged first in case it takes the game down.
local WAYPOINT_SLOT = 0
local ROUTE_STEP_M = 25.0 -- route points at least this far apart become checkpoints

-- Crash guard: the key is set just before the first risky call and cleared once a point reads
-- fine. If the game crashed in between, the key is still there at the next start, and the GPS
-- route is skipped from then on (the rival drives to the finish its own way).
if vise.storage.get("gps_read_trying") then
    vise.storage.set("gps_read_broken", true)
    vise.storage.remove("gps_read_trying")
end

local function waypoint_route(): { { x: number, y: number, z: number } }?
    if vise.storage.get("gps_read_broken") then
        log("waypoint route: skipped (reading it crashed the game before)")
        return nil
    end
    local ok_h, has = call("PATH::_HAS_ROUTE_IN_GPS_SLOT", "i32->b", WAYPOINT_SLOT)
    if not ok_h or not has then
        log("waypoint route: none")
        return nil
    end
    local ok_c, count = call("PATH::_GET_POINTS_COUNT_OF_ROUTE_IN_GPS_SLOT", "i32->i32", WAYPOINT_SLOT)
    if not ok_c or type(count) ~= "number" or count < 2 or count > 4096 then
        log("waypoint route: point count " .. tostring(count))
        return nil
    end
    log(string.format("waypoint route: %d points, reading them", count))
    local points = {}
    local out = buffer.create(64)
    local index = buffer.create(16)
    for k = 0, count - 1 do
        buffer.fill(out, 0, 0)
        buffer.fill(index, 0, 0)
        buffer.writei32(index, 0, k)
        if k == 0 then
            vise.storage.set("gps_read_trying", true)
        end
        -- (slot, &index, &point): with the point second the game wrote through the third argument,
        -- and with a plain index second it read through the second, so both are pointers
        local ok, got = call("PATH::_GET_POINT_OF_ROUTE_IN_GPS_SLOT", "i32,buf,buf->b", WAYPOINT_SLOT,
            index, out)
        if k == 0 then
            vise.storage.remove("gps_read_trying")
        end
        if not ok then
            log("waypoint route: read failed at " .. k .. ": " .. tostring(got))
            break
        end
        local x, y, z = buffer.readf32(out, 0), buffer.readf32(out, 4), buffer.readf32(out, 8)
        if x ~= x or y ~= y or math.abs(x) > 20000 or math.abs(y) > 20000 or (x == 0 and y == 0) then
            log(string.format("waypoint route: point %d looks wrong (%.1f, %.1f, got=%s)", k, x, y, tostring(got)))
            return nil
        end
        table.insert(points, { x = x, y = y, z = z })
    end
    if #points < 2 then
        return nil
    end
    local route, last = {}, points[1]
    for k = 2, #points do
        local pt = points[k]
        if dist2d(pt.x, pt.y, last.x, last.y) >= ROUTE_STEP_M or k == #points then
            table.insert(route, pt)
            last = pt
        end
    end
    log(string.format("waypoint route: %d checkpoints from %d points (first %.0f, %.0f)",
        #route, #points, route[1].x, route[1].y))
    return route
end

local function line_up(r: Race, me: string)
    r.lined = true
    -- just after a waypoint is set the game's GPS route isn't ready: wait for it (up to 5 s,
    -- the countdown waits too) so the cars can face along it
    local _, my_veh = call("PED::GET_VEHICLE_PED_IS_USING", "h,b->h", me, false)
    if not exists(my_veh) then
        return
    end
    r.my_veh = my_veh
    local _, has_route = call("PATH::_HAS_ROUTE_IN_GPS_SLOT", "i32->b", WAYPOINT_SLOT)
    if not has_route and (r.line_wait or 0) < 5 then
        hold(my_veh, true)
        hold(r.rival_veh, true)
        for _, e in r.extras or {} do hold(e.veh, true) end
        r.lined = false -- no route yet: hold both and try again next tick
        return
    end
    local route = waypoint_route()
    r.pre_route = route
    local mx, my = coords(my_veh)
    local rx, ry = coords(r.rival_veh)
    if (route == nil or #route < 3) and (r.line_wait or 0) < 5 then
        r.lined = false -- try again next tick
        return
    end
    if route == nil or #route < 3 or mx == nil or rx == nil then
        log("line-up skipped: no route after 5 s")
        hold(my_veh, true)
        hold(r.rival_veh, true)
        for _, e in r.extras or {} do hold(e.veh, true) end
        return
    end
    -- the route point nearest you, and the way the route goes from there
    local k, best = 1, math.huge
    for i = 1, math.min(#route, 12) do
        local d = dist2d(mx :: number, my :: number, route[i].x, route[i].y)
        if d < best then
            k, best = i, d
        end
    end
    local a = route[k]
    local b = route[math.min(#route, k + 1)]
    local dx, dy = b.x - a.x, b.y - a.y
    local len = math.sqrt(dx * dx + dy * dy)
    local far = dist2d(rx :: number, ry :: number, a.x, a.y)
    if len < 1 or best > LINE_UP_MAX_M or far > LINE_UP_MAX_M then
        log(string.format("line-up skipped: start %.0f m from you, %.0f m from the rival", best, far))
        hold(my_veh, true)
        hold(r.rival_veh, true)
        for _, e in r.extras or {} do hold(e.veh, true) end
        return
    end
    dx, dy = dx / len, dy / len
    r.start_x, r.start_y, r.start_z = a.x, a.y, a.z
    local h = math.atan2(-dx, dy)
    local sidex, sidey = dy, -dx -- to the right of the way the route goes
    local function on_road(x: number, y: number): boolean
        local ok, yes = call("PATH::IS_POINT_ON_ROAD", "v3->b", x, y, a.z + 1.0)
        return ok and yes == true
    end
    local function put(veh: string, x: number, y: number)
        call("ENTITY::SET_ENTITY_COORDS", "h,v3,b,b,b,f32->", veh, x, y, (ground_at(x, y, a.z) or a.z) + 0.6,
            false, false, false, 0.0)
        call("ENTITY::SET_ENTITY_HEADING", "h,f32->", veh, h)
        call("VEHICLE::SET_VEHICLE_FORWARD_SPEED", "h,f32,b->", veh, 0.0, false)
        call("VEHICLE::SET_VEHICLE_ON_GROUND_PROPERLY", "h,f32->b", veh, 5.0)
        hold(veh, true)
    end
    -- the other rivals: in rows behind, 9 m apart, on the road's middle (held where they are
    -- when that isn't road)
    local function line_extras(first_row: number)
        for i, e in r.extras or {} do
            if exists(e.veh) then
                local back = 9 * (first_row + i - 1)
                local ex, ey = a.x - dx * back, a.y - dy * back
                if on_road(ex, ey) then
                    put(e.veh, ex, ey)
                else
                    hold(e.veh, true)
                end
            end
        end
    end
    -- side by side if both spots are on the road (a normal gap, then a tight one); else one behind
    -- the other in the middle of the road; else leave both where they are
    for _, gap in { LINE_UP_GAP_M, 1.9 } do
        local lx, ly = a.x - sidex * gap, a.y - sidey * gap
        local rx2, ry2 = a.x + sidex * gap, a.y + sidey * gap
        if on_road(lx, ly) and on_road(rx2, ry2) then
            put(my_veh, lx, ly)       -- you on the left
            put(r.rival_veh, rx2, ry2) -- the rival on the right
            line_extras(1)
            log(string.format("lined up side by side, %.1f m gap (moved you %.0f m, the rival %.0f m)", gap * 2, best, far))
            return
        end
    end
    local bx2, by2 = a.x - dx * 9, a.y - dy * 9
    if on_road(a.x, a.y) and on_road(bx2, by2) then
        put(my_veh, a.x, a.y)
        put(r.rival_veh, bx2, by2) -- just behind you
        line_extras(2)
        log("road too narrow: lined up one behind the other")
        return
    end
    hold(my_veh, true)
    hold(r.rival_veh, true)
    for _, e in r.extras or {} do hold(e.veh, true) end
    log("line-up skipped: the start isn't on a road the game knows")
end

local function managed_array(box: buffer): { string }
    local out = {}
    local lo, hi = buffer.readu32(box, 0), buffer.readu32(box, 4)
    if hi == 0 and lo < 0x10000 then
        return out
    end
    local addr = string.format("0x%08X%08X", hi, lo)
    local head = vise.memory.read(addr, 0x28)
    if head == nil then
        return out
    end
    local count = buffer.readu32(head, 0x10)
    if count == 0 or count > 256 then
        return out
    end
    local items = vise.memory.read(addr, 0x28 + count * 16)
    if items == nil then
        return out
    end
    for i = 0, count - 1 do
        local h = buffer.readstring(items, 0x28 + i * 16, 16)
        if vise.native.handle_valid(h) then
            table.insert(out, h)
        end
    end
    return out
end

local function model_of(entity: string): string?
    local ok, m = call("ENTITY::GET_ENTITY_MODEL", "h->u64", entity)
    return if ok then m else nil
end

-- the closest entity of `model` to (x, y) in `list`, within `radius`, not in `skip`
local function find_spawned(list: { string }, model: string, x: number, y: number, radius: number,
    skip: { [string]: boolean }): string?
    local best, best_d = nil, radius
    for _, e in list do
        if not skip[e] and model_of(e) == model then
            local ex, ey = coords(e)
            if ex ~= nil then
                local d = dist2d(ex :: number, ey :: number, x, y)
                if d < best_d then
                    best, best_d = e, d
                end
            end
        end
    end
    return best
end

local last_rival: { string } = {} -- the previous race's car and driver, removed at the next start

local function delete_entity(e: string)
    if exists(e) then
        local b = buffer.create(16)
        buffer.writestring(b, 0, e)
        call("ENTITY::DELETE_ENTITY", "buf->", b)
    end
end

-- The closest car on the road with someone driving it (not you), within `radius`.
local function pick_traffic_rival(me: string, my_veh: string, radius: number?): (string?, string?, number)
    local x, y = coords(my_veh)
    local best_v, best_p, best_d = nil, nil, radius or CHALLENGE_RADIUS_M
    if x == nil then
        return nil, nil, best_d
    end
    for _, v in nearby_vehicles(me) do
        if v ~= my_veh and exists(v) then
            local vx, vy = coords(v)
            if vx ~= nil then
                local d = dist2d(x :: number, y :: number, vx :: number, vy :: number)
                if d < best_d then
                    local ok_d, driver = call("VEHICLE::GET_PED_IN_VEHICLE_SEAT", "h,i32->h", v, -1)
                    local _, mine = call("PED::IS_PED_SITTING_IN_VEHICLE", "h,h->b", me, v)
                    if ok_d and exists(driver) and not mine then
                        best_v, best_p, best_d = v, driver, d
                    end
                end
            end
        end
    end
    return best_v, best_p, best_d
end

-- Race cars from vise-menu's vehicle catalog (plugins/vise-menu/src/vehicle_catalog.hpp), by the
-- game's vehicle class: 0 compacts, 1 sedans, 3 coupes, 4 muscle, 5 sports classics, 6 sports, 7 super
local CAR_POOL: { [number]: { { string } } } = {
    [0] = {
        { "0x64C00B97DCD65192", "Bravado Aphid" }, -- vise-validate: model-hash
        { "0x1A57DBC37E9F7092", "BF Greta" }, -- vise-validate: model-hash
        { "0x585D8E38D55ED8B4", "Maibatsu Iota" }, -- vise-validate: model-hash
        { "0xE72C86983FEF4C16", "Vapid Lowline" }, -- vise-validate: model-hash
        { "0xFA7E8F53297907DC", "Nagasaki Tao" }, -- vise-validate: model-hash
        { "0xBCAF15C845737BDD", "Karin Vivanite" }, -- vise-validate: model-hash
    },
    [1] = {
        { "0x6CA96923A869BA29", "'93 Dundreary Arcturus" }, -- vise-validate: model-hash
        { "0x3E06C57806FDECD2", "Karin Asterope GZ" }, -- vise-validate: model-hash
        { "0xE8C66FF6F335D9C2", "Clarion" }, -- vise-validate: model-hash
        { "0x8DB3B5E206EACA67", "'85 Albany Emperor" }, -- vise-validate: model-hash
        { "0x096412BE222F408B", "'98 Karin Feroci" }, -- vise-validate: model-hash
        { "0xF859BABFBA9680C7", "Karin Intruder" }, -- vise-validate: model-hash
        { "0xEBFC100021CE01E2", "'90 Willard Lasso" }, -- vise-validate: model-hash
        { "0xD955DFF62D34D472", "'20 Declasse Impaler" }, -- vise-validate: model-hash
        { "0x071F190F26C024CC", "'83 Willard Moocher" }, -- vise-validate: model-hash
        { "0xB0BE6E84D970FC62", "'71 Declasse Parkland" }, -- vise-validate: model-hash
        { "0x334A71C4C0F2E29E", "Albany Primo" }, -- vise-validate: model-hash
        { "0x72373068D9E0599E", "'98 Vapid Stanier" }, -- vise-validate: model-hash
        { "0xBF0A70C52349C98F", "Vapid Stanier G2" }, -- vise-validate: model-hash
        { "0x2559BA9E0E35B891", "'95 Willard Trotter" }, -- vise-validate: model-hash
        { "0xB30F87FE30CA5AC0", "Transient" }, -- vise-validate: model-hash
        { "0x78BDE0055076A5DE", "'85 Schyster Woodland" }, -- vise-validate: model-hash
    },
    [3] = {
        { "0x3907B800D6180FB1", "Schyster PMP 700" }, -- vise-validate: model-hash
        { "0x72B512241F9BB986", "Vapid Shifter" }, -- vise-validate: model-hash
        { "0xE35F4C932B2E9C3F", "Buckingham Windsor Drop" }, -- vise-validate: model-hash
        { "0x460AE9E4BC7992D1", "Ubermacht APOC" }, -- vise-validate: model-hash
    },
    [4] = {
        { "0xF2AE22B4FF884488", "Bravado Bogan" }, -- vise-validate: model-hash
        { "0x5E9E7A5F19DC7A1A", "'65 Albany Buccaneer" }, -- vise-validate: model-hash
        { "0x4A107770FE63D53A", "'07 Bravado Buffalo" }, -- vise-validate: model-hash
        { "0x006FB8715D528CAE", "'19 Bravado Buffalo" }, -- vise-validate: model-hash
        { "0x6B51DDE796318472", "'65 Dundreary Chino" }, -- vise-validate: model-hash
        { "0xE0E74980BEB45423", "'59 Albany Devanity" }, -- vise-validate: model-hash
        { "0xA6476A758597B199", "'72 Schyster Deviant" }, -- vise-validate: model-hash
        { "0x01A1AE9AB2380F78", "Vapid Dominator" }, -- vise-validate: model-hash
        { "0xC9B18CF6B7CCF553", "Vapid Dominator ASP" }, -- vise-validate: model-hash
        { "0x72D7BF7ED381CA0C", "Vapid Dominator GT" }, -- vise-validate: model-hash
        { "0x5C47104599AA0B25", "'65 Vapid Dominator" }, -- vise-validate: model-hash
        { "0x1E4C5B339626C217", "Bravado Gauntlet Hellfire" }, -- vise-validate: model-hash
        { "0x89A0FB6C8537830E", "'69 Bravado Gauntlet Custom" }, -- vise-validate: model-hash
        { "0xD15B07BA93B816BD", "'50 Albany Hermes" }, -- vise-validate: model-hash
        { "0x2F81C06CC0A606B0", "'32 Vapid Hustler" }, -- vise-validate: model-hash
        { "0xA8F68CE7E46E0D83", "'95 Declasse Impaler SZ" }, -- vise-validate: model-hash
        { "0x263BED25BE0A4AFA", "'80 Declasse Impaler" }, -- vise-validate: model-hash
        { "0x3FF96578A9E94CCE", "'77 Albany Manana" }, -- vise-validate: model-hash
        { "0x7D409A35DAD5745B", "'77 Imponte Phoenix" }, -- vise-validate: model-hash
        { "0x0BF60E4074345147", "'72 Declasse Picador" }, -- vise-validate: model-hash
        { "0xFD7543F31248CA3A", "'82 Imponte Ruiner" }, -- vise-validate: model-hash
        { "0xC5101D817A676095", "'56 Vapid Slamvan" }, -- vise-validate: model-hash
        { "0x48AE8B3AD2BCF538", "'68 Classique Stallion" }, -- vise-validate: model-hash
        { "0xE5735C4129014981", "'55 Vapid Stanier" }, -- vise-validate: model-hash
        { "0x3D45E1E69EC09232", "'72 Declasse Tulip" }, -- vise-validate: model-hash
        { "0x606B327520962239", "'78 Declasse Tulip M-100" }, -- vise-validate: model-hash
        { "0x4D2A4F546914F0A4", "'74 Declasse Vamos" }, -- vise-validate: model-hash
        { "0x30034415462A23E1", "Declasse Vigero ZX Convertible" }, -- vise-validate: model-hash
    },
    [5] = {
        { "0x2C2AED8CDC208C27", "'85 Dinka Blista" }, -- vise-validate: model-hash
        { "0xA7F6AF9F0637077C", "'95 Grotti Cheetah" }, -- vise-validate: model-hash
        { "0xD13C87879EDBAE35", "'88 Pfister Comet" }, -- vise-validate: model-hash
        { "0xD71B36A1BD18A62C", "'64 Invetero Coquette" }, -- vise-validate: model-hash
        { "0x541613F9417C82BA", "'96 Pegassi Infernus" }, -- vise-validate: model-hash
        { "0x7BC49229355A3150", "'64 Declasse Mamba GT" }, -- vise-validate: model-hash
        { "0x4956E53AFB9AE09A", "'85 Ubermacht Sentinel" }, -- vise-validate: model-hash
        { "0x4491DD0C59FF2889", "'61 Sirius Sungrazer" }, -- vise-validate: model-hash
        { "0x72439F02BA1A9AC3", "'67 Transgressor" }, -- vise-validate: model-hash
    },
    [6] = {
        { "0x81C17FD1616D25F4", "Declasse Akane" }, -- vise-validate: model-hash
        { "0xDA58F0E6EFC40711", "Obey Animus" }, -- vise-validate: model-hash
        { "0x4892BE1F9E76DE37", "Bravado Banshee" }, -- vise-validate: model-hash
        { "0xAB50F48174204E80", "Grotti Carbonizzare" }, -- vise-validate: model-hash
        { "0x08B52B6B0C6D8F2C", "Dinka Chavos XS" }, -- vise-validate: model-hash
        { "0xF061C09618DF81F2", "Pfister Comet S2" }, -- vise-validate: model-hash
        { "0xEAAF21F38026627D", "Invetero Coquette" }, -- vise-validate: model-hash
        { "0x96F79E5E3405B7E9", "Invetero Coquette D10" }, -- vise-validate: model-hash
        { "0x321B763D05866BAD", "Ubermacht Cypher" }, -- vise-validate: model-hash
        { "0x23C17EE8ED35894A", "Obey 8F Drafter" }, -- vise-validate: model-hash
        { "0xD3A19CECE719C563", "'90 Annis Elegy" }, -- vise-validate: model-hash
        { "0xD8AD81C94214C243", "Fathom FR36" }, -- vise-validate: model-hash
        { "0x4C4015FEB328AF2C", "'85 Karin Futo" }, -- vise-validate: model-hash
        { "0xD9B8ECE077B55D68", "'92 Willard Grouse" }, -- vise-validate: model-hash
        { "0x45F41128D3E3CCE2", "Pfister Growler" }, -- vise-validate: model-hash
        { "0x910B1F8191B0BE04", "Ocelot Jugular" }, -- vise-validate: model-hash
        { "0xE37CF089BDAFE9F0", "Pfister Neon" }, -- vise-validate: model-hash
        { "0xD97CB42A0C5CC67D", "Ascot Paragon" }, -- vise-validate: model-hash
        { "0xF213540D1A44A7F7", "Maibatsu Penumbra" }, -- vise-validate: model-hash
        { "0xAB82B7E169E2278E", "'97 Maibatsu Penumbra FF" }, -- vise-validate: model-hash
        { "0xF2126B1FE8E6E83C", "Coil Raiden" }, -- vise-validate: model-hash
        { "0x503D4B6178ED53FF", "Benefactor Schafter V12" }, -- vise-validate: model-hash
        { "0xFC18BB001EEEAB2F", "Benefactor Schafter S" }, -- vise-validate: model-hash
        { "0xCECE28CC3ED61D3E", "Benefactor Spritz" }, -- vise-validate: model-hash
        { "0x370BE17E0B6B7ED5", "Dinka Sugoi" }, -- vise-validate: model-hash
        { "0x17E47FD641C94862", "Emperor Sultan" }, -- vise-validate: model-hash
        { "0x973E6181F0D879DD", "Obey Tailgater S" }, -- vise-validate: model-hash
        { "0xCAD62DB35E82D608", "Emperor Vectre" }, -- vise-validate: model-hash
        { "0xFD47A5EC186F2E11", "Albany V-STR" }, -- vise-validate: model-hash
        { "0x4D7D198C1208432D", "Reynolds Kit Car" }, -- vise-validate: model-hash
    },
    [7] = {
        { "0x9132B1FA6B156C7C", "Progen Emerus" }, -- vise-validate: model-hash
        { "0x53A3F4AE497E0C3B", "Piccia Furia" }, -- vise-validate: model-hash
        { "0xFC18EF4CCE88602D", "Grotti Itali RSX" }, -- vise-validate: model-hash
        { "0x5CC62112F58B4E42", "Taci Ragno" }, -- vise-validate: model-hash
        { "0xC5DFEB180225A12A", "Pegassi Tempesta" }, -- vise-validate: model-hash
        { "0x98616824B640027A", "Truffade Thrax" }, -- vise-validate: model-hash
        { "0xB6D4DCD1E5ACCBE0", "Pegassi Vitello" }, -- vise-validate: model-hash
        { "0xE2DB600C92AC9F01", "Granforma Zorrusso" }, -- vise-validate: model-hash
    },
}

-- A pool entry is used only if the game agrees on its class (the list's hashes aren't all
-- checked against the game, and a wrong one can turn out to be a motorbike)
local function pool_pick(cls: number, avoid: string?): { string }?
    local list = CAR_POOL[cls]
    if list == nil or #list == 0 then
        return nil
    end
    for _ = 1, 10 do
        local c = list[math.random(1, #list)]
        if avoid == nil or string.lower(c[1]) ~= string.lower(avoid) then
            local ok, got = call("VEHICLE::GET_VEHICLE_CLASS_FROM_NAME", "u64->u32", c[1])
            if ok and got == cls then
                return c
            end
        end
    end
    return nil
end

type Spot = { x: number, y: number, z: number, h: number }

local function start_race(forced_v: string?, forced_p: string?, at: Spot?, pick: string?, called: boolean?)
    local ok, me = call("PLAYER::PLAYER_PED_ID", "->h")
    if not ok then
        return
    end
    local ok_v, my_veh = call("PED::GET_VEHICLE_PED_IS_USING", "h,b->h", me, false)
    if not ok_v or not exists(my_veh) then
        say("Get in a car first", 4000)
        return
    end
    local ok_w, active = call("MAP::IS_WAYPOINT_ACTIVE", "->b")
    if at == nil and pick == nil and (not ok_w or not active) then
        say("Set a waypoint on the map: that's the finish line", 5000)
        return
    end
    local fx, fy, fz = 0, 0, 0
    if pick ~= nil then
        local mx, my, mz = coords(my_veh)
        fx, fy, fz = mx or 0, my or 0, mz or 0 -- the real finish comes once it's picked
    elseif at == nil then
        local _, wx, wy, wz = call("MAP::_GET_WAYPOINT_COORDS", "->v3")
        fx, fy, fz = wx or 0, wy or 0, wz or 0
    else
        fx, fy, fz = at.x, at.y, at.z -- the rival picks the real finish later
    end
    for _, e in last_rival do
        delete_entity(e)
    end
    last_rival = {}
    if at == nil then
        -- free roam: the rival is the car whose prompt you pressed, or the closest car on the road
        -- with someone driving it
        local best_v, best_p, best_d = forced_v, forced_p, 0
        if best_v == nil then
            best_v, best_p, best_d = pick_traffic_rival(me, my_veh)
        end
        if best_v == nil or best_p == nil then
            say("No car with a driver close enough. Pull up next to one", 5000)
            return
        end
        call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", best_v, true, true)
        call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", best_p, true, true)
        call("PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", best_p, true)
        log(string.format("traffic rival picked, %.1f m away", best_d))
        race = {
            phase = "countdown", t = 0, rival_veh = best_v, rival_ped = best_p,
            fx = fx, fy = fy, fz = fz, shown = 4, result = nil,
            me_left = 0, rival_left = 0, check_t = 0,
            route = { { x = fx, y = fy, z = fz } }, cp = 1, cp_left = 1e9,
            car_model = "",
            ap_x = 0, ap_y = 0, ap_speed = 0,
            sx = 0, sy = 0, sz = 0, sh = 0, spawn_t = 0,
        }
        -- hold it at the line during the countdown
        call("VEHICLE::_SET_AUTOPILOT_ACTIVE", "h,b->", best_v, false)
        call("VEHICLE::SET_VEHICLE_FORWARD_SPEED", "h,f32,b->", best_v, 0.0, false)
        local r = race :: Race
        if pick == "rival" then
            -- it picks a point some way off; the finish becomes the road nearest it
            hold(best_v, true)
            local cx, cy, cz = coords(best_v)
            local a, fd = math.random() * math.pi * 2, 500 + math.random() * 300
            r.fx, r.fy, r.fz = (cx or fx) + math.cos(a) * fd, (cy or fy) + math.sin(a) * fd, cz or fz
            call("HUD::_SET_NEW_WAYPOINT_AT_COORD", "f32,f32,f32,i32->", r.fx, r.fy, r.fz, 0)
            r.phase, r.t = "picking", 0
            say("They're picking the finish...", 2500)
            return
        elseif pick == "map" then
            hold(best_v, true)
            r.phase, r.t = "map", 0
            say("Open the map and set the finish. Close it without one and the race is off", 7000)
            return
        end
        say("Race on! Get ready", 2000)
        return
    end
    -- the rival drives a car of the same class as yours (super, muscle, sedan...), picked at
    -- random from the trainer's list of that class; a car from traffic around you or your own
    -- model only when the list has nothing for your class. Its driver looks like someone from
    -- the street.
    local my_model = model_of(my_veh)
    local car_model = my_model
    local boss = boss_due and not called -- a race spot while a boss is due: the boss is there
    if boss then
        log("race spot: the boss racer")
    end
    if my_model then
        local ok_c, my_class = call("VEHICLE::GET_VEHICLE_CLASS_FROM_NAME", "u64->u32", my_model)
        if ok_c then
            -- a boss drives a supercar whatever you're in
            local pick = (if boss then pool_pick(7, my_model) else nil) or pool_pick(my_class, my_model)
                or pool_pick(6, my_model)
            if pick then
                car_model = pick[1]
                log(string.format("rival car: %s (class %d)", pick[2], my_class))
            else
                local same = {}
                for _, v in nearby_vehicles(me) do
                    local m = model_of(v)
                    if m and m ~= my_model then
                        local ok_v, c = call("VEHICLE::GET_VEHICLE_CLASS_FROM_NAME", "u64->u32", m)
                        if ok_v and c == my_class then
                            table.insert(same, m)
                        end
                    end
                end
                if #same > 0 then
                    car_model = same[math.random(1, #same)]
                end
                log(string.format("rival car: class %d, not in the list; %d other models of it nearby", my_class, #same))
            end
        end
    end
    if car_model == nil then
        say("Couldn't pick a rival car", 5000)
        return
    end
    -- 5 m to your right, facing your way
    local px, py, pz = coords(my_veh)
    local ok_f, fwx, fwy = call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", my_veh)
    if px == nil or not ok_f then
        return
    end
    local rxv, ryv = fwy, -fwx
    call("STREAMING::REQUEST_MODEL", "u64->", car_model)
    race = {
        phase = "spawn_car", t = 0, rival_veh = NO_ENTITY, rival_ped = NO_ENTITY,
        fx = fx, fy = fy, fz = fz, shown = 4, result = nil,
        me_left = 0, rival_left = 0, check_t = 0,
        route = { { x = fx, y = fy, z = fz } }, cp = 1, cp_left = 1e9,
        car_model = car_model, ap_x = 0, ap_y = 0, ap_speed = 0,
        sx = (px :: number) + rxv * 5, sy = (py :: number) + ryv * 5, sz = (pz :: number) + 0.3,
        sh = math.atan2(-fwx, fwy), spawn_t = 0,
    }
    if at then
        local r = race :: Race
        -- the GPS route's height can sit a little below the road: then yours is used, but only
        -- when it's close to the GPS point's. Several metres higher means you're on a hill, a
        -- bridge or an overpass, and the cars would be made in the air there; then the GPS
        -- point's height (a little raised) is used, and the cars are put on the ground when
        -- they come into range.
        local _, _, my_z = coords(my_veh)
        local z = at.z + 0.7
        if my_z ~= nil and my_z > at.z and my_z - at.z < 3 then
            z = my_z
        end
        -- pulled over on the right side of the road (3.5 m from the middle), if that's still road
        local rx2, ry2 = math.cos(at.h), math.sin(at.h)
        local ox, oy = at.x + rx2 * 3.5, at.y + ry2 * 3.5
        local ok_r, on_road = call("PATH::IS_POINT_ON_ROAD", "v3->b", ox, oy, z + 1.0)
        if not (ok_r and on_road) then
            ox, oy = at.x, at.y
        end
        local gz = ground_at(ox, oy, z)
        if gz ~= nil then
            z = gz + 0.5
        end
        r.sx, r.sy, r.sz, r.sh, r.meet = ox, oy, z + 0.3, at.h, true
        r.called = called
        r.boss = boss
        log(string.format("%s: rival spawning at %.0f, %.0f (height %.1f)", if called then "called race" else "race spot",
            ox, oy, z + 0.3))
    else
        say("Calling a rival...", 3000)
    end
end

-- Spawn steps, one per tick until done: the game makes a car a moment after asking and gives no
-- handle, so we look for a new car of the model at the spot.
-- The other race-spot cars: made as soon as their model is loaded, found once you're close
-- enough for the game to list them
local function extra_jobs_step(r: Race, me: string, dt: number)
    local extras = r.extras
    if extras == nil then
        return
    end
    for _, j in r.extra_jobs or {} do
        if not j.found and not j.dropped then
            j.t += dt
            if not j.asked then
                local _, loaded = call("STREAMING::HAS_MODEL_LOADED", "u64->b", j.model)
                if loaded then
                    local ok, taken = call("VISE::_CREATE_VEHICLE", "u64,v3,f32->i32", j.model, j.x, j.y, r.sz, r.sh)
                    if ok and taken == 1 then
                        j.asked, j.t = true, 0
                    end
                elseif j.t > 20 then
                    j.dropped = true
                    log("an extra rival's car didn't load: racing with fewer")
                end
            elseif r.phase == "spawn_extra" then
                -- only look once the first car is found (you're close by then)
                local skip: { [string]: boolean } = { [r.rival_veh] = true }
                for _, e in extras do
                    skip[e.veh] = true
                end
                local _, my_veh = call("PED::GET_VEHICLE_PED_IS_USING", "h,b->h", me, false)
                skip[my_veh or ""] = true
                local veh = find_spawned(nearby_vehicles(me), j.model, j.x, j.y, 8, skip)
                if veh then
                    j.found = true
                    call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", veh, true, true)
                    settle(veh, "an extra rival car")
                    call("VEHICLE::SET_VEHICLE_ENGINE_ON", "h,b,b,b->", veh, true, true, false)
                    call("ENTITY::FREEZE_ENTITY_POSITION", "h,b->", veh, true)
                    call("STREAMING::SET_MODEL_AS_NO_LONGER_NEEDED", "u64->", j.model)
                    table.insert(last_rival, veh)
                    table.insert(extras, { veh = veh, cp = 1, ap_x = 0, ap_y = 0, check_t = 0, left = 1e9,
                        done = false, blip_t = 0, kick_t = 0, stops = 0, off_t = 0, slow_t = 0, warp_t = 0,
                        prog = { t = 0, left = 1e9, stalls = 0 } })
                    log("extra rival car found")
                elseif j.t > 30 then
                    j.dropped = true
                    log("an extra rival didn't show up: racing with fewer")
                end
            end
        end
    end
end

local function spawn_step(r: Race, me: string, dt: number)
    r.spawn_t += dt
    -- at a race spot the car appears some way ahead of you, and the game only lists cars close to
    -- you, so keep looking while you drive up
    -- (a race spot's cars are made well before you get there; the game only lists them once
    -- you're close, so keep looking as long as you're on your way)
    if r.meet and r.phase == "find_car" then
        local mx, my = coords(me)
        if mx and dist2d(mx :: number, my :: number, r.sx, r.sy) > 600 then
            stop_race("You left the street race")
            return
        end
    end
    local limit = if r.meet and r.phase == "find_car" then 300
        elseif r.phase == "spawn_car" then 15 -- a model you haven't seen around takes a moment to load
        else 8
    if r.spawn_t > limit then
        log("spawn timed out in " .. r.phase)
        stop_race("The rival didn't show up")
        return
    end
    if r.phase == "spawn_car" then
        local _, loaded = call("STREAMING::HAS_MODEL_LOADED", "u64->b", r.car_model)
        if not loaded then
            return
        end
        local ok, taken = call("VISE::_CREATE_VEHICLE", "u64,v3,f32->i32", r.car_model, r.sx, r.sy, r.sz, r.sh)
        if ok and taken == 1 then
            r.phase, r.spawn_t = "find_car", 0
            if r.meet then
                -- 1 to 3 rivals: the others parked behind the first, made now too so they're all
                -- there when you arrive
                r.extras = {}
                r.extra_jobs = {}
                local fx, fy = -math.sin(r.sh), math.cos(r.sh)
                local _, cls = call("VEHICLE::GET_VEHICLE_CLASS_FROM_NAME", "u64->u32", r.car_model)
                for n = 1, (if r.boss then 0 else math.random(0, MAX_RIVALS - 1)) do
                    local c = pool_pick(cls or 6, r.car_model)
                    local model = if c then c[1] else r.car_model
                    call("STREAMING::REQUEST_MODEL", "u64->", model)
                    table.insert(r.extra_jobs :: any, { x = r.sx - fx * 10 * n, y = r.sy - fy * 10 * n, model = model,
                        t = 0, asked = false, found = false, dropped = false })
                end
                log(string.format("race spot: %d rival(s)", #(r.extra_jobs :: any) + 1))
            end
        elseif not ok or taken == -1 then
            log("car spawn refused: " .. tostring(taken))
            stop_race("The game refused the rival car")
        end
    elseif r.phase == "find_car" then
        if r.meet then
            extra_jobs_step(r, me, dt)
        end
        local _, my_veh = call("PED::GET_VEHICLE_PED_IS_USING", "h,b->h", me, false)
        local skip: { [string]: boolean } = { [my_veh or ""] = true }
        local veh = find_spawned(nearby_vehicles(me), r.car_model, r.sx, r.sy, 6, skip)
        if veh then
            r.rival_veh = veh
            call("STREAMING::SET_MODEL_AS_NO_LONGER_NEEDED", "u64->", r.car_model)
            call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", veh, true, true)
            table.insert(last_rival, veh)
            settle(veh, "the rival car")
            local _, _, cz = coords(veh)
            log(string.format("rival car found (asked for height %.1f, it's at %.1f)", r.sz, cz or -1))
            -- no driver: the autopilot drives the car itself (putting a driver in kept failing)
            call("VEHICLE::SET_VEHICLE_ENGINE_ON", "h,b,b,b->", veh, true, true, false)
            if r.meet then
                call("ENTITY::FREEZE_ENTITY_POSITION", "h,b->", veh, true)
                for _, j in r.extra_jobs or {} do
                    if j.asked then
                        j.t = 0 -- the 30 s to find them starts now
                    end
                end
                r.phase, r.t, r.spawn_t = "spawn_extra", 0, 0
            else
                r.phase, r.t, r.shown = "countdown", 0, 4
            end
        end
    elseif r.phase == "spawn_extra" then
        extra_jobs_step(r, me, dt)
        r.spawn_t = 0
        local jobs = r.extra_jobs or {}
        local pending = 0
        for _, j in jobs do
            if not j.found and not j.dropped then
                pending += 1
            end
        end
        if pending == 0 then
            if r.called then
                -- called race: they're parked right behind you, engines on; the horn starts it
                r.phase, r.t = "ready", 0
                hud_lines = { "STREET RACE", "The racers are here", "Hold the horn to start" }
                pcall(UI.notify, "The racers are here. Hold the horn to start.", { title = "Street Race" })
                log(string.format("called race: %d racer(s) behind you, waiting for the horn", #(r.extras or {}) + 1))
            else
                r.phase, r.t = "waiting", 0
                log(string.format("race spot: %d rival car(s) waiting (no drivers)", #(r.extras or {}) + 1))
            end
        end
    end
end

-- The rival's map dot. VISE ticks run under several game scripts and only some of them may
-- make blips, so keep trying for a while: first a blip on the car, then a point blip that we
-- move onto the car every tick.
local BLIP_MAX_TRIES = 60
local function blip_step(r: Race, dt: number)
    if r.blip then
        do
            local x, y, z = coords(r.rival_veh)
            if x then
                call("MAP::SET_BLIP_COORDS", "i32,v3->", r.blip, x, y, z)
            end
        end
        return
    end
    local tries = r.blip_tries or 0
    if tries >= BLIP_MAX_TRIES then
        return
    end
    r.blip_t = (r.blip_t or 0) + dt
    if r.blip_t < 0.25 then
        return
    end
    r.blip_t = 0
    r.blip_tries = tries + 1
    local id, err
    local x, y, z = coords(r.rival_veh)
    if x then
        id, err = race_blip(x, y, z :: number, rival_style, RIVAL_BLIP_COLOUR, "Rival")
    end
    if id then
        r.blip = id
    elseif tries + 1 >= BLIP_MAX_TRIES then
        log("no rival blip after " .. BLIP_MAX_TRIES .. " tries: " .. tostring(err))
    end
end


-- ---------------------------------------------------------------------------
-- Race spots: now and then a notification says a street race is starting somewhere near you,
-- with a waypoint and a map dot. A rival waits there; pull up next to it and say yes, and it
-- picks the finish line (a new waypoint) for the race.
-- ---------------------------------------------------------------------------
local SPOT_FIRST_S = { 120, 240 }      -- first spot after 2-4 minutes of driving
local SPOT_GAP_S = { 240, 480 }        -- then one every 4-8 minutes
local SPOT_RATE = 1                    -- from the settings: 0 off, 0.5 rare, 1 normal, 2 often
local SPOT_DIST_M = { 500, 900 }       -- how far from you a spot is
local SPOT_EXPIRE_S = 300              -- a spot you don't go to goes away after 5 minutes
local SPOT_SPAWN_M = 350               -- the rival appears when you're this close
local SPOT_ASK_M = 15                  -- and asks when you pull up this close
local SPOT_COLOUR = 0x96085F9C -- COLOR_YELLOW (the hash VISE's docs read out of the game)
local FINISH_DIST_M = { 500, 800 }     -- the rival's finish line, in a straight line (by road about twice)
local NIGHT_HOURS = { 21, 5 }          -- game time: from 21:00 to 05:59 counts as night
local NIGHT_RATE = 2.5                 -- at night the timer runs 2.5x faster (a spot every ~1.5-3 min)
local night = false
local night_check_t = 0

local spot: { x: number, y: number, z: number, h: number, state: string, t: number,
    blip: number?, blip_tries: number, blip_t: number, want: number?,
    prompt: any?, prompt_t: number?, route_asked: boolean?, routed: boolean? }? = nil
local spot_wait = SPOT_FIRST_S[1] + math.random() * (SPOT_FIRST_S[2] - SPOT_FIRST_S[1])

local function gps_point(k: number): (number?, number?, number?)
    local out, index = buffer.create(64), buffer.create(16)
    buffer.writei32(index, 0, k)
    local ok = call("PATH::_GET_POINT_OF_ROUTE_IN_GPS_SLOT", "i32,buf,buf->b", WAYPOINT_SLOT, index, out)
    if not ok then
        return nil, nil, nil
    end
    local x, y, z = buffer.readf32(out, 0), buffer.readf32(out, 4), buffer.readf32(out, 8)
    if x ~= x or (x == 0 and y == 0) or math.abs(x) > 20000 then
        return nil, nil, nil
    end
    return x, y, z
end

local function gps_count(): number
    if vise.storage.get("gps_read_broken") then
        return 0
    end
    local ok_h, has = call("PATH::_HAS_ROUTE_IN_GPS_SLOT", "i32->b", WAYPOINT_SLOT)
    if not ok_h or not has then
        return 0
    end
    local ok_c, count = call("PATH::_GET_POINTS_COUNT_OF_ROUTE_IN_GPS_SLOT", "i32->i32", WAYPOINT_SLOT)
    return if ok_c and type(count) == "number" and count <= 4096 then count else 0
end

local function set_waypoint(x: number, y: number, z: number)
    call("HUD::_SET_NEW_WAYPOINT_AT_COORD", "f32,f32,f32,i32->", x, y, z, 0)
end

local function clear_waypoint()
    call("MAP::CLEAR_GPS_PLAYER_WAYPOINT", "->")
    call("MAP::SET_WAYPOINT_OFF", "->")
end

local function waypoint_near(x: number, y: number, metres: number): boolean
    local _, active = call("MAP::IS_WAYPOINT_ACTIVE", "->b")
    if not active then
        return false
    end
    local _, wx, wy = call("MAP::_GET_WAYPOINT_COORDS", "->v3")
    return wx ~= nil and dist2d(wx, wy, x, y) < metres
end

local function rand_in(range: { number }): number
    return range[1] + math.random() * (range[2] - range[1])
end

local function end_spot(why: string, clear_wp: boolean)
    local sp = spot
    if sp == nil then
        return
    end
    if sp.blip then
        GameUI.remove_blip(sp.blip)
    end
    if sp.prompt ~= nil then
        pcall(function()
            sp.prompt:remove()
        end)
    end
    if sp.routed then
        call("PATH::_STOP_ROUTE_IN_GPS_SLOT", "i32->", GPS_SLOT)
        if waypoint_near(sp.x, sp.y, 300) then
            clear_waypoint() -- (the older-VISE route was a waypoint)
        end
    end
    if clear_wp and waypoint_near(sp.x, sp.y, 300) then
        clear_waypoint()
    end
    log("race spot over: " .. why)
    spot = nil
    spot_wait = rand_in(SPOT_GAP_S)
end

-- Starts a spot: a waypoint at a random point some way off, and once the game has a GPS route to
-- it, the spot is the route's end (on a road), facing the way the route arrives.
local function new_spot(me: string, forced: boolean): boolean
    local _, my_veh = call("PED::GET_VEHICLE_PED_IS_USING", "h,b->h", me, false)
    local _, wp = call("MAP::IS_WAYPOINT_ACTIVE", "->b")
    local _, wanted = call("PLAYER::GET_PLAYER_WANTED_LEVEL", "h->i32", me)
    if not exists(my_veh) or (wp and not forced) or (type(wanted) == "number" and wanted > 0) then
        return false -- on foot, busy with your own waypoint (or a mission's), or wanted
    end
    if in_mission() and not forced then
        return false
    end
    local px, py, pz = coords(me)
    if px == nil then
        return false
    end
    local a, d = math.random() * math.pi * 2, rand_in(SPOT_DIST_M)
    -- a GPS route twice as far, and the spot partway along it
    local tx, ty = (px :: number) + math.cos(a) * d * 2, (py :: number) + math.sin(a) * d * 2
    set_waypoint(tx, ty, pz :: number)
    spot = { x = tx, y = ty, z = pz :: number, h = 0, state = "routing", t = 0, blip_tries = 0, blip_t = 0,
        want = d }
    log(string.format("race spot: looking for a road near %.0f, %.0f (%.0f m away)", tx, ty, d))
    return true
end

local function spot_tick(dt: number, me: string)
    if spot ~= nil and race == nil and in_mission() then
        end_spot("a mission started", true)
    end
    local sp = spot
    if sp == nil then
        if race == nil and not asking then
            night_check_t -= dt
            if night_check_t <= 0 then
                night_check_t = 5
                local ok_h, hour = call("CLOCK::GET_CLOCK_HOURS", "->i32")
                local was = night
                night = ok_h and type(hour) == "number" and (hour >= NIGHT_HOURS[1] or hour <= NIGHT_HOURS[2])
                if night ~= was then
                    log("race spots: " .. (if night then "night, more often" else "day, normal rate"))
                end
            end
            spot_wait -= dt * (if night then NIGHT_RATE else 1) * SPOT_RATE
            if spot_wait <= 0 and SPOT_RATE > 0 then
                if not new_spot(me, false) then
                    spot_wait = 20 -- not now: look again in a bit
                end
            end
        end
        return
    end
    sp.t += dt
    if sp.state == "routing" then
        local n = gps_count()
        if n >= 2 then
            -- not the route's end (that's whatever road is nearest a random point: dirt tracks,
            -- dead ends) but a point along the way, where the GPS keeps to the main roads
            local x, y, z, x0, y0
            local walked, want = 0, sp.want or 600
            local lx, ly, lz = gps_point(0)
            for k = 1, n - 1 do
                local cx, cy, cz = gps_point(k)
                if cx == nil or lx == nil then
                    break
                end
                walked += dist2d(lx :: number, ly :: number, cx :: number, cy :: number)
                x0, y0 = lx, ly
                x, y, z = cx, cy, cz
                if walked >= want then
                    break
                end
                lx, ly, lz = cx, cy, cz
            end
            if x and y and z then
                sp.x, sp.y, sp.z = x, y, z
                if x0 and y0 then
                    sp.h = math.atan2(-(x - (x0 :: number)), y - (y0 :: number))
                end
                -- only the dot stays on the map: the waypoint was just to find a road
                clear_waypoint()
                sp.state, sp.t = "going", 0
                sound("spot")
                local shown = pcall(UI.notify, if boss_due then "A boss racer is waiting for you. It's on your map."
                    else "A street race is starting here. It's on your map.", { title = "Street Race" })
                if not shown then
                    say("Street race starting: it's on your map", 5000)
                end
                -- the game's own interaction prompt for a few seconds: press it for a yellow route
                -- there (your waypoint stays as it is)
                -- (a prompt needs a place or an entity: it goes on you)
                local okp, handle, why = pcall(GameUI.prompt, { entity = me, text = "Set route to the race",
                    on_press = function()
                        local cur = spot
                        if cur ~= nil then
                            cur.route_asked = true
                        end
                    end })
                if okp and handle ~= nil then
                    sp.prompt, sp.prompt_t = handle, 15
                    log("route prompt shown")
                else
                    log("route prompt: not shown (" .. tostring(if okp then why else handle) .. ")")
                end
                log(string.format("race spot at %.0f, %.0f", x, y))
                return
            end
        end
        if sp.t > 6 then
            end_spot("no GPS route to it", true)
        end
        return
    end
    -- the route prompt: gone after a while, or when pressed (then the yellow route to the spot)
    if sp.prompt ~= nil then
        sp.prompt_t = (sp.prompt_t or 0) - dt
        if sp.route_asked or (sp.prompt_t :: number) <= 0 then
            pcall(function()
                sp.prompt:remove()
            end)
            sp.prompt = nil
        end
    end
    if sp.route_asked and not sp.routed then
        sp.routed = true
        local ok_g, done = call("VISE::_START_GPS_ROUTE", "i32,u32,u32,v3,h->i32", GPS_SLOT, GPS_COLOUR, 0,
            sp.x, sp.y, sp.z, NO_ENTITY)
        if ok_g and done == 1 then
            say("Route set", 1500)
            log("race spot: yellow route to it")
        else
            set_waypoint(sp.x, sp.y, sp.z) -- older VISE: your waypoint instead
            log("race spot: route by waypoint (" .. tostring(done) .. ")")
        end
    end
    -- going there: a yellow dot (VISE's ticks run under several game scripts, so keep trying)
    if sp.blip == nil and sp.blip_tries < 60 then
        sp.blip_t += dt
        if sp.blip_t >= 0.25 then
            sp.blip_t = 0
            sp.blip_tries += 1
            local id = race_blip(sp.x, sp.y, sp.z, spot_style, SPOT_COLOUR, "Street Race")
            if id then
                sp.blip = id
                log("race spot dot made on try " .. sp.blip_tries)
            end
        end
    end
    if sp.t > SPOT_EXPIRE_S then
        end_spot("you didn't go", false)
        pcall(UI.notify, "The street race moved on.", { title = "Street Race" })
        return
    end
    local px, py = coords(me)
    if race == nil and px and dist2d(px :: number, py :: number, sp.x, sp.y) < SPOT_SPAWN_M then
        local at: Spot = { x = sp.x, y = sp.y, z = sp.z, h = sp.h }
        -- the dot stays on the map until the race starts: the race takes it over
        local dot = sp.blip
        sp.blip = nil
        end_spot("you arrived", false)
        start_race(nil, nil, at)
        local r = race
        if r and dot then
            r.spot_blip = dot
        elseif dot then
            GameUI.remove_blip(dot)
        end
    end
end

-- At the spot: the rival waits. Pull up and it asks; yes and it picks the finish line.
local function meet_tick(r: Race, me: string, dt: number)
    local px, py = coords(me)
    local rx, ry, rz = coords(r.rival_veh)
    if px == nil or rx == nil then
        return
    end
    local d = dist2d(px :: number, py :: number, rx :: number, ry :: number)
    if r.phase == "map" then
        -- you pick the finish: wait for a waypoint. Script ticks stop while the map is open, so a
        -- gap in real time means the map was opened; if it closed with no waypoint, the race is off.
        local now = if clock then clock() else nil
        if now and r.map_wall and now - (r.map_wall :: number) > 1.5 then
            r.map_paused = true
        end
        r.map_wall = now
        local _, wp_on = call("MAP::IS_WAYPOINT_ACTIVE", "->b")
        if wp_on then
            if gps_count() >= 2 then
                local _, fx, fy, fz = call("MAP::_GET_WAYPOINT_COORDS", "->v3")
                r.fx, r.fy, r.fz = fx or r.fx, fy or r.fy, fz or r.fz
                r.route = { { x = r.fx, y = r.fy, z = r.fz } }
                r.phase, r.t, r.shown = "countdown", 0, 4
                say("Finish set. Get ready", 2000)
                log(string.format("finish picked on the map: %.0f, %.0f", r.fx, r.fy))
            end
        elseif r.map_paused then
            stop_race("No finish picked. Race off")
        elseif r.t > 45 then
            stop_race("No finish picked in time. Race off")
        end
        return
    end
    if r.phase == "picking" then
        -- the rival's pick may be in the sea or a field: the GPS route to it ends on the nearest
        -- road, so the finish is that end. A pick whose road is far off is tried again elsewhere.
        local n = gps_count()
        if n >= 2 and r.t > 0.5 then
            local ex, ey, ez = gps_point(n - 1)
            if ex and ey and ez and dist2d(ex, ey, r.fx, r.fy) < 250 then
                r.fx, r.fy, r.fz = ex, ey, ez
                set_waypoint(ex, ey, ez)
                r.route = { { x = ex, y = ey, z = ez } }
                r.phase, r.t, r.shown = "countdown", 0, 4
                say("Your rival picked the finish: it's on your map", 2500)
                log(string.format("race spot: finish on the road at %.0f, %.0f", ex, ey))
                return
            end
            r.pick_tries = (r.pick_tries or 0) + 1
            log(string.format("race spot: finish pick %d has no road close by", r.pick_tries :: number))
            if (r.pick_tries :: number) >= 6 then
                stop_race("Your rival couldn't pick a finish")
                return
            end
            local a, fd = math.random() * math.pi * 2, rand_in(FINISH_DIST_M)
            r.fx, r.fy = (rx :: number) + math.cos(a) * fd, (ry :: number) + math.sin(a) * fd
            set_waypoint(r.fx, r.fy, rz :: number)
            r.t = 0
        elseif r.t > 6 then
            stop_race("Your rival couldn't pick a finish")
        end
        return
    end
    -- waiting
    if d > 400 then
        r.far_t = (r.far_t or 0) + dt
        if (r.far_t :: number) > 20 then
            stop_race("You left the street race")
        end
        return
    end
    r.far_t = 0
    r.ask_cool = math.max(0, (r.ask_cool or 0) - dt)
    if d > SPOT_ASK_M or asking or (r.ask_cool :: number) > 0 then
        return
    end
    local _, my_veh = call("PED::GET_VEHICLE_PED_IS_USING", "h,b->h", me, false)
    if not exists(my_veh) then
        return
    end
    asking = true
    UI.confirm("Street Race", "The racer here revs at you. They pick the finish line. Race?", function(yes: boolean)
        asking = false
        local cur = race
        if cur == nil or cur.phase ~= "waiting" then
            return
        end
        if not yes then
            cur.ask_cool = 15
            return
        end
        local a, fd = math.random() * math.pi * 2, rand_in(FINISH_DIST_M)
        local fx, fy = (rx :: number) + math.cos(a) * fd, (ry :: number) + math.sin(a) * fd
        cur.fx, cur.fy, cur.fz = fx, fy, rz :: number
        set_waypoint(fx, fy, rz :: number)
        cur.phase, cur.t = "picking", 0
    end, { options = { "Race", "Not now" } })
end

-- ---------------------------------------------------------------------------
-- Called races: from the settings page you call for a race. The rivals pull up right behind you;
-- hold the horn and you choose the finish like a honk race.
-- ---------------------------------------------------------------------------
-- tried in turn: how far behind you they appear. The script can only take control of a car the
-- game lists as near you, which at ~100 m it doesn't, so they appear closer than that
local CALL_BEHIND_M = 9.0

local function call_race(me: string)
    if race ~= nil then
        return
    end
    if in_mission() then
        say("No street races during a mission", 4000)
        return
    end
    local _, my_veh = call("PED::GET_VEHICLE_PED_IS_USING", "h,b->h", me, false)
    local _, wanted = call("PLAYER::GET_PLAYER_WANTED_LEVEL", "h->i32", me)
    if not exists(my_veh) then
        say("Get in a car first", 4000)
        return
    end
    if type(wanted) == "number" and wanted > 0 then
        say("Lose the cops first", 4000)
        return
    end
    local mx, my, mz = coords(my_veh)
    local _, h = call("ENTITY::GET_ENTITY_HEADING", "h->f32", my_veh)
    if mx == nil or type(h) ~= "number" then
        return
    end
    -- right behind you, facing the same way (the others line up further back)
    local bx, by = math.sin(h), -math.cos(h)
    local x, y = (mx :: number) + bx * CALL_BEHIND_M, (my :: number) + by * CALL_BEHIND_M
    start_race(nil, nil, { x = x, y = y, z = mz :: number, h = h }, nil, true)
    if race then
        local n = 1 + #((race :: Race).extra_jobs or {})
        local shown = pcall(UI.notify, string.format("Racers are pulling up behind you (%d).", n), { title = "Street Race" })
        if not shown then
            say("Racers are pulling up behind you", 4000)
        end
    end
end

-- Once they're all parked: the finish, chosen like a honk race
local function ask_finish(r: Race)
    if r.asked_finish or asking then
        return
    end
    r.asked_finish = true
    asking = true
    local _, wp = call("MAP::IS_WAYPOINT_ACTIVE", "->b")
    local function go(cur: Race)
        cur.phase, cur.t = "countdown", 0
        cur.shown = 4
    end
    if wp then
        UI.confirm("Street Race", "The racers are here. Race them to your waypoint?", function(yes: boolean)
            asking = false
            local cur = race
            if cur == nil or cur ~= r then
                return
            end
            if not yes then
                stop_race("Race called off")
                return
            end
            local _, fx, fy, fz = call("MAP::_GET_WAYPOINT_COORDS", "->v3")
            cur.fx, cur.fy, cur.fz = fx or cur.fx, fy or cur.fy, fz or cur.fz
            cur.route = { { x = cur.fx, y = cur.fy, z = cur.fz } }
            go(cur)
        end, { options = { "Race", "Call it off" } })
    else
        UI.choose("Street Race", "The racers are here. Who picks the finish line?",
            { "They pick", "I pick on the map" }, function(i: number?)
                asking = false
                local cur = race
                if cur == nil or cur ~= r then
                    return
                end
                if i == nil then
                    stop_race("Race called off")
                elseif i == 1 then
                    local cx, cy, cz = coords(cur.rival_veh)
                    local a, fd = math.random() * math.pi * 2, rand_in(FINISH_DIST_M)
                    cur.fx, cur.fy, cur.fz = (cx or cur.fx) + math.cos(a) * fd, (cy or cur.fy) + math.sin(a) * fd, cz or cur.fz
                    set_waypoint(cur.fx, cur.fy, cur.fz)
                    cur.phase, cur.t = "picking", 0
                    say("They're picking the finish...", 2500)
                else
                    cur.phase, cur.t = "map", 0
                    say("Open the map and set the finish. Close it without one and the race is off", 7000)
                end
            end, { back = "Call it off" })
    end
end

-- the settings page's "Call for a Race" row
vise.events.on("street_race:call", function()
    call_pending = true
end)

-- Settings from the Home screen (street_scene_settings.luau): sent when it loads and on every change
vise.events.on("street_race:settings", function(set: any)
    if type(set) ~= "table" then
        return
    end
    local function pick(i: any, list: { number }, default: number): number
        return if type(i) == "number" and list[i] ~= nil then list[i] else default
    end
    SPOT_RATE = pick(set.spots, { 0, 0.5, 1, 2 }, 1)
    MAX_RIVALS = pick(set.rivals, { 1, 2, 3 }, 3)
    ACCEPT_CHANCE = pick(set.accept, { 0.15, 0.30, 0.55, 1.0 }, 0.30)
    ACCEPT_CHANCE_SAME_CLASS = math.min(1, ACCEPT_CHANCE + 0.25)
    COPS_CHANCE = pick(set.cops, { 0, 0.12, 0.25, 0.5 }, 0.25)
    if type(set.rubber) == "boolean" then
        RUBBER_ON = set.rubber
    end
    SOUND_VOLUME = pick(set.sound, { 0, 0.2, 0.35, 0.6, 1.0 }, 0.35)
    log(string.format("settings: spots x%.1f, up to %d rivals, accept %.0f%%, cops %.0f%%, rubber banding %s",
        SPOT_RATE, MAX_RIVALS, ACCEPT_CHANCE * 100, COPS_CHANCE * 100, tostring(RUBBER_ON)))
    send_rep() -- the settings page (re)loaded: tell it the rep too
end)
vise.events.emit("street_race:hello", nil)
send_rep()

vise.on_tick(function(dt: number)
    if not vise.native.available() then
        return
    end
    if cover_alpha ~= cover_target then
        cover_alpha = if cover_target > cover_alpha then math.min(cover_target, cover_alpha + dt * COVER_SPEED)
            else math.max(cover_target, cover_alpha - dt * COVER_SPEED)
    end
    if race == nil then
        cover_target = 0 -- never left black when a race ends
    end
    GameUI.update() -- finishes blip removals the game deferred
    UI.tick(dt)      -- the question window
    if #leaving > 0 then
        local _, me_now = call("PLAYER::PLAYER_PED_ID", "->h")
        local px, py = coords(me_now)
        for i = #leaving, 1, -1 do
            local l = leaving[i]
            l.t += dt
            local vx, vy = coords(l.veh)
            local far = px ~= nil and vx ~= nil and dist2d(px :: number, py :: number, vx :: number, vy :: number) > 150
            if l.deleting or l.t > 180 or far or not exists(l.veh) then
                if not l.deleting then
                    l.deleting, l.del_t = true, 0
                    local why = if not exists(l.veh) then "already gone" elseif far then "150 m away" else "3 minute limit"
                    log(string.format("rival despawning after %.0f s (%s)", l.t, why))
                end
                -- the delete only works under the game script that owns the entity, and VISE's
                -- ticks run under several: claim it again and try on every tick until it's gone
                l.del_t += dt
                for _, e in { l.ped, l.veh } do
                    if exists(e) then
                        call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", e, true, true)
                        delete_entity(e)
                    end
                end
                local gone = not exists(l.veh) and not exists(l.ped)
                if gone or l.del_t > 15 then
                    if not gone then
                        -- the delete never took: hand what's left to the game, which clears it
                        -- like any parked traffic once you're away from it
                        for _, e in { l.ped, l.veh } do
                            if exists(e) then
                                local b = buffer.create(16)
                                buffer.writestring(b, 0, e)
                                call("ENTITY::SET_ENTITY_AS_NO_LONGER_NEEDED", "buf->", b)
                            end
                        end
                    end
                    log(string.format("rival despawn %s after %.1f s of tries; car still there: %s, driver still there: %s",
                        if gone then "done" else "gave up, released to the game", l.del_t, tostring(exists(l.veh)), tostring(exists(l.ped))))
                    table.remove(leaving, i)
                end
            end
        end
    end
    if banner then
        banner.left -= dt
        if banner.left <= 0 then
            banner = nil
        end
    end
    local trigger = false
    local ok_me, me_ped = call("PLAYER::PLAYER_PED_ID", "->h")
    if ok_me then
        local ok_h, honking = call("PED::_IS_PED_PRESSING_HORN", "h->b", me_ped)
        if ok_h and honking then
            horn_held += dt
            if horn_held >= HORN_HOLD_S and not horn_fired then
                horn_fired = true
                trigger = true
            end
        else
            horn_held, horn_fired = 0, false
        end
    end
    make_styles()
    save_sync()
    if ok_me then
        spot_tick(dt, me_ped)
        if call_pending then
            call_pending = false
            call_race(me_ped)
        end
    end
    if trigger and race and (race.phase == "waiting" or race.phase == "picking" or race.phase == "map") then
        trigger = false -- honking at the waiting racer does nothing; pull up next to it
    end
    if trigger and race and race.phase == "ready" then
        trigger = false
        if not asking then
            hud_lines = {}
            ask_finish(race :: Race)
        end
    end
    if trigger then
        if race then
            stop_race("Race cancelled")
        elseif not asking and ok_me and in_mission() then
            say("No street races during a mission", 4000)
        elseif not asking and ok_me then
            -- ask first: which car, and do you want to race it?
            local _, my_veh = call("PED::GET_VEHICLE_PED_IS_USING", "h,b->h", me_ped, false)
            local _, wp = call("MAP::IS_WAYPOINT_ACTIVE", "->b")
            if not exists(my_veh) then
                say("Get in a car first", 4000)
            else
                local car, driver = pick_traffic_rival(me_ped, my_veh)
                local accept = 0
                if car ~= nil then
                    -- the more rep you have, the pickier drivers in other classes get
                    accept = if ACCEPT_CHANCE >= 1 then 1 else ACCEPT_CHANCE * REP_TIERS[tier_of(rep)].accept
                    local mine_m, theirs_m = model_of(my_veh), model_of(car)
                    if mine_m and theirs_m then
                        local _, c1 = call("VEHICLE::GET_VEHICLE_CLASS_FROM_NAME", "u64->u32", mine_m)
                        local _, c2 = call("VEHICLE::GET_VEHICLE_CLASS_FROM_NAME", "u64->u32", theirs_m)
                        if c1 ~= nil and c1 == c2 then
                            accept = ACCEPT_CHANCE_SAME_CLASS
                        end
                    end
                end
                if car == nil or driver == nil then
                    say("No car with a driver close enough. Pull up next to one", 5000)
                elseif declined[car] or math.random() > accept then
                    declined[car] = true
                    local line = DECLINE_LINES[math.random(1, #DECLINE_LINES)]
                    local shown = pcall(UI.notify, line, { title = "Street Race" })
                    if not shown then
                        say(line, 4000)
                    end
                    log("challenge declined")
                else
                    asking = true
                    if wp then
                        UI.confirm("Street Race", "The driver next to you revs back. Race them to your waypoint?",
                            function(yes: boolean)
                                asking = false
                                if yes and race == nil and exists(car :: string) then
                                    start_race(car, driver)
                                end
                            end, { options = { "Race", "Not now" } })
                    else
                        -- no waypoint: the rival picks the finish, or you pick it on the map
                        UI.choose("Street Race", "The driver next to you revs back. Who picks the finish line?",
                            { "They pick", "I pick on the map" }, function(i: number?)
                                asking = false
                                if i ~= nil and race == nil and exists(car :: string) then
                                    start_race(car, driver, nil, if i == 1 then "rival" else "map")
                                end
                            end, { back = "Not now" })
                    end
                end
            end
        end
        return
    end
    local r = race
    if r == nil then
        return
    end
    r.t += dt
    local ok, me = call("PLAYER::PLAYER_PED_ID", "->h")
    if not ok then
        return
    end
    if string.sub(r.phase, 1, 5) == "spawn" or string.sub(r.phase, 1, 4) == "find" then
        spawn_step(r, me, dt)
        return
    end
    if not exists(r.rival_veh) or (r.car_model == "" and not exists(r.rival_ped)) then
        stop_race("Your rival is gone. Race over")
        return
    end

    blip_step(r, dt)
    if r.phase == "ready" then
        local mx, my = coords(me)
        local rx, ry = coords(r.rival_veh)
        if mx and rx and dist2d(mx :: number, my :: number, rx :: number, ry :: number) > 300 then
            stop_race("You left the racers behind")
        end
        return
    end
    if r.phase == "waiting" or r.phase == "picking" or r.phase == "map" then
        meet_tick(r, me, dt)
        return
    end
    if r.phase == "countdown" then
        if not r.lined then
            -- a black screen over the moving of the cars: fade to black, line up, fade back in
            cover_target = 1
            if cover_alpha < 1 then
                r.t, r.shown = 0, 4
                return
            end
            r.line_wait = (r.line_wait or 0) + dt
            line_up(r, me)
            if not r.lined then
                r.t, r.shown = 0, 4 -- the countdown starts once the cars are lined up
                return
            end
            r.cover_hold = 0.4 -- a moment in the dark for the cars to settle
            clear_start(r, me)
            if r.spot_blip then
                GameUI.remove_blip(r.spot_blip :: number)
                r.spot_blip = nil
            end
        end
        if (r.cover_hold or 0) > 0 then
            r.cover_hold = (r.cover_hold :: number) - dt
            r.t, r.shown = 0, 4
            if (r.cover_hold :: number) <= 0 then
                cover_target = 0
            end
            return
        end
        if cover_alpha > 0.05 then
            r.t, r.shown = 0, 4 -- count from when you can see again
            return
        end
        -- the bet, at the line before the countdown (cars still held)
        if BETS_ON and not r.bet_asked and not asking then
            r.bet_asked = true
            local mult = if r.boss then 2 else 1
            local ok_c, wallet = call("VISE::_ADD_CASH", "u32,i64->i64", WALLET, 0)
            local options, stakes = { "No bet" }, { 0 }
            if ok_c and type(wallet) == "number" then
                for _, b in BET_STEPS do
                    if wallet >= b * mult then
                        table.insert(options, money(b * mult))
                        table.insert(stakes, b * mult)
                    end
                end
            end
            if #options > 1 then
                r.bet_waiting, asking = true, true
                local text = if r.boss then "Bet on it? (Boss race: double. Winner takes it all.)"
                    else "Bet on it? Everyone puts it in, the winner takes it all."
                UI.choose("Street Race", text, options, function(i: number?)
                    asking = false
                    local cur = race
                    if cur == nil or cur ~= r then
                        return
                    end
                    cur.bet_waiting = false
                    cur.bet_pick = if i ~= nil then stakes[i] else 0 -- closed: no bet, the race goes on
                    cur.t, cur.shown = 0, 4
                end)
            elseif ok_c and type(wallet) == "number" then
                say("Not enough cash to bet: racing for rep only", 2500)
            end
        end
        if r.bet_waiting then
            r.t, r.shown = 0, 4
            return
        end
        local n = 3 - math.floor(r.t)
        if n ~= r.shown then
            r.shown = n
            if n > 0 then
                say(tostring(n), 900)
                sound("beep")
            else
                say("GO!", 1500)
                sound("go")
                if r.meet then
                    call("ENTITY::FREEZE_ENTITY_POSITION", "h,b->", r.rival_veh, false)
                end
                local route = r.pre_route or waypoint_route()
                r.pre_route = nil
                release_line(r)
                if route then
                    -- start from the checkpoint nearest the rival, so it doesn't turn back
                    local sx, sy = coords(r.rival_veh)
                    local best, best_d = 1, math.huge
                    for k, pt in route do
                        local d = dist2d(sx or r.fx, sy or r.fy, pt.x, pt.y)
                        if d < best_d then
                            best, best_d = k, d
                        end
                    end
                    r.route, r.cp = route, math.min(best + 1, #route)
                    table.insert(r.route, { x = r.fx, y = r.fy, z = r.fz })
                end
                -- distance left along the route from each point (progress and positions are
                -- measured along the road, not in a straight line to the finish)
                local cum = {}
                cum[#r.route] = 0
                for k = #r.route - 1, 1, -1 do
                    cum[k] = cum[k + 1] + dist2d(r.route[k].x, r.route[k].y, r.route[k + 1].x, r.route[k + 1].y)
                end
                r.cum, r.my_cp = cum, 1
                -- the bet picked at the line: taken only if the wallet still holds it
                r.bet = 0
                local stake = r.bet_pick or 0
                if stake > 0 then
                    local ok_c, wallet = call("VISE::_ADD_CASH", "u32,i64->i64", WALLET, 0)
                    if ok_c and type(wallet) == "number" and wallet >= stake then
                        r.bet = stake
                        log(string.format("bet %s on this race (wallet %s)", money(stake), money(wallet)))
                    else
                        log("bet: the wallet can't cover it now (" .. tostring(wallet) .. "), no bet")
                    end
                end
                -- the route to the finish from now on: yellow like a mission's, in our own GPS slot,
                -- and your waypoint (the route above was read from it) goes. Older VISE: the
                -- waypoint stays.
                local ok_g, done = call("VISE::_START_GPS_ROUTE", "i32,u32,u32,v3,h->i32", GPS_SLOT,
                    GPS_COLOUR, 0, r.fx, r.fy, r.fz, NO_ENTITY)
                if ok_g and done == 1 then
                    clear_waypoint()
                    log("finish route: yellow")
                else
                    log("finish route: your waypoint (" .. tostring(done) .. ")")
                end
                local rx, ry = coords(r.rival_veh)
                if rx ~= nil then
                    r.rival_left = dist2d(rx :: number, ry :: number, r.fx, r.fy)
                    r.cp_left = dist2d(rx :: number, ry :: number, r.route[r.cp].x, r.route[r.cp].y)
                end
                give_rival_task(r)
                for _, e in r.extras or {} do
                    local ex, ey = coords(e.veh)
                    local best_k, best_d = 1, math.huge
                    for k, pt in r.route do
                        local d = dist2d(ex or r.fx, ey or r.fy, pt.x, pt.y)
                        if d < best_d then
                            best_k, best_d = k, d
                        end
                    end
                    e.cp = math.min(best_k + 1, #r.route)
                    extra_autopilot(r, e)
                end
                r.phase, r.t = "racing", 0
            end
        end
        return
    end

    if r.phase == "racing" then
        local mx, my = coords(me)
        local rx, ry = coords(r.rival_veh)
        if mx == nil or rx == nil then
            return
        end
        if #r.route > 2 and not r.main_done then
            -- follow the route: track the nearest route point, and hand the autopilot a new target
            -- ahead whenever the car gets close to the current one
            local best_k, best_d = r.cp, math.huge
            for k = r.cp, math.min(#r.route, r.cp + 25) do
                local pt = r.route[k]
                local d = dist2d(rx :: number, ry :: number, pt.x, pt.y)
                if d < best_d then
                    best_k, best_d = k, d
                end
            end
            r.cp, r.cp_left = best_k, best_d
            -- off the route (missed a turn, took a highway the other way): find where on the route
            -- it is closest to, aim it back there, and if it's far off and you can't see it, put it
            -- back on the route
            r.warp_t = math.max(0, (r.warp_t or 0) - dt)
            if best_d > OFF_ROUTE_M then
                r.off_t = (r.off_t or 0) + dt
                if (r.off_t :: number) > 3 then
                    -- (only the route ahead: aiming it at a checkpoint behind sent it round in circles)
                    local any_k, any_d = r.cp, math.huge
                    for k = r.cp, #r.route - 1 do
                        local pt = r.route[k]
                        local d = dist2d(rx :: number, ry :: number, pt.x, pt.y)
                        if d < any_d then
                            any_k, any_d = k, d
                        end
                    end
                    r.cp = any_k
                    if any_d > WARP_OFF_ROUTE_M and can_warp(r.rival_veh, mx :: number, my :: number) and r.warp_t == 0 then
                        local a, b = r.route[r.cp], r.route[r.cp + 1]
                        call("ENTITY::SET_ENTITY_COORDS", "h,v3,b,b,b,f32->", r.rival_veh, a.x, a.y,
                            (ground_at(a.x, a.y, a.z) or a.z) + 0.5, false, false, false, 0.0)
                        call("ENTITY::SET_ENTITY_HEADING", "h,f32->", r.rival_veh, math.atan2(-(b.x - a.x), b.y - a.y))
                        call("VEHICLE::SET_VEHICLE_FORWARD_SPEED", "h,f32,b->", r.rival_veh, 25.0, false)
                        r.warp_t = 10
                        log(string.format("rival was %.0f m off the route: put back on it at checkpoint %d", any_d, r.cp))
                    else
                        log(string.format("rival %.0f m off the route: aiming it back at checkpoint %d", any_d, r.cp))
                    end
                    r.off_t = 0
                    r.check_t = 0
                    give_autopilot(r)
                end
            else
                r.off_t = 0
            end
            local to_target = dist2d(rx :: number, ry :: number, r.ap_x, r.ap_y)
            r.check_t += dt
            -- (also when the rubber band wants a different speed)
            local band = rubber_band_speed(r.me_left - r.rival_left)
            -- a new order only when it's near its target, or the rubber band wants a really
            -- different speed (and not more than every 5 s): each new order resets the
            -- autopilot, and re-sending them often was making rivals dawdle
            if to_target < AUTOPILOT_RETARGET_M or (math.abs(band - r.ap_speed) >= 15 and r.check_t > 5) then
                r.check_t = 0
                give_autopilot(r)
            end
        end
        -- your place on the route (nearest point a little way ahead of the last one)
        if r.cum then
            local best_k, best_d = r.my_cp or 1, math.huge
            for k = r.my_cp or 1, math.min(#r.route, (r.my_cp or 1) + 25) do
                local d = dist2d(mx :: number, my :: number, r.route[k].x, r.route[k].y)
                if d < best_d then
                    best_k, best_d = k, d
                end
            end
            r.my_cp = best_k
        end
        r.me_left = route_left(r, r.my_cp or 1, mx :: number, my :: number)
        r.rival_left = route_left(r, r.cp, rx :: number, ry :: number)
        -- finished: near the waypoint, or near the end of the GPS route (the road point closest to
        -- the waypoint, where the autopilot stops when the waypoint is off the road)
        local route_end = if #r.route > 2 then r.route[#r.route - 1] else nil
        local function finished(x: number, y: number, left: number): boolean
            return left <= FINISH_RADIUS_M
                or (route_end ~= nil and dist2d(x, y, route_end.x, route_end.y) <= FINISH_RADIUS_M)
        end
        -- the cops: a chance per race that they notice, a few seconds in; 1 star, then 2 if the
        -- race is still going a while later
        if r.cops == nil then
            r.cops = math.random() < COPS_CHANCE
            r.cops_at = COPS_AFTER_S[1] + math.random() * (COPS_AFTER_S[2] - COPS_AFTER_S[1])
            r.cops_stars = 0
        end
        if r.cops and r.t >= (r.cops_at :: number) and (r.cops_stars :: number) < COPS_MAX_STARS then
            local _, now_stars = call("PLAYER::GET_PLAYER_WANTED_LEVEL", "h->i32", me)
            local want = (r.cops_stars :: number) + 1
            if type(now_stars) ~= "number" or now_stars < want then
                call("PLAYER::SET_PLAYER_WANTED_LEVEL", "h,i32->", me, want)
            end
            r.cops_stars = want
            r.cops_at = r.t + COPS_ESCALATE_S
            if want == 1 then
                local shown = pcall(UI.notify, "The cops spotted the race!", { title = "Street Race" })
                if not shown then
                    say("The cops spotted the race!", 3000)
                end
            end
            local _, after = call("PLAYER::GET_PLAYER_WANTED_LEVEL", "h->i32", me)
            log(string.format("cops: wanted level %d (game says %s)", want, tostring(after)))
        end
        -- out of your car, or your car wrecked: you lose
        local _, now_veh = call("PED::GET_VEHICLE_PED_IS_USING", "h,b->h", me, false)
        local _, seated = call("PED::IS_PED_SITTING_IN_ANY_VEHICLE", "h->b", me)
        local _, me_dead = call("ENTITY::IS_ENTITY_DEAD", "h,b->b", me, false)
        local wrecked = false
        if exists(now_veh) then
            r.my_veh = now_veh
        end
        local mine = r.my_veh
        if mine and exists(mine :: string) then
            local _, dead = call("ENTITY::IS_ENTITY_DEAD", "h,b->b", mine, false)
            local _, drivable = call("VEHICLE::IS_VEHICLE_DRIVEABLE", "h,b->b", mine, false)
            wrecked = dead == true or drivable == false
        end
        if seated then
            r.out_t = 0
        else
            r.out_t = (r.out_t or 0) + dt
        end
        if me_dead or wrecked or (r.out_t :: number) > 1.5 then
            local why = if me_dead then "you died" elseif wrecked then "your car is wrecked" else "you got out"
            banner = { text = "YOU LOST", sub = why .. "   " .. race_rep(r, nil, 1) .. race_cash(r, nil, 1), r = 1.0, g = 0.3, b = 0.3, left = BANNER_S }
            stop_race("You lost: " .. why)
            return
        end
        -- stuck right behind you: the autopilot treats your car like traffic and waits. Send it
        -- round you: a target ahead on the route, a lane over on the side away from you.
        if #r.route > 2 and not r.main_done then
            local ok_sp, rspeed = call("ENTITY::GET_ENTITY_SPEED", "h->f32", r.rival_veh)
            local gap = dist2d(mx :: number, my :: number, rx :: number, ry :: number)
            if ok_sp and rspeed < 4 and gap < 20 and r.rival_left > r.me_left then
                r.block_t = (r.block_t or 0) + dt
                if (r.block_t :: number) > 1.0 then
                    r.block_t = -2.0 -- then leave it 2 s to get round before checking again
                    local k = r.cp
                    local walked = 0
                    while k < #r.route - 1 and walked < 40 do
                        walked += dist2d(r.route[k].x, r.route[k].y, r.route[k + 1].x, r.route[k + 1].y)
                        k += 1
                    end
                    local a, b = r.route[math.max(1, k - 1)], r.route[k]
                    local dx, dy = b.x - a.x, b.y - a.y
                    local len = math.max(math.sqrt(dx * dx + dy * dy), 0.01)
                    local sx2, sy2 = dy / len * 4, -dx / len * 4
                    -- the side further from you
                    if dist2d(b.x + sx2, b.y + sy2, mx :: number, my :: number) < dist2d(b.x - sx2, b.y - sy2, mx :: number, my :: number) then
                        sx2, sy2 = -sx2, -sy2
                    end
                    local tx, ty = b.x + sx2, b.y + sy2
                    call("TASK::_TASK_VEHICLE_AUTOPILOT_TO_COORD", "h,i32,v3,f32,u32->", r.rival_veh,
                        AUTOPILOT_MODE, tx, ty, b.z, rubber_band_speed(r.me_left - r.rival_left), 0)
                    r.ap_x, r.ap_y, r.check_t = tx, ty, 0
                    log("rival stuck behind you: going round")
                end
            elseif (r.block_t or 0) > 0 then
                r.block_t = 0
            elseif (r.block_t or 0) < 0 then
                r.block_t = math.min(0, (r.block_t :: number) + dt)
            end
        end
        -- the first rival's progress watch
        if not r.main_done and #r.route > 2 then
            r.prog = r.prog or { t = 0, left = 1e9, stalls = 0 }
            if watch(r.prog :: Progress, r.rival_left, dt) then
                r.cp = unstall(r, r.rival_veh, r.cp, r.prog :: Progress, mx :: number, my :: number, function(k: number)
                    r.cp = k
                    give_autopilot(r)
                end)
            end
        end
        -- the other rivals: each follows the route with its own autopilot targets
        local total = 1 + #(r.extras or {})
        for _, e in r.extras or {} do
            if not e.done and exists(e.veh) then
                local ex, ey, ez = coords(e.veh)
                if ex then
                    local best_k, best_d = e.cp, math.huge
                    for k = e.cp, math.min(#r.route, e.cp + 25) do
                        local pt = r.route[k]
                        local d = dist2d(ex :: number, ey :: number, pt.x, pt.y)
                        if d < best_d then
                            best_k, best_d = k, d
                        end
                    end
                    e.cp = best_k
                    e.left = route_left(r, e.cp, ex :: number, ey :: number)
                    e.check_t += dt
                    e.warp_t = math.max(0, e.warp_t - dt)
                    if dist2d(ex :: number, ey :: number, e.ap_x, e.ap_y) < AUTOPILOT_RETARGET_M then
                        extra_autopilot(r, e)
                    end
                    -- the same help the first rival gets: back onto the route when lost...
                    if best_d > OFF_ROUTE_M then
                        e.off_t += dt
                        if e.off_t > 3 then
                            e.off_t = 0
                            local any_k, any_d = e.cp, math.huge
                            for k = e.cp, #r.route - 1 do
                                local pt = r.route[k]
                                local d = dist2d(ex :: number, ey :: number, pt.x, pt.y)
                                if d < any_d then
                                    any_k, any_d = k, d
                                end
                            end
                            e.cp = any_k
                            if any_d > WARP_OFF_ROUTE_M and can_warp(e.veh, mx :: number, my :: number) and e.warp_t == 0 then
                                local a, b = r.route[e.cp], r.route[e.cp + 1]
                                call("ENTITY::SET_ENTITY_COORDS", "h,v3,b,b,b,f32->", e.veh, a.x, a.y,
                                    (ground_at(a.x, a.y, a.z) or a.z) + 0.5, false, false, false, 0.0)
                                call("ENTITY::SET_ENTITY_HEADING", "h,f32->", e.veh, math.atan2(-(b.x - a.x), b.y - a.y))
                                call("VEHICLE::SET_VEHICLE_FORWARD_SPEED", "h,f32,b->", e.veh, 25.0, false)
                                e.warp_t = 10
                            end
                            extra_autopilot(r, e)
                        end
                    else
                        e.off_t = 0
                    end
                    -- ...and round whatever it's stuck behind (you, the other rivals, traffic),
                    -- then a push if it still won't go
                    local _, sp = call("ENTITY::GET_ENTITY_SPEED", "h->f32", e.veh)
                    if type(sp) == "number" and sp < 4 then
                        e.slow_t += dt
                        if e.slow_t > 3 and e.slow_t - dt <= 3 then
                            local k, walked = e.cp, 0
                            while k < #r.route - 1 and walked < 40 do
                                walked += dist2d(r.route[k].x, r.route[k].y, r.route[k + 1].x, r.route[k + 1].y)
                                k += 1
                            end
                            local a, b = r.route[math.max(1, k - 1)], r.route[k]
                            local ddx, ddy = b.x - a.x, b.y - a.y
                            local len = math.max(math.sqrt(ddx * ddx + ddy * ddy), 0.01)
                            local side = if math.random() < 0.5 then 4 else -4
                            local tx, ty = b.x + ddy / len * side, b.y - ddx / len * side
                            call("TASK::_TASK_VEHICLE_AUTOPILOT_TO_COORD", "h,i32,v3,f32,u32->", e.veh,
                                AUTOPILOT_MODE, tx, ty, b.z, rubber_band_speed(r.me_left - e.left), 0)
                            e.ap_x, e.ap_y, e.check_t = tx, ty, 0
                        elseif e.slow_t > 7 then
                            e.slow_t = 0
                            extra_autopilot(r, e)
                            call("VEHICLE::SET_VEHICLE_FORWARD_SPEED", "h,f32,b->", e.veh, 15.0, false)
                        end
                    else
                        e.slow_t = 0
                    end
                    e.kick_t += dt
                    if e.kick_t > 1 then
                        e.kick_t = 0
                        call("ENTITY::SET_ENTITY_LOAD_COLLISION_FLAG", "h,b->", e.veh, true)
                    end
                    if watch(e.prog, e.left, dt) then
                        e.cp = unstall(r, e.veh, e.cp, e.prog, mx :: number, my :: number, function(k: number)
                            e.cp = k
                            extra_autopilot(r, e)
                        end)
                    end
                    -- its own map dot, moved onto it every tick
                    if e.blip then
                        call("MAP::SET_BLIP_COORDS", "i32,v3->", e.blip, ex, ey, ez)
                    else
                        e.blip_t += dt
                        if e.blip_t > 0.5 then
                            e.blip_t = 0
                            e.blip = race_blip(ex, ey, ez :: number, rival_style, RIVAL_BLIP_COLOUR, "Rival")
                        end
                    end
                    if finished(ex :: number, ey :: number, e.left) then
                        e.done = true
                        r.finished_n = (r.finished_n or 0) + 1
                        log(string.format("a rival finished (%d of %d)", r.finished_n :: number, total))
                        call("TASK::_TASK_VEHICLE_AUTOPILOT_TO_COORD", "h,i32,v3,f32,u32->", e.veh, 4, ex, ey, ez, 15.0, 0)
                    end
                end
            end
        end
        if not r.main_done and finished(rx :: number, ry :: number, r.rival_left) then
            r.main_done = true
            r.finished_n = (r.finished_n or 0) + 1
            log(string.format("a rival finished (%d of %d)", r.finished_n :: number, total))
            local _, _, rz = coords(r.rival_veh)
            call("TASK::_TASK_VEHICLE_AUTOPILOT_TO_COORD", "h,i32,v3,f32,u32->", r.rival_veh, 4, rx, ry, rz or r.fz, 15.0, 0)
        end
        local ahead = r.finished_n or 0
        if finished(mx :: number, my :: number, r.me_left) then
            local place = ahead + 1
            if place == 1 then
                banner = { text = if r.boss then "YOU BEAT THE BOSS" else "YOU WON", sub = string.format("%.1f s   ", r.t) .. race_rep(r, 1, total) .. race_cash(r, 1, total), r = 0.35, g = 1.0, b = 0.45, left = BANNER_S }
                stop_race(string.format("You win! %.1f s", r.t))
            else
                local names = { "1ST", "2ND", "3RD", "4TH" }
                banner = { text = "YOU FINISHED " .. names[place], sub = string.format("%.1f s   ", r.t) .. race_rep(r, place, total) .. race_cash(r, place, total), r = 1.0, g = 0.75, b = 0.3, left = BANNER_S }
                stop_race(string.format("You finished %s of %d. %.1f s", string.lower(names[place]), total + 1, r.t))
            end
            return
        end
        if ahead >= total then
            banner = { text = "YOU LOST", sub = (if total == 1 then string.format("rival finished in %.1f s", r.t) else "every rival finished before you") .. "   " .. race_rep(r, nil, total) .. race_cash(r, nil, total), r = 1.0, g = 0.3, b = 0.3, left = BANNER_S }
            stop_race(if total == 1 then string.format("You lost. Rival finished in %.1f s", r.t) else "You lost: last place")
            return
        end
        -- far from you, the game stops running the rival's car (no ground loaded under it, so it
        -- just sits): keep collision loading round it, and kick it on if it stops out there
        local gap_me = dist2d(mx :: number, my :: number, rx :: number, ry :: number)
        local _, rspeed2 = call("ENTITY::GET_ENTITY_SPEED", "h->f32", r.rival_veh)
        r.far_kick_t = (r.far_kick_t or 0) + dt
        if (r.far_kick_t :: number) > 1 and not r.main_done then
            r.far_kick_t = 0
            call("ENTITY::SET_ENTITY_LOAD_COLLISION_FLAG", "h,b->", r.rival_veh, true)
            if gap_me > 150 then
                local _, _, rz = coords(r.rival_veh)
                call("STREAMING::REQUEST_COLLISION_AT_COORD", "v3->", rx, ry, rz or 0)
            end
        end
        r.log_t = (r.log_t or 0) + dt
        if r.log_t > 2 then
            r.log_t = 0
            log(string.format("t=%.0f s rival %.0f m to go (you %.0f), %.0f m from you, %.0f km/h, checkpoint %d of %d",
                r.t, r.rival_left, r.me_left, gap_me, (if type(rspeed2) == "number" then rspeed2 else 0) * 3.6,
                r.cp, #r.route))
            for i, e in r.extras or {} do
                local _, sp = call("ENTITY::GET_ENTITY_SPEED", "h->f32", e.veh)
                log(string.format("   rival %d: %.0f m to go, %.0f km/h, checkpoint %d%s", i + 1, e.left,
                    (if type(sp) == "number" then sp else 0) * 3.6, e.cp, if e.done then " (finished)" else ""))
            end
        end
        local pos = 1 + (r.finished_n or 0)
        if not r.main_done and r.rival_left < r.me_left then
            pos += 1
        end
        for _, e in r.extras or {} do
            if not e.done and e.left < r.me_left then
                pos += 1
            end
        end
        local place = ({ "1st", "2nd", "3rd", "4th" })[pos] or tostring(pos)
        hud_lines = {
            "STREET RACE",
            string.format("Position: %s", place),
            string.format("You: %.0f m to go", r.me_left),
            string.format("Rival: %.0f m to go", r.rival_left),
            string.format("Time: %.1f s", r.t),
        }
    end
end)

-- The result banner and the race panel, drawn with the UI kit (in the game's own font; VISE's
-- overlay drawing is off by default)
UI.hud(function(_dt: number)
    local sw, sh = UI.width(), UI.height()
    local b = banner
    if b then
        local alpha = math.min(1, b.left / 0.5) -- fade out over the last half second
        local bw, bh = 640, 150
        local x, y = (sw - bw) / 2, sh * 0.28
        UI.draw.rect(x, y, bw, bh, { 8, 8, 12, 0.8 * alpha })
        UI.draw.rect(x, y, bw, 4, { b.r * 255, b.g * 255, b.b * 255, alpha })
        UI.text(b.text, sw / 2, y + 28, { face = "heavy", size = 54, align = "center",
            color = { b.r * 255, b.g * 255, b.b * 255, alpha } })
        UI.text(b.sub, sw / 2, y + 100, { align = "center", color = { 240, 240, 240, alpha } })
    end
    if #hud_lines > 0 then
        local x, y = 48, 300
        UI.draw.rect(x, y, 300, 30 * #hud_lines + 20, { 12, 12, 20, 0.75 })
        for i, line in hud_lines do
            UI.text(line, x + 16, y + 12 + (i - 1) * 30, {
                face = if i == 1 then "bold" else "plain",
                color = if i == 1 then UI.look.colors.pink else { 240, 240, 240, 1 },
            })
        end
    end
end)

vise.on_unload(function(reason: string)
    if reason ~= "shutdown" then
        stop_race(nil)
    end
end)
