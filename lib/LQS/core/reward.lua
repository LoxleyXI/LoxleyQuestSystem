-----------------------------------
-- LQS: Rewards: items, gil, key items, container slots
-----------------------------------
-- Part of the Loxley Quest System. LSB loads lib/LQS/ before lib/LQS.lua, and
-- the parts in name order, so nothing here may call another part while loading:
-- shared helpers live on LQS._ and are looked up when they run.
-----------------------------------
LQS   = LQS or {}
LQS._ = LQS._ or {}

local P = LQS._

-----------------------------------
-- Container / slot names
-----------------------------------
-- By container number (the client's, the same in every LSB; newer LSB renamed the xi.inv keys)
P.bagNames =
{
    [0]  = "Inventory",
    [1]  = "Mog Safe",
    [2]  = "Storage",
    [3]  = "Temp. Items",
    [4]  = "Mog Locker",
    [5]  = "Mog Satchel",
    [6]  = "Mog Sack",
    [7]  = "Mog Case",
    [8]  = "Mog Wardrobe 1",
    [9]  = "Mog Safe 2",
    [10] = "Mog Wardrobe 2",
    [11] = "Mog Wardrobe 3",
    [12] = "Mog Wardrobe 4",
    [13] = "Mog Wardrobe 5",
    [14] = "Mog Wardrobe 6",
    [15] = "Mog Wardrobe 7",
    [16] = "Mog Wardrobe 8",
    [17] = "Recycle Bin",
}

-----------------------------------
-- Increase a player's container size
-- Usage: LQS.rewardSlots(player, { xi.inv.WARDROBE4, 2 })
--   or in a reward table: slots = { xi.inv.WARDROBE4, 2 }
-----------------------------------
LQS.rewardSlots = function(player, unlock)
    local bag         = unlock[1]
    local bagIncrease = unlock[2]
    local bagName     = P.bagNames[bag] or "Unknown"

    local oldSize = player:getContainerSize(bag)
    player:changeContainerSize(bag, bagIncrease)
    local newSize = player:getContainerSize(bag)

    player:sys(
        "\129\154 Your {} capacity has been increased by {} from {} to {}! \129\154",
        bagName, bagIncrease, oldSize, newSize
    )
end

-----------------------------------
-- Reward utils
-----------------------------------
-- Give a reward spec, all or nothing. A spec is:
--   a number (one item), a list (npcUtil items: { { id, qty }, id, ... }),
--   or a table: item, qty, augment, gil, exp, keyitem (one or a list),
--   currency = { name, amount }, points = { var, amount, message },
--   slots = { bag, n }, title, byJob = { [xi.job.X] = spec, default = spec }
-- Returns true only if everything was given.
function P.giveReward(player, reward, questName, ctx)
    if reward == nil then
        return true
    end

    -- Items only
    if type(reward) == "number" or (type(reward) == "table" and reward[1] ~= nil) then
        return npcUtil.giveItem(player, reward)
    end

    if type(reward) ~= "table" then
        print(fmt("[LQS] Reward must be a number or a table, got {}", type(reward)))
        return false
    end

    -- A reward per job: the whole spec is chosen by the player's main job
    if reward.byJob ~= nil then
        local chosen = reward.byJob[player:getMainJob()] or reward.byJob.default

        if chosen == nil then
            return false
        end

        return P.giveReward(player, chosen, questName, ctx)
    end

    -- item may be a whole npcUtil list ({ { id, qty } }); npcUtil checks space for it
    if type(reward.item) == "table" then
        if not npcUtil.giveItem(player, reward.item) then
            return false
        end

    -- One item: check it can be given before handing over anything else
    elseif reward.item ~= nil then
        local ID = zones[player:getZoneID()]

        if
            player:getFreeSlotsCount() < 1 or
            not player:canObtainItem(reward.item)
        then
            player:messageSpecial(ID.text.ITEM_CANNOT_BE_OBTAINED, reward.item)
            return false
        end

        if reward.augment ~= nil then
            if not player:addItem(reward.item, reward.qty or 1, unpack(reward.augment)) then
                player:messageSpecial(ID.text.ITEM_CANNOT_BE_OBTAINED, reward.item)
                return false
            end

            player:messageSpecial(ID.text.ITEM_OBTAINED, reward.item)
        elseif not npcUtil.giveItem(player, { { reward.item, reward.qty or 1 } }) then
            return false
        end
    end

    if reward.exp ~= nil then
        player:addExp(reward.exp)
    end

    if reward.currency ~= nil then
        LQS.hooks.giveCurrency(player, reward.currency[1], reward.currency[2])
    end

    if reward.gil ~= nil then
        LQS.hooks.giveCurrency(player, "gil", reward.gil)
    end

    if reward.keyitem ~= nil then
        npcUtil.giveKeyItem(player, reward.keyitem)
    end

    if reward.slots ~= nil then
        LQS.rewardSlots(player, reward.slots)
    end

    if reward.title ~= nil then
        player:addTitle(reward.title)
    end

    if reward.points ~= nil then
        local points = reward.points
        local amount = type(points.amount) == "table" and math.random(points.amount[1], points.amount[2]) or points.amount

        player:incrementCharVar(points.var, amount)

        if points.message ~= nil then
            player:sys(points.message, player:getName(), amount)
        end
    end

    -- after = function(ctx): once everything is given (like a builder's after)
    if reward.after ~= nil then
        reward.after(ctx or P.newCtx({ player = player }))
    end

    -- Optional quest registry override
    if
        questName ~= nil and
        LQS.registry[questName] ~= nil and
        LQS.registry[questName].after ~= nil
    then
        LQS.registry[questName].after(player)
    end

    return true
end

return {}
