local checklist = require('unboundxi_checklist');
local panel = {};

local objectName = '__unboundxi_checklist';
local fontName, fontHeight = 'Arial', 10;
local startX, startY = 30, 220;
local background = 0xE0141721;
local longestLine = 52;
local colors = {
    white = '242,245,250', gold = '245,199,97', green = '61,184,107', gray = '169,176,190', dim = '113,121,137',
};
local shownText;

local function paint(text, color)
    return ('\\cs(%s)%s\\cr'):format(colors[color], text);
end

local function wrap(text)
    local lines, line = {}, '';
    for word in text:gmatch('%S+') do
        if line ~= '' and #line + #word + 1 > longestLine then
            lines[#lines + 1], line = line, '';
        end
        line = line == '' and word or line .. ' ' .. word;
    end
    lines[#lines + 1] = line;
    return lines;
end

local function itemLine(item, isNext)
    local text = (item.done and ' [x]  ' or ' [  ]  ') .. item.label;
    if item.optional then text = text .. '  (optional)'; end
    return paint(text .. ' ', item.done and 'green' or isNext and 'white' or 'gray');
end

function panel.text(items)
    local summary = checklist.summary(items);
    local lines = {
        paint((' Bring your character to UnboundXI   %d / %d '):format(summary.done, summary.total), 'gold'),
    };
    for _, item in ipairs(items) do lines[#lines + 1] = itemLine(item, item == summary.nextItem); end
    for _, card in ipairs(checklist.cards(summary)) do
        lines[#lines + 1] = ' ';
        lines[#lines + 1] = paint((' %s '):format(card.title), card.color);
        for _, line in ipairs(wrap(card.text)) do lines[#lines + 1] = paint((' %s '):format(line), 'white'); end
    end
    return table.concat(lines, '\n');
end

local function findObject(create)
    local manager = AshitaCore:GetFontManager();
    local object = manager:GetFontObject(objectName);
    if object ~= nil or not create then return object; end
    object = manager:CreateFontObject(objectName);
    object:SetFont(fontName, fontHeight);
    object:SetColor(0xFFFFFFFF);
    object:SetPosition(startX, startY);
    object:GetBackground():SetColor(background);
    object:GetBackground():SetVisibility(true);
    return object;
end

function panel.show(items)
    local text = panel.text(items);
    if text == shownText then return; end
    local object = findObject(true);
    object:SetText(text);
    object:SetVisibility(true);
    shownText = text;
end

function panel.hide()
    if shownText == nil then return; end
    shownText = nil;
    local object = findObject(false);
    if object ~= nil then object:SetVisibility(false); end
end

function panel.destroy()
    shownText = nil;
    if findObject(false) ~= nil then AshitaCore:GetFontManager():DeleteFontObject(objectName); end
end

return panel;
