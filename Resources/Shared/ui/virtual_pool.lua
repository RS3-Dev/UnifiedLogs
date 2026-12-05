-- Shared viewport math and pooled row synchronization for virtualized lists.
local VirtualPool = {}

function VirtualPool.SetVisible(component, visible)
    if component ~= nil then component.hidden = not visible end
end

-- Binary-search variable-height rows intersecting [visibleTop, visibleBottom).
function VirtualPool.VisibleRows(rows, visibleTop, visibleBottom)
    local visible = {}
    local low, high = 1, #rows
    while low <= high do
        local middle = math.floor((low + high) / 2)
        local row = rows[middle]
        if row.y + row.height <= visibleTop then low = middle + 1 else high = middle - 1 end
    end
    for index = low, #rows do
        local row = rows[index]
        if row.y >= visibleBottom then break end
        if row.y + row.height > visibleTop then visible[#visible + 1] = row end
    end
    return visible
end

-- Grow a slot pool to at least `needed` entries.
function VirtualPool.Ensure(pool, needed, createSlot)
    while #pool < needed do
        local slot = createSlot()
        if slot ~= nil and pool[#pool] ~= slot then pool[#pool + 1] = slot end
    end
end

-- Synchronize a pool of variable-height rows with optional change-key skipping.
function VirtualPool.SyncRows(pool, visible, createSlot, renderSlot, hideSlot, stateKey)
    VirtualPool.Ensure(pool, #visible, createSlot)
    for index, slot in ipairs(pool) do
        local row = visible[index]
        if row ~= nil then
            if stateKey ~= nil then
                local key = stateKey(row)
                if slot.boundKey ~= key then
                    renderSlot(slot, row, index)
                    slot.boundKey = key
                end
            else
                renderSlot(slot, row, index)
            end
        else
            hideSlot(slot)
        end
    end
end

return VirtualPool
