_addon.author = 'UnboundXI';
_addon.name = 'unboundxi';
_addon.version = '0.2.24';

require('common');

local jsonLibrary = require('json.json');
local adapter = require('unboundxi_memory');
local backup = require('unboundxi_backup');
local capture = require('unboundxi_capture');
local checklist = require('unboundxi_checklist');
local endpoint = require('unboundxi_endpoint');
local flow = require('unboundxi_flow');
local packets = require('unboundxi_packets');
local panel = require('unboundxi_panel');
local raw = require('unboundxi_raw');
local slipCatalog = require('unboundxi_slips');
local transports = require('unboundxi_transport');
local configured, settings = pcall(require, 'unboundxi_settings');
if not configured or type(settings) ~= 'table' then settings = {}; end

local json = {
    encode = function(value) return jsonLibrary:encode(value); end,
    decode = function(text) return jsonLibrary:decode(text); end,
};
local clientState = {};

local function getMemory() return adapter.memory(AshitaCore:GetDataManager(), clientState); end
local function getResources() return adapter.resources(AshitaCore:GetResourceManager()); end

local windows = os.getenv('SystemRoot') or 'C:\\Windows';
local transport = transports.new({
    shell = windows .. '\\System32\\cmd.exe',
    curl = windows .. '\\System32\\curl.exe',
    directory = (os.getenv('TEMP') or os.getenv('TMP') or windows .. '\\Temp') .. '\\unboundxi-ashita-2',
    script = function() return (_addon.path:gsub('[\\/]+$', '')) .. '\\unboundxi_upload.cmd'; end,
    createDirectory = function(path) return file:create_dir(path); end,
    execute = os.execute,
    openUrl = function(url) misc:open_url(url); end,
    now = os.time,
});

local requireVerifiedSource = settings.requireVerifiedSource ~= false;
local source;
local readZoneAddress;
if requireVerifiedSource then
    readZoneAddress = endpoint.current(adapter.scanner(mem));
else
    source = settings.source or 'unboundxi-test';
end
local confirmed;
local checklistShown = settings.allowCapture == true;
local checklistTime;
local observed = {};
local backupState = {};
local rawState = {};

local function message(text)
    if text ~= nil then print('[UnboundXI] ' .. text); end
end

local transfer = flow.new({
    transport = transport,
    json = json,
    notify = message,
    complete = function() checklistShown = false; end,
    origin = settings.origin or 'https://www.unboundxi.net',
    requireVerifiedSource = requireVerifiedSource,
});

local function requestInProgress()
    return transfer:isActive();
end

local function help()
    if settings.allowCapture then
        message('/unbound export | Bring your character to UnboundXI.');
        message('/unbound backup | Save a copy of your character on this PC. Nothing is uploaded.');
        message('/unbound checklist | Show or hide the checklist.');
    end
    message('/unbound cancel | Stop an upload.');
end

local function currentItems()
    local memory, now = getMemory(), os.time();
    if capture.isZoning(memory, observed, now) then return nil; end
    local succeeded, items = pcall(checklist.items, memory, observed, now);
    return succeeded and items or nil;
end

local steadyItems;

local function refreshChecklist()
    local time = os.time();
    if time == checklistTime then return; end
    checklistTime = time;
    local memory = getMemory();
    pcall(capture.rememberWyvernName, memory, observed);
    local succeeded, items = pcall(checklist.steadyItems, memory, observed, time, steadyItems);
    if succeeded then steadyItems = items; end
    items = checklistShown and steadyItems or nil;
    if items ~= nil then pcall(panel.show, items); else panel.hide(); end
end

local function takeCapture()
    if not settings.allowCapture then return nil, 'Export is turned off.'; end
    if requestInProgress() then return nil, 'An upload is already running.'; end
    local succeeded, snapshot, problem = pcall(capture.readCharacter, getMemory(), source,
        _addon.version, os.time(), getResources(), observed, slipCatalog, readZoneAddress);
    if not succeeded then return nil, 'Could not read your character. Try again.'; end
    if snapshot ~= nil then raw.attach(snapshot, rawState, observed.character, json.encode); end
    return snapshot, problem;
end

local function reviewExport()
    local items = currentItems();
    if items == nil then
        message('Finish zoning, then type /unbound export again.');
        return false;
    end
    local ready, lines, confirmation = checklist.review(items, confirmed, os.time());
    for _, line in ipairs(lines) do message(line); end
    if not ready then
        confirmed = confirmation;
        checklistShown = true;
    end
    return ready;
end

local function exportCharacter()
    if not settings.allowCapture then return message('Export is turned off.'); end
    if transfer:canRetry(observed.character) then
        local succeeded, result = transfer:retry();
        return message(succeeded and 'Sending the same character again.' or result);
    end
    if transfer:isActive() and transfer.active.kind == 'retry' then transfer:finish(); end
    if requestInProgress() then return message('An upload is already running.'); end
    if not reviewExport() then return; end
    confirmed = nil;
    local snapshot, problem = takeCapture();
    if snapshot == nil then return message(problem); end
    local succeeded, result = transfer:begin(snapshot);
    message(succeeded and 'Your character is being sent. Your browser will open in a moment.' or result);
end

local function saveBackup()
    if not settings.allowCapture then return message('Export is turned off.'); end
    local memory = getMemory();
    if capture.isZoning(memory, observed, os.time()) then
        return message('Finish zoning, then type /unbound backup again.');
    end
    local succeeded, snapshot, problem = pcall(capture.readCharacter, memory, 'backup', _addon.version, os.time(),
        getResources(), observed, slipCatalog);
    if not succeeded then return message('Could not read your character. Try again.'); end
    if snapshot == nil then return message(problem); end
    local built, document, count = pcall(backup.build, memory, snapshot, observed, backupState);
    if not built then return message('Could not make the backup.'); end
    raw.attach(document, rawState, observed.character, json.encode);
    local root = _addon.path:match('^(.*)[\\/][^\\/]+[\\/][^\\/]+[\\/][^\\/]+[\\/]*$') .. '\\config';
    local path, problem = backup.save(document, { root, root .. '\\unboundxi', root .. '\\unboundxi\\backups' },
        function(directory) return file:create_dir(directory); end, json.encode, os.time());
    if path == nil then return message(problem); end
    message(('Backup of %s saved on this PC with %d item stacks. Nothing was uploaded.')
        :format(document.character.name, count));
    message(path);
    for _, part in ipairs(document.not_captured) do message('Not in this backup: ' .. part .. '.'); end
end

local commands = {
    export = exportCharacter,
    backup = saveBackup,
    checklist = function()
        checklistShown, checklistTime = not checklistShown, nil;
    end,
    cancel = function()
        confirmed = nil;
        transfer:finish('Export canceled.');
    end,
};

ashita.register_event('command', function(command)
    local args = command:GetArgs();
    local prefix = args[1] and args[1]:lower();
    if prefix ~= '/unbound' and prefix ~= '/unboundxi' then return false; end
    local name = args[2] and args[2]:lower() or 'help';
    local run = commands[name] or help;
    run();
    return true;
end);

if settings.allowCapture then
    ashita.register_event('load', function()
        message('Follow the checklist on your screen, then type /unbound export.');
    end);
    ashita.register_event('incoming_packet', function(id, _, data)
        local event = { id = id, data = data };
        local character = observed.character;
        adapter.receivePacket(clientState, id, data);
        capture.receivePacket(observed, event, os.time());
        backup.receivePacket(backupState, event, observed.character);
        raw.receivePacket(rawState, event, observed.character);
        if character ~= nil and character ~= observed.character then confirmed = nil; end
        return false;
    end);
    ashita.register_event('outgoing_packet', function(id, _, data)
        local event = { id = id, data = data };
        capture.noticeSentPacket(observed, event, os.time());
        if id == packets.fromPlayer.position then capture.rememberFacing(observed, event, os.time()); end
        return false;
    end);
end

ashita.register_event('render', function()
    if settings.allowCapture then refreshChecklist(); end
    if not transfer:isActive() then return transport.stop(); end
    local succeeded = pcall(transfer.update, transfer);
    if not succeeded then transfer:finish('The export failed.'); end
end);

ashita.register_event('unload', function()
    transfer:finish();
    transport.stop();
    pcall(panel.destroy);
end);
