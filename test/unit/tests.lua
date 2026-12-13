-----------------------------------
-- LQS unit tests: the cases
-----------------------------------
-- Each test is { name, fn(S, T) }. fn raises an error to fail.
-- Nothing here touches LQS until a test runs, so the list loads without a server.
-----------------------------------
local T = { list = {}, byName = {} }

local function test(name, fn, opts)
    local t = { name = name, fn = fn, allowErrors = opts and opts.allowErrors }
    table.insert(T.list, t)
    T.byName[name] = t
end

-----------------------------------
-- Helpers
-----------------------------------
local S -- set when a test runs

function T.eq(actual, expected, what)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", what or "value", tostring(expected), tostring(actual)), 2)
    end
end

function T.ok(value, what)
    if not value then
        error((what or "expected true") , 2)
    end
end

local zoneName = "Upper_Jeuno"

-- Register a quest and build its entities. Returns the quest table.
function T.quest(tbl)
    tbl.info = tbl.info or {}
    tbl.info.name = tbl.info.name or "Unit Quest"
    tbl.info.var  = tbl.info.var or "[LQS]UNIT"
    local m = Module:new("unit_" .. tbl.info.name)
    LQS.add(m, tbl)
    S.initZones()
    return tbl
end

function T.npc(name, extra)
    local e = { name = name, type = xi.objType.NPC, pos = { 0, 0, 0, 0 }, default = { "..." } }
    for k, v in pairs(extra or {}) do e[k] = v end
    return e
end

function T.mob(name, extra)
    local e = { name = name, type = xi.objType.MOB, pos = { 0, 0, 0, 0 }, base = { 245, 1 }, level = 10 }
    for k, v in pairs(extra or {}) do e[k] = v end
    return e
end

function T.player(opts)
    opts = opts or {}
    opts.zone = opts.zone or zoneName
    return S.newPlayer(opts)
end

function T.entity(name)
    return S.getZone(zoneName):queryEntitiesByName("DE_" .. name)[1]
end

function T.trigger(player, name)
    local e = T.entity(name)
    S.protect("onTrigger " .. name, e.def.onTrigger, player, e)
end

function T.trade(player, name, items)
    local e = T.entity(name)
    local slots = {}

    for _, it in ipairs(items) do
        player:addItem(it[1], it[2])
        table.insert(slots, { id = it[1], qty = it[2] })
    end

    local trade = { slots = slots, confirmed = {} }
    function trade:getSlotCount() return #self.slots end
    function trade:getItemId(i) return self.slots[i + 1] and self.slots[i + 1].id or 0 end
    function trade:getSlotQty(i) return self.slots[i + 1] and self.slots[i + 1].qty or 0 end
    function trade:getItemCount() local n = 0 for _, s in ipairs(self.slots) do n = n + s.qty end return n end
    function trade:getItemQty(id) local n = 0 for _, s in ipairs(self.slots) do if s.id == id then n = n + s.qty end end return n end
    function trade:confirmItem(id, qty) self.confirmed[id] = (self.confirmed[id] or 0) + (qty or 1) end

    player.currentTrade = trade
    S.protect("onTrade " .. name, e.def.onTrade, player, e, trade)
    return trade
end

function T.choose(player, index)
    local menu = player.openMenu
    T.ok(menu, "no menu open")
    player.openMenu = nil
    S.protect("menu option", menu.options[index][2], player)
end

function T.run()
    S.clock.run()
end

function T.count(kind, field, value)
    local n = 0
    for _, e in ipairs(S.log) do
        if e.kind == kind and (field == nil or e[field] == value) then
            n = n + 1
        end
    end
    return n
end

local function wrap(fn)
    return function(server, t)
        S = server
        fn(t)
    end
end

-----------------------------------
-- Checks
-----------------------------------
test("checks: level, vareq, item, gil", wrap(function()
    local p = T.player({ level = 10, gil = 50 })
    T.eq(LQS.checks({ level = 10 })(p), true, "level 10 >= 10")
    T.eq(LQS.checks({ level = 11 })(p), false, "level 10 >= 11")
    T.eq(LQS.checks({ vareq = { "[X]", 0 } })(p), true, "unset var is 0")
    p:setCharVar("[X]", 3)
    T.eq(LQS.checks({ vareq = { "[X]", 3 } })(p), true, "var 3")
    T.eq(LQS.checks({ item = 640 })(p), false, "no copper ore")
    p:addItem(640, 1)
    T.eq(LQS.checks({ item = 640, gil = 50 })(p), true, "copper ore and 50 gil")
    T.eq(LQS.checks({ gil = 51 })(p), false, "51 gil")
end))

test("checks: an unknown key fails the check instead of crashing", wrap(function()
    local p = T.player()
    local ok, result = pcall(function() return LQS.checks({ lvl = 10 })(p) end)
    T.ok(ok, "LQS.checks crashed on an unknown key: " .. tostring(result))
    T.eq(result, false, "unknown check result")
end), { allowErrors = true })

test("checks: mixed-case keys work (hasTeleport)", wrap(function()
    local p = T.player()
    local ok, result = pcall(function() return LQS.checks({ hasTeleport = 3 })(p) end)
    T.ok(ok, "crashed: " .. tostring(result))
    T.eq(result, false, "no teleport yet")
    p.teleports[p.nation .. ":" .. 8] = true
    T.eq(LQS.checks({ hasTeleport = 3 })(p), true, "teleport unlocked")
end), { allowErrors = true })

-----------------------------------
-- pickItem and eventDelay
-----------------------------------
test("pickItem: follows the weights", wrap(function()
    local pool = { { 750, "a" }, { 250, "b" } }
    local counts = { a = 0, b = 0 }

    for _ = 1, 4000 do
        local r = LQS.pickItem(pool)
        counts[r[2]] = counts[r[2]] + 1
    end

    T.ok(counts.a > 2800 and counts.a < 3200, "a picked " .. counts.a .. " of 4000 (want about 3000)")
end))

test("eventDelay: strings 1500, tables 0, delay and duration as given", wrap(function()
    T.eq(LQS.eventDelay({ "a", "b" }), 3000, "two lines")
    T.eq(LQS.eventDelay({ { emote = 1 }, "a" }), 1500, "emote then a line")
    T.eq(LQS.eventDelay({ { delay = 700 }, "a" }), 2200, "delay then a line")
    T.eq(LQS.eventDelay({ { animation = 48, duration = 3000 } }), 3000, "duration")
end))

test("eventDelay: an empty event doesn't crash", wrap(function()
    local ok, err = pcall(LQS.eventDelay, {})
    T.ok(ok, "crashed: " .. tostring(err))
end), { allowErrors = true })

-----------------------------------
-- Dialog
-----------------------------------
test("dialog: reward given once when the player spams the NPC", wrap(function()
    T.quest({
        entities = { [zoneName] = { T.npc("Giver") } },
        steps = { { Giver = LQS.dialog({ reward = 4198, event = { "Here.", "Take it." } }) } },
    })

    local p = T.player()
    T.trigger(p, "Giver")
    T.trigger(p, "Giver")
    T.run()
    T.trigger(p, "Giver")
    T.run()

    T.eq(p:getItemCount(4198), 1, "rewards")
    T.eq(p:getCharVar("[LQS]UNIT"), 1, "quest var")
end))

test("dialog: full bags keep the step, and the reward comes once there's room", wrap(function()
    T.quest({
        entities = { [zoneName] = { T.npc("Giver") } },
        steps = { { Giver = LQS.dialog({ reward = 4198, event = { "Here." } }) } },
    })

    local p = T.player({ freeSlots = 0 })
    T.trigger(p, "Giver")
    T.run()
    T.eq(p:getCharVar("[LQS]UNIT"), 0, "var after a failed reward")

    p.freeSlots = 5
    T.trigger(p, "Giver")
    T.run()
    T.eq(p:getItemCount(4198), 1, "reward after making room")
    T.eq(p:getCharVar("[LQS]UNIT"), 1, "var after the reward")
end))

test("dialog: augmented reward fails cleanly when the item can't be obtained", wrap(function()
    T.quest({
        entities = { [zoneName] = { T.npc("Giver") } },
        steps = { { Giver = LQS.dialog({ reward = { item = 13227, augment = { 1, 9 } }, event = { "Here." } }) } },
    })

    local p = T.player()
    p.canObtainItem = function() return false end
    p.addItem = function() return false end
    T.trigger(p, "Giver")
    T.run()
    T.eq(p:getCharVar("[LQS]UNIT"), 0, "var when the augmented item wasn't given")
end))

-----------------------------------
-- Trade
-----------------------------------
test("trade: the right items advance and are taken; wrong ones are declined", wrap(function()
    T.quest({
        entities = { [zoneName] = { T.npc("Taker") } },
        steps = { { Taker = { onTrade = LQS.trade({
            required = { { 640, 3 } },
            reward   = 4198,
            accepted = { "Thanks." },
            declined = { "No." },
        }) } } },
    })

    local p = T.player()
    T.trade(p, "Taker", { { 641, 3 } })
    T.run()
    T.eq(p:getCharVar("[LQS]UNIT"), 0, "var after the wrong items")

    T.trade(p, "Taker", { { 640, 3 } })
    T.run()
    T.eq(p:getCharVar("[LQS]UNIT"), 1, "var after the right items")
    T.eq(p:getItemCount(640), 0, "copper ore taken")
    T.eq(p:getItemCount(4198), 1, "reward")
end))

test("trade: a failed reward releases the lock so the player can trade again", wrap(function()
    T.quest({
        entities = { [zoneName] = { T.npc("Taker") } },
        steps = { { Taker = { onTrade = LQS.trade({
            required = 640,
            reward   = { item = 4198 },
            accepted = { "Thanks." },
            declined = { "No." },
        }) } } },
    })

    local p = T.player({ freeSlots = 1 })
    T.trade(p, "Taker", { { 640, 1 } }) -- fills the last slot with the ore itself
    T.run()
    T.eq(p:getCharVar("[LQS]UNIT"), 0, "var after a failed reward")

    p.freeSlots = 5
    T.trade(p, "Taker", { { 640, 1 } })
    T.run()
    T.eq(p:getCharVar("[LQS]UNIT"), 1, "var after trading again with room")
end), { allowErrors = true })

test("trade: spawning two mobs gives the reward and the step once", wrap(function()
    T.quest({
        entities = { [zoneName] = { T.npc("Altar"), T.mob("Imp"), T.mob("Fiend") } },
        steps = { { Altar = { onTrade = LQS.trade({
            required = 640,
            reward   = 4198,
            spawn    = { "Imp", "Fiend" },
            accepted = { "Something stirs." },
            declined = { "No." },
        }) } } },
    })

    local p = T.player()
    T.trade(p, "Altar", { { 640, 1 } })
    T.run()

    T.eq(p:getCharVar("[LQS]UNIT"), 1, "quest var")
    T.eq(p:getItemCount(4198), 1, "rewards")
    T.ok(T.entity("Imp"):isSpawned() and T.entity("Fiend"):isSpawned(), "both mobs spawned")
end), { allowErrors = true })

-----------------------------------
-- Menu
-----------------------------------
test("menu: an option's item reward is that item", wrap(function()
    T.quest({
        entities = { [zoneName] = { T.npc("Chooser") } },
        steps = { { Chooser = LQS.menu({
            title   = "Take one?",
            options = {
                { "No thanks." },
                { "Yes please.", event = { "Here you go." }, reward = 4198 },
            },
        }) } },
    })

    local p = T.player()
    T.trigger(p, "Chooser")
    T.run()
    T.choose(p, 2)
    T.run()

    T.eq(p:getItemCount(4198), 1, "item from the option")
    T.eq(p:getCharVar("[LQS]UNIT"), 1, "quest var")
end), { allowErrors = true })

-----------------------------------
-- Defeat
-----------------------------------
local function defeatQuest(defeat, handlerCheck)
    return T.quest({
        entities = { [zoneName] = { T.npc("Spot"), T.mob("Beast") } },
        steps = {
            {
                Spot  = LQS.menu({ title = "Poke it?", spawn = { "Beast" }, options = { { "No." }, { "Yes.", spawn = true } } }),
                Beast = handlerCheck and { onMobDeath = defeat, check = handlerCheck } or defeat,
            },
        },
    })
end

local function fight(p)
    T.trigger(p, "Spot")
    T.run()
    T.choose(p, 2)
    T.run()
    T.ok(T.entity("Beast"):isSpawned(), "Beast spawned")
    S.killMob(T.entity("Beast"), p)
    T.run()
end

test("defeat: killing the mob advances the step", wrap(function()
    defeatQuest(LQS.defeat({ mobs = { "Beast" } }))
    local p = T.player()
    fight(p)
    T.eq(p:getCharVar("[LQS]UNIT"), 1, "quest var")
end))

test("defeat: a step check on the mob handler doesn't crash", wrap(function()
    defeatQuest(LQS.defeat({ mobs = { "Beast" } }), LQS.checks({ level = 1 }))
    local p = T.player()
    fight(p)
    T.eq(p:getCharVar("[LQS]UNIT"), 1, "quest var")
end), { allowErrors = true })

test("defeat: points with a multiplier don't crash", wrap(function()
    defeatQuest(LQS.defeat({
        mobs       = { "Beast" },
        points     = 10,
        pointsVar  = "[UNIT]POINTS",
        message    = "{} gains {} points.",
        multiplier = { var = "MULT", range = { 1, 100 } },
    }))
    local p = T.player()
    fight(p)
    T.ok(p:getCharVar("[UNIT]POINTS") > 0, "points given")
end), { allowErrors = true })


test("defeat: an entity tally counts once per member in a party", wrap(function()
    T.quest({
        entities = { [zoneName] = { T.npc("Spot"), T.mob("Beast", { tally = "[UNIT]TALLY" }) } },
        steps = {
            {
                Spot  = LQS.menu({ title = "Poke it?", spawn = { "Beast" }, options = { { "No." }, { "Yes.", spawn = true } } }),
                Beast = LQS.defeat({ mobs = { "Beast" } }),
            },
        },
    })

    local a = T.player({ name = "A" })
    local b = T.player({ name = "B" })
    a.party, b.party = { a, b }, { a, b }

    T.trigger(a, "Spot")
    T.run()
    T.choose(a, 2)
    T.run()
    S.killMob(T.entity("Beast"), a)
    T.run()

    T.eq(a:getCharVar("[UNIT]TALLY"), 1, "A's tally")
    T.eq(b:getCharVar("[UNIT]TALLY"), 1, "B's tally")
    T.eq(b:getCharVar("[LQS]UNIT"), 1, "B's quest var")
end))

test("dialog: a failed check on an NPC with default shows the default", wrap(function()
    T.quest({
        entities = { [zoneName] = { T.npc("Gate", { default = { "Closed." } }) } },
        steps = { { Gate = LQS.dialog({ check = { level = 99 }, event = { "Open." } }) } },
    })

    local p = T.player({ level = 1 })
    T.trigger(p, "Gate")
    T.run()
    T.eq(#S.errors, 0, "server errors")
end), { allowErrors = true })


-----------------------------------
-- Validation
-----------------------------------
local function refused(tbl)
    tbl.info = tbl.info or { name = "Bad Quest", var = "[LQS]BAD" }
    local result = LQS.add(Module:new("unit_bad"), tbl)
    return result == false
end

test("validate: an unknown builder option refuses the quest", wrap(function()
    T.ok(refused({
        entities = { [zoneName] = { T.npc("Giver") } },
        steps = { { Giver = LQS.dialog({ evnt = { "Typo." } }) } },
    }), "a typo'd option should refuse the quest")
end), { allowErrors = true })

test("validate: 2.x keys say what replaced them", wrap(function()
    T.ok(refused({
        entities = { [zoneName] = { T.npc("Giver") } },
        steps = { { Giver = LQS.dialog({ quest = "Old", event = { "Hi." } }) } },
    }), "quest = should refuse")

    local said = false
    for _, e in ipairs(S.log) do
        if e.kind == "print" and e.text:find("moved to accept or complete", 1, true) then
            said = true
        end
    end
    T.ok(said, "the message names the replacement")
end), { allowErrors = true })

test("validate: an unknown check key refuses the quest", wrap(function()
    T.ok(refused({
        entities = { [zoneName] = { T.npc("Giver") } },
        steps = { { check = { lvl = 5 }, Giver = LQS.dialog({ event = { "Hi." } }) } },
    }), "unknown check")
end), { allowErrors = true })

test("validate: a step naming a missing entity refuses the quest", wrap(function()
    T.ok(refused({
        entities = { [zoneName] = { T.npc("Giver") } },
        steps = { { Givr = LQS.dialog({ event = { "Hi." } }) } },
    }), "missing entity")
end), { allowErrors = true })

test("validate: a trade builder under onTrigger refuses the quest", wrap(function()
    T.ok(refused({
        entities = { [zoneName] = { T.npc("Giver") } },
        steps = { { Giver = { onTrigger = LQS.trade({ required = 640 }) } } },
    }), "wrong event")
end), { allowErrors = true })

test("validate: a defined check key is accepted and works", wrap(function()
    LQS.checks.define("vip", function(player, value) return (player:getCharVar("[UNIT]VIP") == 1) == value end)

    T.quest({
        entities = { [zoneName] = { T.npc("Giver") } },
        steps = { { check = { vip = true }, Giver = LQS.dialog({ event = { "Welcome." } }) } },
    })

    local p = T.player()
    T.trigger(p, "Giver")
    T.run()
    T.eq(p:getCharVar("[LQS]UNIT"), 0, "not a vip")

    p:setCharVar("[UNIT]VIP", 1)
    T.trigger(p, "Giver")
    T.run()
    T.eq(p:getCharVar("[LQS]UNIT"), 1, "vip")
end))

test("validate: a second quest can't reuse a var", wrap(function()
    T.quest({ info = { name = "First", var = "[LQS]SHARED" }, entities = { [zoneName] = { T.npc("A") } }, steps = { { A = LQS.dialog({ event = { "Hi." } }) } } })
    T.ok(refused({ info = { name = "Second", var = "[LQS]SHARED" }, entities = { [zoneName] = { T.npc("B") } }, steps = { { B = LQS.dialog({ event = { "Hi." } }) } } }), "duplicate var")
end), { allowErrors = true })


test("event: 2.x row names are skipped and named", wrap(function()
    local p = T.player()
    p:setCharVar("[UNIT]COUNT", 7)
    LQS.event(p, nil, { { fmt = "Count {}", var = "[UNIT]COUNT" }, { emotion = "waves." } })
    T.run()

    local said, named = false, false
    for _, e in ipairs(S.log) do
        if e.kind == "text" and (e.text == "Count 7" or e.text == "waves.") then said = true end
        if e.kind == "print" and e.text:find("event row 'fmt' is now 'say'", 1, true) then named = true end
    end
    T.ok(not said, "old rows don't run")
    T.ok(named, "the replacement is named")
end))


test("keys: two entities with one name in different zones get their own steps", wrap(function()
    T.quest({
        entities =
        {
            [zoneName]       = { T.npc("Reisle", { key = "REISLE_1" }) },
            ["Bastok_Mines"] = { T.npc("Reisle", { key = "REISLE_2" }) },
        },
        steps =
        {
            { REISLE_1 = LQS.dialog({ event = { "Meet me in the Mines." } }) },
            { REISLE_2 = LQS.dialog({ event = { "You came!" } }) },
        },
    })

    local p = T.player()
    local mines = S.getZone("Bastok_Mines"):queryEntitiesByName("DE_Reisle")[1]

    S.moveTo(p, "Bastok_Mines")
    S.protect("mines", mines.def.onTrigger, p, mines)
    T.run()
    T.eq(p:getCharVar("[LQS]UNIT"), 0, "the Mines Reisle has nothing at step 1")

    S.moveTo(p, zoneName)
    T.trigger(p, "Reisle")
    T.run()
    T.eq(p:getCharVar("[LQS]UNIT"), 1, "the first Reisle starts it")

    S.moveTo(p, "Bastok_Mines")
    S.protect("mines", mines.def.onTrigger, p, mines)
    T.run()
    T.eq(p:getCharVar("[LQS]UNIT"), 2, "the Mines Reisle finishes it")
end))


test("dialog keys: event = \"START\" plays the entity's dialog.START", wrap(function()
    T.quest({
        entities = { [zoneName] = { T.npc("Giver", { dialog = { DEFAULT = { "Hm?" }, START = { "Begin here." } } }) } },
        steps = { { Giver = LQS.dialog({ event = "START" }) } },
    })

    local p = T.player()
    T.trigger(p, "Giver")
    T.run()

    local said = false
    for _, e in ipairs(S.log) do
        if e.kind == "text" and e.text:find("Begin here.", 1, true) then said = true end
    end
    T.ok(said, "the START lines played")
    T.eq(p:getCharVar("[LQS]UNIT"), 1, "quest var")
end))

test("dialog: a presenter that shows the scene replaces the lines, and the step still moves on", wrap(function()
    T.quest({
        entities = { [zoneName] = { T.npc("Giver") } },
        steps = { { Giver = LQS.dialog({ scene = "giver_intro", reward = 4198, event = { "Plain lines." } }) } },
    })

    local shown = {}
    LQS.presenters = { function(player, npc, obj) table.insert(shown, obj.scene) return true end }

    local p = T.player()
    T.trigger(p, "Giver")
    T.run()
    LQS.presenters = {}

    local said = false
    for _, e in ipairs(S.log) do
        if e.kind == "text" and e.text:find("Plain lines.", 1, true) then said = true end
    end
    T.eq(shown[1], "giver_intro", "the presenter got the scene")
    T.ok(not said, "no lines when a presenter showed it")
    T.eq(p:getItemCount(4198), 1, "reward")
    T.eq(p:getCharVar("[LQS]UNIT"), 1, "quest var")
end))

test("dialog: a presenter's wait holds the step until the scene is done", wrap(function()
    T.quest({
        entities = { [zoneName] = { T.npc("Giver") } },
        steps = { { Giver = LQS.dialog({ scene = "giver_intro", reward = 4198, event = { "Plain lines." } }) } },
    })

    local ended = false
    LQS.presenters = { function() return { done = function() return ended end, timeout = 60000 } end }

    local p = T.player()
    T.trigger(p, "Giver")
    S.clock.advance(20000) -- far past the lines' own timing
    T.eq(p:getCharVar("[LQS]UNIT"), 0, "no step while the scene plays")
    T.eq(p:getItemCount(4198), 0, "no reward while the scene plays")

    T.trigger(p, "Giver") -- talking again mid-scene does nothing twice
    ended = true
    S.clock.advance(1000)
    LQS.presenters = {}
    T.eq(p:getCharVar("[LQS]UNIT"), 1, "step once the scene ended")
    T.eq(p:getItemCount(4198), 1, "reward once")
end))

test("dialog: a presenter's wait gives up at its timeout", wrap(function()
    T.quest({
        entities = { [zoneName] = { T.npc("Giver") } },
        steps = { { Giver = LQS.dialog({ scene = "giver_intro", event = { "Plain lines." } }) } },
    })

    LQS.presenters = { function() return { done = function() return false end, timeout = 5000 } end }

    local p = T.player()
    T.trigger(p, "Giver")
    S.clock.advance(7000)
    LQS.presenters = {}
    T.eq(p:getCharVar("[LQS]UNIT"), 1, "step after the timeout")
end))

test("dialog: with no presenter taking it, the lines play as always", wrap(function()
    T.quest({
        entities = { [zoneName] = { T.npc("Giver") } },
        steps = { { Giver = LQS.dialog({ scene = "giver_intro", event = { "Plain lines." } }) } },
    })

    LQS.presenters = { function() return false end, function() error("broken presenter") end }

    local p = T.player()
    T.trigger(p, "Giver")
    T.run()
    LQS.presenters = {}

    local said = false
    for _, e in ipairs(S.log) do
        if e.kind == "text" and e.text:find("Plain lines.", 1, true) then said = true end
    end
    T.ok(said, "the lines played")
    T.eq(p:getCharVar("[LQS]UNIT"), 1, "quest var")
end), { allowErrors = true })

test("menu: an option with step = false only talks", wrap(function()
    T.quest({
        entities = { [zoneName] = { T.npc("Asker") } },
        steps = { { Asker = LQS.menu({
            title   = "Help?",
            options = { { "Tell me more.", event = { "It's dangerous." }, step = false }, { "Yes.", event = { "Thanks!" } } },
        }) } },
    })

    local p = T.player()
    T.trigger(p, "Asker") T.run() T.choose(p, 1) T.run()
    T.eq(p:getCharVar("[LQS]UNIT"), 0, "talking option")
    T.trigger(p, "Asker") T.run() T.choose(p, 2) T.run()
    T.eq(p:getCharVar("[LQS]UNIT"), 1, "accepting option")
end))

test("dialog spawn and defeat by key, with resetStep to a number", wrap(function()
    T.quest({
        entities = { [zoneName] = { T.npc("Spot"), T.mob("Wild Ram", { key = "RAM_1" }) } },
        steps =
        {
            { Spot = LQS.dialog({ event = { "Something rustles." } }) },
            {
                Spot  = LQS.dialog({ event = { "Here it comes!" }, spawn = { "RAM_1" }, step = false }),
                RAM_1 = LQS.defeat({ mobs = { "RAM_1" }, resetStep = 1 }),
            },
        },
    })

    local p = T.player()
    T.trigger(p, "Spot") T.run()
    T.eq(p:getCharVar("[LQS]UNIT"), 1, "first talk")
    T.trigger(p, "Spot") T.run()
    T.ok(T.entity("Wild Ram"):isSpawned(), "ram spawned by key")
    S.killMob(T.entity("Wild Ram"), p) T.run()
    T.eq(p:getCharVar("[LQS]UNIT"), 1, "resetStep = 1 sets the var to 1")
end))

test("reward after(ctx) runs once the reward is given", wrap(function()
    T.quest({
        entities = { [zoneName] = { T.npc("Giver") } },
        steps = { { Giver = LQS.dialog({ event = { "Here." }, reward = { gil = 10, after = function(ctx) ctx.player:setCharVar("[UNIT]AFTER", 1) end } }) } },
    })

    local p = T.player()
    T.trigger(p, "Giver") T.run()
    T.eq(p:getCharVar("[UNIT]AFTER"), 1, "after ran")
end))


test("byJob: the event and the reward follow the main job", wrap(function()
    T.quest({
        entities = { [zoneName] = { T.npc("Smith") } },
        steps = { { Smith = LQS.dialog({
            event  = { byJob = { [xi.job.WAR] = { "An axe for you." }, default = { "A stick for you." } } },
            reward = { byJob = { [xi.job.WAR] = 16640, default = 17088 } },
        }) } },
    })

    local p = T.player({ job = xi.job.WAR })
    T.trigger(p, "Smith") T.run()
    T.eq(p:getItemCount(16640), 1, "warrior's reward")

    local said = false
    for _, e in ipairs(S.log) do
        if e.kind == "text" and e.text:find("An axe", 1, true) then said = true end
    end
    T.ok(said, "warrior's line")
end))


test("defeat helper: only party members not on the step get it", wrap(function()
    T.quest({
        entities = { [zoneName] = { T.npc("Spot"), T.mob("Beast") } },
        steps =
        {
            {
                Spot  = LQS.menu({ title = "Poke it?", spawn = { "Beast" }, options = { { "No." }, { "Yes.", spawn = true } } }),
                Beast = LQS.defeat({ mobs = { "Beast" }, helper = 4198 }),
            },
        },
    })

    local a = T.player({ name = "A" })
    local b = T.player({ name = "B" })
    b:setCharVar("[LQS]UNIT", 5) -- B is further on, and is helping
    a.party, b.party = { a, b }, { a, b }

    T.trigger(a, "Spot") T.run() T.choose(a, 2) T.run()
    S.killMob(T.entity("Beast"), a) T.run()

    T.eq(a:getItemCount(4198), 0, "A advanced, no helper reward")
    T.eq(b:getItemCount(4198), 1, "B helped")
    T.eq(a:getCharVar("[LQS]UNIT"), 1, "A's quest var")
end))


test("LQS.spawn: a handler of your own starts an encounter", wrap(function()
    T.quest({
        entities = { [zoneName] = { T.npc("Horn"), T.mob("Beast", { key = "BEAST" }) } },
        steps = { { Horn = function(ctx) LQS.spawn(ctx, { "BEAST" }, { delay = 1000 }) end, BEAST = LQS.defeat({ mobs = { "BEAST" } }) } },
    })

    local p = T.player()
    T.trigger(p, "Horn") T.run()
    T.ok(T.entity("Beast"):isSpawned(), "spawned")
    S.killMob(T.entity("Beast"), p) T.run()
    T.eq(p:getCharVar("[LQS]UNIT"), 1, "quest var")
end))


test("validate: two entities in one zone may not share a key", wrap(function()
    T.ok(refused({
        entities =
        {
            [zoneName] = { T.npc("Sharara", { key = "SHARARA" }), T.npc("Sharara", { key = "SHARARA" }) },
        },
        steps = { { SHARARA = LQS.dialog({ event = { "Hello." } }) } },
    }), "a shared key should refuse the quest")
end), { allowErrors = true })


test("validate: a builder in place of an event refuses the quest", wrap(function()
    T.ok(refused({
        entities = { [zoneName] = { T.npc("Crumb") } },
        steps = { { Crumb = LQS.dialog({ step = false, event = LQS.nothingElse() }) } },
    }), "a handler as an event should refuse the quest")
end), { allowErrors = true })


test("validate: a handler with the 2.x (player, npc) form refuses the quest", wrap(function()
    T.ok(refused({
        entities = { [zoneName] = { T.npc("Lao") } },
        steps = { { Lao = function(player, npc) player:fmt("Hi.") end } },
    }), "a (player, npc) handler should refuse the quest")
end), { allowErrors = true })


test("trade: a trade that only spawns says nothing and logs nothing", wrap(function()
    T.quest({
        entities = { [zoneName] = { T.npc("Soil", { key = "SOIL" }), T.mob("Beast", { key = "BEAST" }) } },
        steps = { { SOIL = { onTrade = LQS.trade({ required = { { 4096, 1 } }, spawn = "BEAST", step = false }) }, BEAST = LQS.defeat({ mobs = { "BEAST" } }) } },
    })

    local p = T.player()
    T.trade(p, "Soil", { { 4096, 1 } }) T.run()
    T.ok(T.entity("Beast"):isSpawned(), "spawned")

    for _, e in ipairs(S.log) do
        T.ok(not (e.kind == "print" and e.text:find("Event table missing", 1, true)), "no missing-event print")
    end
end))


test("validate: positional menu options refuse the quest", wrap(function()
    T.ok(refused({
        entities = { [zoneName] = { T.npc("Chooser") } },
        steps = { { Chooser = LQS.menu({ title = "Go?", options = { { "No." }, { "Yes.", true } } }) } },
    }), "{ label, true } should refuse the quest")
end), { allowErrors = true })


test("menu: an option whose event is a function runs it, without a missing-event print", wrap(function()
    local ran = false
    T.quest({
        entities = { [zoneName] = { T.npc("Altar") } },
        steps = { { Altar = LQS.menu({ title = "Offer?", options = { { "No." }, { "Yes.", event = function(player, npc) ran = true end, step = false } } }) } },
    })

    local p = T.player()
    T.trigger(p, "Altar") T.run()
    T.choose(p, 2) T.run()
    T.ok(ran, "the function ran")

    for _, e in ipairs(S.log) do
        T.ok(not (e.kind == "print" and e.text:find("Event table missing", 1, true)), "no missing-event print")
    end
end))


test("validate: a near miss of an entity field is named; a quest's own data is not", wrap(function()
    T.ok(LQS._.nearField("groupzoneId", { groupZoneId = true, look = true }) == "groupZoneId", "case slip")
    T.ok(LQS._.nearField("packetNmae", { packetName = true }) == "packetName", "transposed letters")
    T.ok(LQS._.nearField("apMult", { groupZoneId = true, packetName = true, look = true }) == nil, "own data")
    T.ok(LQS._.nearField("buff", { look = true, pos = true }) == nil, "short own data")
    T.ok(LQS._.nearField("back", { base = true }) == nil, "two slips in a short name is its own word")
end))


test("globals: an undefined name is found on every line, defined ones are not", wrap(function()
    local path = os.tmpname()
    local f = io.open(path, "w")
    f:write(table.concat({
        "local Verona = 'Verona'",
        "OwnGlobal = 1",
        "local function hint() return { entity = Verona1 } end",   -- line 3: never runs
        "local x = xi.item and OwnGlobal and LQS and Verona",
        "local y = KnownElsewhere",
    }, "\n"))
    f:close()

    local missing = require("harness.globals").undefined(path, { KnownElsewhere = true })
    os.remove(path)

    T.eq(#missing, 1, "one undefined name")
    T.eq(missing[1] and missing[1].name, "Verona1", "the misspelt local")
    T.eq(missing[1] and missing[1].line, 3, "its line")
end))


test("util: a weaponskill listener's skill reads as an id either way", wrap(function()
    T.eq(LQS.util.skillId(226), 226, "an id")
    T.eq(LQS.util.skillId({ getID = function() return 226 end }), 226, "a skill")
end))


test("registry: each !quest hint matches its step, however the steps table was built", wrap(function()
    -- Explicit keys in a constructor sit in the hash part: pairs() walks them
    -- in hash order, not step order
    local steps =
    {
        [1] = { First  = LQS.dialog({ event = { "One." } }) },
        [2] = { Second = LQS.dialog({ event = { "Two." } }) },
        [3] = { Third  = LQS.dialog({ event = { "Three." } }) },
        [4] = { Fourth = LQS.dialog({ event = { "Four." } }) },
        [5] = { Fifth  = LQS.dialog({ event = { "Five." } }) },
    }

    T.quest({
        info     = { name = "Hint Order", var = "[UNIT]HINTS" },
        entities = { [zoneName] = { T.npc("First"), T.npc("Second"), T.npc("Third"), T.npc("Fourth"), T.npc("Fifth") } },
        steps    = steps,
    })

    local hint = LQS.registry["hint order"].hint
    for i, name in ipairs({ "First", "Second", "Third", "Fourth", "Fifth" }) do
        T.ok(hint[i] and hint[i]:find(name, 1, true), string.format("hint %d names %s (got %s)", i, name, tostring(hint[i])))
    end
end))


test("registry: a step's hint names what moves it on, not a reminder", wrap(function()
    T.quest({
        info     = { name = "Hint Pick", var = "[UNIT]PICK" },
        entities = { [zoneName] = { T.npc("Aaron"), T.npc("Zelda"), T.mob("Wolf", { key = "WOLF" }) } },
        steps    =
        {
            -- Aaron sorts first but only reminds; Zelda moves the quest on
            { Aaron = LQS.dialog({ event = { "Go see Zelda." }, step = false }), Zelda = LQS.dialog({ event = { "Hi." } }) },
            -- a mob to defeat comes before someone to talk to
            { Zelda = LQS.dialog({ event = { "Kill it." }, step = false }), WOLF = LQS.defeat({ mobs = { "WOLF" } }) },
            { Aaron = LQS.trade({ required = 4096, step = false }), Zelda = LQS.trade({ required = 4097 }) },
        },
    })

    local hint = LQS.registry["hint pick"].hint
    T.ok(hint[1]:find("Zelda", 1, true), "step 1: " .. tostring(hint[1]))
    T.ok(hint[2]:find("^Defeat"), "step 2: " .. tostring(hint[2]))
    T.ok(hint[3]:find("^Trade Zelda"), "step 3: " .. tostring(hint[3]))
end))

test("registry: finish counts the steps that move the quest on", wrap(function()
    -- last step only says goodbye: done one step earlier
    T.quest({
        info     = { name = "Finish Goodbye", var = "[UNIT]FIN1" },
        entities = { [zoneName] = { T.npc("Giver") } },
        steps    = { { Giver = LQS.dialog({ event = { "Go." } }) }, { Giver = LQS.dialog({ event = { "Done." } }) }, { Giver = LQS.nothingElse() } },
    })
    T.eq(LQS.registry["finish goodbye"].finish, 2, "goodbye step not counted")

    -- last step hands over the reward: done only after it
    T.quest({
        info     = { name = "Finish Reward", var = "[UNIT]FIN2" },
        entities = { [zoneName] = { T.npc("Giver") } },
        steps    = { { Giver = LQS.dialog({ event = { "Go." } }) }, { Giver = LQS.trade({ required = 4096, reward = { gil = 10 } }) } },
    })
    T.eq(LQS.registry["finish reward"].finish, 2, "reward step counted")
end))

return T
