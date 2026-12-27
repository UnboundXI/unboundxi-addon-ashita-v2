local fromGame = require('unboundxi_packets').fromGame;
local reading = require('unboundxi_reading');
local raw = {};

local characterStats, characterSkills, moreCurrencies = 0x061, 0x062, 0x118;
local longestPacket = 512;
local largestTotal = 32768;
local largestDocument = 449000;

local function onlyOne() return 0; end

local function numberAt(offset, byteCount)
    return function(data) return reading.readUnsigned(data, offset, byteCount) or 0; end;
end

local partOf = {
    [fromGame.jobLevels] = onlyOne,
    [fromGame.jobExtras] = numberAt(0x04, 2),
    [fromGame.keyItems] = numberAt(0x84, 2),
    [fromGame.questAndMissionLog] = numberAt(0x24, 2),
    [fromGame.conquestStatus] = onlyOne,
    [characterStats] = onlyOne,
    [characterSkills] = onlyOne,
    [fromGame.unlockStatus] = numberAt(0x04, 2),
    [fromGame.merits] = numberAt(0x08, 2),
    [fromGame.spellList] = onlyOne,
    [fromGame.abilityList] = onlyOne,
    [fromGame.currencies] = onlyOne,
    [moreCurrencies] = onlyOne,
};

function raw.receivePacket(state, event, character)
    if state.character ~= character then state.character, state.latest, state.count = character, {}, 0; end
    local part, data = partOf[event.id], event.data;
    if character == nil or part == nil or type(data) ~= 'string' or #data > longestPacket then return; end
    state.count = state.count + 1;
    state.latest[('%03x:%x'):format(event.id, part(data))] = { id = event.id, order = state.count, data = data };
end

function raw.packets(state, character)
    if character == nil or state.character ~= character then return nil; end
    local newest = {};
    for _, packet in pairs(state.latest) do newest[#newest + 1] = packet; end
    table.sort(newest, function(left, right) return left.order > right.order; end);
    local result, total = {}, 0;
    for _, packet in ipairs(newest) do
        total = total + #packet.data;
        if total > largestTotal then break; end
        result[#result + 1] = { id = packet.id, order = packet.order, data = reading.toHex(packet.data) };
    end
    return #result > 0 and result or nil;
end

function raw.attach(document, state, character, encode)
    document.raw_packets = raw.packets(state, character);
    if document.raw_packets ~= nil and #encode(document) > largestDocument then document.raw_packets = nil; end
end

return raw;
