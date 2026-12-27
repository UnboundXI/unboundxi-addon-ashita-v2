local transport = {};

local responseLimit = 32768;
local bodyLimit = 1048576;
local tokenLimit = 192;
local urlLimit = 512;
local deadlineSeconds = 20;
local helperSeconds = 60;
local suffixes = { 'json', 'new', 'job', 'head', 'out', 'done' };
local constants = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
};
local initial = { 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19 };

local function bigEndian(value)
    return string.char(math.floor(value / 16777216) % 256, math.floor(value / 65536) % 256,
        math.floor(value / 256) % 256, value % 256);
end

function transport.sha256(message)
    if type(message) ~= 'string' or type(bit) ~= 'table' then return nil; end
    local band, bor, bxor, bnot = bit.band, bit.bor, bit.bxor, bit.bnot;
    local rshift, lshift, tobit = bit.rshift, bit.lshift, bit.tobit;
    local function rotate(value, count) return bor(rshift(value, count), lshift(value, 32 - count)); end
    local length = #message;
    local bits = length * 8;
    local padded = message .. '\128' .. string.rep('\0', (55 - length) % 64)
        .. bigEndian(math.floor(bits / 4294967296)) .. bigEndian(bits % 4294967296);
    local state = {};
    for index = 1, 8 do state[index] = tobit(initial[index]); end
    local words = {};
    for block = 1, #padded, 64 do
        for index = 0, 15 do
            local a, b, c, d = padded:byte(block + index * 4, block + index * 4 + 3);
            words[index + 1] = tobit(a * 16777216 + b * 65536 + c * 256 + d);
        end
        for index = 17, 64 do
            local early, late = words[index - 15], words[index - 2];
            local s0 = bxor(rotate(early, 7), rotate(early, 18), rshift(early, 3));
            local s1 = bxor(rotate(late, 17), rotate(late, 19), rshift(late, 10));
            words[index] = tobit(words[index - 16] + s0 + words[index - 7] + s1);
        end
        local a, b, c, d, e, f, g, h = state[1], state[2], state[3], state[4], state[5], state[6], state[7], state[8];
        for index = 1, 64 do
            local s1 = bxor(rotate(e, 6), rotate(e, 11), rotate(e, 25));
            local choice = bxor(band(e, f), band(bnot(e), g));
            local first = h + s1 + choice + constants[index] + words[index];
            local s0 = bxor(rotate(a, 2), rotate(a, 13), rotate(a, 22));
            local majority = bxor(band(a, b), band(a, c), band(b, c));
            h, g, f, e, d, c, b, a = g, f, e, tobit(d + first), c, b, a, tobit(first + s0 + majority);
        end
        local mixed = { a, b, c, d, e, f, g, h };
        for index = 1, 8 do state[index] = tobit(state[index] + mixed[index]); end
    end
    local out = {};
    for index = 1, 8 do
        local value = state[index] % 4294967296;
        out[index] = ('%04x%04x'):format(math.floor(value / 65536), value % 65536);
    end
    return table.concat(out);
end

local function safePath(path)
    return type(path) == 'string' and #path > 0 and #path < 200 and not path:find('[%%"!^&|<>%c]');
end

local function readFile(path, limit)
    local file = io.open(path, 'rb');
    if file == nil then return nil; end
    local data = file:read(limit + 1) or '';
    file:close();
    return data;
end

local function writeFile(path, data)
    local file = io.open(path, 'wb');
    if file == nil then return false; end
    local written = file:write(data);
    file:close();
    return written ~= nil;
end

local function requestSettings(url, token, name)
    local lines = {
        'silent',
        'url = "' .. url .. '"',
        'proto = "=' .. url:match('^(https?)://') .. '"',
        'connect-timeout = 5',
        'max-time = 14',
        'header = "Content-Type: application/json"',
        'header = "Accept: application/json"',
        'header = "Expect:"',
        'data-binary = "@' .. name .. '.json"',
        'dump-header = "' .. name .. '.head"',
        'output = "' .. name .. '.out"',
    };
    if token ~= nil then lines[#lines + 1] = 'header = "Authorization: Bearer ' .. token .. '"'; end
    return table.concat(lines, '\n') .. '\n';
end

function transport.new(options)
    local system = {};
    local session, usedAt;
    local sequence = 0;
    math.randomseed((options.now() + math.floor(os.clock() * 1000)) % 2147483647);

    local function release(state)
        for _, suffix in ipairs(suffixes) do os.remove(state.path .. '.' .. suffix); end
        state.closed = true;
    end

    function system.stop()
        if session ~= nil then writeFile(options.directory .. '\\' .. session .. '\\stop', 'stop'); end
        session = nil;
    end

    local function openSession()
        if session ~= nil and options.now() - usedAt <= helperSeconds then return true; end
        system.stop();
        local script = options.script();
        if not safePath(options.directory) or not safePath(script) or not safePath(options.shell) then
            return false, 'The upload cannot run from this folder. Move Ashita to a simpler path.';
        end
        local curl = io.open(options.curl, 'rb');
        if curl == nil then return false, 'The upload needs Windows 10 version 1803 or later.'; end
        curl:close();
        local name = ('%04x%04x%04x'):format(math.random(0, 65535), math.random(0, 65535), math.random(0, 65535));
        pcall(options.createDirectory, options.directory .. '\\' .. name);
        local succeeded, status = pcall(options.execute, ('start "UnboundXI" /min "%s" /d /c ""%s" "%s" "%s""'):format(
            options.shell, script, options.directory, name));
        if not succeeded or status ~= 0 and status ~= true then return false, 'Windows could not start the upload.'; end
        session = name;
        return true;
    end

    system.now = options.now;
    system.sha256 = transport.sha256;

    function system.openBrowser(url)
        if type(url) ~= 'string' or not url:match('^https?://') then return false; end
        return (pcall(options.openUrl, url));
    end

    function system.start(url, body, token, statusOnly)
        if type(url) ~= 'string' or #url > urlLimit or not url:match('^https?://[%w.:-]+[%w/._~-]*$')
            or type(body) ~= 'string' or #body > bodyLimit
            or token ~= nil and (type(token) ~= 'string' or #token > tokenLimit
                or not token:match('^[A-Za-z0-9._~-]+$')) then
            return nil, 'Could not prepare the upload.';
        end
        local ready, problem = openSession();
        if not ready then return nil, problem; end
        sequence = sequence + 1;
        local name = ('ux-%06d'):format(sequence);
        local state = { statusOnly = statusOnly, path = options.directory .. '\\' .. session .. '\\' .. name };
        if not writeFile(state.path .. '.json', body)
            or not writeFile(state.path .. '.new', requestSettings(url, token, name))
            or not os.rename(state.path .. '.new', state.path .. '.job') then
            release(state);
            system.stop();
            return nil, 'Could not prepare the upload.';
        end
        usedAt = options.now();
        state.deadline = usedAt + deadlineSeconds;
        return state;
    end

    function system.poll(state)
        if state.closed then return 'error', 'The connection was closed.'; end
        local marker = readFile(state.path .. '.done', 16);
        if marker == nil then
            if options.now() < state.deadline then return 'pending'; end
            release(state);
            system.stop();
            return 'error', 'The website took too long to answer.';
        end
        usedAt = options.now();
        if not marker:match('^ok') then
            release(state);
            return 'error', 'Could not reach the website.';
        end
        local status;
        for code in (readFile(state.path .. '.head', responseLimit) or ''):gmatch('HTTP/[%d.]+ (%d%d%d)') do
            status = tonumber(code);
        end
        local response = readFile(state.path .. '.out', responseLimit) or '';
        release(state);
        if status == nil or status < 100 or status > 599 then
            return 'error', 'Could not read the answer from the website.';
        end
        if state.statusOnly or status < 200 or status >= 300 then return 'complete', '', status; end
        if #response > responseLimit then return 'error', 'The website sent a bad answer. Try again later.'; end
        return 'complete', response, status;
    end

    function system.cancel(state)
        if state ~= nil and not state.closed then release(state); end
    end

    return system;
end

return transport;
