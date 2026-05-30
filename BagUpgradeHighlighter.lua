local ADDON_NAME = ...

local frame = CreateFrame("Frame")
local buttons = {}
local bagControls = {}
local containerUpdateHooks = {}
local bagOpenHooks = {}
local sortSession
local updateQueued = false

local BORDER_KEY = ADDON_NAME .. "_Border"
local TEXT_KEY = ADDON_NAME .. "_DeltaText"
local HOOK_KEY = ADDON_NAME .. "_Hooked"
local CONTROL_HOOK_KEY = ADDON_NAME .. "_ControlHooked"
local UPDATE_HOOK_KEY = ADDON_NAME .. "_UpdateHooked"

local HookBagControlPlacement
local QueueUpdate

local EQUIP_LOC_TO_SLOTS = {
    INVTYPE_HEAD = { "HeadSlot" },
    INVTYPE_NECK = { "NeckSlot" },
    INVTYPE_SHOULDER = { "ShoulderSlot" },
    INVTYPE_CHEST = { "ChestSlot" },
    INVTYPE_ROBE = { "ChestSlot" },
    INVTYPE_WAIST = { "WaistSlot" },
    INVTYPE_LEGS = { "LegsSlot" },
    INVTYPE_FEET = { "FeetSlot" },
    INVTYPE_WRIST = { "WristSlot" },
    INVTYPE_HAND = { "HandsSlot" },
    INVTYPE_CLOAK = { "BackSlot" },
    INVTYPE_FINGER = { "Finger0Slot", "Finger1Slot" },
    INVTYPE_TRINKET = { "Trinket0Slot", "Trinket1Slot" },
    INVTYPE_WEAPON = { "MainHandSlot", "SecondaryHandSlot" },
    INVTYPE_WEAPONMAINHAND = { "MainHandSlot" },
    INVTYPE_WEAPONOFFHAND = { "SecondaryHandSlot" },
    INVTYPE_SHIELD = { "SecondaryHandSlot" },
    INVTYPE_HOLDABLE = { "SecondaryHandSlot" },
    INVTYPE_2HWEAPON = { "MainHandSlot" },
    INVTYPE_RANGED = { "MainHandSlot" },
    INVTYPE_RANGEDRIGHT = { "MainHandSlot" },
    INVTYPE_THROWN = { "MainHandSlot" },
}

local function Print(message)
    DEFAULT_CHAT_FRAME:AddMessage("|cff33ff66BagUpgradeHighlighter|r " .. message)
end

local function EnsureDB()
    BagUpgradeHighlighterDB = BagUpgradeHighlighterDB or {}

    if BagUpgradeHighlighterDB.enabled == nil then
        BagUpgradeHighlighterDB.enabled = true
    end

    if BagUpgradeHighlighterDB.showDelta == nil then
        BagUpgradeHighlighterDB.showDelta = true
    end
end

local function GetItemInfoCompat(item)
    if C_Item and C_Item.GetItemInfo then
        return C_Item.GetItemInfo(item)
    end

    return GetItemInfo(item)
end

local function GetContainerItemLinkCompat(bag, slot)
    if C_Container and C_Container.GetContainerItemLink then
        return C_Container.GetContainerItemLink(bag, slot)
    end

    return GetContainerItemLink(bag, slot)
end

local function GetContainerNumSlotsCompat(bag)
    if C_Container and C_Container.GetContainerNumSlots then
        return C_Container.GetContainerNumSlots(bag)
    end

    return GetContainerNumSlots(bag)
end

local function GetContainerItemInfoCompat(bag, slot)
    if C_Container and C_Container.GetContainerItemInfo then
        return C_Container.GetContainerItemInfo(bag, slot)
    end

    local texture, stackCount, isLocked, quality, isReadable, hasLoot, hyperlink, isFiltered, hasNoValue, itemID = GetContainerItemInfo(bag, slot)

    if not texture and not hyperlink then
        return nil
    end

    return {
        iconFileID = texture,
        stackCount = stackCount,
        isLocked = isLocked,
        quality = quality,
        isReadable = isReadable,
        hasLoot = hasLoot,
        hyperlink = hyperlink,
        isFiltered = isFiltered,
        hasNoValue = hasNoValue,
        itemID = itemID,
    }
end

local function PickupContainerItemCompat(bag, slot)
    if C_Container and C_Container.PickupContainerItem then
        C_Container.PickupContainerItem(bag, slot)
        return
    end

    PickupContainerItem(bag, slot)
end

local function RequestItemData(itemLink)
    local itemID = itemLink and tonumber(itemLink:match("item:(%d+)"))

    if itemID and C_Item and C_Item.RequestLoadItemDataByID then
        C_Item.RequestLoadItemDataByID(itemID)
    end
end

local function IsEquippable(itemLink)
    if not itemLink then
        return false
    end

    if C_Item and C_Item.IsEquippableItem then
        local ok, result = pcall(C_Item.IsEquippableItem, itemLink)
        if ok then
            return result
        end
    end

    if IsEquippableItem then
        local ok, result = pcall(IsEquippableItem, itemLink)
        if ok then
            return result
        end
    end

    return false
end

local function GetItemLevel(itemLink)
    if not itemLink then
        return nil
    end

    if C_Item and C_Item.GetDetailedItemLevelInfo then
        local ok, itemLevel = pcall(C_Item.GetDetailedItemLevelInfo, itemLink)
        if ok and type(itemLevel) == "number" then
            return itemLevel
        end
    end

    if GetDetailedItemLevelInfo then
        local ok, itemLevel = pcall(GetDetailedItemLevelInfo, itemLink)
        if ok and type(itemLevel) == "number" then
            return itemLevel
        end
    end

    local _, _, _, itemLevel = GetItemInfoCompat(itemLink)
    return itemLevel
end

local function GetEquipLocation(itemLink)
    local itemName, _, _, _, _, _, _, _, equipLoc = GetItemInfoCompat(itemLink)

    if not itemName then
        RequestItemData(itemLink)
        return nil
    end

    return equipLoc
end

local function IsMainHandTwoHanded()
    local slotID = GetInventorySlotInfo("MainHandSlot")
    local itemLink = slotID and GetInventoryItemLink("player", slotID)

    if not itemLink then
        return false
    end

    return GetEquipLocation(itemLink) == "INVTYPE_2HWEAPON"
end

local function GetLowestComparableEquippedLevel(itemLink)
    if not IsEquippable(itemLink) then
        return nil
    end

    local equipLoc = GetEquipLocation(itemLink)
    local slots = equipLoc and EQUIP_LOC_TO_SLOTS[equipLoc]

    if not slots then
        return nil
    end

    local lowestLevel
    local hasComparableSlot = false
    local mainHandTwoHanded = IsMainHandTwoHanded()

    for _, slotName in ipairs(slots) do
        if equipLoc == "INVTYPE_WEAPON" and slotName == "SecondaryHandSlot" and mainHandTwoHanded then
            -- A one-hand weapon should not glow only because the offhand slot is hidden by a two-hander.
        else
            local slotID = GetInventorySlotInfo(slotName)
            local equippedLink = slotID and GetInventoryItemLink("player", slotID)
            local equippedLevel = equippedLink and GetItemLevel(equippedLink) or 0

            if equippedLevel then
                hasComparableSlot = true

                if not lowestLevel or equippedLevel < lowestLevel then
                    lowestLevel = equippedLevel
                end
            end
        end
    end

    if not hasComparableSlot then
        return nil
    end

    return lowestLevel or 0
end

local function GetUpgradeDelta(itemLink)
    local itemLevel = GetItemLevel(itemLink)
    local equippedLevel = GetLowestComparableEquippedLevel(itemLink)

    if not itemLevel or not equippedLevel then
        return nil
    end

    local delta = itemLevel - equippedLevel

    if delta > 0 then
        return delta
    end

    return nil
end

local function EnsureOverlay(button)
    if not button[BORDER_KEY] then
        local border = button:CreateTexture(nil, "OVERLAY", nil, 7)
        border:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
        border:SetBlendMode("ADD")
        border:SetVertexColor(0.0, 1.0, 0.25, 0.95)
        border:Hide()
        button[BORDER_KEY] = border
    end

    if not button[TEXT_KEY] then
        local text = button:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
        text:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", 1, 0)
        text:SetTextColor(0.35, 1.0, 0.35)
        text:SetShadowColor(0, 0, 0, 1)
        text:SetShadowOffset(1, -1)
        text:Hide()
        button[TEXT_KEY] = text
    end
end

local function HideOverlay(button)
    if button[BORDER_KEY] then
        button[BORDER_KEY]:Hide()
    end

    if button[TEXT_KEY] then
        button[TEXT_KEY]:Hide()
    end
end

local function GetButtonBagAndSlot(button)
    if not button or (button.IsForbidden and button:IsForbidden()) then
        return nil, nil
    end

    if button.GetItemLocation then
        local itemLocation = button:GetItemLocation()

        if itemLocation and itemLocation.IsBagAndSlot and itemLocation:IsBagAndSlot() then
            return itemLocation:GetBagAndSlot()
        end
    end

    local bagID
    local slotID

    if button.GetBagID then
        bagID = button:GetBagID()
    end

    if button.GetID then
        slotID = button:GetID()
    end

    if bagID == nil and button:GetParent() and button:GetParent().GetID then
        bagID = button:GetParent():GetID()
    end

    return bagID, slotID
end

local function IsPlayerBag(bagID)
    if type(bagID) ~= "number" then
        return false
    end

    if bagID == BACKPACK_CONTAINER then
        return true
    end

    if NUM_BAG_SLOTS and bagID >= 1 and bagID <= NUM_BAG_SLOTS then
        return true
    end

    if Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag and bagID == Enum.BagIndex.ReagentBag then
        return true
    end

    return false
end

local function UpdateButton(button)
    if not button or not button:IsShown() then
        HideOverlay(button)
        return
    end

    local bagID, slotID = GetButtonBagAndSlot(button)

    if not IsPlayerBag(bagID) or not slotID then
        HideOverlay(button)
        return
    end

    local itemLink = GetContainerItemLinkCompat(bagID, slotID)
    local delta = itemLink and GetUpgradeDelta(itemLink)

    EnsureOverlay(button)

    if delta then
        local width = button:GetWidth()
        local height = button:GetHeight()

        if not width or width < 1 then
            width = 36
        end

        if not height or height < 1 then
            height = 36
        end

        local size = math.max(width, height)
        button[BORDER_KEY]:ClearAllPoints()
        button[BORDER_KEY]:SetSize(size * 1.85, size * 1.85)
        button[BORDER_KEY]:SetPoint("CENTER", button, "CENTER", 0, 0)
        button[BORDER_KEY]:Show()

        if BagUpgradeHighlighterDB.showDelta then
            button[TEXT_KEY]:SetText("+" .. delta)
            button[TEXT_KEY]:Show()
        else
            button[TEXT_KEY]:Hide()
        end
    else
        HideOverlay(button)
    end
end

local function TrackAndUpdateButton(button)
    if not button or (button.IsForbidden and button:IsForbidden()) then
        return
    end

    local bagID, slotID = GetButtonBagAndSlot(button)

    if not IsPlayerBag(bagID) or not slotID then
        return
    end

    buttons[button] = true

    if not button[HOOK_KEY] then
        button:HookScript("OnShow", function()
            QueueUpdate(0.05)
        end)
        button:HookScript("OnHide", function(hiddenButton)
            HideOverlay(hiddenButton)
        end)
        button[HOOK_KEY] = true
    end

    UpdateButton(button)
end

local function UpdateContainerFrameButtons(containerFrame)
    if not containerFrame or not containerFrame:IsShown() then
        return
    end

    if containerFrame.EnumerateValidItems then
        for _, itemButton in containerFrame:EnumerateValidItems() do
            TrackAndUpdateButton(itemButton)
        end
    end

    if containerFrame.Items then
        for _, itemButton in pairs(containerFrame.Items) do
            TrackAndUpdateButton(itemButton)
        end
    end

    if containerFrame.GetName then
        local name = containerFrame:GetName()
        local size = containerFrame.size or 0

        if name and size > 0 then
            for slotIndex = 1, size do
                TrackAndUpdateButton(_G[name .. "Item" .. slotIndex])
            end
        end
    end
end

local function UpdateVisibleContainerButtons()
    if _G.ContainerFrameCombinedBags then
        UpdateContainerFrameButtons(_G.ContainerFrameCombinedBags)
    end

    for index = 1, (NUM_TOTAL_BAG_FRAMES or NUM_CONTAINER_FRAMES or 13) do
        UpdateContainerFrameButtons(_G["ContainerFrame" .. index])
    end
end

function QueueUpdate(delay)
    if updateQueued then
        return
    end

    updateQueued = true

    C_Timer.After(delay or 0.05, function()
        updateQueued = false
        EnsureDB()

        if not BagUpgradeHighlighterDB.enabled then
            for button in pairs(buttons) do
                HideOverlay(button)
            end

            return
        end

        UpdateVisibleContainerButtons()

        local candidate = EnumerateFrames()
        while candidate do
            if not (candidate.IsForbidden and candidate:IsForbidden()) and candidate:IsObjectType("Button") then
                TrackAndUpdateButton(candidate)
            end

            candidate = EnumerateFrames(candidate)
        end

        for button in pairs(buttons) do
            UpdateButton(button)
        end
    end)
end

local function UpdateToggleControl()
    if not bagControls.toggleButton then
        return
    end

    EnsureDB()

    local enabled = BagUpgradeHighlighterDB.enabled
    bagControls.toggleButton:SetText(enabled and "ON" or "OFF")

    local fontString = bagControls.toggleButton:GetFontString()
    if fontString then
        if enabled then
            fontString:SetTextColor(0.3, 1.0, 0.3)
        else
            fontString:SetTextColor(1.0, 0.35, 0.35)
        end
    end
end

local function ToggleHighlighter()
    EnsureDB()
    BagUpgradeHighlighterDB.enabled = not BagUpgradeHighlighterDB.enabled
    UpdateToggleControl()
    QueueUpdate(0)
    Print(BagUpgradeHighlighterDB.enabled and "activado." or "desactivado.")
end

local function GetPlayerBagIDs()
    local bagIDs = { BACKPACK_CONTAINER }

    for bagID = 1, NUM_BAG_SLOTS do
        table.insert(bagIDs, bagID)
    end

    if Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag then
        table.insert(bagIDs, Enum.BagIndex.ReagentBag)
    end

    return bagIDs
end

local function GetSortableBagIDs()
    local bagIDs = { BACKPACK_CONTAINER }

    for bagID = 1, NUM_BAG_SLOTS do
        table.insert(bagIDs, bagID)
    end

    return bagIDs
end

local function GetSlotKey(bagID, slotID)
    return bagID .. ":" .. slotID
end

local function IsContainerSlotLocked(bagID, slotID)
    local info = GetContainerItemInfoCompat(bagID, slotID)
    return info and info.isLocked
end

local function CollectSortableItems()
    local slots = {}
    local occupantsBySlot = {}
    local entries = {}
    local lockedCount = 0
    local missingDataCount = 0
    local slotIndex = 0

    for _, bagID in ipairs(GetSortableBagIDs()) do
        local numSlots = GetContainerNumSlotsCompat(bagID) or 0

        for slotID = 1, numSlots do
            slotIndex = slotIndex + 1
            local slotKey = GetSlotKey(bagID, slotID)

            table.insert(slots, {
                bagID = bagID,
                slotID = slotID,
                key = slotKey,
            })

            local info = GetContainerItemInfoCompat(bagID, slotID)

            if info and info.isLocked then
                lockedCount = lockedCount + 1
            end

            local itemLink = info and info.hyperlink

            if itemLink then
                local occupant = {
                    bagID = bagID,
                    slotID = slotID,
                    key = slotKey,
                    itemLink = itemLink,
                    originalIndex = slotIndex,
                    isEquipment = false,
                }

                occupantsBySlot[slotKey] = occupant

                if IsEquippable(itemLink) then
                    occupant.isEquipment = true

                    local itemLevel = GetItemLevel(itemLink)
                    local itemName = GetItemInfoCompat(itemLink)

                    if not itemLevel or not itemName then
                        RequestItemData(itemLink)
                        missingDataCount = missingDataCount + 1
                    else
                        occupant.itemLevel = itemLevel
                        occupant.itemName = itemName
                        table.insert(entries, occupant)
                    end
                end
            end
        end
    end

    return entries, slots, occupantsBySlot, lockedCount, missingDataCount
end

local function BuildSortMoves(entries, slots, occupantsBySlot)
    local targetSlots = {}
    local sortedEntries = {}
    local occupantBySlot = {}
    local slotByEntry = {}
    local moves = {}

    for index, entry in ipairs(entries) do
        sortedEntries[index] = entry
    end

    for index = 1, #entries do
        targetSlots[index] = slots[index]
    end

    for _, slot in ipairs(slots) do
        local occupant = occupantsBySlot[slot.key]

        occupantBySlot[slot.key] = occupant

        if occupant then
            slotByEntry[occupant] = slot
        end
    end

    table.sort(sortedEntries, function(left, right)
        if left.itemLevel ~= right.itemLevel then
            return left.itemLevel > right.itemLevel
        end

        local leftName = left.itemName:lower()
        local rightName = right.itemName:lower()

        if leftName ~= rightName then
            return leftName < rightName
        end

        return left.originalIndex < right.originalIndex
    end)

    for index, targetSlot in ipairs(targetSlots) do
        local desiredEntry = sortedEntries[index]
        local currentEntry = occupantBySlot[targetSlot.key]

        if currentEntry ~= desiredEntry then
            local sourceSlot = slotByEntry[desiredEntry]

            table.insert(moves, {
                sourceBagID = sourceSlot.bagID,
                sourceSlotID = sourceSlot.slotID,
                targetBagID = targetSlot.bagID,
                targetSlotID = targetSlot.slotID,
            })

            occupantBySlot[targetSlot.key] = desiredEntry
            slotByEntry[desiredEntry] = targetSlot

            occupantBySlot[sourceSlot.key] = currentEntry

            if currentEntry then
                slotByEntry[currentEntry] = sourceSlot
            end
        end
    end

    return moves
end

local function StopSortSession(message)
    sortSession = nil

    if message then
        Print(message)
    end

    QueueUpdate(0.15)
end

local function PerformSwapMove(move)
    PickupContainerItemCompat(move.sourceBagID, move.sourceSlotID)

    if not CursorHasItem() then
        return false
    end

    PickupContainerItemCompat(move.targetBagID, move.targetSlotID)

    if CursorHasItem() then
        PickupContainerItemCompat(move.sourceBagID, move.sourceSlotID)
    end

    return not CursorHasItem()
end

local function RunNextSortMove()
    if not sortSession then
        return
    end

    if InCombatLockdown and InCombatLockdown() then
        StopSortSession("ordenacion cancelada: no se puede ordenar en combate.")
        return
    end

    local move = sortSession.moves[sortSession.index]

    if not move then
        StopSortSession("equipo ordenado de mayor a menor nivel.")
        return
    end

    if CursorHasItem() then
        StopSortSession("ordenacion cancelada: el cursor tiene un objeto.")
        return
    end

    if IsContainerSlotLocked(move.sourceBagID, move.sourceSlotID) or IsContainerSlotLocked(move.targetBagID, move.targetSlotID) then
        C_Timer.After(0.1, RunNextSortMove)
        return
    end

    if not PerformSwapMove(move) then
        StopSortSession("ordenacion cancelada: no se pudo mover un objeto.")
        return
    end

    sortSession.index = sortSession.index + 1
    C_Timer.After(0.08, RunNextSortMove)
end

local function SortBagsByItemLevel()
    if InCombatLockdown and InCombatLockdown() then
        Print("no se puede ordenar en combate.")
        return
    end

    if CursorHasItem() then
        Print("suelta el objeto del cursor antes de ordenar.")
        return
    end

    local entries, slots, occupantsBySlot, lockedCount, missingDataCount = CollectSortableItems()

    if lockedCount > 0 then
        Print("hay objetos bloqueados; espera un momento y vuelve a intentarlo.")
        return
    end

    if missingDataCount > 0 then
        Print("cargando datos de objetos; pulsa ordenar otra vez en un momento.")
        return
    end

    if #entries < 2 then
        Print("no hay suficiente equipo en las bolsas para ordenar.")
        return
    end

    local moves = BuildSortMoves(entries, slots, occupantsBySlot)

    if #moves == 0 then
        Print("el equipo ya esta ordenado de mayor a menor nivel.")
        return
    end

    sortSession = {
        moves = moves,
        index = 1,
    }

    Print("ordenando equipo por nivel de objeto...")
    RunNextSortMove()
end

local function SetControlTooltip(button, title, text)
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(title)
        GameTooltip:AddLine(text, 1, 1, 1, true)
        GameTooltip:Show()
    end)

    button:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
end

local function CreateBagControlButton(name, text, tooltipTitle, tooltipText, onClick)
    local button = CreateFrame("Button", name, bagControls.container, "UIPanelButtonTemplate")
    button:SetSize(34, 22)
    button:SetText(text)
    button:SetScript("OnClick", onClick)
    SetControlTooltip(button, tooltipTitle, tooltipText)

    return button
end

local function GetVisibleBagParent()
    if _G.ContainerFrameCombinedBags and _G.ContainerFrameCombinedBags:IsShown() then
        return _G.ContainerFrameCombinedBags
    end

    for index = 1, (NUM_TOTAL_BAG_FRAMES or NUM_CONTAINER_FRAMES or 13) do
        local bagFrame = _G["ContainerFrame" .. index]

        if bagFrame and bagFrame:IsShown() and bagFrame.GetID then
            local bagID = bagFrame:GetID()

            if bagID == BACKPACK_CONTAINER then
                return bagFrame
            end
        end
    end

    local frameCandidate = EnumerateFrames()

    while frameCandidate do
        if not (frameCandidate.IsForbidden and frameCandidate:IsForbidden()) and frameCandidate:IsShown() and frameCandidate.GetName and frameCandidate.GetID then
            local name = frameCandidate:GetName()
            local bagID = frameCandidate:GetID()

            if name and name:match("^ContainerFrame%d+$") and bagID == BACKPACK_CONTAINER then
                return frameCandidate
            end
        end

        frameCandidate = EnumerateFrames(frameCandidate)
    end

    return nil
end

local function EnsureBagControls()
    if bagControls.container then
        return true
    end

    bagControls.container = CreateFrame("Frame", ADDON_NAME .. "BagControls", UIParent)
    bagControls.container:SetSize(72, 22)

    bagControls.sortButton = CreateBagControlButton(
        ADDON_NAME .. "SortButton",
        "ILv",
        "Ordenar equipo",
        "Ordena los objetos equipables de mayor a menor nivel de objeto.",
        SortBagsByItemLevel
    )
    bagControls.sortButton:SetPoint("LEFT", bagControls.container, "LEFT", 0, 0)

    bagControls.toggleButton = CreateBagControlButton(
        ADDON_NAME .. "ToggleButton",
        "ON",
        "Resaltado de mejoras",
        "Activa o desactiva el resaltado de mejoras en la mochila.",
        ToggleHighlighter
    )
    bagControls.toggleButton:SetPoint("LEFT", bagControls.sortButton, "RIGHT", 4, 0)

    UpdateToggleControl()
    return true
end

local function PlaceBagControls()
    if not EnsureBagControls() then
        return
    end

    local parent = GetVisibleBagParent()

    if not parent or not parent:IsShown() then
        bagControls.container:Hide()
        return
    end

    bagControls.container:SetParent(UIParent)
    bagControls.container:SetFrameStrata("DIALOG")
    bagControls.container:SetFrameLevel(9000)
    bagControls.container:ClearAllPoints()
    bagControls.container:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -34, -2)

    UpdateToggleControl()
    bagControls.container:Show()
end

local function ScheduleBagControls(delay)
    C_Timer.After(delay or 0, function()
        HookBagControlPlacement()
        PlaceBagControls()
    end)
end

function HookBagControlPlacement()
    local frameNames = { "ContainerFrameCombinedBags" }

    for index = 1, (NUM_TOTAL_BAG_FRAMES or NUM_CONTAINER_FRAMES or 13) do
        table.insert(frameNames, "ContainerFrame" .. index)
    end

    for _, frameName in ipairs(frameNames) do
        local bagFrame = _G[frameName]

        if bagFrame and not bagFrame[CONTROL_HOOK_KEY] then
            bagFrame:HookScript("OnShow", function()
                C_Timer.After(0, PlaceBagControls)
            end)
            bagFrame:HookScript("OnHide", function()
                C_Timer.After(0, PlaceBagControls)
            end)
            bagFrame[CONTROL_HOOK_KEY] = true
        end
    end
end

local function HookBagOpenFunctions()
    local names = {
        "ToggleAllBags",
        "OpenAllBags",
        "ToggleBackpack",
        "OpenBackpack",
        "ToggleBag",
        "OpenBag",
        "CloseAllBags",
        "CloseBackpack",
        "CloseBag",
    }

    for _, name in ipairs(names) do
        if _G[name] and not bagOpenHooks[name] then
            hooksecurefunc(name, function()
                ScheduleBagControls(0)
                ScheduleBagControls(0.15)
                ScheduleBagControls(0.5)
            end)
            bagOpenHooks[name] = true
        end
    end
end

local function HookContainerFrameMethod(containerFrame, methodName)
    if not containerFrame or not containerFrame[methodName] then
        return
    end

    local key = UPDATE_HOOK_KEY .. methodName

    if containerFrame[key] then
        return
    end

    hooksecurefunc(containerFrame, methodName, function(updatedFrame)
        UpdateContainerFrameButtons(updatedFrame or containerFrame)
        ScheduleBagControls(0)
        QueueUpdate(0.05)
    end)
    containerFrame[key] = true
end

local function HookContainerUpdates()
    local names = {
        "ContainerFrame_Update",
        "ContainerFrame_UpdateAll",
        "ContainerFrame_UpdateItems",
        "ContainerFrame_GenerateFrame",
    }

    for _, name in ipairs(names) do
        if _G[name] and not containerUpdateHooks[name] then
            hooksecurefunc(name, function()
                HookBagControlPlacement()
                ScheduleBagControls(0)
                QueueUpdate(0.05)
            end)
            containerUpdateHooks[name] = true
        end
    end

    if _G.ContainerFrameMixin and _G.ContainerFrameMixin.UpdateItems and not containerUpdateHooks.ContainerFrameMixinUpdateItems then
        hooksecurefunc(_G.ContainerFrameMixin, "UpdateItems", function(updatedFrame)
            UpdateContainerFrameButtons(updatedFrame)
            ScheduleBagControls(0)
            QueueUpdate(0.05)
        end)
        containerUpdateHooks.ContainerFrameMixinUpdateItems = true
    end

    HookContainerFrameMethod(_G.ContainerFrameCombinedBags, "UpdateItems")
    HookContainerFrameMethod(_G.ContainerFrameCombinedBags, "Update")

    for index = 1, (NUM_TOTAL_BAG_FRAMES or NUM_CONTAINER_FRAMES or 13) do
        local bagFrame = _G["ContainerFrame" .. index]
        HookContainerFrameMethod(bagFrame, "UpdateItems")
        HookContainerFrameMethod(bagFrame, "Update")
    end
end

local function NormalizeCommand(message)
    return (message or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
end

local function RegisterSlashCommands()
    SLASH_BAGUPGRADEHIGHLIGHTER1 = "/buh"
    SLASH_BAGUPGRADEHIGHLIGHTER2 = "/bagup"
    SLASH_BAGUPGRADEHIGHLIGHTER3 = "/bolsamejora"

    SlashCmdList.BAGUPGRADEHIGHLIGHTER = function(message)
        local command = NormalizeCommand(message)

        if command == "on" then
            BagUpgradeHighlighterDB.enabled = true
            UpdateToggleControl()
            QueueUpdate(0)
            Print("activado.")
        elseif command == "off" then
            BagUpgradeHighlighterDB.enabled = false
            UpdateToggleControl()
            QueueUpdate(0)
            Print("desactivado.")
        elseif command == "ordenar" or command == "sort" or command == "ilvl" then
            SortBagsByItemLevel()
        elseif command == "botones" or command == "buttons" then
            PlaceBagControls()

            if bagControls.container and bagControls.container:IsShown() then
                Print("botones colocados en la mochila abierta.")
            else
                Print("no encontre una mochila abierta para colocar los botones.")
            end
        elseif command == "texto" or command == "delta" then
            BagUpgradeHighlighterDB.showDelta = not BagUpgradeHighlighterDB.showDelta
            QueueUpdate(0)
            Print("texto de mejora: " .. (BagUpgradeHighlighterDB.showDelta and "on" or "off") .. ".")
        else
            Print("comandos: /buh on, /buh off, /buh texto, /buh ordenar, /buh botones")
        end
    end
end

frame:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" and (arg1 == "Blizzard_ContainerUI" or arg1 == ADDON_NAME) then
        HookContainerUpdates()
        HookBagOpenFunctions()
        HookBagControlPlacement()
        ScheduleBagControls(0)
        return
    end

    if event == "PLAYER_LOGIN" then
        EnsureDB()
        HookContainerUpdates()
        HookBagOpenFunctions()
        HookBagControlPlacement()
        ScheduleBagControls(0)
        RegisterSlashCommands()
        QueueUpdate(0.5)
        Print("cargado. Abre la mochila para usar los botones.")
        return
    end

    if event == "PLAYER_REGEN_ENABLED" and sortSession then
        RunNextSortMove()
    end

    HookBagControlPlacement()
    HookBagOpenFunctions()
    ScheduleBagControls(0)
    QueueUpdate(0.05)
end)

frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("BAG_UPDATE")
frame:RegisterEvent("BAG_UPDATE_DELAYED")
frame:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
frame:RegisterEvent("EQUIPMENT_SWAP_FINISHED")
frame:RegisterEvent("ITEM_DATA_LOAD_RESULT")
frame:RegisterEvent("PLAYER_REGEN_ENABLED")
