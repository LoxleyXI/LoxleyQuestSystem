-----------------------------------
-- LQS: LQS.dialog
-----------------------------------
-- Part of the Loxley Quest System. LSB loads lib/LQS/ before lib/LQS.lua, and
-- the parts in name order, so nothing here may call another part while loading:
-- shared helpers live on LQS._ and are looked up when they run.
--
-- LQS.dialog({
--     event    = { ... },          -- what the NPC says and does
--     check    = { level = 30 },   -- else `fail`, or the entity's default
--     fail     = { ... },
--     reward   = spec,             -- given once the event finishes
--     step     = false,            -- a hint: doesn't advance or reward
--     accept   = "Quest Name",     -- or complete = / mission = : the message
--     music    = id,               -- with the message
--     as       = "Other NPC",      -- swap this NPC for another during the event
--     spawn    = { "Mob" },        -- start an encounter after the event (levelCap, partySize...)
--     object   = true,             -- no NPC name (signs, markers)
--     scene    = "name",           -- a presenter may show the event as this scene instead
--     after    = function(ctx) end,
-- })
-----------------------------------
LQS   = LQS or {}
LQS._ = LQS._ or {}

local P = LQS._

-- Presenters: other ways to show a dialog's event, such as a client that plays cutscenes. Each is
-- function(player, npc, obj, event) and returns true when it showed the event (obj.scene names the
-- scene); the first that does wins and the lines aren't printed for that player. Checks, steps,
-- rewards and messages go on exactly as always, so a player who skips or drops loses nothing.
LQS.presenters = LQS.presenters or {}

P.present = function(player, npc, obj, event)
    for _, present in ipairs(LQS.presenters) do
        local ok, shown = pcall(present, player, npc, obj, event)

        if not ok then
            print(string.format("[LQS] presenter failed: %s", tostring(shown)))
        elseif shown then
            return true
        end
    end

    return false
end

LQS.dialog = function(obj)
    local check = P.compileCheck(obj.check)

    return P.handler("dialog", { obj = obj,
        onTrigger = function(ctx)
            local player, npc = ctx.player, ctx.npc

            -- A reward from this quest is still on its way
            if ctx:isLocked() then
                return
            end

            if check ~= nil and not check(player) then
                if obj.fail ~= nil then
                    LQS.event(player, npc, P.eventOf(ctx, obj.fail), ctx)
                else
                    P.showDefault(ctx)
                end

                return
            end

            local event = P.eventOf(ctx, obj.event)

            -- No event (a dialog that only spawns): nothing to say
            if event == nil then
                event = {}
            elseif obj.scene ~= nil and P.present(player, npc, obj, event) then
                -- Shown another way (LQS.presenters)
            elseif not P.eventSpawn(obj, player, npc, event) then
                -- An object (sign, marker) speaks without a name
                local speaker = npc

                if obj.object then
                    speaker = nil
                end

                LQS.event(player, speaker, event, ctx)
            end

            -- spawn = { mobs }: an encounter once the event has played
            if type(obj.spawn) == "table" then
                player:timer(LQS.eventDelay(event), function()
                    P.delaySpawn(player, npc, 0, obj.spawn, ctx.entities, obj.hideSpawner ~= false, {
                        levelCap     = obj.levelCap,
                        raiseAllowed = obj.raiseAllowed,
                        partySize    = obj.partySize,
                        scaleVar     = obj.scaleVar,
                        nextPos      = obj.nextPos,
                        job          = obj.job,
                        subjob       = obj.subjob,
                    })
                end)
            end

            -- A hint or reminder: nothing more
            if obj.step == false then
                return
            end

            ctx:lockedAfter(LQS.eventDelay(event), function()
                if obj.reward ~= nil and not ctx:reward(obj.reward) then
                    return
                end

                ctx:advance()
                P.questMessage(player, obj, ctx.quest.info)

                if obj.after ~= nil then
                    obj.after(ctx)
                end
            end)
        end,
    })
end

-----------------------------------
-- Extra helpers
-----------------------------------
LQS.nothingElse = function()
    return LQS.dialog({
        step   = false,
        object = true,
        event  =
        {
            "There is nothing else to do here.",
        },
    })
end

return {}
