-- Development only, not part of the release: runs Lua sent by tools/ingame.py inside the game.
-- Loads before re4_trainer.lua, which leaves its PAGES and ACTIONS here.
re4_dev = { roots = {} }

local IN, OUT = "re4_dev_in.json", "re4_dev_out.json"
local last, next_poll = nil, 0

-- A local of the trainer by name, found through what its functions use.
function re4_dev.find(name)
    local seen, queue = {}, { re4_dev.roots }
    while #queue > 0 do
        local it = table.remove(queue, 1)
        if not seen[it] then
            seen[it] = true
            if type(it) == "table" then
                for _, v in next, it do -- not pairs: some are the engine's
                    if type(v) == "table" or type(v) == "function" then queue[#queue + 1] = v end
                end
            else
                for i = 1, 255 do
                    local n, v = debug.getupvalue(it, i)
                    if not n then break end
                    if n == name then return v, it, i end
                    if type(v) == "table" or type(v) == "function" then queue[#queue + 1] = v end
                end
            end
        end
    end
end

-- Code sees the trainer's locals as if they were globals.
local env = setmetatable({}, { __index = function(_, name)
    local v = _G[name]
    if v ~= nil then return v end
    return (re4_dev.find(name))
end })

local function run(request)
    local out = {}
    env.print = function(...)
        local t = table.pack(...)
        for i = 1, t.n do t[i] = tostring(t[i]) end
        out[#out + 1] = table.concat(t, "\t")
    end
    local fn, err = load(request.code, "sent", "t", env)
    local ok = false
    if fn then
        ok, err = xpcall(fn, function(e) return debug.traceback(tostring(e), 2) end)
    end
    json.dump_file(OUT, { id = request.id, ok = ok, result = tostring(err), out = table.concat(out, "\n") })
end

local first = json.load_file(IN)
last = first and first.id -- not what was sent before this start

re.on_pre_application_entry("UpdateBehavior", function()
    local now = os.clock()
    if now < next_poll then return end
    next_poll = now + 0.2
    local ok, request = pcall(json.load_file, IN)
    if not ok or type(request) ~= "table" or not request.id or request.id == last then return end
    last = request.id
    run(request)
end)
json.dump_file(OUT, { id = "loaded", ok = true, result = "", out = "" })
