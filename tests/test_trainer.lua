-- Mock of the REFramework Lua API and the game objects the trainer touches,
-- followed by the test cases. Run through run_tests.py, which sets SCRIPT.
-- Every eq() prints "ok ..." or raises.
-- Stricter than the game: unknown methods and fields raise, there they are silently nil.
local hooks, cbs, saved, ptr = {}, {}, nil, {}
local KEYS, CLICK, CHECK, SLIDE, PICK, NAV, ERR = {}, {}, {}, {}, {}, nil, nil
PICKED = {} -- the entry each list shows
local labels = {}

local function eq(a, b, w)
    if a ~= b then error(w .. ": got " .. tostring(a) .. " want " .. tostring(b), 2) end
    print("ok  " .. w)
end

local function obj(kind, fields, methods, bases)
    local o = { kind = kind, f = fields or {}, m = methods or {} }
    o.addr = #ptr + 1
    ptr[o.addr] = o
    function o:call(n, ...)
        local f = self.m[n]
        if f == nil then error("mock " .. kind .. " has no method " .. n) end
        if type(f) == "function" then return f(...) end
        return f
    end
    function o:read_qword(at) return at == 0x18 and (self.id or self.addr) or 7 end
    function o:get_address() return self.addr end
    function o:get_field(n)
        if self.f[n] == nil then error("mock " .. kind .. " has no field " .. n) end
        local v = self.f[n]
        if v == NIL then return nil end
        return v
    end
    function o:set_field(n, v)
        local old = self.f[n]
        if old == nil then error("mock " .. kind .. " has no field " .. n) end
        if type(old) == "number" then assert(math.type(old) == math.type(v), n .. " number type") end
        self.f[n] = v
    end
    function o:read_float(at) return self.floats[at] end
    function o:write_float(at, v) self.floats = self.floats or {} self.floats[at] = v end
    function o:get_type_definition()
        return { is_a = function(_, t) return t == kind or (bases and bases[t]) or false end }
    end
    function o:add_ref() return self end
    return o
end
NIL = {}
local function list(t)
    return obj("List", {}, { get_Count = function() return #t end, get_Item = function(i) return t[i + 1] end })
end
function removable(t)
    local l = list(t)
    l.m.RemoveAt = function(i) assert(t[i + 1], "RemoveAt") table.remove(t, i + 1) end
    return l
end
local function array(t) return { get_elements = function() return t end } end
local function v3(x, y, z) return { x = x, y = y, z = z } end
Vector3f = { new = v3 }
Vector4f = { new = function(x, y, z, w) return { x = x, y = y, z = z, w = w } end }
Vector2f = { new = function(x, y) return { x = x, y = y } end }

---------------------------------------------------------------- the game
local ENUM = { am_9mm = 100, herb = 200, wp_pistol = 500, wp_knife = 600, grenade = 700, gem = 900, gem2 = 901, token = 50, key = 51, charm = 1400, charm2 = 1401, charm3 = 1402, unused = 999, Invalid = -1 }
EFFECT, EFFECT_VALUE = 800100, -30.0
CAPTIONS = { ["caption 100"] = "Common <ICON FIRE>\r\nammo.", ["caption 1400"] = "<REF wrong>", CH_Mes_Main_StatusEffectID_00_080_010_0 = "{0}% off repairs.",
    CH_Mes_Main_StatusEffectID_00_015_000_0 = "+{0}% bolts.", CH_Mes_Main_StatusEffectID_00_020_000_0 = "{0} gunpowder." }
local NAMES = { [100] = "Handgun Ammo", [200] = "Green Herb", [500] = "SG-09 R", [600] = "Combat Knife", [700] = "Hand Grenade",
    [50] = "Silver Token", [51] = "Old Key", [1400] = "Chicken", [1401] = "Striker", [1402] = "Zealot", [900] = "Ruby", [901] = "Ruby", [999] = "#Rejected# x" }
local function item_type(id) return id == 124001600 and 14 or id // 100 == 9 and 9 or id // 100 end
local function hitpoint(now, max)
    local hp = obj("chainsaw.HitPoint", { now = now, max = max })
    hp.m.get_CurrentHitPoint = function() return hp.f.now end
    hp.m.get_DefaultHitPoint = function() return hp.f.max end
    hp.m.get_NoDeath = function() return hp.f.no_death or false end
    hp.m.get_Invincible = function() return hp.f.invincible or false end
    hp.m.get_NoDamage = function() return hp.f.no_damage or false end
    hp.m.get_Immortal = function() return hp.f.immortal or false end
    hp.m["resetHitPoint()"] = function() hp.f.now = hp.f.max end
    return hp
end
local function at(name, p, extra)
    local go = obj(name, {}, { get_Valid = true, get_Draw = true })
    local transform = obj(name .. " transform", {}, { get_Position = function() return p end, get_GameObject = go })
    transform.m.get_Root = transform
    go.m.get_Transform = transform
    for k, v in pairs(extra or {}) do go.m[k] = v end
    return go, transform
end
local function context(kind, id, hp, body, head, updater)
    return obj(kind, {}, { get_Valid = true, get_KindID = id, get_HitPoint = hp, get_BodyGameObject = body, get_HeadGameObject = head,
        get_HeadUpdater = updater, get_ID = "id " .. id })
end

local LOADED, FULL = 5, false
local function thing(id, count, max)
    local it = obj("item", { count = count, durability = 80 }, {}, { ["chainsaw.Item"] = true })
    it.m.get_ItemId, it.m.get_StackMax = id, max
    it.m.get_CurrentItemCount = function() return it.f.count end
    it.m.get_CurrentDurability = function() return it.f.durability end
    it.m.setItemCount = function(n) it.f.count = n end
    return it
end
local pistol = thing(500, 1, 1)
pistol.m.get_CurrentAmmoCount = function() return LOADED end
pistol.m.get_CurrentTacticalAmmoCount = 0
pistol.m.get_CurrentAmmoMax = 10
pistol.m.get_IsBulletFull = function() return FULL end
pistol.m.setAmmoCount = function(n) LOADED = n end
pistol.m.get_WeaponId, pistol.m.get_ID, pistol.m.onCustomized = 4000, "pistol guid", function() CUSTOMIZED = (CUSTOMIZED or 0) + 1 end
-- Upgrades: category -> { level, max }. 7 is a repair, 15 the exclusive one.
local LEVELS = { [0] = { 1, 5 }, [2] = { 0, 3 }, [7] = { 0, 1 }, [15] = { 0, 1 } }
local function level_list(kind, first, ids)
    local entries = {}
    for i, id in ipairs(ids) do
        entries[i] = obj("level", { ["_" .. kind .. "CustomCategory"] = id - first, _NowLevel = 0 })
        local get = entries[i].get_field
        entries[i].get_field = function(self, n) if n == "_NowLevel" then return LEVELS[id][1] end return get(self, n) end
    end
    return list(entries)
end
pistol.m.get_CustomLevelInWeapon = obj("levels", { _CommonLevelInWeapon = level_list("Common", 0, { 0, 2 }),
    _IndividualLevelInWeapon = level_list("Individual", 3, { 7 }), _LimitBreakLevelInWeapon = level_list("LimitBreak", 15, { 15 }) })
local ammo = thing(100, 7, 50)
local HELD, SIZE = pistol, 0
-- What the game hands out is a copy: changing it does nothing in the game, so here it raises.
local function copy_of(it)
    if not it then return nil end
    local copy = obj("copy of an item", {}, {})
    copy.id = it.addr
    for k, v in pairs(it.m) do copy.m[k] = v end
    for _, n in ipairs { "setItemCount", "setAmmoCount", "onCustomized" } do copy.m[n] = function() error("changed a copy: " .. n) end end
    return copy
end
local inventory = obj("inventory", { _InventoryItems = list { obj("slot", {}, { get_Item = ammo }), obj("slot", {}, { get_Item = pistol }) } },
    { updateReloadInfos = function() RELOAD_INFOS = (RELOAD_INFOS or 0) + 1 end })
local case = obj("case", {}, { get__CsInventory = inventory,
    get_CurrInventorySize = function() return SIZE end, changeSize = function(n, check) assert(check == true) SIZE = n return true end,
    customize = function(id, changes)
        assert(id == "pistol guid")
        for i = 0, changes.m.get_Count() - 1 do
            local c = changes.m.get_Item(i)
            APPLIED = (APPLIED or "") .. c.f.CustomCategory .. ":" .. c.f.NowLevel .. ">" .. c.f.ApplyLevel .. " "
            LEVELS[c.f.CustomCategory][1] = c.f.ApplyLevel
        end
        if BROKEN then error("caught (...) exception", 0) end
        return true
    end, setLimitBreakCustomPattern = function(id, n) assert(id == "pistol guid") PAID = n end })
local equipment = obj("equipment", {}, { getEquipWeaponItem = function() return copy_of(HELD) end, updateGunAmmo = NIL, get_InventoryController = case })
equipment.m.getEquipWeapon = function() return MYGUN end
local other_equipment = obj("other equipment")
local gun = obj("gun", {}, { get_OwnerEquipment = equipment }, { ["chainsaw.Gun"] = true })
MYGUN = gun
gun.f._CurrentReticleFitPoint, gun.f._IsReticleFitting, gun.m.get_WeaponID = 20.0, false, 4000
local life = obj("life", { _Type = 2, _Distance = 50.0 })
local bullet_data = obj("bullet data", {}, { get_ShellInfoUserData = obj("shell info", {}, { get_LifeInfo = life }) }, { ["chainsaw.BulletShellGeneratorUserData"] = true })
gun.m.get_ShellGenerator = obj("generator", {}, { get_UserData = bullet_data })
local enemy_gun = obj("enemy gun", {}, { get_OwnerEquipment = other_equipment })

local POS, PARTNERPOS = v3(1, 2, 3), nil
local PRESSED = nil
local command = obj("command", {}, { ["setValue(System.UInt32)"] = function(n) PRESSED = (PRESSED or "") .. n .. " " end })
local my_hp, ashley_hp, enemy_hp = hitpoint(500, 1000), hitpoint(300, 600), hitpoint(100, 100)
local my_head = at("my head", v3(1, 3, 3))
local my_body = at("my body", v3(1, 2, 3), { set_TimeScale = function(n) MYTIME = n end })
local head = obj("chainsaw.PlayerHeadUpdater", {}, { get_Equipment = equipment, get_Command = command, addMaxHitPoint = function(n) MAXUP = n end })
local me = context("me", 100000, my_hp, my_body, my_head, head)
local EVENT, AIMING, RETICLE, PLAYING, WITH = false, false, false, false, false
me.m.get_Position, me.m.get_Rotation = function() return POS end, "ROT"
me.m["setTransform(via.vec3, via.Quaternion)"] = function(p, r) assert(r == "ROT") POS = p end
me.m.get_IsEventLocked = function() return EVENT end
me.m.get_IsHolding = function() return AIMING end
me.m.get_IsReticleDisp = function() return RETICLE end
local ashley_body = at("ashley body", v3(5, 0, 5))
local ashley = context("ashley", 380000, ashley_hp, ashley_body, NIL, NIL)
ashley.m.get_HeadGameObject = function() end
ashley.m["setTransform(via.vec3, via.Quaternion)"] = function(p) PARTNERPOS = p end
local function joint(name, y) return obj("joint", {}, { get_Name = name, get_Position = v3(0, y, -5) }) end
local HERE, ETS = true, nil
local enemy_go, enemy_at = at("enemy body", v3(0, 0, -5), { get_Valid = function() return HERE end, set_TimeScale = function(n) ETS = n end, get_TimeScale = function() return ETS or -1.0 end })
enemy_at.m.get_Joints = array { joint("Head", 1.8), joint("Spine_2", 1.2) }
local enemy_head = at("enemy head", v3(0, 0, -5))
local ganado = context("ganado", 200000, enemy_hp, enemy_go, enemy_head, NIL)
local motion_rate = obj("rate", { rate = 1.0 }) motion_rate.m.get_DamageRate = function() return motion_rate.f.rate end
ganado.m.get_BodyUpdater = obj("enemy body updater", {}, { get_MotionDamageRate = motion_rate }, { ["chainsaw.EnemyBodyUpdater"] = true })
local ganado_head = obj("enemy head updater", { revival = 0, parasiteState = 0 }, {}, { ["chainsaw.Ch1c0HeadUpdaterCommon"] = true })
ganado_head.m.get_CurrentRevivalState = function() return ganado_head.f.revival end
ganado.m.get_HeadUpdater = ganado_head
local ganado_spawn = obj("spawn param", { spared = false }, {}, { ["chainsaw.EnemySpawnParam"] = true })
ganado_spawn.m.isConditionEnableNoDamageCtrlFlag = function() return ganado_spawn.f.spared end
ganado.m.get_CharacterSpawnParam = ganado_spawn
local chicken = context("chicken", 81000, hitpoint(1, 1), (at("chicken", v3(0, 0, -4))), NIL, NIL)
local view_camera = obj("chainsaw.PlayerCameraController", { yaw = 0.5, pitch = 0.0 })
view_camera.m.get_Yaw = function() return view_camera.f.yaw end
view_camera.m.get_Pitch = function() return view_camera.f.pitch end
view_camera.m.setYawPitch = function(y, p) view_camera.f.yaw, view_camera.f.pitch = y, p end
local MONEY, SPINELS = 1000, 3
local OWNED, FITTED = {}, {}
local unique = obj("unique", {}, { ["existsItem(chainsaw.ItemID)"] = function(id) return OWNED[id] == true end })
local controllers = obj("controllers", { InventoryController = case, KeyItemInventoryController = "keys", TreasureInventoryController = "treasures",
    UniqueInventoryController = unique }, { isValid = true })
local TRAPS = {}
local scene = obj("scene", {}, { set_TimeScale = function(n) TS = n end,
    ["findComponents(System.Type)"] = function(t) return { get_elements = function() return TRAPS[t] or {} end } end })
local S = {
    ["chainsaw.CharacterManager"] = obj("characters", {}, { ["getPlayerContextRef()"] = function() return PLAYING and me or nil end,
        ["getPartnerContextRef()"] = function() return WITH and ashley or nil end, get_EnemyContextList = list { ganado, chicken } }),
    ["chainsaw.CameraSystem"] = obj("cameras", {}, { get_IsEventCamera = false,
        get_MainCameraController = obj("main camera", {}, { get_BusyCameraController = view_camera }) }),
    ["chainsaw.GuiManager"] = obj("gui", {}, { get_IsPlayingEvent = false }),
    ["chainsaw.AttacheCaseManager"] = obj("cases", {}, { get_IsAttacheCaseBusy = function() return CASE_BUSY end }),
    ["share.PauseManager"] = obj("pause", {}, { ["isPaused()"] = function() return PAUSED end }),
    ["chainsaw.ArmouryManager"] = obj("armoury", {}, { get_FlowController = obj("flow", {}, { get_CurrPhase = 0, open = function(p) OPENED = p return true end }) }),
    ["chainsaw.CharmManager"] = obj("charms", {}, { checkEquipCharm = function(id) return FITTED[id] == true end }),
    ["chainsaw.StatusEffectManager"] = obj("effects", {}, { getItemEffects = function() return EFFECT and list { EFFECT } end,
        ["getStatusEffectValue(chainsaw.ItemID, chainsaw.StatusEffectID)"] = function(id, e) assert(id >= 1400 and id <= 1402 and e == EFFECT) return EFFECT_VALUE end }),
    ["chainsaw.ItemManager"] = obj("items", {}, { get_ItemMessageManager = obj("messages", {}, { getItemNameMsgId = function(id) return id end, getItemCaptionMsgId = function(id) return "caption " .. id end }) }),
    ["chainsaw.InventoryManager"] = obj("inventory", {}, { get_CurrPTAS = function() return MONEY end, addPTAS = function(n, b) assert(b == false) MONEY = MONEY + n end }),
    ["chainsaw.InGameShopManager"] = obj("shop", {}, { get_CurrSpinelCount = function() return SPINELS end, addSpinelCount = function(n) SPINELS = SPINELS + n end }),
}
local POINTS, RECORDS = 500, {}
for i, open in ipairs { true, false, false, false, false } do -- the last two are no challenges
    local record = obj("record", { open = open }, { get_RecordID = ({ [4] = 104, [5] = 200 })[i] or i })
    record.m.get_IsUnlock = function() return record.f.open end
    RECORDS[i] = record
end
S["chainsaw.GameRecordManager"] = obj("records", { GameRecordDataList = { get_elements = function() return RECORDS end } }, {
    getExPoint = function() return POINTS end, addExPoint = function(n) assert(math.type(n) == "integer") POINTS = POINTS + n end,
    ignoreRecordID = function(id) assert(id < 200) return id == 0 or id >= 104 end, ignoreRecordIDCp1011 = function(id) assert(id >= 200) return id == 200 end,
    unlockRecord = function(id) assert(id ~= 0 and id ~= 104 and id ~= 200, "not a challenge") if id ~= 3 then RECORDS[id].f.open = true end return true end }) -- 3: of the other campaign
S["chainsaw.WeaponCustomManager"] = obj("custom", {}, { getCriticalRate_Normal = -1.0, getThroughNum_Normal = -1,
    ["getMaxCustomLevel(chainsaw.WeaponID, chainsaw.CommonCustomCategory)"] = function(weapon, c) assert(weapon == 4000) return LEVELS[c][2] end,
    ["getMaxCustomLevel(chainsaw.WeaponID, chainsaw.LimitBreakCustomCategory)"] = function(_, c) return LEVELS[15 + c][2] end })
GIVEN, ROOM = {}, 1000
local statics = {
    get_MessageLanguage = function() return LANGUAGE end,
    createCustomParamHolder = function(item)
        assert(item == pistol, "needs the real item")
        local params = { obj("param", {}, { get_IsValid = true }), obj("param", {}, { get_IsValid = false }), obj("param", {}, { get_IsValid = true }),
            obj("param", {}, { get_IsValid = true }) }
        return obj("holder", { _Params = removable(params), params = params })
    end,
    generateCustomApplyInfos = function(holder)
        local out = {}
        for i, p in ipairs(holder.f.params) do
            if not p.m.get_IsValid then return nil end
            out[i] = obj("change", { CustomCategory = 99, NowLevel = 0, ApplyLevel = 0 })
        end
        return removable(out)
    end,
    get_CurrentScene = function() return scene end,
    getItemType = item_type,
    isToken = function(id) return id == 50 end, isCharm = function(id) return id >= 1400 and id <= 1402 end, isAttacheCaseSkin = function() return false end,
    ["get(System.Guid)"] = function(id) return NAMES[id] or CAPTIONS[id] end,
    ["getGuidByName(System.String)"] = function(n) return n end,
    ["getInventoryControllers(chainsaw.ContextID)"] = function(id) assert(id == "id 100000") return controllers end,
    generateItem = function(id, n, durability, ammo_id, rounds, change)
        assert(durability == -1 and ammo_id == -1 and rounds == 0 and change == false)
        local new = thing(id, n, ({ [50] = 99, [100] = 50, [700] = 5 })[id] or 1)
        if id == 500 then new.m.get_CurrentAmmoMax, new.m.setAmmoCount = 10, function(r) LOADED = r end end -- only weapons have these
        return new
    end,
    enableAddAppropriateInventory = function(it, a, b, c, d) assert(a == case and b == "keys" and c == "treasures" and d == unique) return it.f.count <= ROOM end,
    addAppropriateInventory = function(it) ROOM = ROOM - it.f.count GIVEN[#GIVEN + 1] = it.m.get_ItemId .. "x" .. it.f.count return obj("result") end,
}

---------------------------------------------------------------- REFramework
local rays = {}
local query = obj("query", {}, { clearOptions = NIL, enableAllHits = NIL, enableNearSort = NIL, set_FilterInfo = function(f) FILTER = f end,
    ["setRay(via.vec3, via.vec3)"] = function(a, b) RAY = { a, b } end })
local result = obj("result", {}, { clear = NIL, get_NumContactPoints = function() return #(rays[FILTER] or {}) end,
    getContactCollidable = function(i) return rays[FILTER][i + 1] end,
    getContactPoint = function() return obj("point", { Position = v3(0, 1, -5) }) end })
local function to_int(v) return type(v) == "table" and v.addr or v end
sdk = {
    PreHookResult = { SKIP_ORIGINAL = "skip" },
    get_managed_singleton = function(n) return S[n] end,
    typeof = function(n) return n end,
    to_ptr = function(x) assert(math.type(x) == "integer", "to_ptr needs an integer") return x end,
    to_int64 = to_int, to_float = function(x) return x end,
    float_to_ptr = function(x) assert(math.type(x) == "float", "float_to_ptr needs a float") return x end,
    to_valuetype = function(p, t)
        assert(t == "via.vec3" or t == "via.Quaternion")
        local copy = obj("copy") copy.floats = {}
        for k, v in pairs(ptr[p].floats) do copy.floats[k] = v end
        function copy:read_float(at) return self.floats[at] end
        function copy:address() return self.addr end
        return copy
    end,
    to_managed_object = function(a) return ptr[to_int(a)] end,
    create_instance = function(t)
        if t:find("OpenParam") then return obj("open param", { User = NIL, Info = NIL, StartState = -1, StartType = -1 }, { [".ctor"] = function() end }) end
        return t:find("Query") and query or result
    end,
    get_primary_camera = function() return obj("cam", {}, { get_FOV = 60.0,
        get_WorldMatrix = { [2] = v3(0, 0, 1), [3] = v3(0, 1, 0) } }) end,
    find_type_definition = function(t)
        return {
            get_field = function(_, f) return { get_data = function() return f end } end,
            get_fields = function()
                assert(t == "chainsaw.ItemID")
                local out = { { get_name = function() return "value__" end, is_static = function() return false end } }
                for name, id in pairs(ENUM) do
                    out[#out + 1] = { get_name = function() return name end, is_static = function() return true end, get_data = function() return id end }
                end
                return out
            end,
            get_method = function(_, m)
                return { t = t, m = m, call = function(_, _, ...)
                    if m:find("^castRay") then return end
                    return (statics[m] or error("mock: no static " .. m))(...)
                end }
            end,
        }
    end,
    hook = function(m, pre, post) HOOKED = (HOOKED or "") .. m.t .. "::" .. m.m .. "\n" hooks[m.t .. "." .. m.m] = { pre, post } end,
}
local storage
thread = { get_hook_storage = function() return storage end, get_id = function() return 1 end }
-- Runs a hooked method as the game would. original(args) returns its result.
local function fire(name, args, original)
    local h = hooks[name]
    if not h then error("not hooked: " .. name) end
    local before = storage
    storage = {}
    local mine = storage
    local skip = h[1] and h[1](args)
    local ret = "skipped"
    if skip ~= "skip" and original then ret = original(args) end
    storage = mine
    if h[2] then ret = h[2](ret) end
    storage = before
    return ret, skip == "skip"
end
json = { load_file = function() return CFG end, dump_file = function(_, c) saved = c end }
log = { info = function() end, error = function(m) ERR = m end }
local DRAW = true
reframework = { get_game_name = function() return "re4" end, is_drawing_ui = function() return DRAW end,
    is_key_down = function(_, k) return KEYS[k] == true end, get_first_key_down = function() return (next(KEYS)) end }
re = setmetatable({}, { __index = function(_, n)
    return function(a, b)
        local f, old = b or a, cbs[n]
        cbs[n] = old and function() old() f() end or f
    end
end })
local function xy(x, y) return function() return { x = x, y = y } end end
local function changed(set, l, v)
    if set[l] ~= nil then return true, set[l] end
    return false, v
end
local canvas = setmetatable({}, { __index = function(_, n)
    return function(_, ...) for i = 1, select("#", ...) do assert(select(i, ...) ~= nil, n) end end
end })
local depth = 0
MENU, TIPS, HOVER = {}, {}, false
imgui = {
    ImGuiStyleVar = { Alpha = 0, FramePadding = 11 }, get_window_size = xy(100000, 1000), get_window_pos = xy(0, 0),
    get_cursor_pos = xy(0, 0), get_cursor_screen_pos = xy(0, 0), get_display_size = xy(1920, 1080),
    get_scroll_max_y = function() return 0 end, calc_text_size = function(s) return { x = #s * 8, y = 16 } end,
    text = function(s) assert(type(s) == "string") labels[s] = true end,
    text_colored = function(s) assert(type(s) == "string") labels[s] = true end,
    tree_node = function() return true end,
    button = function(l) labels[l] = true return l == NAV or CLICK[l] == true end,
    invisible_button = function(l) return l == NAV or CLICK[l] == true end,
    checkbox = function(l, v) assert(type(v) == "boolean", l) labels[l] = true return changed(CHECK, l, v) end,
    slider_float = function(l, v) assert(math.type(v) == "float", l) return changed(SLIDE, l, v) end,
    slider_int = function(l, v) assert(math.type(v) == "integer", l) labels[l] = true return changed(SLIDE, l, v) end,
    combo = function(l, v, t) assert(t[v], l .. " index") labels[l] = t PICKED[l] = v return changed(PICK, l, v) end,
    color_edit3 = function(l, v) return changed(PICK, l, v) end,
    is_item_hovered = function() return HOVER end, set_tooltip = function(s) assert(type(s) == "string") TIPS[s] = true end,
    open_popup = function(id) POPUP = id end, begin_popup = function(id) if id == POPUP then depth = depth + 1 return true end return false end,
    end_popup = function() depth = depth - 1 end, close_current_popup = function() POPUP = nil end,
    menu_item = function(l) MENU[#MENU + 1] = l return l == CHOOSE end,
    begin_window = function() depth = depth + 1 end, end_window = function() depth = depth - 1 end,
    begin_group = function() depth = depth + 1 end, end_group = function() depth = depth - 1 end,
    begin_child_window = function(id, size) depth = depth + 1 if id:find("^picker") then LIST_H = size[2] end end, end_child_window = function() depth = depth - 1 end,
    push_style_color = function(slot) assert(slot < 33) depth = depth + 1 end,
    pop_style_color = function(n) depth = depth - n end,
    push_style_var = function() depth = depth + 1 end, pop_style_var = function(n) depth = depth - n end,
}
for _, n in ipairs { "same_line", "spacing", "set_cursor_screen_pos", "set_next_item_width", "set_next_window_size",
    "set_next_window_pos", "tree_pop" } do imgui[n] = function() end end

-- A language without texts, which notes what is looked up: run_tests.py compares that with the translations.
SEEN, LANGUAGE = {}, 12
package.loaded["re4_trainer.lang.zh_tw"] = setmetatable({}, { __index = function(_, text) SEEN[text] = true end })
CFG = { damage_taken = "bad", no_such_setting = true, keys = { heal = 0x66, nonsense = 5 } }
-- As REFramework does before 2026-10-10: only while a script starts are the files next to it found. Its require puts
-- package.path back before every call, so that a script cannot change it.
do
    local path, real = package.path, require
    local starting = path .. ";" .. SCRIPT:gsub("[^/]+$", "") .. "?.lua"
    local now = starting
    function require(name)
        package.path = now
        if name == "re4_trainer.lang.pl" then error("damaged file") end -- one bad file must not stop the others
        return real(name)
    end
    dofile(SCRIPT)
    now, package.path = path, path
end
eq(saved.damage_taken, 1.0, "wrong setting type ignored")
eq(saved.no_such_setting, nil, "unknown setting ignored")
local T = 0
os.clock = function() T = T + 1 return T end
local function tick() cbs.on_pre_application_entry() end
local PAGES = { "Player", "Combat", "Weapons", "ESP and aimbot", "Teleport", "Items", "World", "Money and shop", "Unlocks and ranking", "Mercenaries", "Hotkeys", "Status" }
local function ui()
    labels = {}
    cbs.on_draw_ui()
    for _, p in ipairs(PAGES) do NAV = p .. "##nav" cbs.on_frame() end
    NAV = nil
    assert(depth == 0, "imgui left open: " .. depth)
end
local function set(l, v)
    ui() assert(labels[l], "no such switch: " .. l)
    CHECK = { [l] = v } ui() CHECK = {}
end
local function click(l)
    ui() assert(labels[l], "no such button: " .. l)
    CLICK = { [l] = true } ui() CLICK = {} tick()
end
local function slide(l, v) SLIDE = { ["##" .. l] = v } ui() SLIDE = {} tick() end
local function tap(k) KEYS = { [k] = true } cbs.on_frame() cbs.on_frame() KEYS = {} cbs.on_frame() end
local function gives(v) return function() return v end end

local function clean(w) eq(ERR, nil, w) end

---------------------------------------------------------------- menu
tick() ui() clean("no player: no errors") eq(next(SEEN), nil, "no translation on the stable REFramework")
imgui.push_font_size, imgui.pop_font_size = function() depth = depth + 1 end, function() depth = depth - 1 end
PLAYING = true tick() ui() clean("in game: no errors")
imgui.get_window_draw_list = function() return canvas end
imgui.item_size = function() end
ui() ui() clean("drawn menu: no errors")
imgui.get_window_draw_list = nil

---------------------------------------------------------------- health
local function hit(go, amount)
    local info = obj("hit", { damage = amount })
    info.m.get_Damage = function() return info.f.damage end
    info.m.set_Damage = function(n) assert(math.type(n) == "integer") info.f.damage = n end
    local target = obj("hit controller", {}, { get_DamageOwner = function() return go end, get_GameObject = go })
    fire("chainsaw.HitManager.calcInfo", { 0, 0, info.addr, 0, target.addr }, function() return 0 end)
    return info.f.damage
end
WITH = true tick()
eq(hit(my_head, 100), 100, "damage as usual") slide("damage_taken", 0.25) eq(hit(my_head, 100), 25, "a quarter of the damage")
eq(hit(enemy_head, 100), 100, "not for enemies") eq(hit(ashley_body, 100), 100, "nor for the partner")
set("God mode", true) eq(hit(my_body, 100), 0, "god mode") eq(hit(ashley_body, 100), 100, "not for the partner")
local AD = "chainsaw.HitPoint.addDamage"
local r, skipped = fire(AD, { 0, my_hp.addr, 5 }) eq(skipped, true, "fire costs nothing")
r, skipped = fire(AD, { 0, ashley_hp.addr, 5 }) eq(skipped, false, "partner burns")
set("Protect your partner", true) eq(hit(ashley_body, 100), 0, "partner protected")
r, skipped = fire(AD, { 0, ashley_hp.addr, 5 }) eq(skipped, true, "partner does not burn")
r, skipped = fire(AD, { 0, enemy_hp.addr, 5 }) eq(skipped, false, "enemies burn")
set("God mode", false) set("Protect your partner", false) slide("damage_taken", 1.0)
slide("damage_dealt", 3.0) eq(hit(enemy_go, 10), 30, "three times the damage") eq(hit(at("barrel", v3(0, 0, 0)), 10), 10, "objects as usual")
set("One-hit kills", true) eq(hit(enemy_head, 1), 999999, "one-hit kill") eq(hit(enemy_head, 0), 0, "a harmless hit stays harmless")
eq(hit(my_head, 100), 100, "one-hit kills: not for the player") set("One-hit kills", false) slide("damage_dealt", 1.0)
local function invincible(go) return fire("chainsaw.HitController.get_Invincible", { 0, obj("hc", {}, { get_DamageOwner = go }).addr }, gives(0)) end
eq(invincible(my_head), 0, "hits count") set("Ignore hits", true) eq(invincible(my_head), 1, "hits ignored") eq(invincible(enemy_head), 0, "enemies can be hit") set("Ignore hits", false)
do -- blocking and dodging
    local function side(name, log)
        local i = obj(name, { on = false, accepting = false, reserve = false })
        i.m.get_RequestEnable = function() return i.f.on end
        i.m.set_RequestEnable = function(v) i.f.on = v end
        i.m.get_Accepting = function() return i.f.accepting end
        i.m.get_RequestReserve = function() return i.f.reserve end
        i.m.addTarget = function(a) assert(a.kind == "attack") i.f.on = true if i.f.accepting and a.f.ActTiming then log.done = (log.done or "") .. name end end
        return i
    end
    -- seen: the game's own checks let the attack through. able: a press is allowed.
    local function attack(button, now, seen, able, before)
        local log = {}
        local parry, avoid = side("parry", log), side("avoid", log)
        parry.f.on, avoid.f.on = before or false, before or false
        local function press(i) return function() i.f.reserve = able end end
        local function accept(i) return function() i.f.reserve, i.f.accepting = false, true end end
        local signs = obj("signs", {}, { get_ParryInfo = parry, get_AvoidInfo = avoid, requestReserveParry = press(parry), requestReserveAvoid = press(avoid),
            updateParryRequest = accept(parry), updateAvoidRequest = accept(avoid) })
        local a = obj("attack", { ActTiming = now, ButtonType = button })
        local i = button == 1 and avoid or parry
        fire("chainsaw.PlayerHeadActionSign.onHitActionSign", { 0, signs.addr, a.addr }, function() if seen then i.m.addTarget(a) end return 0 end)
        return log.done, i.f.on
    end
    eq(attack(0, true, true, true), nil, "no block by itself") set("Auto block", true)
    eq(attack(0, true, true, true), "parry", "auto block") eq(attack(1, true, true, true), nil, "auto block does not dodge")
    eq(attack(0, false, true, true), nil, "not too early") eq(attack(0, true, true, false), nil, "not without a knife")
    local done, on = attack(0, true, false, true, true) eq(done, nil, "not from behind") eq(on, true, "another attack stays noted")
    set("Auto block", false) set("Auto dodge", true)
    eq(attack(1, true, true, true), "avoid", "auto dodge") eq(attack(0, true, true, true), nil, "auto dodge does not block")
    set("Auto dodge", false) clean("blocking: no errors")
end
click("Heal") eq(my_hp.f.now, 1000, "heal") eq(ashley_hp.f.now, 600, "partner healed") click("+100 max health") eq(MAXUP, 100, "max health")
-- The game sets the time of a body at the end of this.
local function body_time(go)
    local result
    local old = go.m.set_TimeScale go.m.set_TimeScale = function(n) result = n end
    fire("chainsaw.CharacterBodyUpdater.update", { 0, obj("updater", {}, { get_GameObject = go }) }, function() result = -1.0 return 0 end)
    go.m.set_TimeScale = old
    return result
end
slide("move_speed", 2.0) eq(body_time(my_body), 2.0, "double speed") EVENT = true eq(body_time(my_body), -1.0, "normal in events") EVENT = false eq(body_time(my_body), 2.0, "and back")
slide("move_speed", 1.0) eq(body_time(my_body), -1.0, "normal speed")
slide("game_speed", 0.5) eq(TS, 0.5, "slow motion") slide("game_speed", 1.0) eq(TS, 1.0, "normal time")

---------------------------------------------------------------- ammo and items
local INV = "chainsaw.gui.inventory.CsInventory."
eq(fire("chainsaw.WeaponItem.get_IsBulletFull", {}, gives(0)), 0, "ammo counts") set("No reload", true)
eq(fire("chainsaw.WeaponItem.get_IsBulletFull", {}, gives(0)), 1, "no reload") set("No reload", false)
local function reload() local cost fire(INV .. "reload", { 0, 0, 0, 5, 0, 0 }, function(a) cost = a[5] return 1 end) return cost end
local function counter() local a = { 0, 0, 3, 10, 0, 0, 500 } fire("chainsaw.gui.RemainingBulletSlotGui.setAmmoColorPanel", a, function() end) return a[5] .. a[6] .. a[7] end
local function slot(sum) local a = { 0, 0, 3, 10, sum, 0, 0, 0, 500 } fire("chainsaw.gui.WeaponShortcutHudSlotGui.SlotGui.AmmoGui.draw", a, function() end) return a[6] .. a[7] .. a[8] .. a[9] end
eq(counter() .. slot(40), "00500000500", "counter: reserve as it is") set("Reloading is free", true)
eq(counter(), "01500", "counter: infinite reserve") eq(slot(40), "001500", "quick slot: infinite reserve") eq(slot(0xFFFFFFFF), "000500", "quick slot: thrown weapons have none")
set("Reloading is free", false) eq(reload(), 0, "reload costs ammo") set("Reloading is free", true) eq(reload(), 1, "free reload")
local function may_reload() local cost fire(INV .. "enableReloadItem", { 0, 0, 0, 0, 0, 0 }, function(a) cost = a[4] return 1 end) return cost end
eq(may_reload(), 1, "free reload: without any ammo") set("Reloading is free", false) eq(may_reload(), 0, "reload needs ammo")
local WEAPON, HERB, REDUCE = INV .. "use(chainsaw.EquipType, System.Int32, System.Int32)",
    INV .. "use(chainsaw.InventorySlotType, chainsaw.CsSlotIndex, System.Int32)", INV .. "reduce(System.Guid, System.Int32)"
local grenade = thing(700, 3, 5)
local function set_count(it, n) fire("chainsaw.Item.setItemCount", { 0, it.addr, n }, function(a) it.f.count = a[3] return 0 end) end
local function set_durability(it, n) fire("chainsaw.Item.setDurability", { 0, it.addr, n }, function(a) it.f.durability = a[3] return 0 end) end
local function throw() fire(WEAPON, {}, function() set_count(grenade, grenade.f.count - 1) return 1 end) return grenade.f.count end
local function stab() fire(WEAPON, {}, function() set_durability(pistol, pistol.f.durability - 5) return 1 end) return pistol.f.durability end
eq(throw(), 2, "grenade used") eq(stab(), 75, "knife wears") r, skipped = fire(HERB, {}, gives(1)) eq(skipped, false, "herb used")
set("Unlimited items", true) eq(throw(), 2, "grenade kept") r, skipped = fire(HERB, {}, gives(0)) eq(skipped, true, "herb kept") eq(r, 1, "herb: success")
r, skipped = fire(REDUCE, {}, gives(1)) eq(skipped, false, "selling as usual")
fire(INV .. "craft", {}, function() r, skipped = fire(REDUCE, {}, gives(0)) return 1 end) eq(skipped, true, "materials kept") eq(r, 1, "materials: success")
r, skipped = fire(REDUCE, {}, gives(1)) eq(skipped, false, "selling as usual after crafting")
set_count(grenade, 1) eq(grenade.f.count, 1, "outside of use: lowered") fire(WEAPON, {}, function() set_count(grenade, 4) return 1 end) eq(grenade.f.count, 4, "raised")
eq(stab(), 70, "knife still wears") set("Unbreakable knives and armor", true) eq(stab(), 70, "unbreakable") set_durability(pistol, 1) eq(pistol.f.durability, 1, "only while used")
local worn fire("chainsaw.UniqueInventory.useDurability", { 0, 0, 0, 30 }, function(a) worn = a[4] return 0 end) eq(worn, 0, "armor") set("Unlimited items", false)
click("Fill##clip") eq(LOADED, 10, "fill clip") eq(RELOAD_INFOS, 1, "reload info updated") LOADED = 3 click("+1##clip") eq(LOADED, 4, "+1") click("+10##clip") eq(LOADED, 10, "not past the clip")
HELD = nil click("Fill##clip") clean("no gun: no errors") HELD = pistol

---------------------------------------------------------------- handling
for _, t in ipairs { { "get_ReloadSpeedRate", "reload_speed" }, { "get_PumpActionRapidSpeed", "fire_rate" } } do
    local name = "chainsaw.Gun." .. t[1]
    eq(fire(name, { 0, gun }, gives(1.5)), 1.5, t[1] .. " as usual") slide(t[2], 2.0) eq(fire(name, { 0, gun }, gives(1.5)), 3.0, t[1] .. " doubled")
    eq(fire(name, { 0, enemy_gun }, gives(1.5)), 1.5, t[1] .. " not for others") slide(t[2], 1.0)
end
do
    local speed
    local layer = obj("layer", {}, { set_Speed = function(n) speed = n end })
    local arg = obj("arg", {}, { get_HandleID = 2 })
    local function action(who) return obj("rapid", { _Head = who, _Motion = obj("motion", {}, { getLayer = function(n) assert(n == 2) return layer end }) }) end
    local mine, RAPID = action(head), "chainsaw.WeaponBehaviorTreeAction_Rapid."
    local function run(what, a) fire(RAPID .. what, { 0, a, arg }, gives(0)) end
    run("update", mine) run("end", mine) eq(speed, nil, "firing animation left alone")
    slide("fire_rate", 2.0) run("update", mine) eq(speed, 2.0, "faster firing") run("end", mine) eq(speed, 1.0, "normal after the shot")
    speed = nil run("update", action(enemy_gun)) eq(speed, nil, "not for others")
    run("update", mine) slide("fire_rate", 1.0) run("update", mine) eq(speed, 1.0, "back to normal within a burst")
end
local RR = "chainsaw.WeaponCustomManager.getRandomRadius_Normal"
eq(fire(RR, { 0, 0, gun }, gives(0.0)), 0.0, "spread") set("No spread", true) eq(fire(RR, { 0, 0, gun }, gives(0.0)), 0.0001, "no spread")
eq(fire(RR, { 0, 0, enemy_gun }, gives(0.0)), 0.0, "spread of others")
for _, t in ipairs { { "chainsaw.PlayerCameraController.requestRecoil", "No recoil" }, { "chainsaw.PlayerCameraController.updateHandShake", "No sway" },
    { "chainsaw.InventoryManager.reducePTAS", "Everything is free" } } do
    r, skipped = fire(t[1], {}) eq(skipped, false, t[2] .. " off") set(t[2], true) r, skipped = fire(t[1], {}) eq(skipped, true, t[2] .. " on")
end

local HSR = "chainsaw.PlayerCameraController.getHandShakeRate"
eq(fire(HSR, {}, gives(0.5)), 0.0, "no sway of the body") set("No sway", false) eq(fire(HSR, {}, gives(0.5)), 0.5, "sway of the body")
do
    local function layer(mode, name)
        local l = obj("layer", { blend = 1.0 })
        l.m.get_BlendMode, l.m.get_BlendRate = mode, function() return l.f.blend end
        l.m.set_BlendRate = function(v) l.f.blend = v end
        l.m.get_HighestWeightMotionNode = function() return name and l.f.blend > 0 and obj("node", {}, { get_MotionName = l.name or name }) or nil end
        l.m.get_MotionID, l.m.get_MotionBankID = function() return l.name and 7 or 163 end, 2000
        return l
    end
    local layers = { layer(0, "hold_loop"), layer(1, nil), layer(1, "cha0_wp4000H_0163_hold_breath_loop_add"), layer(0, "hold_breath") }
    my_body.m["getComponent(System.Type)"] = obj("motion", {}, { getLayerCount = #layers, getLayer = function(i) return layers[i + 1] end })
    local function rates() local t = {} for i, l in ipairs(layers) do t[i] = l.f.blend end return table.concat(t, " ") end
    tick() eq(rates(), "1.0 1.0 1.0 1.0", "breathing untouched")
    set("No sway", true) tick() tick() eq(rates(), "1.0 1.0 0.0 1.0", "no breathing") for _ = 1, 3 do tick() eq(layers[3].f.blend, 0.0, "stays muted") end
    layers[3].name = "damage_add" tick() eq(rates(), "1.0 1.0 1.0 1.0", "layer used for something else")
    layers[3].name = nil tick() eq(layers[3].f.blend, 0.0, "muted again")
    set("No sway", false) tick() eq(rates(), "1.0 1.0 1.0 1.0", "breathing is back")
end

do
    local SHAKE = "chainsaw.CameraShakeController.request"
    local function shot() local s fire("chainsaw.PlayerEquipment.execFire", {}, function() s = select(2, fire(SHAKE, {})) return 0 end) return s end
    eq(shot(), true, "no recoil: no shake from shots") eq(select(2, fire(SHAKE, {})), false, "other shakes stay")
    set("No recoil", false) eq(shot(), false, "shots shake the view")

    local generator = obj("generator", {}, { get_OwnerArms = gun })
    local function copied() local p, f fire("chainsaw.BulletShellGenerator.getGenerateInfo", { 0, generator }, function() p, f = gun.f._CurrentReticleFitPoint, gun.f._IsReticleFitting return 0 end) return p, f end
    eq(copied(), 20.0, "focus as it is") set("Always focused shots", true)
    local p, f = copied() eq(p, 100.0, "focused") eq(f, true, "focused: flag") eq(gun.f._CurrentReticleFitPoint, 20.0, "the gun's focus back") eq(gun.f._IsReticleFitting, false, "and its flag")
    generator.m.get_OwnerArms = enemy_gun eq(copied(), 20.0, "not for others")
    local function update(g, on) -- the game's own value comes from the method itself
        fire("chainsaw.Gun.updateReticleFitPoin", { 0, g }, function() g.f._CurrentReticleFitPoint, g.f._IsReticleFitting = 20.0, false return 0 end)
        return g.f._CurrentReticleFitPoint, g.f._IsReticleFitting
    end
    p, f = update(gun) eq(p, 100.0, "gun focused at once") eq(f, true, "its flag") eq((update(enemy_gun)), 20.0, "not the guns of others")
    set("Always focused shots", false) eq((update(gun)), 20.0, "gun focuses by itself")

    local NEED = "chainsaw.ItemCraftMaterial.getCurrentRequiredNum"
    eq(fire(NEED, {}, gives(3)), 3, "crafting needs materials") set("Craft without materials", true) eq(fire(NEED, {}, gives(3)), 0, "easy crafting") set("Craft without materials", false)
    clean("handling: no errors")
end

---------------------------------------------------------------- weapons
do
    tick() ui() assert(labels["1 / 5"] and labels["Exclusive: critical rate"], "upgrades shown") eq(labels["0 / 1"], true, "exclusive upgrade shown")
    click("+##up1_0") eq(APPLIED, "0:1>2 ", "one level up, nothing else") APPLIED = nil tick() click("-##up1_2") eq(APPLIED, nil, "not below 0")
    click("Max all##up1") eq(APPLIED, "0:2>5 2:0>3 15:0>1 ", "max all, no repair") eq(PAID, 1, "exclusive: paid") APPLIED = nil click("Stock##up1") eq(APPLIED, "0:5>0 2:3>0 15:1>0 ", "stock") eq(PAID, 0, "exclusive: gone")
    BROKEN = true tick() click("+##up1_0") eq(ERR:gsub("%d+%)$", "N)"), "[re4_trainer] action: upgrades, customize 500 (0: 0 to 1): caught (...) exception (line N)", "says what failed and where")
    BROKEN, ERR = nil, nil LEVELS[0][1] = 0 clean("upgrades: no errors")

    local CLIP, CRIT = "chainsaw.WeaponItem.get_CurrentAmmoMax", "chainsaw.WeaponCustomManager.getCriticalRate_Fit"
    eq(fire(CLIP, { 0, pistol }, gives(10)), 10, "clip as usual") slide("gun_clip", 99) eq(fire(CLIP, { 0, pistol }, gives(10)), 99, "bigger clip")
    slide("gun_critical", 50.0) eq(fire(CRIT, { 0, 0, gun }, gives(-1.0)), 50.0, "critical chance") eq(fire(CRIT, { 0, 0, enemy_gun }, gives(-1.0)), -1.0, "not for others")
    slide("gun_pierce", 9) eq(fire("chainsaw.WeaponCustomManager.getThroughNum_Normal", { 0, 0, gun }, gives(-1)), 9, "penetration")
    slide("gun_range", 200.0) slide("gun_range", 300.0) eq(life.f._Distance, 300.0, "range")
    click("Reset all guns") eq(life.f._Distance, 50.0, "reset: range") eq(fire(CLIP, { 0, pistol }, gives(10)), 10, "reset: clip")

    local function scatter() local s = obj("scatter") s.floats = { [16] = -4.0, [20] = 8.0, [24] = -2.0, [28] = 4.0 } return s end
    local center, around = scatter(), scatter()
    local setting = obj("setting", { _AroundBulletCount = 8 }, { get_CenterScatterParam = center, get_AroundScatterParam = around })
    local shell = obj("shell info", {}, { get_LifeInfo = life })
    local old = gun.m.get_ShellGenerator
    gun.m.get_ShellGenerator = obj("generator", {}, { get_UserData = obj("shotgun data", {}, { get_CenterShellInfoUserData = shell, get_AroundShellInfoUserData = shell,
        get_AroundShellSetting = setting }, { ["chainsaw.ShotgunShellGeneratorUserData"] = true }) })
    tick() slide("gun_pellets", 12) eq(setting.f._AroundBulletCount, 12, "pellets")
    slide("gun_scatter", 0.5) slide("gun_scatter", 0.25) eq(center.floats[16], -1.0, "pellet spread") eq(around.floats[28], 1.0, "not multiplied twice")
    click("Reset all guns") eq(setting.f._AroundBulletCount, 8, "reset: pellets") eq(center.floats[20], 8.0, "reset: spread")
    gun.m.get_ShellGenerator = old clean("gun in hand: no errors")
end

---------------------------------------------------------------- unlocks and ranking
do
    local rank, time = 3, 1
    local record = obj("record", {}, { get_Rank = obj("rank", {}, { set_Value = function(n) rank = n end }),
        get_GameClearTime = obj("time", {}, { set_Time = function(n) assert(math.type(n) == "integer") time = n end }) })
    local function finish() return fire("chainsaw.GameStatsManager.createCampaignClearStatsCurrent", {}, gives(record.addr)) end
    eq(finish(), record.addr, "results") eq(rank, 3, "own rank") set("Always rank S+", true) finish() eq(rank, 6, "S+") eq(time, 1, "own time")
    set("Change the clear time", true) finish() eq(time, 240 * 60000000, "clear time") set("Always rank S+", false) set("Change the clear time", false)
    local saves = 7
    local campaign = obj("campaign", {}, { set_SaveCount = function(n) saves = n end })
    local function save() fire("chainsaw.CampaignManager.addSaveCount(chainsaw.ChapterID, System.Int32)", { 0, campaign, 1, 1 }, function() saves = saves + 1 return 0 end) return saves end
    eq(save(), 8, "saves count") set("Every save is the first", true) eq(save(), 1, "first save") set("Every save is the first", false)
    local BONUS = "chainsaw.GameRecordManager.isUnlockBonus"
    eq(fire(BONUS, {}, gives(0)), 0, "extras locked") set("Everything can be bought", true) eq(fire(BONUS, {}, gives(0)), 1, "extras unlocked") set("Everything can be bought", false)
    click("+1000##points") eq(POINTS, 1500, "points")
    click("Complete all challenges") eq(RECORDS[2].f.open, false, "asks first") click("Yes, complete them") eq(RECORDS[2].f.open, true, "challenges completed") eq(RECORDS[4].f.open or RECORDS[5].f.open, false, "but no empty ones") clean("unlocks: no errors")
end

---------------------------------------------------------------- The Mercenaries
for _, t in ipairs { { "MercenariesBulletRushMultiCounter", "_RushTimer", "Mayhem never ends" }, { "MercenariesTimer", "_RemainTimer", "Time stands still" }, { "MercenariesComboCounter", "_Timer", "Combos never end" } } do
    local timer = obj("timer", { [t[2]] = 60.0 })
    local function pass_time(by) fire("chainsaw." .. t[1] .. ".update", { 0, timer }, function() timer.f[t[2]] = timer.f[t[2]] + by return 0 end) return timer.f[t[2]] end
    eq(pass_time(-1.0), 59.0, t[3] .. " off") set(t[3], true) eq(pass_time(-1.0), 59.0, t[3] .. " on") eq(pass_time(5.0), 64.0, "bonus time counts")
end
do
    local timer = obj("timer", { _RemainTimer = 60.0 })
    local function pass_time() fire("chainsaw.MercenariesTimer.update", { 0, timer }, function() timer.f._RemainTimer = timer.f._RemainTimer - 1.0 return 0 end) return timer.f._RemainTimer end
    click("+1 minute") eq(pass_time(), 120.0, "a minute more, clock stopped") set("Time stands still", false) click("+1 minute") eq(pass_time(), 179.0, "and running") eq(pass_time(), 178.0, "added once")
end
local function score() local n fire("chainsaw.MercenariesScoreCounter.requestAddScore", { 0, 0, 500 }, function(a) n = a[3] return 0 end) return n end
eq(score(), 500, "score") slide("merc_score", 2.5) eq(score(), 1250, "more score") slide("merc_score", 1.0)

---------------------------------------------------------------- teleport
click("Save position") POS = v3(9, 9, 9) click("Load position") eq(POS.x, 1, "load position") click("Undo teleport") eq(POS.x, 9, "undo teleport")
click("Bring your partner here") eq(PARTNERPOS.x, 9, "partner here") WITH = false PARTNERPOS = nil click("Bring your partner here") eq(PARTNERPOS, nil, "nobody there")
POS = v3(1, 2, 3) clean("teleport: no errors")
CASE_BUSY, PAUSED, OPENED = false, true, nil click("Open typewriter (save)") eq(OPENED, nil, "typewriter: not while paused") PAUSED, CASE_BUSY = false, true
click("Open typewriter (save)") eq(OPENED, nil, "nor in another menu") CASE_BUSY = false click("Open typewriter (save)")
eq(OPENED and OPENED.f.User, "id 100000", "typewriter for the player") eq(OPENED.f.Info, controllers, "with their inventory") eq(OPENED.f.StartState, 1, "starts with saving")
eq(OPENED.f.StartType, 0, "as at a typewriter") 
local function closes(kind) local p = obj("close param", { OpenType = kind }) fire("chainsaw.AttacheCaseSetupController.close", { 0, 0, p }) return p.f.OpenType end
eq(closes(4), 0, "gives the camera back") eq(closes(4), 4, "a real typewriter does it itself") click("Open typewriter (save)") eq(closes(1), 1, "other closings as they are") clean("typewriter: no errors")

---------------------------------------------------------------- items and money
tick() ui() eq(table.concat(labels["##Category"], "|"), "Ammo|Healing|Key items|Keychains|Knives|Throwables|Tokens|Treasures|Weapons", "categories")
local function items_shown(label)
    CLICK = { ["##Item"] = true, [label .. "##Item"] = true } ui() CLICK = {} MENU, TIPS, HOVER = {}, {}, true ui() HOVER = false
    local shown = table.concat(MENU, "|") POPUP = nil return shown
end
eq(items_shown("Handgun Ammo"), "Handgun Ammo", "item names") eq(TIPS["Common [button] ammo."], true, "the game's description") local one_row = LIST_H
SLIDE = { ["##count"] = 70 } ui() SLIDE = {} click("Add to inventory") eq(table.concat(GIVEN, ","), "100x50,100x20", "stack by stack")
GIVEN, ROOM = {}, 60 click("Add to inventory") eq(table.concat(GIVEN, ","), "100x50", "stops when full") GIVEN, ROOM = {}, 1000
PICK = { ["##Category"] = 9 } ui() PICK = {} click("Add to inventory") eq(table.concat(GIVEN, ","), "500x1", "one gun") eq(LOADED, 10, "a gun comes loaded")
PICK = { ["##Category"] = 8 } ui() PICK = {} ui() eq(items_shown("Ruby (1)"), "Ruby (1)|Ruby (2)", "same names told apart") eq(LIST_H, 2 * one_row, "the list is as high as its entries")
click("Fill##case1") eq(ammo.f.count, 50, "fill stack") ammo.f.count = 7 tick() click("+10##case1") eq(ammo.f.count, 17, "+10")
GIVEN = {} PICK = { ["##Category"] = 7 } ui() PICK = {} click("Add to inventory") eq(table.concat(GIVEN, ","), "50x70", "tokens in any number")
GIVEN = {} PICK = { ["##Category"] = 4 } ui() PICK = {} click("Add to inventory") eq(table.concat(GIVEN, ","), "1400x1", "keychain") GIVEN = {}
ENUM.armor, NAMES[124001600] = 124001600, "Body Armor" click("Read the item list again") ui()
eq(table.concat(labels["##Category"], "|"):sub(1, 18), "Ammo|Armor|Healing", "armor has a category") PICK = { ["##Category"] = 2 } ui() PICK = {} click("Add to inventory") eq(table.concat(GIVEN, ","), "124001600x1", "armor added")
ENUM.armor, NAMES[124001600], GIVEN = nil, nil, {} click("Read the item list again") PICK = { ["##Category"] = 4 } ui() PICK = {}
OWNED[1400] = true click("Add all") eq(table.concat(GIVEN, ","), "1401x1,1402x1", "add all: only the missing ones") GIVEN = {}
FITTED[1401] = true click("Add all") eq(table.concat(GIVEN, ","), "1402x1", "nor one that is on the case") GIVEN = {}
OWNED[1402] = true click("Add all") eq(#GIVEN, 0, "nothing missing") OWNED[1402] = nil ROOM = 0 click("Add all") eq(#GIVEN, 0, "no room") ROOM = 1000
PICK = { ["##Category"] = 7 } ui() PICK = {} ui() eq(labels["Add all"], nil, "only for keychains and case designs") PICK = { ["##Category"] = 4 } ui() PICK = {}
local function charm_tip(effect, value, want)
    EFFECT, EFFECT_VALUE = effect, value click("Read the item list again") ui() items_shown(NAMES[1400]) eq(TIPS[want], true, "keychain: " .. want)
end
charm_tip(800100, -30.0, "30 percent off repairs.") charm_tip(100700, 15.0, "+15 percent bolts.") charm_tip(200000, -1.0, "-1 gunpowder.")
click("XL##case_size") eq(SIZE, 3, "case size") tick() ui() eq(labels["L##case_size"], nil, "no smaller case") eq(labels["XXL##case_size"], true, "a larger one")
SIZE = 4 tick() ui() eq(labels["XXL##case_size"], nil, "no larger than the largest") click("+10000##money") eq(MONEY, 11000, "money") click("+10##spinels") eq(SPINELS, 13, "spinels") clean("items: no errors")

---------------------------------------------------------------- enemies
set("Freeze enemies", true) tick() eq(body_time(enemy_go), 0.0, "frozen") eq(body_time(my_body), -1.0, "not the player") eq(body_time(ashley_body), -1.0, "nor the partner") tap(0x6D) tick() eq(body_time(enemy_go), -1.0, "unfrozen")
local shapes = {}
draw = setmetatable({ world_to_screen = function(p) return { x = 500 + p.x, y = 500 - p.y * 100 } end },
    { __index = function(_, n) return function(...) shapes[#shapes + 1] = { n, ... } end end })
local function drawn(kind)
    shapes = {} cbs.on_application_entry() cbs.on_frame()
    local n, text = 0, nil
    local y for _, s in ipairs(shapes) do if s[1] == kind then n, text, y = n + 1, s[2], s[4] end end
    return n, text, y
end
local collider = obj("collider", {}, { get_GameObject = enemy_head })
rays.EffectCheckShell, rays.DamageCheckOtherThanPlayer = {}, { collider }
eq(drawn("outline_rect"), 0, "ESP off") set("ESP", true) tick() tick() eq(drawn("outline_rect"), 1, "ESP box, no chicken")
eq(select(2, drawn("text")), "Ganado  5 m  100 / 100", "ESP label")
EVENT = true eq(drawn("outline_rect"), 0, "ESP hidden in events") EVENT = false
enemy_hp.f.now = 0 eq(drawn("outline_rect"), 0, "dead: no box")
local state, there = 0, true
local trap_go = at("trap body", v3(0, 0, -8), { get_Draw = function() return there end })
TRAPS["chainsaw.GmLegHoldTrap"] = { obj("trap", {}, { get_GameObject = trap_go, get_Routine = function() return state end }) }
for _ = 1, 5 do tick() end eq(select(2, drawn("text")), "Bear trap  8 m", "ESP trap") eq(drawn("outline_rect"), 1, "trap box")
state = 3 eq(drawn("outline_rect"), 0, "closed trap") state = 4 eq(drawn("outline_rect"), 0, "hidden trap") state = 0
there = false eq(drawn("outline_rect"), 0, "trap that is not there yet") there = true
local function spare(z) return obj("trap", {}, { get_GameObject = at("spare", v3(0, -8, z)), get_Routine = 0 }) end
local real = TRAPS["chainsaw.GmLegHoldTrap"][1] TRAPS["chainsaw.GmLegHoldTrap"] = { real, spare(-9), spare(-9) } for _ = 1, 5 do tick() end
eq(drawn("outline_rect"), 1, "not those in store") TRAPS["chainsaw.GmLegHoldTrap"] = { real, spare(-9), spare(-7) } for _ = 1, 5 do tick() end
eq(drawn("outline_rect"), 2, "but the one an enemy set up")
set("Traps", false) eq(drawn("outline_rect"), 0, "traps off") set("Traps", true) TRAPS = {} for _ = 1, 5 do tick() end
eq(drawn("outline_rect"), 0, "no traps") 
local whole = 0 TRAPS["chainsaw.GmBlueCoin"] = { obj("coin", {}, { get_GameObject = at("coin body", v3(0, 2, -6)), get_Routine = function() return whole end }) }
local hit_box = obj("aabb", { minpos = v3(-0.1, 1.3, -6), maxpos = v3(0.1, 1.5, -6) })
local hit_part = at("coin part", v3(0, 2, -6), { ["getComponent(System.Type)"] = obj("colliders", {}, { calculateBoundingAabb = function() return hit_box end }) })
TRAPS["chainsaw.GmBlueCoin"][1].f._BreakObj = hit_part
for _ = 1, 5 do tick() end eq(select(2, drawn("text")), "Medallion  6 m", "ESP medallion") local hanging = select(3, drawn("text", true))
hit_box = nil assert(select(3, drawn("text", true)) ~= hanging, "where it hangs, not where it is fixed") eq(select(2, drawn("text")), "Medallion  6 m", "its mount if there is nothing to hit") whole = 1 eq(drawn("outline_rect"), 0, "shot medallion") whole = 0
set("Traps", false) eq(drawn("outline_rect"), 1, "apart from traps") set("Traps", true) set("Medallions", false) eq(drawn("outline_rect"), 0, "medallions off")
set("Medallions", true)
TRAPS = { ["chainsaw.GmShootObj"] = { obj("cage", { _BreakObj = hit_part }, { get_GameObject = at("cage body", v3(0, 2, -7)), get_Routine = function() return whole end }) } }
for _ = 1, 5 do tick() end eq(select(2, drawn("text")), "Hanging treasure  7 m", "ESP birdcage") whole = 2 eq(drawn("outline_rect"), 0, "shot birdcage") whole = 0
set("Hanging treasure", false) eq(drawn("outline_rect"), 0, "hanging treasure off") set("Hanging treasure", true) TRAPS = {} for _ = 1, 5 do tick() end enemy_hp.f.now = 100 clean("marks: no errors")
set("Aimbot", true) tick() eq(view_camera.f.pitch, 0.0, "aimbot waits for aiming")
eq(drawn("outline_circle"), 0, "no area on another page") NAV = "ESP and aimbot##nav" cbs.on_frame() NAV = nil
eq(drawn("outline_circle"), 1, "area shown next to its slider") DRAW = false eq(drawn("outline_circle"), 0, "no area without aiming")
AIMING = true eq(drawn("outline_circle"), 1, "area while aiming") AIMING = false DRAW = true
AIMING = true tick() tick() assert(view_camera.f.pitch > 0.0, "aims up") eq(view_camera.f.yaw, 0.5, "straight ahead")
local UC = "chainsaw.PlayerHeadUpdater.updateCommand"
local function presses(who) PRESSED = nil fire(UC, { 0, who or head }, gives(0)) return PRESSED end
eq(presses(), nil, "no trigger") set("Triggerbot", true) tick() eq(presses(), "1785394695 2736506089 ", "fires with both commands") eq(presses(enemy_gun), nil, "only the player")
tick() eq(presses(), nil, "lets go") LOADED = 0 tick() tick() eq(presses(), nil, "empty gun") LOADED = 5
rays.EffectCheckShell = { obj("wall", {}, { get_GameObject = (at("wall go", v3(0, 0, -2))) }) } tick() tick() eq(presses(), nil, "wall in between") rays.EffectCheckShell = {}
WITH = true tick() local ashley_hit = obj("collider", {}, { get_GameObject = ashley_body })
rays.DamageCheckOtherThanPlayer = { ashley_hit, collider } tick() tick() eq(presses(), nil, "partner in between") tick() eq(presses(), nil, "still")
rays.DamageCheckOtherThanPlayer = { collider }
AIMING = false tick() tick() eq(presses(), nil, "not without aiming") set("Also without aiming", true) tick() tick()
eq(presses(), "1385585625 ", "aims first, and no knife") AIMING = true tick() local both = presses() tick() local other = presses()
eq(#both > #other and both or other, "1385585625 1785394695 2736506089 ", "then fires") set("Also without aiming", false) set("Triggerbot", false)

do -- enemies that cannot die right now
    local function fires() tick() tick() local a = presses() tick() return (a or presses()) ~= nil end
    local function aims() view_camera.f.pitch = 0.0 tick() tick() return view_camera.f.pitch > 0.0 end
    set("Triggerbot", true) eq(fires(), true, "trigger: can die") eq(aims(), true, "aimbot: can die")
    for _, flag in ipairs { "immortal", "invincible", "no_damage" } do
        enemy_hp.f[flag] = true eq(fires(), false, "trigger: cannot die, " .. flag) eq(aims(), false, "aimbot: cannot die, " .. flag)
        enemy_hp.f[flag] = nil eq(fires(), true, "trigger: can die again") eq(aims(), true, "aimbot: can die again")
    end
    -- NoDeath: worth shooting until 1 health is left, and then still if the next hit brings a parasite out
    local function no_death(hp, parasite, want, what)
        enemy_hp.f.no_death, enemy_hp.f.now, ganado_head.f.parasiteState = true, hp, parasite
        eq(fires(), want, "trigger: " .. what) eq(aims(), want, "aimbot: " .. what)
        enemy_hp.f.no_death, enemy_hp.f.now, ganado_head.f.parasiteState = nil, 100, 0
    end
    no_death(100, 1, true, "waits for its parasite") no_death(1, 1, true, "waits for its parasite, 1 health")
    no_death(100, 0, true, "cannot die, has health") no_death(1, 0, false, "cannot die, 1 health")
    local function animate(rate) motion_rate.f.rate = rate fire("chainsaw.EnemyBodyUpdater.EnemyMotionDamageRate.setRate", { 0, motion_rate }, gives(0)) end
    local clock, now = os.clock, os.clock() + 10 os.clock = function() now = now + 0.002 return now end
    eq(aims(), true, "aimbot: before the animation") animate(0.0) eq(fires(), false, "trigger: animation without damage") eq(aims(), false, "aimbot: animation without damage")
    now = now + 0.2 eq(aims(), true, "aimbot: animation over") animate(0.0) eq(aims(), false, "aimbot: and again") os.clock = clock
    animate(0.5) eq(fires(), true, "trigger: animation with less damage") eq(aims(), true, "aimbot: animation with less damage") animate(1.0)
    for state = 1, 4 do
        ganado_head.f.revival = state eq(fires(), state ~= 2, "trigger: revival state " .. state) eq(aims(), state ~= 2, "aimbot: revival state " .. state)
    end
    ganado_head.f.revival = 0
    ganado_spawn.f.spared = true eq(fires(), false, "trigger: spared by the story") eq(aims(), false, "aimbot: spared by the story") ganado_spawn.f.spared = false
    local function as(class, methods, want, what)
        ganado.m.get_HeadUpdater = obj(class, {}, methods, { ["chainsaw." .. class] = true })
        eq(fires(), want, "trigger: " .. what) eq(aims(), want, "aimbot: " .. what)
    end
    as("Ch1b5z1HeadUpdater", {}, false, "Mendez before his fight")
    as("Ch1b7z0HeadUpdater", { get__ExitModeState = 0, get__LastGranadeThrow = false }, true, "Krauser")
    as("Ch1b7z0HeadUpdater", { get__ExitModeState = 1, get__LastGranadeThrow = false }, false, "Krauser leaves")
    as("Ch1b7z0HeadUpdater", { get__ExitModeState = 0, get__LastGranadeThrow = true }, false, "Krauser's last grenade")
    as("Ch1f7z0HeadUpdater", { get_CurrentAction = 1 }, true, "mutated Krauser")
    as("Ch1f7z0HeadUpdater", { get_CurrentAction = 2310969366 }, false, "mutated Krauser hides")
    ganado.m.isThinkType2 = false as("Ch1f7z0HeadUpdater", { get_CurrentAction = 1207400636 }, false, "mutated Krauser falls")
    ganado.m.isThinkType2 = true as("Ch1f7z0HeadUpdater", { get_CurrentAction = 1207400636 }, true, "mutated Krauser falls, later phase")
    ganado.m.get_HeadUpdater = ganado_head
    set("Silent aim", true) enemy_hp.f.immortal = true eq(fires(), false, "silent trigger: cannot die") enemy_hp.f.immortal = nil
    eq(fires(), true, "silent trigger: can die again") set("Silent aim", false) set("Triggerbot", false) aims() clean("cannot die: no errors")
end

local function floats(...) local o = obj("floats") o.floats = {} for i, v in ipairs { ... } do o.floats[(i - 1) * 4] = v end return o end
-- Fires from the camera, straight ahead. Returns how high the shot is 5 m away.
local function shoot(arms, turned_round, kind)
    local shell = obj("generator", {}, { get_OwnerArms = arms or NIL })
    if not arms then shell.m.get_OwnerArms = function() end end
    gun.m.get_ShellGenerator = not arms and shell or function() end
    local position = floats(0.0, 1.0, 0.0)
    local q = turned_round and floats(0.0, 1.0, 0.0, 0.0) or floats(0.0, 0.0, 0.0, 1.0) -- Z or its opposite goes ahead
    local out
    fire("chainsaw." .. (kind or "BulletShellGenerator") .. ".requestFire", { 0, shell, position.addr, q.addr }, function(a) out = ptr[a[4]].floats return 0 end)
    eq(q.floats[0], 0.0, "the game's own rotation untouched")
    local x, y, z, w, sign = out[0], out[4], out[8], out[12], turned_round and 1 or -1
    return math.floor(2 * (y * z - w * x) / -(1 - 2 * (x * x + y * y)) * 500 + 0.5) / 100
end
tick() tick() eq(shoot(gun), 0.0, "aimbot leaves the shot alone")
set("Silent aim", true) local pitch = view_camera.f.pitch tick() tick() eq(view_camera.f.pitch, pitch, "silent: view stays")
eq(shoot(gun), 0.8, "silent: shot goes to the head") eq(shoot(gun, true), 0.8, "silent: also when shots fly along Z") eq(shoot(gun, false, "ShotgunShellGenerator"), 0.8, "silent: shotgun")
eq(shoot(nil), 0.8, "silent: gun found by its generator") eq(shoot(enemy_gun), 0.0, "silent: other guns untouched")
local barrel = at("barrel", v3(0, 0, -3), { get_Components = array { obj("hits", {}, {}, { ["chainsaw.HitController"] = true }) } })
local barrel_hit = obj("collider", {}, { get_GameObject = barrel })
set("Only visible", false) rays.DamageCheckOtherThanPlayer, rays.EffectCheckShell = { barrel_hit, collider }, { barrel_hit }
tick() tick() eq(shoot(gun), 0.0, "silent: barrel under the crosshair")
do -- the engine still lists an object that was just destroyed
    local gone = obj("gone", {}, { get_GameObject = function() error("sol_lua_push: 2071668662672 is not a managed object", 0) end })
    rays.DamageCheckOtherThanPlayer = { gone, barrel_hit } tick() tick() eq(shoot(gun), 0.0, "destroyed object in the ray skipped") clean("destroyed object: no error")
end
rays.DamageCheckOtherThanPlayer = { collider, barrel_hit } tick() tick() eq(shoot(gun), 0.8, "silent: enemy in front of it")
ashley_body.m.get_Components = barrel.m.get_Components
rays.DamageCheckOtherThanPlayer, rays.EffectCheckShell = { ashley_hit }, {} tick() tick() eq(shoot(gun), 0.8, "silent: the partner is no object")
AIMING = false tick() eq(shoot(gun), 0.0, "silent: only while aiming") AIMING = true tick()
enemy_hp.f.now = 0 eq(shoot(gun), 0.0, "silent: not at the dead") enemy_hp.f.now = 100 clean("silent aim: no errors")
set("Triggerbot", true) rays.DamageCheckOtherThanPlayer = {} tick() tick()
local pressed = presses() tick() eq(pressed or presses(), "1785394695 2736506089 ", "silent trigger: enemy off the crosshair")
set("Triggerbot", false) set("Silent aim", false) set("Aimbot", false) HERE = false tick() tick() eq(drawn("outline_rect"), 0, "gone enemy dropped") HERE = true

---------------------------------------------------------------- crosshair
do
    local looks, color = nil, nil
    local panel = obj("panel", {}, { set_Scale = function(v) looks = v end, set_ColorScale = function(v) color = v end })
    local gui = obj("reticle", { ColorPanel = panel }, { get_Valid = true })
    local function update() fire("chainsaw.ReticleGuiBehavior.lateUpdate", { 0, gui }, gives(0)) end
    local function shown() DRAW = false tick() local n = drawn("filled_rect") DRAW = true return n end
    set("ESP", false) RETICLE = true update() eq(looks, nil, "crosshair unchanged by default") slide("crosshair_width", 2.0) update() eq(looks.x, 2.0, "stretched") eq(looks.y, 1.0, "in width only")
    set("Custom color", true) update() eq(color.y, 1.0, "colored") eq(color.x, 0.0, "cyan") eq(shown(), 0, "nothing drawn for the game's own")
    click("Custom##crosshair") update() eq(color.w, 0.0, "the game's hidden") eq(shown(), 8, "custom: four lines with outlines")
    set("No top line", true) eq(shown(), 6, "three lines") RETICLE = false eq(shown(), 0, "not when the game shows none") RETICLE = true
    EVENT = true eq(shown(), 0, "not in events") EVENT = false slide("crosshair_dot", 4.0) shown() eq((drawn("filled_circle")), 2, "dot")
    click("None##crosshair") update() eq(shown(), 0, "none") eq(color.w, 0.0, "none: hidden")
    do -- type and size, whatever the shots do
        local G, weapon, focus, sets = "chainsaw.ReticleGuiBehavior.", 4100, 0.0, 0
        local seen, kind
        gui.f._OpenParam, gui.m.hasScope = "param", false
        gui.m.get_CurrTargetWeaponID, gui.m.set_CurrTargetWeaponID = function() return weapon end, function(n) weapon = n end
        gui.m.set_CurrConcentrateRatio = function(n) assert(math.type(n) == "float") focus = n end
        gui.m.setTypePanelState = function() sets = sets + 1 fire(G .. "setTypePanelState", { 0, gui }, function() seen = weapon return 0 end) end
        gui.m.setTypePanelStatePattern = function() kind = fire("chainsaw.WeaponCustomManager.getReticleGuiType", {}, gives(100000)) end
        local function resize() focus = 30.0 fire(G .. "applyConcentrate", { 0, gui, 1 }, gives(0)) return focus end
        click("Game default##crosshair") eq(resize(), 30.0, "size follows the aim") set("Fixed size", true) eq(resize(), 100.0, "fixed: closed") slide("crosshair_size", 1.0) eq(resize(), 0.0, "fixed: widest")
        set("Fixed size", false) eq(resize(), 30.0, "follows again") update() eq(sets, 0, "type left alone")
        PICK = { ["##Type"] = 6 } ui() PICK = {} update() eq(seen, 4500, "magnum type") eq(kind, 500, "its first variant") eq(weapon, 4100, "the weapon itself unchanged") update() eq(sets, 1, "set once")
        slide("crosshair_variant", 3) update() eq(kind, 502, "third variant") gui.m.hasScope = true gui.m.setTypePanelState() eq(seen, 4100, "a scope keeps its own") gui.m.hasScope = false
        PICK = { ["##Type"] = 1 } ui() PICK = {} update() eq(seen, 4100, "the gun's own type") eq(kind, 100000, "and variant")
        PICK = { ["##Type"] = 2 } ui() PICK = {} update() eq(seen, 4000, "handgun type") click("None##crosshair") update()
    end
    gun.m.get_ShellGenerator = obj("generator", {}, { get_UserData = bullet_data }) tick()
    slide("gun_range", 200.0) eq(life.f._Distance, 200.0, "range again")
    cbs.on_script_reset() eq(life.f._Distance, 50.0, "script reset: range") eq(color.w, 1.0, "reset: shown again") eq(looks.x, 1.0, "reset: size") clean("crosshair: no errors")
end
KEYS = {} set("Enable hotkeys", false) local god = saved.god_mode tap(0x61) eq(saved.god_mode, god, "hotkeys off") set("Enable hotkeys", true) tap(0x61) eq(saved.god_mode, not god, "hotkey")
clean("no errors")

---------------------------------------------------------------- language
do
    imgui.get_window_draw_list, imgui.get_window_size = function() return canvas end, xy(500, 1000)
    local lines, text_colored = {}, imgui.text_colored
    imgui.text_colored = function(s, color) lines[#lines + 1] = s return text_colored(s, color) end
    local function shown(l) tick() lines = {} ui() return labels[l] == true end
    eq(shown("Heal"), true, "language: English label") LANGUAGE = 13
    eq(shown("恢复生命值##Heal"), true, "language: follows the game") eq(labels["Heal"], nil, "language: no English left")
    eq(labels["重置##Reset##damage_taken"], true, "language: label with an id") eq(labels["移动与视角"], true, "language: card title")
    eq(table.concat(labels["##Category"], "|"):find("弹药", 1, true), 1, "language: list entries")
    local text, longest = table.concat(lines), 0
    for _, l in ipairs(lines) do
        longest = math.max(longest, #l * 8)
        for _, c in ipairs { "。", "，", "：", "”" } do assert(l:sub(1, #c) ~= c, "line starts with punctuation: " .. l) end
        assert(utf8.len(l), "line broken inside a character: " .. l)
    end
    assert(longest <= 500, "line too long: " .. longest)
    eq(text:find("移动速度会影响你的所有动作，包括装填和小刀攻击。", 1, true) ~= nil, true, "language: wrapped without losing anything")
    PICK = { ["##Language"] = 2 } ui() PICK = {} eq(saved.language, "en", "language: saved") eq(shown("Heal"), true, "language: English picked")
    PICK = { ["##Language"] = 15 } ui() PICK = {} getmetatable(package.loaded["re4_trainer.lang.zh_tw"]).__index = dofile((SCRIPT:gsub("%.lua$", "/lang/zh_tw.lua"))) eq(shown("回復生命值##Heal"), true, "language: Traditional Chinese picked")
    PICK = { ["##Category"] = 9 } ui() PICK = { ["##Language"] = 5 } ui() PICK = {} tick() ui() ui()
    eq(table.concat(labels["##Category"], "|"), "Heilung|Jetons|Messer|Munition|Schätze|Talismane|Waffen|Wichtige Objekte|Wurfwaffen", "language: categories sorted by their names")
    eq(PICKED["##Category"], 7, "language: weapons still picked, ninth in Chinese")
    PICK = { ["##Language"] = 9 } ui() PICK = {} eq(shown("Heal"), true, "language: English when its file is damaged")
    eq(ERR and ERR:find("damaged file", 1, true) ~= nil, true, "language: damaged file reported") ERR = nil
    PICK = { ["##Language"] = 1 } ui() PICK = {} LANGUAGE = 21
    local fonts = 0
    imgui.load_font, imgui.get_default_font_size = function(file) FONT = file return 7 end, function() return 16 end
    imgui.push_font, imgui.pop_font = function(id) assert(id == 7) fonts = fonts + 1 end, function() fonts = fonts - 1 end
    eq(shown("ﺀﻞﻣ##Fill##clip"), true, "Arabic: letters joined, and from right to left") eq(FONT, "re4_trainer_arabic.ttf", "Arabic: its font")
    eq(labels["ﺔﺤﺼﻟﺍ ﺓﺩﺎﻌﺘﺳﺍ##Heal"], true, "Arabic: two words") eq(labels["ﺔﻘﻴﻗﺩ +1##+1 minute"], true, "Arabic: numbers keep their order")
    eq(labels["(ﻆﻔﺣ) ﺔﺒﺗﺎﻜﻟﺍ ﺔﻟﻵﺍ ﺢﺘﻓ##Open typewriter (save)"], true, "Arabic: brackets turned, lam and alef as one") eq(fonts, 0, "Arabic: font taken back")
    LANGUAGE = 26 eq(shown("Heal"), true, "language: English for one without a translation") clean("language: no errors")
end
