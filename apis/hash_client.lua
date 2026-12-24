-- apis/hash_client.lua 
-- 与 modules/worker.lua 通信的客户端：
-- 异步请求文件 hash，支持同文件去重、等待超时、启动握手超时、取消/回传
local msg = require('mp.msg')
local utils = require('mp.utils')

-- ══════════ 路径解析 ══════════

local function get_plugin_root()
    local ok, dir = pcall(function() return mp.get_script_directory() end)
    if ok and type(dir) == 'string' and dir ~= '' then
        return dir
    end
    return nil
end

local PLUGIN_ROOT = get_plugin_root()
local MODULES_DIR = PLUGIN_ROOT and utils.join_path(PLUGIN_ROOT, 'modules') or nil
local WORKER_FILE = MODULES_DIR and utils.join_path(MODULES_DIR, 'worker.lua') or nil
-- 与 main.lua 的 require("modules/md5") 指向同一文件，worker 侧独立加载
local md5_lib_path = MODULES_DIR and utils.join_path(MODULES_DIR, 'md5.lua') or nil

-- ══════════ 内部状态 ══════════

-- worker 状态机：idle → booting → ready / unavailable
local worker = { state = 'idle', name = nil, boot_timer = nil }
local hash_pending = {}   -- id -> { cbs = {fn}, path, path_key, timer }
local req_seq = 0

local M = {}

-- ══════════ worker 消息注册（协议） ══════════

-- 启动握手（固定广播名）：worker 就绪时回广播自己的脚本名
mp.register_script_message('uosc_danmaku_hash_ready', function(worker_name)
    if worker.state == 'ready' or not worker_name then return end
    if worker.boot_timer then worker.boot_timer:kill() worker.boot_timer = nil end
    worker.name, worker.state = worker_name, 'ready'
    msg.verbose('hash worker ready: ' .. worker_name)
    for id, e in pairs(hash_pending) do           -- 补发排队中的请求
        mp.commandv('script-message-to', worker.name, 'uosc_danmaku_hash_request',
            id, e.path, md5_lib_path or '', mp.get_script_name())
    end
end)

-- 结果回信（点对点；已超时/取消的请求，迟到结果按 id 丢弃）
mp.register_script_message('uosc_danmaku_hash_result', function(id, hash, t0)
    local e = id and hash_pending[id]
    if not e then return end          -- 迟到/已取消：静默丢弃
    hash_pending[id] = nil
    if e.timer then e.timer:kill() end
    if t0 then
        msg.info(('✅ hash calculated: %s (took %.2fs)'):format(
            hash ~= '' and hash or '<empty>', mp.get_time() - tonumber(t0)))
    end
    hash = (hash and hash ~= '') and hash or nil
    for _, cb in ipairs(e.cbs) do cb(hash) end
end)

-- 注冊消息（input.conf中调用）：在菜单里显示 worker 状态
mp.register_script_message("danmaku-hash-worker-status", function()
    local s = M.status()
    msg.info(("worker state=%s name=%s pending=%d"):format(
        tostring(s.state), tostring(s.name), s.pending))
end)

-- ══════════ 内部：取消一个在途请求 ══════════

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

-- ══════════ 对外 API ══════════

-- 请求计算 hash（异步；结果经 done(hash|nil) 返回，永不阻塞主线程）
function M.request(path, done)
    if worker.state == 'unavailable' then
        done(nil)
        return
    end

    -- 同文件在途请求合并（Windows 路径大小写不敏感）
    path = normalize(path)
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

    e.timer = mp.add_timeout(HASH_TIMEOUT, function()
        local t = cancel_pending(id, 'timeout')
        if t then
            msg.warn('⚠️ hash timeout after ' .. HASH_TIMEOUT .. 's')
            for _, cb in ipairs(t.cbs) do cb(nil) end
        end
    end)
    hash_pending[id] = e

    -- 已常驻：直接发
    if worker.state == 'ready' then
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
        msg.warn('无法加载 worker.lua，哈希匹配降级为文件名匹配')
        for id2, e2 in pairs(hash_pending) do
            hash_pending[id2] = nil
            if e2.timer then e2.timer:kill() end
            for _, cb in ipairs(e2.cbs) do cb(nil) end
        end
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

-- 取消除 file_path 之外的所有在途请求（文件切换时调用）
-- 同文件保留在途请求，供 M.request 合并复用
function M.cancel_other_files(file_path)
    local normalized = normalize(file_path)
    local path_key = PLATFORM == "windows" and normalized:lower() or normalized
    for id, e in pairs(hash_pending) do
        if e.path_key ~= path_key then
            cancel_pending(id, 'file changed')
        end
    end
end

-- 调试用：查询 worker 当前状态
function M.status()
    local pending_count = 0
    for _ in pairs(hash_pending) do pending_count = pending_count + 1 end
    return {
        state   = worker.state,
        name    = worker.name,
        pending = pending_count,
    }
end

return M