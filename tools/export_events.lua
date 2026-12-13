-----------------------------------
-- LQS: export quests' entities and events as JSON
-----------------------------------
-- luajit tools/export_events.lua <quest.lua> [...] > events.json
--
-- Loads each quest file in the test harness's server (no game server needed) and writes one JSON
-- object: { quests = [ ... ] }, each quest with its info, the file it came from, its entities (zone,
-- zone id, name, type, position, look as given to LQS.look) and its steps' events: every LQS.dialog
-- and LQS.trade with its lines and actions in order, and what it does (accept, complete, a scene name,
-- a reward, whether it advances). For tools that read quests: scene drafts, docs, a wiki.
--
-- Environment: LSB_DIR (a LandSandBoat checkout), and LQS_LIB, MODULES_DIR, LQS_BINDINGS, LQS_PRELOAD
-- as the test harness takes them (test/harness/one.lua).
-----------------------------------
local here = debug.getinfo(1, "S").source:sub(2):match("(.*/)") or "./"
package.path = here .. "../test/?.lua;" .. package.path

local files = { ... }

if #files == 0 then
    io.stderr:write("usage: export_events.lua <quest.lua> [...]\n")
    os.exit(2)
end

local S = require("harness.server")

local lib      = os.getenv("LQS_LIB") or (here .. "../lib")
local bindings = { lib .. "/../cpp/lqs_util.cpp" }
for path in (os.getenv("LQS_BINDINGS") or ""):gmatch("[^:]+") do
    table.insert(bindings, path)
end

S.boot({ modulesDir = os.getenv("MODULES_DIR"), bindings = bindings })

for path in (os.getenv("LQS_PRELOAD") or ""):gmatch("[^:]+") do
    for _, file in ipairs(S.moduleOrder(path)) do
        pcall(dofile, file)
    end
end

for _, file in ipairs(S.moduleOrder(lib)) do
    local ok, err = pcall(dofile, file)

    if not ok and file:match("/LQS[/%.]") then
        error(err)
    end
end

-- Catch what each quest gives LQS: its table, and the plain look behind each packed one.
local captured, looks = {}, {}
local add, look = LQS.add, LQS.look

LQS.look = function(tbl)
    local packed = look(tbl)
    looks[packed] = tbl
    return packed
end

LQS.add = function(source, tbl)
    local rec = { tbl = tbl, file = rawget(_G, "EXPORT_FILE") }
    table.insert(captured, rec)
    local result = add(source, tbl)
    rec.loaded = result ~= false -- false: LQS refused the quest (its checks failed)
    return result
end

-----------------------------------
-- JSON
-----------------------------------
local function isArray(t)
    local n = 0
    for k in pairs(t) do
        if type(k) ~= "number" or k < 1 or k % 1 ~= 0 then
            return false
        end
        n = n + 1
    end
    return n == #t
end

local function encode(v)
    local t = type(v)

    if t == "nil" or t == "function" or t == "userdata" or t == "thread" then
        return "null"
    elseif t == "boolean" then
        return tostring(v)
    elseif t == "number" then
        return (v ~= v or v == math.huge or v == -math.huge) and "null" or string.format("%.14g", v)
    elseif t == "string" then
        -- Bytes past 0x7F go out as \u00XX, one per byte (quests mix UTF-8 and the game's Shift-JIS):
        -- a reader turns them back into bytes and decodes them (UTF-8 where they are, else Shift-JIS)
        return '"' .. v:gsub('[%c"\\\128-\255]', function(c)
            local named = { ['"'] = '\\"', ['\\'] = '\\\\', ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t' }
            return named[c] or string.format("\\u%04x", c:byte())
        end) .. '"'
    elseif isArray(v) and next(v) ~= nil then
        local out = {}
        for i = 1, #v do
            out[i] = encode(v[i])
        end
        return "[" .. table.concat(out, ",") .. "]"
    else
        local keys, out = {}, {}
        for k, val in pairs(v) do
            if type(val) ~= "function" then
                table.insert(keys, tostring(k))
            end
        end
        table.sort(keys)
        for _, k in ipairs(keys) do
            local val = v[k]
            if val == nil then
                val = v[tonumber(k)]
            end
            table.insert(out, encode(k) .. ":" .. encode(val))
        end
        return "{" .. table.concat(out, ",") .. "}"
    end
end

-----------------------------------
-- What a handler does
-----------------------------------
-- Emote numbers to their names (xi.emote.THINK -> "think"), added beside the number.
local emoteNames = {}
for name, id in pairs(xi and xi.emote or {}) do
    if type(id) == "number" then
        emoteNames[id] = string.lower(name)
    end
end

local function event(e, entity)
    -- A string names the entity's own dialog (dialog = { START = { ... } })
    if type(e) == "string" then
        e = entity and entity.dialog and entity.dialog[e] or nil
    end
    if type(e) ~= "table" then
        return nil
    end
    local out = {}
    for i, row in ipairs(e) do
        if type(row) == "table" and type(row.emote) == "number" then
            local copy = {}
            for k, v in pairs(row) do copy[k] = v end
            copy.emoteName = emoteNames[row.emote]
            out[i] = copy
        else
            out[i] = row
        end
    end
    return out
end

local function plain(obj, entity)
    return {
        accept   = obj.accept,
        complete = obj.complete,
        mission  = obj.mission,
        scene    = obj.scene,
        step     = obj.step ~= false,
        reward   = obj.reward ~= nil,
        as       = obj.as,
        spawn    = type(obj.spawn) == "table" and obj.spawn or nil,
        music    = obj.music,
        object   = obj.object == true, -- a sign or marker speaking, no person
    }
end

local function handlers(step, entityOf)
    local out = {}

    for npcName, h in pairs(step) do
        if type(npcName) == "string" and type(h) == "table" then
            local entity = entityOf(npcName)
            local list   = h.kind and { h } or { h.onTrigger, h.onTrade }

            for _, one in pairs(list) do
                if type(one) == "table" and one.kind == "dialog" and one.obj then
                    local d = plain(one.obj, entity)
                    d.kind, d.npc, d.event = "dialog", npcName, event(one.obj.event, entity)
                    table.insert(out, d)
                elseif type(one) == "table" and one.kind == "trade" and one.obj then
                    local cases = one.obj.list or { one.obj }
                    for _, c in ipairs(cases) do
                        local d = plain(c, entity)
                        d.kind, d.npc, d.event, d.declined = "trade", npcName, event(c.accepted, entity), event(c.declined, entity)
                        table.insert(out, d)
                    end
                end
            end
        end
    end

    table.sort(out, function(a, b) return (a.npc .. a.kind) < (b.npc .. b.kind) end)
    return out
end

-----------------------------------
-- Export
-----------------------------------
local quests = {}

for _, file in ipairs(files) do
    rawset(_G, "EXPORT_FILE", file)
    local ok, err = pcall(dofile, file)

    if not ok then
        io.stderr:write(file .. ": " .. tostring(err):match("^[^\n]*") .. "\n")
    end
end

for _, c in ipairs(captured) do
    local tbl, entities = c.tbl, {}
    local byName = {}

    for zoneName, list in pairs(tbl.entities or {}) do
        -- LSB's keys: Beaucedine_Glacier_[S] is BEAUCEDINE_GLACIER_S, Promyvion-Dem is PROMYVION_DEM
        local zoneKey = string.upper(zoneName):gsub("%[S%]", "S"):gsub("[^%w]+", "_"):gsub("_+$", "")
        local zoneId  = xi and xi.zone and (xi.zone[string.upper(zoneName)] or xi.zone[zoneKey])

        for _, e in ipairs(list) do
            if type(e) == "table" and e.name then
                local rec = {
                    zone = zoneName, zoneId = zoneId, name = e.name, key = e.key, pos = e.pos,
                    type = e.type,
                    look = looks[e.look] or (type(e.look) == "number" and { modelId = e.look })
                        or (type(e.look) == "string" and { packed = e.look }) or nil, -- packed by a server's own helper
                    hidden = e.hidden,
                }
                table.insert(entities, rec)
                byName[e.name] = byName[e.name] or e
                if e.key then
                    byName[e.key] = byName[e.key] or e -- steps may name an entity by its key
                end
            end
        end
    end

    local steps = {}
    for i, step in ipairs(tbl.steps or {}) do
        if type(step) == "table" then
            steps[i] = handlers(step, function(name) return byName[name] end)
        end
    end

    table.insert(quests, { file = c.file, info = tbl.info, loaded = c.loaded, entities = entities, steps = steps })
end

io.write(encode({ quests = quests }), "\n")
