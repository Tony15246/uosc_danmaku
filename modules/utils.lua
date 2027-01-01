local msg = require('mp.msg')
local utils = require("mp.utils")
local unpack = unpack or table.unpack

-- from http://lua-users.org/wiki/LuaUnicode
local UTF8_PATTERN = '[%z\1-\127\194-\244][\128-\191]*'

function positive_integer(value, fallback)
    value = math.floor(tonumber(value) or fallback)
    return math.max(1, value)
end

-- return a substring based on utf8 characters
-- like string.sub, but negative index is not supported
function utf8_sub(s, i, j)
    if i > j then
        return s
    end
    local t, idx = {}, 1
    for char in s:gmatch(UTF8_PATTERN) do
        if idx >= i and idx <= j then
            t[#t + 1] = char
        end
        idx = idx + 1
    end
    return table.concat(t)
end

function utf8_len(s)
    local count = 0
    for _ in s:gmatch(UTF8_PATTERN) do
        count = count + 1
    end
    return count
end

function utf8_iter(s)
    local iter = s:gmatch(UTF8_PATTERN)
    return function()
        return iter()
    end
end

function utf8_to_table(s)
    local t = {}
    for ch in utf8_iter(s) do
        t[#t + 1] = ch
    end
    return t
end

-- abbreviate string if it's too long
function abbr_str(str, length)
    if not str or str == '' then return '' end
    local str_clip = utf8_sub(str, 1, length)
    if str ~= str_clip then
        return str_clip .. '...'
    end
    return str
end

function get_str_width(text, font_size)
    local width = 0
    for i = 1, #text do
        local byte = string.byte(text, i)
        if byte > 127 then
            width = width + 2
        else
            width = width + 1
        end
    end

    local unicode_width = 0
    local i = 1
    while i <= #text do
        local byte = string.byte(text, i)
        local char_len
        if byte < 128 then char_len = 1; unicode_width = unicode_width + 1
        elseif byte >= 192 and byte < 224 then char_len = 2; unicode_width = unicode_width + 2
        elseif byte >= 224 and byte < 240 then char_len = 3; unicode_width = unicode_width + 2
        elseif byte >= 240 and byte < 248 then char_len = 4; unicode_width = unicode_width + 2
        else char_len = 1; unicode_width = unicode_width + 1
        end
        i = i + char_len
    end
    return unicode_width * (font_size / 2)
end

function unicode_to_utf8(unicode)
    if unicode < 0x80 then
        return string.char(unicode)
    else
        local byte_count
        if unicode < 0x800 then
            byte_count = 2
        elseif unicode < 0x10000 then
            byte_count = 3
        elseif unicode < 0x110000 then
            byte_count = 4
        else
            return
        end

        local res = {}
        local shift = 2 ^ 6
        local after_shift = unicode
        for _ = byte_count, 2, -1 do
            local before_shift = after_shift
            after_shift = math.floor(before_shift / shift)
            table.insert(res, 1, before_shift - after_shift * shift + 0x80)
        end
        shift = 2 ^ (8 - byte_count)
        table.insert(res, 1, after_shift + math.floor(0xFF / shift) * shift)
        ---@diagnostic disable-next-line: deprecated
        return string.char(unpack(res))
    end
end

function jaro(s1, s2)
    local match_window = math.floor(math.max(#s1, #s2) / 2.0) - 1
    local matches1 = {}
    local matches2 = {}

    local m = 0;
    local t = 0;

    for i = 0, #s1, 1 do
        local start = math.max(0, i - match_window)
        local final = math.min(i + match_window + 1, #s2)

        for k = start, final, 1 do
            if not (matches2[k] or s1[i] ~= s2[k]) then
                matches1[i] = true
                matches2[k] = true
                m = m + 1
                break
            end
        end
    end

    if m == 0 then
        return 0.0
    end

    local k = 0
    for i = 0, #s1, 1 do
        if matches1[i] then
            while not matches2[k] do
                k = k + 1
            end

            if s1[i] ~= s2[k] then
                t = t + 1
            end

            k = k + 1
        end
    end

    t = t / 2.0

    return (m / #s1 + m / #s2 + (m - t) / m) / 3.0
end

function jaro_winkler(s1, s2)
    if #s1 + #s2 == 0 then
        return 0.0
    end

    if s1 == s2 then
        return 1.0
    end

    s1 = utf8_to_table(s1)
    s2 = utf8_to_table(s2)

    local d = jaro(s1, s2)
    local p = 0.1
    local l = 0;
    while (s1[l] == s2[l] and l < 4) do
        l = l + 1
    end

    return d + l * p * (1 - d)
end

-- 从时间字符串转换为秒数
function time_to_seconds(time_str)
    local h, m, s = time_str:match("(%d+):(%d+):([%d%.]+)")
    return tonumber(h) * 3600 + tonumber(m) * 60 + tonumber(s)
end

-- 从秒数转换为时间字符串
function seconds_to_time(seconds)
    local hours = math.floor(seconds / 3600)
    local minutes = math.floor((seconds % 3600) / 60)
    local secs = math.floor(seconds % 60)
    local centiseconds = math.floor((seconds - math.floor(seconds)) * 100)
    return string.format("%d:%02d:%02d.%02d", hours, minutes, secs, centiseconds)
end

function is_chinese(str)
    return string.match(str, "[\228-\233][\128-\191]") ~= nil
end

function is_protocol(path)
    return type(path) == 'string' and (path:find('^%a[%w.+-]-://') ~= nil or path:find('^%a[%w.+-]-:%?') ~= nil)
end

function sanitize_filename(name)
    if not name or name == "" then
        return "danmaku"
    end
    name = name:gsub('[/\\:*?"<>|]', "_")
               :gsub('^%s*(.-)%s*$', '%1')
    if name == "" then
        return "danmaku"
    end
    return name
end

function hex_to_bin(hexstr)
    return (hexstr:gsub('..', function (cc)
        return string.char(tonumber(cc, 16))
    end))
end

function hex_to_char(x)
    return string.char(tonumber(x, 16))
end

function hex_to_int_color(hex_color)
    -- 移除颜色代码中的'#'字符
    hex_color = hex_color:sub(2)  -- 只保留颜色代码部分
    if not hex_color:match("^%x%x%x%x%x%x$") then
        return 16777215
    end

    -- 提取R, G, B的十六进制值并转为整数
    local r = tonumber(hex_color:sub(1, 2), 16)
    local g = tonumber(hex_color:sub(3, 4), 16)
    local b = tonumber(hex_color:sub(5, 6), 16)

    -- 计算32位整数值
    local color_int = (r * 256 * 256) + (g * 256) + b

    return color_int
end

function color_dist(c1, c2)
    local r1 = math.floor(c1 / 65536) % 256
    local g1 = math.floor(c1 / 256) % 256
    local b1 = c1 % 256
    local r2 = math.floor(c2 / 65536) % 256
    local g2 = math.floor(c2 / 256) % 256
    local b2 = c2 % 256
    return math.sqrt((r1-r2)^2 + (g1-g2)^2 + (b1-b2)^2)
end

-- url编码转换
function url_encode(str)
    -- 将非安全字符转换为百分号编码
    if str then
        str = str:gsub("([^%w%-%.%_%~])", function(c)
            return string.format("%%%02X", string.byte(c))
        end)
    end
    return str
end

-- url解码转换
function url_decode(str)
    if str ~= nil then
        str = str:gsub('^%a[%a%d-_]+://', '')
              :gsub('^%a[%a%d-_]+:\\?', '')
              :gsub('%%(%x%x)', hex_to_char)
        if str:find('://localhost:?') then
            str = str:gsub('^.*/', '')
        end
        str = str:gsub('%?.+', '')
              :gsub('%+', ' ')
        return str
    end
end

-- 按分隔符拆分文本
function split(str, delim)
    local result = {}
    for match in (str .. delim):gmatch("(.-)" .. delim) do
        table.insert(result, match)
    end
    return result
end

-- 按行拆分文本：保留空行与“末行无换行符”结构，兼容 \n 与 \r\n
function split_lines(content)
    content = tostring(content or "")
    local lines, pos = {}, 1
    while pos <= #content do
        local nl = content:find("[\r\n]", pos)
        if not nl then
            lines[#lines + 1] = content:sub(pos)
            break
        end
        lines[#lines + 1] = content:sub(pos, nl - 1)
        local next_pos = nl + 1
        if content:sub(nl, nl) == "\r" and content:sub(next_pos, next_pos) == "\n" then
            next_pos = next_pos + 1
        end
        pos = next_pos
    end
    return lines
end

function table_to_zero_indexed(tbl)
    for i = #tbl, 1, -1 do
        tbl[i - 1] = tbl[i]
    end
    tbl[#tbl] = nil
    return tbl
end

function itable_index_of(itable, value)
    for index = 1, #itable do
        if itable[index] == value then
            return index
        end
    end
end

function is_nested_table(t)
    if type(t) ~= "table" then
        return false
    end
    for _, v in pairs(t) do
        if type(v) == "table" then
            return true
        end
    end
    return false
end

function shallow_copy(original)
    if type(original) ~= "table" then
        return original
    end
    local copy = {}
    for k, v in pairs(original) do
        copy[k] = v
    end
    return copy
end

function deep_copy(obj, seen)
    if type(obj) ~= "table" then
        return obj
    end
    if seen and seen[obj] then
        return seen[obj]
    end
    local s = seen or {}
    local copy = {}
    s[obj] = copy
    for k, v in pairs(obj) do
        copy[deep_copy(k, s)] = deep_copy(v, s)
    end
    setmetatable(copy, getmetatable(obj))
    return copy
end

function remove_query(url)
    local qpos = string.find(url, "?", 1, true)
    if qpos then
        return string.sub(url, 1, qpos - 1)
    else
        return url
    end
end

function file_exists(path)
    if path then
        local meta = utils.file_info(path)
        return meta and meta.is_file
    end
    return false
end

function binary_search(tbl, target, key)
    if not tbl or #tbl == 0 then return 1 end
    key = key or function(x) return x end
    local lo, hi = 1, #tbl
    local res = #tbl + 1
    while lo <= hi do
        local mid = math.floor((lo + hi) / 2)
        local v = tbl[mid]
        local val = key(v)
        if val >= target then
            res = mid
            hi = mid - 1
        else
            lo = mid + 1
        end
    end
    return res
end

function new_min_heap()
    local h = {}
    local function swap(i, j)
        h[i], h[j] = h[j], h[i]
    end
    local function up(i)
        while i > 1 do
            local p = math.floor(i/2)
            if h[p].time <= h[i].time then break end
            swap(p, i)
            i = p
        end
    end
    local function down(i)
        local n = #h
        while true do
            local l = i * 2
            local r = l + 1
            local smallest = i
            if l <= n and h[l].time < h[smallest].time then smallest = l end
            if r <= n and h[r].time < h[smallest].time then smallest = r end
            if smallest == i then break end
            swap(i, smallest)
            i = smallest
        end
    end
    local function push(node)
        h[#h + 1] = node
        up(#h)
    end
    local function pop()
        if #h == 0 then return nil end
        local root = h[1]
        if #h == 1 then h[1] = nil; return root end
        h[1] = h[#h]
        h[#h] = nil
        down(1)
        return root
    end
    return { push = push, pop = pop, size = function() return #h end }
end

function is_writable(path)
    local file = io.open(path, "w")
    if file then
        file:close()
        os.remove(path)
        return true
    end
    return false
end

function contains_any(tab, val)
    for _, element in pairs(tab) do
        if string.find(val, element) then
            return true
        end
    end
    return false
end

-- 将一个逗号分隔的 api_server 字符串解析为有序列表
function get_api_server_list(api_server_str, meta)
    local want_meta = meta or false
    local metas = {}
    if not api_server_str or api_server_str == "" then
        if want_meta then return metas end
        return {}
    end

    for part in string.gmatch(api_server_str, "[^,]+") do
        local s = part:gsub('^%s*(.-)%s*$', '%1')
        if s ~= '' then
            local u, n = s:match('^(.-)[|#](.*)$')
            local url = nil
            local note = nil
            if u then
                url = u:gsub('^%s*(.-)%s*$', '%1')
                note = n and n:gsub('^%s*(.-)%s*$', '%1') or nil
            else
                url = s:gsub('^%s*(.-)%s*$', '%1')
                note = nil
            end
            table.insert(metas, { url = url, note = note })
        end
    end

    if #metas == 0 and api_server_str ~= '' then
        table.insert(metas, { url = api_server_str, note = nil })
    end

    if want_meta then return metas end
    local urls = {}
    for _, m in ipairs(metas) do table.insert(urls, m.url) end
    return urls
end

-- 读history
function read_file(file_path)
    local file = io.open(file_path, "r") -- 打开文件，"r"表示只读模式
    if not file then
        return nil
    end
    local content = file:read("*all") -- 读取文件所有内容
    file:close()                      -- 关闭文件
    return content
end

-- 写history
function write_json_file(file_path, data)
    return write_file(file_path, utils.format_json(data)) -- 将 Lua 表转换为 JSON 并写入
end

-- 通用写文件原语（历史记录、黑名单等共用）
function write_file(file_path, content)
    if type(file_path) ~= "string" or file_path == "" or content == nil then
        return false
    end
    local file = io.open(file_path, "wb")
    if not file then return false end
    file:write(content)
    file:close()
    return true
end

-- 应用额外的自定义标题替换规则
function title_replace(title)
    if not title then return title end 
    local content = options.title_replace
    if content == nil or content == "" then
        return title
    end
    content = content:gsub("^%s*(.-)%s*$", "%1")

    if content:sub(1, 1) ~= "[" and content:sub(1, 1) ~= "{" then
        -- JSON 规则文件路径
        local path = mp.command_native({ "expand-path", content })
        local file_content = read_file(path)
        if not file_content then
            msg.warn(("title_replace 规则文件不存在：%s"):format(path))
            return title
        end
        content = file_content
    end

    local title_replace_rules = utils.parse_json(content)
    if not title_replace_rules then
        msg.warn("title_replace JSON 解析失败，已忽略标题替换规则")
        return title
    end
    local parsed = title_replace_rules
    -- 兼容顶层为 { "rules": [...] } 的简化写法
    if type(parsed) == "table" and parsed.rules ~= nil and #parsed == 0 then
        parsed = { parsed }
    end
    if type(parsed) ~= "table" or #parsed == 0 then
        msg.warn("title_replace 规则结构不正确，已忽略")
        return title
    end
    title_replace_rules = parsed
    for _, v in pairs(title_replace_rules) do
        -- 容错：规则项不是表或缺 rules 键时跳过，避免 pairs(nil) 抛错
        if type(v) == "table" and type(v["rules"]) == "table" then
            for _, indexrules in pairs(v['rules']) do
                for rule, override in pairs(indexrules) do
                    title = title:gsub(rule, override)
                            :gsub("[_%.]", " ")
                            :gsub("^%s*(.-)%s*$", "%1")
                            :gsub("[@#%.%+%-%%&*_=,/~`]+$", "")
                end
            end
        end
    end
    return title
end

-- 拆分字符串中的字符和数字
local function split_by_numbers(filename)
    local parts = {}
    local pattern = "([^%d]*)(%d+)([^%d]*)"
    for pre, num, post in string.gmatch(filename, pattern) do
        table.insert(parts, {pre = pre, num = tonumber(num), post = post})
    end
    return parts
end

-- 识别匹配前后剧集并提取集数
local function get_series_episodes(fname1, fname2)
    local parts1 = split_by_numbers(fname1)
    local parts2 = split_by_numbers(fname2)
    local title1 = format_filename(fname1)
    local title2 = format_filename(fname2)
    if title1 and title2 then
        local media_title1, season1, episode1 = title1:match("^(.-)%s*[sS](%d+)[eE](%d+)")
        local media_title2, season2, episode2 = title2:match("^(.-)%s*[sS](%d+)[eE](%d+)")
        if season1 and season2 and season1 ~= season2 then
            return nil, nil
        end
    end

    local min_len = math.min(#parts1, #parts2)

    -- 逐个部分进行比较
    for i = 1, min_len do
        local part1 = parts1[i]
        local part2 = parts2[i]

        -- 比较数字前的字符是否相同
        if part1.pre ~= part2.pre then
            return nil, nil
        end

        -- 比较数字部分
        if part1.num ~= part2.num then
            return part1.num, part2.num
        end

        -- 比较数字后的字符是否相同
        if part1.post ~= part2.post then
            return nil, nil
        end
    end

    return nil, nil
end

-- 获取当前文件名所包含的集数
function get_episode_number(filename, fname)
    -- 尝试对比记录文件名来获取当前集数
    if fname then
        return get_series_episodes(fname, filename)
    end

    local thin_space = string.char(0xE2, 0x80, 0x89)
    filename = filename:gsub(thin_space, " ")

    local title = format_filename(filename)
    if title then
        local media_title, season, episode = title:match("^(.-)%s*[sS](%d+)[eE](%d+)")
        if season then
            return tonumber(episode)
        else
            local media_title, episode = title:match("^(.-)%s*[eE](%d+)")
            if episode then
                return tonumber(episode)
            end
        end
    end
    return nil
end

-- 规范化路径
function normalize(path)
    if normalize_path ~= nil then
        if normalize_path then
            path = mp.command_native({"normalize-path", path})
        else
            local directory = mp.get_property("working-directory", "")
            path = utils.join_path(directory, path:gsub('^%.[\\/]',''))
            if PLATFORM == "windows" then path = path:gsub("\\", "/") end
        end
        return path
    end

    normalize_path = false

    local commands = mp.get_property_native("command-list", {})
    for _, command in ipairs(commands) do
        if command.name == "normalize-path" then
            normalize_path = true
            break
        end
    end
    return normalize(path)
end

-- 获取父目录路径
function get_parent_directory(path)
    local dir = nil
    if path and not is_protocol(path) then
        path = normalize(path)
        dir = utils.split_path(path)
    end
    return dir
end

-- 获取播放文件标题信息
function parse_title()
    local path = mp.get_property("path")
    local filename = mp.get_property("filename/no-ext")

    if not filename then
        return
    end
    local thin_space = string.char(0xE2, 0x80, 0x89)
    filename = filename:gsub(thin_space, " ")
    local media_title, season, episode = nil, nil, nil
    if path and not is_protocol(path) then
        local title = format_filename(filename)
        if title then
            media_title, season, episode = title:match("^(.-)%s*[sS](%d+)[eE](%d+)")
            if season then
                return title_replace(media_title), season, episode
            else
                media_title, episode = title:match("^(.-)%s*[eE](%d+)")
                if episode then
                    return title_replace(media_title), season, episode
                end
            end
            return title_replace(title)
        end

        local directory = get_parent_directory(path)
        local dir, title = utils.split_path(directory:sub(1, -2))
        if title:lower():match("^%s*seasons?%s*%d+%s*$") or title:lower():match("^%s*specials?%s*$") or title:match("^%s*SPs?%s*$")
        or title:match("^%s*O[VAD]+s?%s*$") or title:match("^%s*第.-[季部]+%s*$") then
            directory, title = utils.split_path(dir:sub(1, -2))
        end
        title = title
                :gsub(thin_space, " ")
                :gsub("%[.-%]", "")
                :gsub("^%s*%(%d+.?%d*.?%d*%)", "")
                :gsub("%(%d+.?%d*.?%d*%)%s*$", "")
                :gsub("[%._]", " ")
                :gsub("^%s*(.-)%s*$", "%1")
        return title_replace(title)
    end

    local title = mp.get_property("media-title")
    if title then
        title = title:gsub(thin_space, " ")
        local ftitle = url_decode(title)
        local name, class = ftitle:match("^(.-)%s*|%s*(.-)%s*$")
        if name then ftitle = name end
        local format_title = format_filename(ftitle)
        if format_title then
            media_title, season, episode = format_title:match("^(.-)%s*[sS](%d+)[eE](%d+)")
            if season then
                title = media_title
            else
                media_title, episode = format_title:match("^(.-)%s*[eE](%d+)")
                if episode then
                    season = 1
                    title = media_title
                else
                    title = format_title
                end
            end
        end
    end

    return title_replace(title), season, episode
end

local CHINESE_NUM_MAP = {
    ["零"] = 0, ["一"] = 1, ["二"] = 2, ["三"] = 3, ["四"] = 4,
    ["五"] = 5, ["六"] = 6, ["七"] = 7, ["八"] = 8, ["九"] = 9,
    ["十"] = 10, ["百"] = 100, ["千"] = 1000, ["万"] = 10000,
}

function chinese_to_number(cn)
    local total = 0
    local num = 0
    local unit = 1

    local chars = {}
    for uchar in cn:gmatch(UTF8_PATTERN) do
        table.insert(chars, 1, uchar)
    end

    for _, char in ipairs(chars) do
        local val = CHINESE_NUM_MAP[char]
        if val then
            if val >= 10 then
                if num == 0 then
                    num = 1
                end
                unit = val
            else
                total = total + val * unit
                unit = 1
                num = 0
            end
        end
    end

    if unit > 1 then
        total = total + num * unit
    end

    if total > 0 then
        return total
    else
        return num
    end
end

local CHINESE_NUM = {"零", "一", "二", "三", "四", "五", "六", "七", "八", "九"}
local CHINESE_UNIT = {"", "十", "百", "千"}
local CHINESE_BIG_UNIT = {"", "万", "亿"}

function number_to_chinese(num)
    if num == 0 then return "零" end

    local str = tostring(num)
    local len = #str
    local result = ""
    local zero_flag = false

    for i = 1, len do
        local digit = tonumber(str:sub(i, i))
        local pos = len - i + 1
        local small_unit_index = (pos - 1) % 4 + 1
        local small_unit = CHINESE_UNIT[small_unit_index]

        if digit == 0 then
            zero_flag = true
        else
            if zero_flag then
                result = result .. "零"
                zero_flag = false
            end
            if digit == 1 and small_unit_index == 2 and i == 1 then
                result = result .. small_unit
            else
                result = result .. CHINESE_NUM[digit + 1] .. small_unit
            end
        end

        if pos % 4 == 1 and pos > 1 then
            local big_unit_index = math.floor((pos - 1) / 4)
            result = result .. CHINESE_BIG_UNIT[big_unit_index + 1]
        end
    end

    result = result:gsub("零+$", "")

    return result
end

-- 内部的异步运行计数与代际控制
local async_running_count = 0
local async_generation = 0
local active_async_cancels = {}

function mark_async_start()
    async_running_count = async_running_count + 1
end

function mark_async_end()
    if async_running_count > 0 then
        async_running_count = async_running_count - 1
    end
end

function is_async_running()
    return async_running_count > 0
end

function get_async_generation()
    return async_generation
end

-- 内部脚本消息携带代际号，兼容未传代际号的外部调用。
function is_stale_playback_message(generation)
    return generation ~= nil and tonumber(generation) ~= async_generation
end

function cancel_async_safely(cancel)
    local ok, err = pcall(cancel)
    if not ok then msg.debug("取消异步任务失败: " .. tostring(err)) end
end

-- 取消当前播放周期内所有未完成的异步任务，并递增代际号以丢弃残留回调
function cancel_all_async()
    async_generation = async_generation + 1
    async_running_count = 0

    local cancels = active_async_cancels
    active_async_cancels = {}
    for cancel_fn in pairs(cancels) do
        cancel_async_safely(cancel_fn)
    end
end

-- 一次性定时器，返回取消函数。触发或手动取消时都及时解除注册。
function add_playback_timeout(delay, fn)
    local gen = async_generation
    local timer
    local function cancel()
        if not timer then return end
        active_async_cancels[cancel] = nil
        timer:kill()
        timer = nil
    end
    timer = mp.add_timeout(delay, function()
        if not timer or gen ~= async_generation then return end
        active_async_cancels[cancel] = nil
        timer = nil
        fn()
    end)
    active_async_cancels[cancel] = true
    return cancel
end

-- 异步执行命令，返回取消函数。取消时不调用业务回调；on_killed 为可选参数，用于被 mpv 终止时通知调用方。
function call_cmd_async(args, callback, on_killed)
    local gen = async_generation
    local aborted = false
    local abort_signal = nil

    -- 标记异步开始
    mark_async_start()

    local function cancel()
        if aborted then return end
        aborted = true
        active_async_cancels[cancel] = nil
        if abort_signal then
            mp.abort_async_command(abort_signal)
        end
    end

    active_async_cancels[cancel] = true

    abort_signal = mp.command_native_async({
        name = 'subprocess',
        capture_stderr = true,
        capture_stdout = true,
        playback_only = true,
        args = args,
    }, function(success, result, error)
        active_async_cancels[cancel] = nil

        -- 切集/卸载后直接丢弃过期回调，避免污染新剧集状态或误减新剧集的异步计数
        if gen ~= async_generation then
            return
        end

        -- 标记异步结束
        mark_async_end()

        -- 主动取消或被 mpv playback_only 终止时不触发业务回调
        if aborted then return end
        if result and result.killed_by_us then
            if on_killed then on_killed() end
            return
        end

        if not success or not result or result.status ~= 0 then
            local exit_code = (result and result.status or 'unknown')
            local message = error or (
                result and ((result.stdout or '') .. (result.stderr or ''))
            ) or ''
            callback('Calling failed. Exit code: ' .. exit_code .. ' Error: ' .. message, {})
            return
        end

        local json = result and type(result.stdout) == 'string' and result.stdout or ''
        return callback(nil, json)
    end)

    return cancel
end

local function yield_once()
    local co = coroutine.running()
    add_playback_timeout(0, function()
        coroutine.resume(co)
    end)
    coroutine.yield()
end

function await_call_cmd(args, timeout, on_start)
    local co = coroutine.running()
    local cancel_timeout
    local resumed = false

    local function safe_resume(...)
        if resumed then return end
        resumed = true
        if cancel_timeout then cancel_timeout() end

        local ok, err = coroutine.resume(co, ...)
        if not ok then
            mp.msg.warn("resume failed: " .. tostring(err))
        end
    end

    local abort_fn = call_cmd_async(args, safe_resume, function()
        safe_resume("cancelled", nil)
    end)

    local function cancel()
        if cancel_timeout then cancel_timeout() end
        cancel_async_safely(abort_fn)
    end

    if timeout and type(timeout) == 'number' and timeout > 0 then
        cancel_timeout = add_playback_timeout(timeout, function()
            cancel_async_safely(abort_fn)
            safe_resume("timeout", nil)
        end)
    end

    if type(on_start) == 'function' then
        pcall(on_start, cancel)
    end

    return coroutine.yield()
end

-- 并行请求调度器
-- servers: { "url1", "url2", ... }
-- build_args_fn(server) -> args
-- per_response_cb(server, err, stdout)
-- final_cb() 可选
-- opts: { concurrency=3, per_request_timeout=10 }
function parallel_requests(servers, build_args_fn, per_response_cb, final_cb, opts)
    if type(final_cb) == 'table' and opts == nil then
        opts = final_cb
        final_cb = nil
    end

    opts = opts or {}
    local concurrency = opts.concurrency or 3
    local timeout = opts.per_request_timeout or 10

    local gen = async_generation
    local in_flight_abort = {}
    local in_flight_count = 0
    local aborted = false
    local idx = 1
    local monitor = nil

    local function cancel()
        -- 重复取消时仍检查 monitor，确保上次未停止的定时器能再次清理。
        aborted = true
        active_async_cancels[cancel] = nil

        for i, abort_fn in pairs(in_flight_abort) do
            cancel_async_safely(abort_fn)
            in_flight_abort[i] = nil
        end

        in_flight_count = 0

        if monitor then
            monitor:kill()
            monitor = nil
        end
    end

    active_async_cancels[cancel] = true

    -- worker 协程
    local function worker()
        while true do
            if aborted or gen ~= async_generation then return end

            local i = idx
            if i > #servers then return end
            idx = idx + 1

            local server = servers[i]
            local args = build_args_fn(server)

            if not args then
                if not aborted and gen == async_generation then
                    pcall(per_response_cb, server, "no_args", nil)
                end

                yield_once()
            else
                local ok, err, out = pcall(function()
                    return await_call_cmd(args, timeout, function(ab)
                        in_flight_abort[i] = ab
                        in_flight_count = in_flight_count + 1
                    end)
                end)

                -- 请求结束
                if in_flight_abort[i] then
                    in_flight_abort[i] = nil
                    in_flight_count = in_flight_count - 1
                end

                if aborted or gen ~= async_generation then return end

                if ok and err == "cancelled" then
                    cancel()
                    return
                elseif not ok then
                    pcall(per_response_cb, server, tostring(err), nil)
                else
                    pcall(per_response_cb, server, err, out)
                end
            end
        end
    end

    -- 启动 worker
    local workers = {}
    for i = 1, math.min(concurrency, #servers) do
        local co = coroutine.create(worker)
        local ok, res = coroutine.resume(co)
        if not ok then
            mp.msg.warn("worker start failed: " .. tostring(res))
        end
        workers[#workers + 1] = co
    end

    if aborted or gen ~= async_generation then
        return cancel
    end

    -- monitor（完成检测）
    monitor = mp.add_periodic_timer(0.05, function()
        if aborted or gen ~= async_generation then
            cancel()
            return
        end

        local all_assigned = (idx > #servers)
        local any_inflight = (in_flight_count > 0)

        if all_assigned and not any_inflight then
            cancel()
            if final_cb then pcall(final_cb) end
        end
    end)

    -- 返回取消函数
    return cancel
end


-- ============== 弹幕搜索历史 ==============

local search_history_records = nil

function get_search_history_path()
    local path = options.search_history_path
    if path == nil or path == "" then return nil end
    return mp.command_native({"expand-path", path})
end

function load_search_history()
    if search_history_records ~= nil then
        return search_history_records
    end

    search_history_records = {}
    local path = get_search_history_path()
    if path == nil then return search_history_records end

    local content = read_file(path)
    if content == nil then return search_history_records end

    local data = utils.parse_json(content)
    if type(data) ~= "table" then
        msg.warn("搜索历史文件解析失败，已忽略: " .. path)
        return search_history_records
    end

    for _, item in ipairs(data) do
        if type(item) == "table" and type(item.keyword) == "string" and item.keyword ~= "" then
            table.insert(search_history_records, {
                keyword = item.keyword,
                time = tonumber(item.time) or 0,
            })
        end
    end

    return search_history_records
end

function save_search_history()
    local path = get_search_history_path()
    if path then
        write_json_file(path, search_history_records)
    end
end

function record_search_history(query)
    local path = get_search_history_path()
    if path == nil or type(query) ~= "string" then return end

    query = query:gsub("^%s*(.-)%s*$", "%1")
    if query == "" then return end

    local records = load_search_history()

    -- 去重：已存在的记录先移除，新记录插入头部置顶
    for i, item in ipairs(records) do
        if item.keyword == query then
            table.remove(records, i)
            break
        end
    end
    table.insert(records, 1, { keyword = query, time = os.time() })

    -- 超过上限时从尾部丢弃，小于 1 表示不限制
    local size = tonumber(options.search_history_size) or 15
    if size >= 1 then
        while #records > size do
            table.remove(records)
        end
    end

    save_search_history()
end

-- 删除单条搜索历史（按关键词精确匹配），供 uosc 搜索菜单的条目操作调用
function remove_search_history(keyword)
    if type(keyword) ~= "string" or keyword == "" then return false end

    local records = load_search_history()
    for i, item in ipairs(records) do
        if item.keyword == keyword then
            table.remove(records, i)
            save_search_history()
            return true
        end
    end

    return false
end

function get_search_history()
    return load_search_history()
end

function clear_search_history()
    search_history_records = {}
    save_search_history()
end
