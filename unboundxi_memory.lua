local reading = require('unboundxi_reading');
local wholeNumberBetween, readUnsigned = reading.wholeNumberBetween, reading.readUnsigned;
local fromGame = require('unboundxi_packets').fromGame;
local adapter = {};

local lastContainer = 12;
local extraSize = 28;
local jobCount = 22;
local currentLevels = { offset = 0x48, size = 0x60, jobs = jobCount };
local olderLevels = { offset = 0x10, size = 0x20, jobs = 15 };
local pageHeaderOffset, imageSizeOffset = 0x3C, 0x50;

local function forward(target, overrides)
    if target == nil then return nil; end
    return setmetatable({}, {
        __index = function(_, name)
            local override = overrides[name];
            if override ~= nil then
                return function(_, ...) return override(target, ...); end;
            end
            return function(_, ...) return target[name](target, ...); end;
        end,
    });
end

local function renamed(target, names, overrides)
    local all = {};
    for wanted, actual in pairs(names) do
        all[wanted] = function(object, ...) return object[actual](object, ...); end;
    end
    for wanted, override in pairs(overrides or {}) do all[wanted] = override; end
    return forward(target, all);
end

local function field(value, name)
    local succeeded, result = pcall(function() return value[name]; end);
    if succeeded then return result; end
    return nil;
end

local function unsigned(value)
    if type(value) == 'number' and value < 0 and value >= -2147483648 then return value + 4294967296; end
    return value;
end

local function extraText(value)
    if type(value) == 'string' then return value; end
    if value == nil then return nil; end
    local characters = {};
    for index = 0, extraSize - 1 do
        local byte = field(value, index);
        if type(byte) == 'string' and #byte == 1 then byte = byte:byte(); end
        if wholeNumberBetween(byte, 0, 255) == nil then return nil; end
        characters[#characters + 1] = string.char(byte);
    end
    return table.concat(characters);
end

local function item(value)
    if value == nil then return nil; end
    return {
        Id = field(value, 'Id'), Index = field(value, 'Index'), Count = field(value, 'Count'),
        Flags = field(value, 'Flag'), Price = field(value, 'Price'), Extra = extraText(field(value, 'Extra')),
    };
end

local function present(party, state)
    if wholeNumberBetween(party:GetPartyMemberID(0), 1, 4294967295) == nil then return false; end
    local active = party:GetPartyMemberActive(0);
    return active == true or type(active) == 'number' and active > 0
        or state.zoning == false and party:GetPartyMemberID(0) == state.character;
end

local function homePoint(value)
    value = wholeNumberBetween(unsigned(value), 0, 4294967295);
    if value == nil or value < 65536 then return value; end
    return math.floor(value / 65536);
end

local function player(target, party, state)
    return forward(target, {
        GetLoginStatus = function() return present(party, state) and 2 or 0; end,
        GetIsZoning = function() return state.zoning == true and 1 or 0; end,
        GetJobLevel = function(self, id)
            if state.jobLevels ~= nil and state.jobLevels[id] ~= nil then return state.jobLevels[id]; end
            if id == self:GetMainJob() then return self:GetMainJobLevel(); end
            if id == self:GetSubJob() then return self:GetSubJobLevel(); end
            return nil;
        end,
        GetHomepoint = function(self) return homePoint(self:GetHomepoint()); end,
        HasSpellData = function() return state.spells == true; end,
        HasAbilityData = function() return state.abilities == true; end,
    });
end

local function inventory(target)
    return forward(target, {
        GetContainerCountMax = function(self, id)
            if id > lastContainer then return nil; end
            local size = wholeNumberBetween(self:GetInventoryMax(id), 1, 255);
            return size and size - 1;
        end,
        GetContainerItem = function(self, id, slot)
            if id > lastContainer then return nil; end
            return item(self:GetInventoryItem(id, slot));
        end,
        GetEquippedItem = function(self, slot)
            local gear = self:GetEquipmentItem(slot);
            return gear and { Index = field(gear, 'ItemIndex') };
        end,
    });
end

local partyNames = {
    GetMemberName = 'GetPartyMemberName', GetMemberServerId = 'GetPartyMemberID',
    GetMemberTargetIndex = 'GetPartyMemberTargetIndex', GetMemberZone = 'GetPartyMemberZone',
};
local entityNames = {
    GetServerId = 'GetServerID', GetPetTargetIndex = 'GetPetIndex',
    GetLocalPositionX = 'GetLocalX', GetLocalPositionZ = 'GetLocalY', GetLocalPositionY = 'GetLocalZ',
    GetLookHair = 'GetModelFace', GetLookHead = 'GetModelHead', GetLookBody = 'GetModelBody',
    GetLookHands = 'GetModelHands', GetLookLegs = 'GetModelLegs', GetLookFeet = 'GetModelFeet',
    GetLookMain = 'GetModelMain', GetLookSub = 'GetModelSub', GetLookRanged = 'GetModelRanged',
};

function adapter.memory(manager, state)
    return forward(manager, {
        GetPlayer = function(self) return player(self:GetPlayer(), self:GetParty(), state); end,
        GetParty = function(self)
            return renamed(self:GetParty(), partyNames, {
                GetMemberIsActive = function(party, index)
                    if index == 0 then return present(party, state) and 1 or 0; end
                    return party:GetPartyMemberActive(index);
                end,
            });
        end,
        GetInventory = function(self) return inventory(self:GetInventory()); end,
        GetEntity = function(self) return renamed(self:GetEntity(), entityNames); end,
    });
end

local function named(entry)
    if entry == nil then return nil; end
    local names = field(entry, 'Name');
    return { Name = { names ~= nil and field(names, 0) or nil } };
end

function adapter.resources(manager)
    return forward(manager, {
        GetItemById = function(self, id) return named(self:GetItemByID(id)); end,
        GetSpellById = function(self, id) return named(self:GetSpellByID(id)); end,
        GetString = function(self, name, id)
            return self:GetString(name == 'keyitems.names' and 'keyitems' or name, id);
        end,
    });
end

local function reset(state, character)
    state.character, state.jobLevels, state.spells, state.abilities = character, nil, nil, nil;
end

local function readJobLevels(data)
    local layout = #data >= currentLevels.size and currentLevels or #data >= olderLevels.size and olderLevels or nil;
    if layout == nil then return nil; end
    local levels = {};
    for job = 1, layout.jobs do levels[job] = data:byte(layout.offset + job + 1); end
    for job = layout.jobs + 1, jobCount do levels[job] = 0; end
    return levels;
end

function adapter.receivePacket(state, id, data)
    if type(data) ~= 'string' then return; end
    if id == fromGame.zoneEntered then
        local character = readUnsigned(data, 0x04, 4);
        if character ~= nil and character ~= 0 and state.character ~= character then reset(state, character); end
        state.zoning = false;
    elseif id == fromGame.zoneLeft then
        local reason = data:byte(5);
        if reason == 1 or reason ~= nil and reason >= 5 and reason <= 9 then reset(state, nil); end
        state.zoning = true;
    elseif id == fromGame.jobLevels then
        state.jobLevels = readJobLevels(data) or state.jobLevels;
    elseif id == fromGame.spellList then
        state.spells = true;
    elseif id == fromGame.abilityList then
        state.abilities = true;
    end
end

local function signature(pattern)
    local bytes, mask = {}, {};
    for pair in pattern:gmatch('..') do
        local isWildcard = pair == '??';
        bytes[#bytes + 1] = isWildcard and 0 or tonumber(pair, 16);
        mask[#mask + 1] = isWildcard and '?' or 'x';
    end
    return bytes, table.concat(mask);
end

function adapter.scanner(memory)
    local function readWord(address) return unsigned(memory:ReadULong(address)); end
    local function getBase(moduleName) return unsigned(memory:GetBaseAddress(moduleName)); end
    return {
        get_base = getBase,
        get_size = function(moduleName)
            local base = getBase(moduleName);
            return readWord(base + readWord(base + pageHeaderOffset) + imageSizeOffset);
        end,
        find = function(moduleName, _, pattern)
            local bytes, mask = signature(pattern);
            return unsigned(memory:FindPattern(moduleName, bytes, #bytes, mask));
        end,
    }, readWord;
end

return adapter;
