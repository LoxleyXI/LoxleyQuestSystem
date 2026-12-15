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
-- function(player, npc, obj, event) and returns false (not shown), true (shown: the step follows on
-- the lines' own timing) or { done = function() -> bool, timeout = ms } (shown, and the step, reward,
-- message and any encounter wait until done() or the timeout: until the player's scene has ended).
-- obj.scene names the scene; the first presenter that shows it wins and the lines aren't printed for
-- that player. Checks, steps, rewards and messages go on exactly as always, so a player who skips or
-- drops loses nothing.
LQS.presenters = LQS.presenters or {}

P.present = function(player, npc, obj, event)
    for _, present in ipairs(LQS.presenters) do
        local ok, shown = pcall(present, player, npc, obj, event)

        if not ok then
            print(string.format("[LQS] presenter failed: %s", tostring(shown)))
        elseif shown then
            return shown
        end
    end

    return false
end

-- Runs fn after the event: on the lines' timing, or once a presenter's scene is done.
P.afterShown = function(player, shown, event, fn)
    if type(shown) == "table" and type(shown.done) == "function" then
        P.whenDone(player, shown.done, shown.timeout or 300000, fn)
    else
        player:timer(LQS.eventDelay(event), fn)
    end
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
            local shown = false

            -- No event (a dialog that only spawns): nothing to say. A scene stands in for lines only
            -- (LQS.event and eventDelay also take a function, which no presenter can show).
            if event == nil then
                event = {}
            elseif obj.scene ~= nil and type(event) == "table" then
                shown = P.present(player, npc, obj, event) -- shown another way (LQS.presenters)
            end

            if shown or (type(event) == "table" and #event == 0) then
                -- Nothing to print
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
                P.afterShown(player, shown, event, function()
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

            local afterEvent = function()
                if obj.reward ~= nil and not ctx:reward(obj.reward) then
                    return
                end

                ctx:advance()
                P.questMessage(player, obj, ctx.quest.info)

                if obj.after ~= nil then
                    obj.after(ctx)
                end
            end

            if type(shown) == "table" and type(shown.done) == "function" then
                ctx:lockedUntil(shown.done, shown.timeout or 300000, afterEvent)
            else
                ctx:lockedAfter(LQS.eventDelay(event), afterEvent)
            end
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
