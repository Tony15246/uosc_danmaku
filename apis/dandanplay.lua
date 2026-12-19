local msg = require('mp.msg')
local utils = require("mp.utils")

local function extract_url(url)
    local path = url:match("^https?://[^/]+(/[^%?]*)")
    return path
end

local function generateXSignature(url, time, appid, app_accept)
    local url_path = extract_url(url)
    if not url_path then
        return nil
    end

    local dataToHash = string.format("%s%d%s%s", AES.ECB.decrypt(KEY, Base64.decode(appid)),
    time, url_path, AES.ECB.decrypt(KEY, Base64.decode(app_accept)))
    local hash = Sha256(dataToHash)
    local base64Hash = Base64.encode(hex_to_bin(hash))
    return base64Hash
end

-- 写入history.json
-- 读取episodeId获取danmaku
function set_episode_id(input, from_menu, api_server)
    from_menu = from_menu or false
    DANMAKU.source = "dandanplay"
    local selected_server = api_server
    for url, source in pairs(DANMAKU.sources) do
        if source.from == "api_server" then
            if not source.from_history then
                DANMAKU.sources[url] = nil
            else
                DANMAKU.sources[url]["data"] = nil
            end
        end
    end

    if not api_server then
        if DANMAKU.api_server ~= nil then
            selected_server = DANMAKU.api_server
        else
            local servers = get_api_server_list(options.api_server)
            if servers and #servers > 0 then
                selected_server = servers[1]
            end
        end
    end

    DANMAKU.api_server = selected_server

    local episodeId = tonumber(input)
    write_history(episodeId, selected_server)
    set_danmaku_button()
    fetch_danmaku(episodeId, from_menu, selected_server)
end

-- 回退使用额外的弹幕获取方式
function get_danmaku_fallback(query)
    local function do_fallback()
        if options.fallback_server == "" then return end
        local url = options.fallback_server .. "/?ac=dm&url=" .. query
        msg.verbose("尝试获取弹幕：" .. url)

        local args = make_danmaku_request_args("GET", url)
        if not args then return end

        fetch_danmaku_data(args, function(data)
            if data ~= nil and data["xml"] ~= nil then
                if DANMAKU.sources[query] ~= nil then
                    DANMAKU.sources[query]["data"] = data["xml"]
                else
                    DANMAKU.sources[query] = {from = "user_custom", data = data["xml"]}
                end
                load_danmaku(true)
                return
            end

            if not data or not data["comments"] or data["count"] <= 1 then
                msg.info("备用服务器无数据或返回格式不正确")
                show_message("备用服务器无数据或返回格式不正确", 3)
                return
            end

            save_danmaku_data(data["comments"], query, "user_custom")
            load_danmaku(true)
        end)
    end

    if query:find('bilibili.com') or query:find('bilivideo.c[nom]+') then
        load_danmaku_for_bilibili(query, function(success)
            if not success then do_fallback() end
        end)
        return
    end

    if query:find('bahamut.akamaized.net') then
        load_danmaku_for_bahamut(query, function(success)
            if not success then do_fallback() end
        end)
        return
    end

    if query:find('mgtv.com') then
        load_danmaku_for_mgtv(query, function(success)
            if not success then do_fallback() end
        end)
        return
    end

    if query:find('iqiyi.com') then
        load_danmaku_for_iqiyi(query, function(success)
            if not success then do_fallback() end
        end)
        return
    end

    if query:find('v.qq.com') then
        load_danmaku_for_tencent(query, function(success)
            if not success then do_fallback() end
        end)
        return
    end

    if query:find('v.youku.com') then
        load_danmaku_for_youku(query, function(success)
            if not success then do_fallback() end
        end)
        return
    end

    do_fallback()
end

-- 返回弹幕请求参数
function make_danmaku_request_args(method, url, headers, body)
    local args = {
        "curl",
        "--ssl-no-revoke",
        "-L",
        "-X",
        method,
        "-H",
        "Accept: application/json",
        "-H",
        "User-Agent: " .. options.user_agent,
    }

    if headers then
        for k, v in pairs(headers) do
            table.insert(args, '-H')
            table.insert(args, string.format('%s: %s', k, v))
        end
    end

    if body then
        table.insert(args, '-d')
        table.insert(args, utils.format_json(body))
        table.insert(args, '-H')
        table.insert(args, 'Content-Type: application/json')
    end

    table.insert(args, '--compressed')

    if url:find("api%.dandanplay%.") then
        local time = os.time()
        local appid = "UgjRIH45lE1BBLNmir1WKw=="
        local app_accept = "SzuWlFZAPRMqeWf9qmfp8dcvYr3hvxuSrIRZuAeEfko="
        table.insert(args, '-H')
        table.insert(args, string.format('X-AppId: %s', AES.ECB.decrypt(KEY, Base64.decode(appid))))
        table.insert(args, '-H')
        table.insert(args, string.format('X-Signature: %s', generateXSignature(url, time, appid, app_accept)))
        table.insert(args, '-H')
        table.insert(args, string.format('X-Timestamp: %s', time))
    end

    if options.proxy ~= "" then
        table.insert(args, '-x')
        table.insert(args, options.proxy)
    end

    table.insert(args, url)

    return args
end

local function normalize_danmaku_response(d)
    if not d then return d end
    -- 已经是 comments/count 格式则直接返回
    if d.comments or d.count then return d end

    if d.danmuku and type(d.danmuku) == "table" then
        local out = {}
        for _, item in ipairs(d.danmuku) do
            -- item 预期为数组，索引: 1=time, 2=pos(right/top/bottom), 3=color(hex), 5=content
            local time = tonumber(item[1]) or 0
            local pos = item[2] or "right"
            local color = item[3] or ""
            local content = item[5] or item[4] or ""

            local mode = 1
            if pos == "right" then
                mode = 1
            elseif pos == "top" then
                mode = 4
            elseif pos == "bottom" then
                mode = 5
            end

            local colorDec = 16777215
            if type(color) == "number" then
                colorDec = color
            elseif type(color) == "string" then
                colorDec = hex_to_int_color(color)
            end

            local p = string.format("%.2f,%d,%d", time, mode, colorDec)
            table.insert(out, { p = p, m = content })
        end
        return { comments = out, count = tonumber(d.danum) or #out }
    end

    return d
end

local function match_episode(animeTitle, bangumiId, episode_num, api_server)
    local url = api_server .. "/api/v2/bangumi/" .. bangumiId
    local args = make_danmaku_request_args("GET", url)

    if args == nil then
        return
    end

    call_cmd_async(args, function(error, json)
        if error then
            show_message("HTTP 请求失败，打开控制台查看详情", 5)
            msg.error(error)
            return
        end

        local data = utils.parse_json(json)
        if not data or not data.bangumi or not data.bangumi.episodes then
            msg.info("无结果")
            return
        end

        for _, episode in ipairs(data.bangumi.episodes) do
            local ep_num = tonumber(episode.episodeNumber)
            if ep_num and ep_num == tonumber(episode_num) then
                DANMAKU.anime = animeTitle
                DANMAKU.episode = episode.episodeTitle
                set_episode_id(episode.episodeId, nil, api_server)
                break
            end
        end
    end)
end

-- 尝试通过解析文件名匹配剧集
local function match_anime()
    local anime_type = "tvseries"
    local title, season_num, episode_num = parse_title()
    if not episode_num then
        mp.commandv("script-message", "auto_load_fallback")
        msg.error("无法解析剧集信息")
        return
    end

    if title:match("OVA") or title:match("OAD") then
        anime_type = "ova"
    end

    -- 并发在多个 api_server 上搜索，遇到第一个可接受的匹配就取消其余请求
    local encoded_query = url_encode(title)
    local servers = get_api_server_list(options.api_server)

    local matched = false
    local cancel_fn = nil

    local function build_args(server)
        local url = server .. "/api/v2/search/anime"
        local full_url = url .. "?keyword=" .. encoded_query
        return make_danmaku_request_args("GET", full_url)
    end

    local function per_response(server, err, out)
        if matched then return end
        if err then
            msg.debug(("search anime failed for %s: %s"):format(server, tostring(err)))
            return
        end
        local data = utils.parse_json(out)
        if not data or not data.animes then
            return
        end
        local local_candidates = {}
        for _, anime in ipairs(data.animes) do
            if anime.type == anime_type then
                table.insert(local_candidates, anime)
            end
        end
        if #local_candidates == 1 then
            matched = true
            local a = local_candidates[1]
            match_episode(a.animeTitle, a.bangumiId, episode_num, server)
            if cancel_fn then pcall(cancel_fn) end
            return
        end
        if #local_candidates > 1 and season_num then
            local best_match, best_score = nil, -1
            local target_title = title
            if tonumber(season_num) > 1 then
                target_title = title .. " 第" .. number_to_chinese(season_num) .. "季"
            end
            for _, anime in ipairs(local_candidates) do
                local animeTitle = tostring(anime.animeTitle or "")
                animeTitle = animeTitle:gsub("^%s*(.-)%s*$", "%1")
                            :gsub("%s*%(.-%)%s*$", "")
                            :gsub("%s*【.-】.*$", "")
                if animeTitle:match("第一[季部]") and tonumber(season_num) == 1 then
                    target_title = title .. " 第一季"
                end
                local score = jaro_winkler(target_title, animeTitle)
                msg.debug(("候选: %s -> 相似度 %.3f"):format(animeTitle, score))
                if score > best_score then
                    best_score = score
                    best_match = anime
                end
            end
            if best_match and best_score >= 0.75 then
                matched = true
                msg.info(("模糊匹配选中: %s (score=%.2f)"):format(best_match.animeTitle, best_score))
                match_episode(best_match.animeTitle, best_match.bangumiId, episode_num, server)
                if cancel_fn then pcall(cancel_fn) end
                return
            end
        end
        -- 未找到可接受匹配，继续等待其他服务器的返回
    end

    local function final_cb()
        if not matched then
            mp.commandv("script-message", "auto_load_fallback")
            msg.info("没有找到合适的匹配结果")
        end
    end

    cancel_fn = parallel_requests(servers, build_args, per_response, final_cb,
        { concurrency = 5, per_request_timeout = 60 })
end

-- ══════════ 哈希 worker 通信层 ══════════
local function get_plugin_root()
    -- 本文件经 require 加载后与 main.lua 同一脚本身份，此 API 即插件根目录
    local ok, dir = pcall(function() return mp.get_script_directory() end)
    if ok and type(dir) == 'string' and dir ~= '' then
        return dir
    end
    return nil
end
local PLUGIN_ROOT  = get_plugin_root() 
local MODULES_DIR  = PLUGIN_ROOT and utils.join_path(PLUGIN_ROOT, 'modules') or nil
local WORKER_FILE  = MODULES_DIR and utils.join_path(MODULES_DIR, 'worker.lua') or nil
-- 与 main.lua 的 require("modules/md5") 指向同一文件，worker 侧独立加载
local md5_lib_path = MODULES_DIR and utils.join_path(MODULES_DIR, 'md5.lua') or nil

local worker = { state = 'idle', name = nil, boot_timer = nil }
local hash_pending = {}
local match_session = 0
local req_seq = 0

-- worker 启动握手（固定广播名）
mp.register_script_message('uosc_danmaku_hash_ready', function(worker_name)
    if worker.state == 'ready' or not worker_name then return end
    if worker.boot_timer then worker.boot_timer:kill() worker.boot_timer = nil end
    worker.name, worker.state = worker_name, 'ready'
    msg.verbose('hash worker ready: ' .. worker_name)
    for id, e in pairs(hash_pending) do           -- 补发排队中的请求
        -- 数组形式传参：路径含空格/中文不会被分词
        mp.commandv('script-message-to', worker.name, 'uosc_danmaku_hash_request',
            id, e.path, md5_lib_path or '', mp.get_script_name())
    end
end)

-- worker 结果回信（点对点；已超时/取消的请求，迟到结果按 id 丢弃）
mp.register_script_message('uosc_danmaku_hash_result', function(id, hash, t0)
    local e = id and hash_pending[id]
    if not e then return end          -- 迟到/已取消：静默丢弃，不打扰日志
    hash_pending[id] = nil
    if e.timer then e.timer:kill() end
    if t0 then
        msg.info(('✅ hash calculated: %s (took %.2fs)'):format(
            hash ~= '' and hash or '<empty>', mp.get_time() - tonumber(t0)))
    end
    hash = (hash and hash ~= '') and hash or nil
    for _, cb in ipairs(e.cbs) do cb(hash) end
end)

local function cancel_pending(id, reason)
    local e = hash_pending[id]
    if not e then return nil end
    hash_pending[id] = nil
    if e.timer then e.timer:kill() end
    if worker.state == 'ready' then
        mp.commandv('script-message-to', worker.name, 'uosc_danmaku_hash_cancel', id)
    end
    msg.verbose('🚫 hash request cancelled: ' .. tostring(reason))
    return e
end

-- 请求计算哈希（异步；结果经 done(hash|nil) 返回，永不阻塞本线程）
local function request_hash(path, done)
    if worker.state == 'unavailable' then
        done(nil)
        return
    end

    -- 同文件在途请求合并（Windows 路径大小写不敏感）
    local path_key = PLATFORM == "windows" and path:lower() or path
    for _, e in pairs(hash_pending) do
        if e.path_key == path_key then
            table.insert(e.cbs, done)
            return
        end
    end

    -- worker 哈希等待上限（秒）
    local HASH_TIMEOUT = 15
    -- worker 启动握手兜底（秒）
    local BOOT_TIMEOUT = 2

    req_seq = req_seq + 1
    local id = tostring(req_seq)
    local e = { cbs = { done }, path = path, path_key = path_key }
    -- 哈希等待上限延迟
    e.timer = mp.add_timeout(HASH_TIMEOUT, function()
        local t = cancel_pending(id, 'timeout')
        if t then
            msg.warn('⚠️ hash timeout after ' .. HASH_TIMEOUT .. 's')
            -- → 假哈希 → 文件名匹配
            for _, cb in ipairs(t.cbs) do cb(nil) end
        end
    end)
    hash_pending[id] = e

    -- 已常驻：直接发
    if worker.state == 'ready' then
        -- 数组形式传参：路径含空格/中文不会被分词
        mp.commandv('script-message-to', worker.name, 'uosc_danmaku_hash_request',
            id, e.path, md5_lib_path or '', mp.get_script_name())
        return
    end
    -- 启动中：ready 后自动补发
    if worker.state == 'booting' then return end

    -- 首次真正需要哈希时才加载 worker
    local winfo = WORKER_FILE and utils.file_info(WORKER_FILE)
    if not (winfo and winfo.is_file) then
        worker.state = 'unavailable'
        hash_pending[id] = nil
        if e.timer then e.timer:kill() end
        msg.warn('⚠️ 未找到 worker，哈希匹配降级为文件名匹配')
        for _, cb in ipairs(e.cbs) do cb(nil) end
        return
    end
    worker.state = 'booting'
    local ok = pcall(mp.command_native, { 'load-script', WORKER_FILE })
    if not ok then
        worker.state = 'unavailable'
        hash_pending[id] = nil
        if e.timer then e.timer:kill() end
        msg.warn('无法加载 worker.lua，哈希匹配降级为文件名匹配')
        for _, cb in ipairs(e.cbs) do cb(nil) end
        return
    end
    worker.boot_timer = mp.add_timeout(BOOT_TIMEOUT, function()
        if worker.state ~= 'booting' then return end
        worker.state = 'unavailable'
        msg.warn('worker 启动超时，哈希匹配降级为文件名匹配')
        for id2, e2 in pairs(hash_pending) do
            hash_pending[id2] = nil
            if e2.timer then e2.timer:kill() end
            for _, cb in ipairs(e2.cbs) do cb(nil) end
        end
    end)
end

-- 尝试通过获取计算哈希匹配获取弹幕（哈希统一由 worker.lua 异步计算）
local function match_file(file_path, file_name, callback, session)
    show_message("执行哈希匹配获取弹幕...", 15)
    msg.info("🔁 执行哈希匹配，开始计算文件 hash 值...")
    msg.verbose(("[hash-match] session=%d current=%d")
        :format(session, match_session))

    -- 哈希匹配使用的假哈希（hash 不可用时降级占位，API 仍按 hashAndFileName 处理）
    local FAKE_HASH = "a1b2c3d4e5f67890abcd1234ef567890"

    request_hash(normalize(file_path), function(hash)
        -- ── 会话过期校验 ──
        if session ~= match_session then
            msg.verbose(("⚠️ 哈希匹配会话已过期(session=%d current=%d)，旧匹配链作废")
                :format(session, match_session))
            return
        end

        -- ── 哈希状态判定与日志 ──
        local hash_ok = (type(hash) == "string" and #hash == 32)
        if not hash_ok then
            msg.warn(("⚠️ 视频 hash 值计算失败(得到 %s)，降级为假哈希文件名获取"):format(tostring(hash)))
            msg.warn("   计算失败可能的降级原因: worker 未就绪 / 启动超时 / 计算超时 / 文件不可读")
            show_message("哈希获取计算失败，使用文件名降级匹配", 5)
        end

        -- ── 构造 fileName ──
        local title, season_num, episode_num = parse_title()
        local has_title = (type(title) == "string" and title ~= "")
        local effective_name
        if has_title and episode_num then
            if season_num then
                effective_name = title .. " S" .. season_num .. "E" .. episode_num
            else
                effective_name = title .. " E" .. episode_num
            end
            msg.verbose(("视频标题解析: title=%s season=%s ep=%s → fileName=%s")
                :format(title, tostring(season_num), tostring(episode_num), effective_name))
        elseif has_title then
            effective_name = title
            msg.verbose(("视频标题解析仅得 title=%s（无集数），保留 fileName=%s")
                :format(title, effective_name))
        else
            effective_name = file_name
            msg.verbose(("视频标题解析失败，沿用原始 fileName=%s")
                :format(tostring(effective_name)))
        end

        if not effective_name or effective_name == "" then
            msg.error("🚫 无法构造 fileName 且无 fallback 名，终止匹配")
            if callback then pcall(callback, "fileName 为空") end
            return
        end

        -- ── 服务器准备 ──
        local servers = get_api_server_list(options.api_server)
        msg.info(("🔁 弹幕源获取中：将在 %d 个 api_server 上并发匹配 (hash_ok=%s)")
            :format(#servers, tostring(hash_ok)))
        if #servers == 0 then
            msg.error("[hash-match] api_server 列表为空，无法匹配")
            show_message("api_server 列表为空，请检查配置", 3)
            if callback then pcall(callback, "api_server 为空") end
            return
        end
        for i, s in ipairs(servers) do
            msg.verbose(("哈希匹配 server[%d] = %s"):format(i, tostring(s)))
        end

        -- ── 并发匹配 ──
        local matched = false
        local cancel_fn = nil
        local responded_count = 0
        local last_error = nil


        local function build_args(server)
            local url = server .. "/api/v2/match"
            local body = {
                fileName = effective_name,
                fileHash = hash_ok and hash or FAKE_HASH,
                matchMode = "hashAndFileName",
            }
            msg.verbose(("🚫 哈希匹配：POST %s  body=%s")
                :format(url, utils.format_json(body)))
            return make_danmaku_request_args("POST", url,
                { ["Content-Type"] = "application/json" },
                body)
        end


        local function per_response(server, err, out)
            if matched then return end
            responded_count = responded_count + 1

            if err then
                last_error = err
                msg.warn(("🚫 哈希匹配：server=%s 请求失败: %s")
                    :format(tostring(server), tostring(err)))
                return
            end
            if not out or out == "" then
                msg.warn(("🚫 哈希匹配：server=%s 返回空响应")
                    :format(tostring(server)))
                return
            end
            local data = utils.parse_json(out)
            if not data then
                msg.warn(("🚫 哈希匹配：server=%s JSON 解析失败 (前 120 字符): %s")
                    :format(tostring(server), tostring(out):sub(1, 120)))
                return
            end
            if data.errorCode and tonumber(data.errorCode) ~= 0 then
                last_error = data.errorMessage or ("errorCode=" .. tostring(data.errorCode))
                msg.warn(("🚫 哈希匹配：server=%s 服务端错误 code=%s msg=%s")
                    :format(tostring(server), tostring(data.errorCode), tostring(data.errorMessage)))
                return
            end
            if not data.isMatched then
                msg.verbose(("🚫 哈希匹配：server=%s 未命中 (isMatched=%s matchMode=%s errorCode=%s)")
                    :format(tostring(server), tostring(data.isMatched),
                        tostring(data.matchMode), tostring(data.errorCode)))
                return
            end


            local first = data.matches and data.matches[1]
            if not first or not first.episodeId then
                msg.warn(("🚫 哈希匹配：server=%s 返回 isMatched=true 但 matches 无效: %s")
                    :format(tostring(server), utils.format_json(data.matches or {})))
                return
            end

            -- ── 成功 ──
            matched = true
            DANMAKU.anime = first.animeTitle
            DANMAKU.episode = first.episodeTitle
            msg.info("✅ 哈希匹配成功，已获取弹幕库URL源")
            msg.info(("    server       = %s"):format(tostring(server)))
            msg.info(("    hash_ok      = %s"):format(tostring(hash_ok)))
            msg.info(("    animeTitle   = %s"):format(tostring(first.animeTitle)))
            msg.info(("    episodeTitle = %s"):format(tostring(first.episodeTitle)))
            msg.info(("    episodeId    = %s"):format(tostring(first.episodeId)))
            msg.info(("    matchMode    = %s"):format(tostring(data.matchMode)))

            msg.info("🔁 开始解析URL源获取弹幕...")
            show_message("哈希匹配成功，开始解析URL源获取弹幕...", 5)
            set_episode_id(first.episodeId, nil, server)
            if cancel_fn then pcall(cancel_fn) end
            if callback then pcall(callback) end
        end

        local function final_cb()
            if matched then return end

            local detail
            if responded_count == 0 then
                detail = "所有服务器均无响应(超时或网络错误)"
                msg.error("哈希匹配：" .. detail .. " (共 " .. #servers .. " 个)")
            else
                detail = ("%d/%d 个服务器已响应，但均未命中")
                    :format(responded_count, #servers)
                msg.warn("⚠️ 哈希匹配：" .. detail)
            end
            if last_error then
                msg.warn("⚠️ 哈希匹配-最后一次错误: " .. tostring(last_error))
            end

            show_message("哈希匹配未命中，回退为文件名匹配", 5)
            mp.commandv("script-message", "auto_load_fallback")
            if callback then pcall(callback, "⚠️ 没有找到 hash 匹配的剧集: " .. detail) end
        end

        cancel_fn = parallel_requests(servers, build_args, per_response, final_cb,
            { concurrency = 5, per_request_timeout = 60 })
    end)
end

-- 通过文件前 16M 的 hash 值进行弹幕匹配（失败则回退解析文件名获取弹幕）
function get_danmaku_with_hash(file_name, file_path)
    -- 会话计数：文件切换后旧匹配链作废；取消其他文件的在途哈希请求（同文件的保留，供合并）
    match_session = match_session + 1
    local session = match_session
    local path_key = PLATFORM == "windows" and normalize(file_path):lower() or normalize(file_path)
    for id, e in pairs(hash_pending) do
        if e.path_key ~= path_key then cancel_pending(id, 'file changed') end
    end

    if is_protocol(file_path) then
        set_danmaku_button()
        local temp_file = "temp-" .. PID .. ".mp4"
        local arg = {
            "curl",
            "--connect-timeout",
            "10",
            "--max-time",
            "30",
            "--range",
            "0-16777215",
            "--user-agent",
            options.user_agent,
            "--output",
            utils.join_path(DANMAKU_PATH, temp_file),
            "-L",
            file_path,
        }
        if options.proxy ~= "" then
            table.insert(arg, '-x')
            table.insert(arg, options.proxy)
        end
        call_cmd_async(arg, function(error)
            file_path = utils.join_path(DANMAKU_PATH, temp_file)
            match_file(file_path, file_name, function(error)
                if error then
                    msg.error(error)
                    msg.info("尝试通过解析文件名获取弹幕")
                    match_anime()
                end
            end, session)
        end)
    else
        local dir = get_parent_directory(file_path)
        local excluded_path = utils.parse_json(options.excluded_path)
        if PLATFORM == "windows" then
            for i, path in pairs(excluded_path) do
                excluded_path[i] = path:gsub("/", "\\")
            end
        end
        if contains_any(excluded_path, dir) then
            msg.info("尝试通过解析文件名获取弹幕")
            match_anime()
            return
        end
        match_file(file_path, file_name, function(error)
            if error then
                msg.error(error)
                msg.info("尝试通过解析文件名获取弹幕")
                match_anime()
            end
        end, session)
    end
end

-- 异步获取弹幕数据
function fetch_danmaku_data(args, callback)
    call_cmd_async(args, function(error, json)
        if error then
            show_message("获取数据失败", 3)
            msg.error("HTTP 请求失败：" .. error)
            return
        end
        local data = utils.parse_json(json)
        if data ~= nil then
            data = normalize_danmaku_response(data)
        else
            local danmaku = parse_xml_danmaku(json)
            if #danmaku > 0 then
                data = {}
                data["xml"] = danmaku
            end
        end
        callback(data)
    end)
end

-- 保存弹幕数据
function save_danmaku_data(comments, query, danmaku_source)
    local danmaku_list = save_danmaku_to_list(comments)

    if DANMAKU.sources[query] ~= nil then
        DANMAKU.sources[query]["data"] = danmaku_list
    else
        DANMAKU.sources[query] = {from = danmaku_source, data = danmaku_list}
    end
end

function save_danmaku_xml(url, xml_string)
    local danmaku_list = parse_xml_danmaku(xml_string)

    if DANMAKU.sources[url] ~= nil then
        DANMAKU.sources[url]["data"] = danmaku_list
    else
        DANMAKU.sources[url] = {from = "user_custom", data = danmaku_list}
    end
end

function save_danmaku_json(url, json_string)
    local danmaku_list = parse_json_danmaku(json_string)

    if DANMAKU.sources[url] ~= nil then
        DANMAKU.sources[url]["data"] = danmaku_list
    else
        DANMAKU.sources[url] = {from = "user_custom", data = danmaku_list}
    end
end

function save_danmaku_downloaded(url, downloaded_file)
    local danmaku_list = parse_danmaku_file(downloaded_file)
    if file_exists(downloaded_file) then
        os.remove(downloaded_file)
    end
    if DANMAKU.sources[url] ~= nil then
        DANMAKU.sources[url]["data"] = danmaku_list
    else
        DANMAKU.sources[url] = {from = "user_custom", data = danmaku_list}
    end
end

-- 处理获取到的数据
function handle_fetched_danmaku(data, url, from_menu)
    if data and data["comments"] then
        if data["count"] == 0 then
            if DANMAKU.sources[url] == nil then
                DANMAKU.sources[url] = {from = "api_server"}
            end
            show_message("该集弹幕内容为空，结束加载", 3)
            msg.info("该集弹幕内容为空，结束加载")
            if not from_menu then
                mp.commandv("script-message", "auto_load_fallback")
            end
            return
        end
        save_danmaku_data(data["comments"], url, "api_server")
        load_danmaku(from_menu)
    else
        show_message("无数据", 3)
        msg.info("无数据")
        if not from_menu then
            mp.commandv("script-message", "auto_load_fallback")
        end
    end
end

-- 匹配弹幕库 comment, 仅匹配dandan本身弹幕库
-- 通过danmaku api（url）+id获取弹幕
function fetch_danmaku(episodeId, from_menu, api_server)
    local url = api_server .. "/api/v2/comment/" .. episodeId .. "?withRelated=true&chConvert=0"
    show_message("弹幕加载中...", 30)
    msg.verbose("尝试获取弹幕：" .. url)
    local args = make_danmaku_request_args("GET", url)

    if args == nil then
        return
    end

    fetch_danmaku_data(args, function(data)
        handle_fetched_danmaku(data, url, from_menu)
    end)
end

-- 从用户添加过的弹幕源添加弹幕
function addon_danmaku(dir, from_menu)
    if dir then
        local history_json = read_file(HISTORY_PATH)
        local history = utils.parse_json(history_json) or {}
        if history[dir] and history[dir].extra ~= nil then
            return
        end
    end
    for url, source in pairs(DANMAKU.sources) do
        if source.from ~= "api_server" then
            add_danmaku_source(url, from_menu)
        end
    end
end

--通过输入源url获取弹幕库
function add_danmaku_source(query, from_menu)
    if DANMAKU.sources[query] == nil then
        DANMAKU.sources[query] = {from = "user_custom"}
    end

    from_menu = from_menu or false
    if from_menu then
        add_source_to_history(query, DANMAKU.sources[query])
    end

    if is_protocol(query) then
        add_danmaku_source_online(query, from_menu)
    else
        add_danmaku_source_local(query, from_menu)
    end
end

function add_danmaku_source_local(query, from_menu)
    local path = normalize(query)
    if not file_exists(path) then
        msg.warn("无效的文件路径")
        return
    end
    if not (string.match(path, "%.xml$") or string.match(path, "%.json$")) then
        msg.warn("仅支持弹幕文件")
        return
    end

    if DANMAKU.sources[query] ~= nil then
        DANMAKU.sources[query]["from"] = "user_local"
        DANMAKU.sources[query]["data"] = parse_danmaku_file(path)
    else
        DANMAKU.sources[query] = {from = "user_local", data = parse_danmaku_file(path)}
    end

    set_danmaku_button()
    load_danmaku(from_menu)
end

--通过输入源url获取弹幕库
function add_danmaku_source_online(query, from_menu)
    set_danmaku_button()
    show_message("弹幕加载中...", 30)
    msg.verbose("尝试获取弹幕：" .. query)

    local servers = get_api_server_list(options.api_server)

    -- 过滤掉指向 dandanplay.net 的服务器
    local filtered = {}
    for _, s in ipairs(servers) do
        if type(s) == "string" and not s:lower():find("dandanplay%.net") then
            table.insert(filtered, s)
        end
    end
    servers = filtered
    if #servers == 0 then
        get_danmaku_fallback(query)
        return
    end

    local matched = false
    local cancel_fn = nil

    local function build_args(server)
        local url = server .. "/api/v2/extcomment?url=" .. url_encode(query)
        return make_danmaku_request_args("GET", url)
    end

    local function per_response(server, err, out)
        if matched then return end
        if err then
            msg.debug(("extcomment failed for %s: %s"):format(server, tostring(err)))
            return
        end
        local data = utils.parse_json(out)
        data = normalize_danmaku_response(data)
        if not data or not data["comments"] or data["count"] <= 1 then
            return
        end
        matched = true
        -- 保存并加载弹幕
        save_danmaku_data(data["comments"], query, "user_custom")
        load_danmaku(from_menu)
        -- 取消其他未完成请求
        if cancel_fn then pcall(cancel_fn) end
    end

    local function final_cb()
        if not matched then
            -- 所有服务器都未返回有效弹幕，回退到备用服务器
            msg.info("所有服务器均无有效弹幕，尝试备用服务器")
            get_danmaku_fallback(query)
        end
    end

    cancel_fn = parallel_requests(servers, build_args, per_response, final_cb, { concurrency = 3, per_request_timeout = 60 })
end

-- 将弹幕转换为 Lua table
function save_danmaku_to_list(comments)
    local danmaku_list = {}

    for _, comment in ipairs(comments) do
        local p = comment["p"]
        local shift = comment["shift"]
        if p then
            local fields = split(p, ",")
            if shift ~= nil then
                fields[1] = tonumber(fields[1]) + tonumber(shift)
            end
            local time = tonumber(fields[1])
            local type = tonumber(fields[2])
            local color = tonumber(fields[3]) or 0xFFFFFF
            local size = 25
            local m_value = comment["m"]
                            :gsub("[%z\1-\31]", "")
                            :gsub("\\", "")
                            :gsub("\"", "")
            table.insert(danmaku_list, {
                time = time,
                type = type,
                size = size,
                color = color,
                text = m_value
            })
        end
    end

    return danmaku_list
end
