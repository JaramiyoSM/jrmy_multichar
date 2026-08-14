Util = Util or {}

function Util.trim(s)
    if type(s) ~= 'string' then return '' end
    return (s:gsub('^%s+', ''):gsub('%s+$', ''))
end

function Util.cleanName(s, minLen, maxLen)
    s = Util.trim(s or '')
    s = s:gsub('%s+', ' ')
    if s:find('[<>&"\'/`{}%[%]%c]') then return nil end
    local n = utf8 and utf8.len(s) or #s
    if not n or n < (minLen or 2) or n > (maxLen or 24) then return nil end
    if s:find('%d') then return nil end
    return s
end

function Util.cleanText(s, maxLen)
    s = Util.trim(s or ''):gsub('%s+', ' ')
    if s == '' or s:find('[<>&"\'/`{}%[%]%c]') then return nil end
    local length = utf8 and utf8.len(s) or #s
    if not length or length > (maxLen or 48) then return nil end
    return s
end

function Util.isIntInRange(v, lo, hi)
    if type(v) ~= 'number' then return false end
    if v ~= math.floor(v) then return false end
    return v >= lo and v <= hi
end

function Util.pick(list, i)
    if type(list) ~= 'table' or #list == 0 then return nil end
    return list[((i or 0) % #list) + 1]
end

function Util.inList(list, v)
    if type(list) ~= 'table' then return false end
    for _, item in ipairs(list) do
        if item == v then return true end
    end
    return false
end

function Util.isDate(value)
    if type(value) ~= 'string' then return false end
    local year, month, day = value:match('^(%d%d%d%d)%-(%d%d)%-(%d%d)$')
    year, month, day = tonumber(year), tonumber(month), tonumber(day)
    if not year or not month or not day or year < 1900 then return false end
    local days = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }
    if year % 4 == 0 and (year % 100 ~= 0 or year % 400 == 0) then days[2] = 29 end
    if month < 1 or month > 12 or day < 1 or day > days[month] then return false end
    local currentYear, currentMonth, currentDay
    if os and os.date then
        local current = os.date('*t')
        currentYear, currentMonth, currentDay = current.year, current.month, current.day
    elseif GetLocalTime then
        currentYear, currentMonth, currentDay = GetLocalTime()
    end
    if not currentYear or not currentMonth or not currentDay then return true end
    if year ~= currentYear then return year < currentYear end
    if month ~= currentMonth then return month < currentMonth end
    return day <= currentDay
end
