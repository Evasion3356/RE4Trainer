-- RE4 Trainer for REFramework.
-- Menu: press Insert. Its window opens together with REFramework's.
--
-- Threading: UI and hotkeys run on the render thread, so they only change cfg or
-- queue work. Everything that calls into the game runs from UpdateBehavior.

if reframework:get_game_name() ~= "re4" then return end

local CFG_PATH = "re4_trainer.json"

local cfg = {
    -- Player
    god_mode = false,
    god_partner = false,   -- Ashley, or whoever is with the player
    no_hits = false,
    auto_block = false,
    auto_dodge = false,
    damage_taken = 1.0,
    move_speed = 1.0,
    game_speed = 1.0,
    no_sway = false,
    -- Combat
    infinite_clip = false, -- the game's own flag
    free_reload = false,
    infinite_items = false,
    easy_craft = false,
    unbreakable = false,   -- knives and body armor
    no_recoil = false,
    no_spread = false,
    focused_shots = false, -- every shot counts as a focused one
    reload_speed = 1.0,
    fire_rate = 1.0,
    crosshair = 1,         -- index into crosshair.labels
    crosshair_look = 1,    -- index into crosshair.looks
    crosshair_variant = 1,
    crosshair_fixed = false, -- always crosshair_size wide
    crosshair_size = 0.0,  -- 0: as when focused, 1: the widest
    crosshair_width = 1.0, -- stretch the game's crosshairs
    crosshair_height = 1.0,
    -- The custom crosshair, in pixels on a screen 1080 high.
    crosshair_length_x = 12.0,
    crosshair_length_y = 12.0,
    crosshair_thickness = 2.0,
    crosshair_gap = 6.0,
    crosshair_dot = 0.0,
    crosshair_circle = 0.0, -- radius
    crosshair_outline = 1.0,
    crosshair_kick = 8.0,   -- added to the gap for a moment after a shot
    crosshair_no_top = false,
    crosshair_color = false, -- use the three below, 0 to 1
    crosshair_r = 0.0,
    crosshair_g = 1.0,
    crosshair_b = 1.0,
    crosshair_rave = false, -- a random color each frame
    one_hit_kill = false,
    damage_dealt = 1.0,
    -- ESP and aimbot
    esp = false,
    esp_box = true,
    esp_name = true,
    esp_health = true,
    esp_line = false,
    esp_traps = true,
    esp_medallions = true,
    esp_hanging = true,
    esp_distance = 60.0,   -- metres
    aimbot = false,
    aim_always = false,    -- false: only while aiming a gun
    aim_silent = false,    -- turn the shots, not the view
    aim_visible = true,
    aim_circle = true,
    aim_point = 1,         -- index into AIM_POINTS
    aim_fov = 15.0,        -- degrees from the crosshair
    aim_smooth = 2.0,      -- 0 snaps
    triggerbot = false,
    trigger_always = false,
    -- Shop
    free_shop = false,
    -- Unlocks and ranking
    best_rank = false,
    first_save = false,
    result_time = false,
    result_minutes = 240.0,
    unlock_extras = false,
    -- The Mercenaries
    merc_time = false,
    merc_combo = false,
    merc_mayhem = false,
    merc_score = 1.0,
    hotkeys_enabled = true,
    show_window = true,
    language = "auto",     -- or a code in lang.LIST
    keys = {
        god_mode = 0x61,       -- Numpad 1
        infinite_clip = 0x62,  -- Numpad 2
        infinite_items = 0x63, -- Numpad 3
        one_hit_kill = 0x64,   -- Numpad 4
        unbreakable = 0x65,    -- Numpad 5
        heal = 0x66,           -- Numpad 6
        save_pos = 0x67,       -- Numpad 7
        load_pos = 0x68,       -- Numpad 8
        esp = 0x69,            -- Numpad 9
        aimbot = 0x60,         -- Numpad 0
        triggerbot = 0x6E,     -- Numpad .
        aim_silent = 0x6B,     -- Numpad +
        freeze_enemies = 0x6D, -- Numpad -
        undo_pos = 0x6A,       -- Numpad *
        partner_here = 0x6F,   -- Numpad /
    },
}

do
    local ok, loaded = pcall(json.load_file, CFG_PATH)
    if ok and type(loaded) == "table" then
        for k, v in pairs(loaded) do
            if k ~= "keys" and type(v) == type(cfg[k]) then cfg[k] = v end
        end
        if type(loaded.keys) == "table" then
            for k, v in pairs(loaded.keys) do
                if cfg.keys[k] and type(v) == "number" then cfg.keys[k] = math.floor(v) end
            end
        end
    end
end

local function save_cfg() json.dump_file(CFG_PATH, cfg) end
save_cfg() -- create the file on first run, and add any new settings

-- Not persisted: surprising to find on after a restart.
local freeze_enemies = false

---------------------------------------------------------------- state
local player = nil    -- { ctx, head, hp, go, transform, equipment, own }
local people = {}     -- address of a HitPoint or GameObject -> "player", "partner" or "enemy"
local view = { items = {}, weapons = {} } -- snapshot for the UI
local saved_pos, undo_pos = nil, nil
local game_speed_applied = false
local next_slow_tick = 0
local jobs = {}
local hook_status = {}
local last_error, last_message = nil, nil

local function queue(fn) jobs[#jobs + 1] = fn end

-- Errors from REFramework do not say where they happened, so add the line of the script.
local function with_line(err)
    err = tostring(err)
    if err:find("%.lua:%d+:") or err:find("%(line %d+%)$") then return err end
    for level = 2, 20 do
        local info = debug.getinfo(level, "l")
        if not info then break end
        if info.currentline > 0 then return err .. " (line " .. info.currentline .. ")" end
    end
    return err
end

local function guarded(what, fn, ...)
    local ok, res = xpcall(fn, with_line, ...)
    if ok then return res end
    last_error = what .. ": " .. tostring(res)
    log.error("[re4_trainer] " .. last_error)
    return nil
end

local function try_call(obj, name, ...)
    if obj == nil then return nil end
    local ok, res = pcall(obj.call, obj, name, ...)
    if ok then return res end
    return nil
end

local function each(list, fn)
    if not list then return end
    for i = 0, (list:call("get_Count") or 0) - 1 do
        local e = list:call("get_Item", i)
        if e then fn(e, i) end
    end
end

local function is_a(obj, type_name)
    return obj:get_type_definition():is_a(type_name)
end

local function singleton(name) return sdk.get_managed_singleton(name) end

local function static_value(type_name, field)
    return sdk.find_type_definition(type_name):get_field(field):get_data(nil)
end

-- Strings come back from the game as Lua strings or as System.String objects.
local function text_of(s)
    if type(s) == "userdata" or type(s) == "table" then s = try_call(s, "ToString") end
    return type(s) == "string" and s or nil
end

---------------------------------------------------------------- language
-- All texts are written in English here and looked up by it in re4_trainer/lang/<code>.lua. What is
-- missing there stays English.
local lang = {
    texts = {}, active = "en", packs = {}, failed = {},
    -- Code, name, and the English name for the Arabic font, which has no other scripts.
    LIST = { { "auto", "Same as the game" }, { "en", "English" }, { "fr", "Français" }, { "it", "Italiano" }, { "de", "Deutsch" },
        { "es", "Español (España)" }, { "es_419", "Español (Latinoamérica)" }, { "pt_br", "Português (Brasil)" }, { "pl", "Polski" },
        { "ru", "Русский", "Russian" }, { "ar", "Arabic" }, { "ja", "日本語", "Japanese" }, { "ko", "한국어", "Korean" },
        { "zh_cn", "简体中文", "Simplified Chinese" }, { "zh_tw", "繁體中文", "Traditional Chinese" } },
    OF_GAME = { [0] = "ja", [2] = "fr", [3] = "it", [4] = "de", [5] = "es", [6] = "ru", [7] = "pl", [10] = "pt_br", [11] = "ko",
        [12] = "zh_tw", [13] = "zh_cn", [21] = "ar", [32] = "es_419" }, -- via.Language
}

-- All are loaded now, as REFramework before 2026-10-10 finds files next to a script only while the script starts.
for _, entry in ipairs(lang.LIST) do
    local code = entry[1]
    if code ~= "auto" and code ~= "en" then
        local ok, pack = pcall(require, "re4_trainer.lang." .. code)
        if ok then lang.packs[code] = pack else lang.failed[code] = pack end
    end
end

-- The font of the stable release (1.5.9.1) has only Latin letters. Builds with font sizes have one for all languages here.
function lang.supported() return imgui.push_font_size ~= nil end

-- With more arguments, text is a format.
local function tr(text, ...)
    text = lang.texts[text] or text
    if select("#", ...) > 0 then return string.format(text, ...) end
    return text
end

-- For widgets. The English label stays behind "##", where imgui does not show it but tells widgets apart by it.
function lang.label(label)
    local text = lang.texts[label:match("^(.-)##") or label]
    return text and lang.visual(text) .. "##" .. label or label
end

-- imgui draws characters one by one from left to right, and Arabic letters change with their neighbors. So turn a
-- line into the characters to draw, just before it is drawn or measured. Everything else works with the plain text.
lang.FORMS, lang.VISUAL = {}, {}
do
    local next_form, letter = 0xFE80, 0x621
    -- How many forms each letter has: alone, at the end, at the start, in the middle. 0 is not a letter.
    for n in ("122224242444442222444444440000004444444224"):gmatch("%d") do
        n = tonumber(n)
        if n > 0 then lang.FORMS[letter] = { first = next_form, count = n } end
        next_form, letter = next_form + n, letter + 1
    end
    lang.FORMS[0x640] = { first = 0x640, count = 4, stretch = true }
end
lang.LAM_ALEF = { [0x622] = 0xFEF5, [0x623] = 0xFEF7, [0x625] = 0xFEF9, [0x627] = 0xFEFB }
lang.MIRROR = { ["("] = ")", [")"] = "(", ["["] = "]", ["]"] = "[", ["«"] = "»", ["»"] = "«" }

function lang.visual(text)
    if lang.active ~= "ar" then return text end
    local done = lang.VISUAL[text]
    if done then return done end
    if not text:find("[\xD8\xD9]") or not utf8.len(text) then return text end
    local chars = {}
    for _, c in utf8.codes(text) do -- without vowel signs and direction marks
        if not (c >= 0x64B and c <= 0x65F or c == 0x670 or c >= 0x200B and c <= 0x200F or c >= 0x202A and c <= 0x202E) then chars[#chars + 1] = c end
    end
    local out, i, joined = {}, 1, false -- joined: the letter before reaches to this one
    while i <= #chars do
        local c, form = chars[i], lang.FORMS[chars[i]]
        if form then
            local alef = c == 0x644 and lang.LAM_ALEF[chars[i + 1]]
            if alef then
                out[#out + 1] = utf8.char(alef + (joined and 1 or 0))
                i, joined = i + 1, false
            else
                local after = lang.FORMS[chars[i + 1]]
                local reaches = form.count == 4 and after ~= nil and after.count > 1
                local n = (joined and form.count > 1 and 1 or 0) + (reaches and 2 or 0)
                out[#out + 1] = utf8.char(form.stretch and c or form.first + n)
                joined = reaches
            end
        else
            -- Numbers, formats and Latin words keep their order, with what stands between them.
            local last = nil
            if c < 0x80 and utf8.char(c):find("[%w%%+]") then
                for k = i, #chars do
                    if lang.FORMS[chars[k]] then break end
                    if chars[k] < 0x80 and utf8.char(chars[k]):find("[%w%%+]") then last = k end
                end
            end
            out[#out + 1] = last and utf8.char(table.unpack(chars, i, last)) or lang.MIRROR[utf8.char(c)] or utf8.char(c)
            i, joined = last or i, false
        end
        i = i + 1
    end
    for a = 1, #out // 2 do out[a], out[#out + 1 - a] = out[#out + 1 - a], out[a] end
    done = table.concat(out)
    lang.VISUAL[text] = done
    return done
end

-- Runs fn with the font of the language: REFramework's has no Arabic.
function lang.with_font(fn)
    if lang.active ~= "ar" then fn() return end
    lang.font = lang.font or imgui.load_font("re4_trainer_arabic.ttf", imgui.get_default_font_size())
    imgui.push_font(lang.font, imgui.get_default_font_size())
    local ok, err = pcall(fn)
    imgui.pop_font()
    if not ok then error(err, 0) end
end

-- Called regularly, as the language can be changed in the game's options at any time.
function lang.update()
    local game = sdk.find_type_definition("via.gui.GUISystem"):get_method("get_MessageLanguage"):call(nil)
    if game ~= lang.game then
        lang.game = game
        lang.forget_names()
    end
    local wanted = cfg.language
    if wanted == "auto" then wanted = lang.OF_GAME[game] or "en" end
    if not lang.supported() then wanted = "en" end
    if wanted == lang.active then return end
    lang.active, lang.texts = wanted, lang.packs[wanted] or {}
    if lang.failed[wanted] then error(lang.failed[wanted], 0) end -- once: active is set
end

---------------------------------------------------------------- player
local function manager() return singleton("chainsaw.CharacterManager") end

-- Head and body are separate game objects. The body is what stands in the world.
local function remember(ctx, who)
    for _, obj in ipairs({ ctx:call("get_HitPoint") or false, ctx:call("get_BodyGameObject") or false,
        ctx:call("get_HeadGameObject") or false }) do
        if obj then people[obj:get_address()] = who end
    end
end

local function resolve_player()
    local characters = manager()
    local ctx = characters and characters:call("getPlayerContextRef()")
    local head = ctx and ctx:call("get_Valid") and ctx:call("get_HeadUpdater")
    local go = head and ctx:call("get_BodyGameObject")
    local hp = go and go:call("get_Valid") and ctx:call("get_HitPoint")
    if not hp then player = nil return end -- loading, or in the main menu
    if player and player.ctx == ctx and player.go == go and player.head == head then return end
    player = nil
    local own = { [go:get_address()] = true, [go:call("get_Transform"):get_address()] = true }
    local head_go = ctx:call("get_HeadGameObject")
    if head_go then
        own[head_go:get_address()] = true
        own[head_go:call("get_Transform"):get_address()] = true
    end
    player = { ctx = ctx, head = head, hp = hp, go = go, transform = go:call("get_Transform"),
        equipment = head:call("get_Equipment"), own = own }
    remember(ctx, "player")
end

local function partner()
    local characters = player and manager()
    local ctx = characters and characters:call("getPartnerContextRef()")
    return ctx and ctx:call("get_Valid") and ctx or nil
end

local function camera_controller()
    local system = singleton("chainsaw.CameraSystem")
    local main = system and system:call("get_MainCameraController")
    local busy = main and main:call("get_BusyCameraController")
    return busy and is_a(busy, "chainsaw.PlayerCameraController") and busy or nil
end

local function item_type(id)
    return sdk.find_type_definition("chainsaw.ItemIDDefine"):get_method("getItemType"):call(nil, id)
end
local GUN, MELEE = 5, 6 -- chainsaw.ItemType

-- Everything the game gives out of the case (getItems, getItem, getEquipWeaponItem) is a copy that is
-- soon gone. Reading one right away is fine. To change an item, or to use it later, take the real one.
local stored = {}

function stored.case() return player and player.equipment and player.equipment:call("get_InventoryController") end

-- The item's Guid, as text.
function stored.key(item) return item:read_qword(0x18) .. ":" .. item:read_qword(0x20) end

function stored.each(fn)
    local case = stored.case()
    local inventory = case and case:call("get__CsInventory")
    each(inventory and inventory:get_field("_InventoryItems"), function(entry)
        local item = entry:call("get_Item")
        if item then fn(item) end
    end)
end

function stored.find(key)
    local found
    stored.each(function(item) if not found and stored.key(item) == key then found = item end end)
    return found
end

-- After changing counts: what the game remembers about reloading and shows of the gun.
function stored.changed()
    stored.case():call("get__CsInventory"):call("updateReloadInfos")
    player.equipment:call("updateGunAmmo")
end

function stored.set_count(key, count)
    local item = stored.find(key)
    if not item then return end
    item:call("setItemCount", count)
    stored.changed()
end

-- The gun in hand as an item, or nil. A copy: stored.gun() is the real one.
local function current_gun()
    local item = player and player.equipment and player.equipment:call("getEquipWeaponItem")
    if item and item_type(item:call("get_ItemId")) == GUN then return item end
    return nil
end

function stored.gun()
    local copy = current_gun()
    return copy and stored.find(stored.key(copy))
end

local function set_clip(amount)
    local gun = stored.gun()
    if not gun then last_message = "No gun in hand" return end
    -- More than the clip holds is not stored: the game caps it.
    local max, now = gun:call("get_CurrentAmmoMax"), gun:call("get_CurrentAmmoCount")
    gun:call("setAmmoCount", amount and math.min(now + amount, max) or max)
    stored.changed()
    next_slow_tick = 0
end

local function heal()
    if player then player.hp:call("resetHitPoint()") end
    local ctx = partner()
    local hp = ctx and ctx:call("get_HitPoint")
    if hp then hp:call("resetHitPoint()") end
end

-- What a yellow herb raises.
local function add_max_health(amount)
    if player then player.head:call("addMaxHitPoint", amount) end
end

local function move_to(position)
    undo_pos = player.ctx:call("get_Position")
    -- What the game's own warps end in.
    player.ctx:call("setTransform(via.vec3, via.Quaternion)", position, player.ctx:call("get_Rotation"))
end

local function save_position()
    if not player then return end
    saved_pos = player.ctx:call("get_Position")
    last_message = "Position saved"
end

local function load_position()
    if not player or not saved_pos then return end
    move_to(saved_pos)
    last_message = "Position loaded"
end

local function undo_teleport()
    if not player or not undo_pos then return end
    move_to(undo_pos)
    last_message = "Back at the previous position"
end

local function partner_here()
    local ctx = partner()
    if not ctx then last_message = "Nobody is with you" return end
    ctx:call("setTransform(via.vec3, via.Quaternion)", player.ctx:call("get_Position"), player.ctx:call("get_Rotation"))
    last_message = "Your partner is here"
end


-- Scripted events, or the game moving the camera itself.
local function in_cutscene()
    if player and player.ctx:call("get_IsEventLocked") then return true end
    local system, gui = singleton("chainsaw.CameraSystem"), singleton("chainsaw.GuiManager")
    return (system and system:call("get_IsEventCamera")) or (gui and gui:call("get_IsPlayingEvent")) or false
end

local function is_aiming()
    return player.ctx:call("get_IsHolding") == true
end

local typewriter_open = false -- by us, without a typewriter
-- The menu of the typewriter: save, load, storage and case. The game also opens it without one, between chapters.
local function open_typewriter()
    if not player then last_message = "Load a save first" return end
    local flow = singleton("chainsaw.ArmouryManager"):call("get_FlowController")
    -- While the game is paused, the menu would wait and come up later.
    if in_cutscene() or not flow or flow:call("get_CurrPhase") ~= 0 or singleton("share.PauseManager"):call("isPaused()")
        or singleton("chainsaw.AttacheCaseManager"):call("get_IsAttacheCaseBusy") then
        last_message = "Not now: close other menus first, and not in cutscenes"
        return
    end
    local id = player.ctx:call("get_ID")
    local info = sdk.find_type_definition("chainsaw.ChainsawGuiUtil"):get_method("getInventoryControllers(chainsaw.ContextID)"):call(nil, id)
    if not info or not info:call("isValid") then last_message = "Your inventory is not ready" return end
    local param = sdk.create_instance("chainsaw.ArmouryFlowController.OpenParam"):add_ref()
    param:call(".ctor")
    param:set_field("User", id)
    param:set_field("Info", info)
    param:set_field("StartState", 1) -- SaveLoad
    param:set_field("StartType", 0)  -- SavePoint
    typewriter_open = flow:call("open", param) == true
    last_message = typewriter_open and "Typewriter opened" or "The game refused to open the typewriter"
end

---------------------------------------------------------------- hooks
-- For methods with ref parameters, whose type can be spelled in several ways.
local function find_method(td, signature)
    local name, types = signature:match("^([^(]+)%((.*)%)$")
    for _, m in ipairs(name and td:get_methods() or {}) do
        if m:get_name() == name then
            local list = {}
            for i, t in ipairs(m:get_param_types()) do list[i] = t:get_full_name():gsub("[& ]", "") end
            if table.concat(list, ",") == types:gsub(" ", "") then return m end
        end
    end
    return nil
end

local function hook(type_name, method_name, pre, post)
    local label = type_name:gsub("^chainsaw%.", "") .. "." .. method_name:gsub("%(.*", "")
    local td = sdk.find_type_definition(type_name)
    local m = td and (td:get_method(method_name) or find_method(td, method_name))
    if not m then
        hook_status[#hook_status + 1] = { label, false }
        log.error("[re4_trainer] method not found: " .. label)
        return
    end
    sdk.hook(m, pre, post)
    hook_status[#hook_status + 1] = { label, true }
end

local function store_this(args)
    thread.get_hook_storage().this = sdk.to_int64(args[2])
end

local function this_of(args) return sdk.to_managed_object(args[2]) end
local function pass(ret) return ret end

-- NOTE: a post hook that returns nil makes the game see 0, so always return.
local FALSE, TRUE = sdk.to_ptr(0), sdk.to_ptr(1)
local SKIP = sdk.PreHookResult.SKIP_ORIGINAL

-- Arms are guns and knives in someone's hand.
local function is_mine(arms)
    if not arms or not player or not player.equipment then return false end
    local owner = arms:call("get_OwnerEquipment")
    if owner then return owner:get_address() == player.equipment:get_address() end
    local held = player.equipment:call("getEquipWeapon")
    return held ~= nil and held:get_address() == arms:get_address()
end

local function store_mine(args)
    thread.get_hook_storage().mine = is_mine(this_of(args))
end

-- Damage. calcInfo works out one hit. Its result decides first whether the target dies and is then
-- taken from the health, so it is changed in between.
local KILL = 999999
hook("chainsaw.HitManager", "calcInfo", function(args)
    if not (cfg.god_mode or cfg.god_partner or cfg.one_hit_kill or cfg.damage_taken ~= 1.0 or cfg.damage_dealt ~= 1.0) then
        return
    end
    local storage = thread.get_hook_storage()
    storage.info, storage.target = sdk.to_managed_object(args[3]), sdk.to_managed_object(args[5])
end, function(ret)
    local storage = thread.get_hook_storage()
    if not storage.info or not storage.target then return ret end
    guarded("damage", function()
        local owner = storage.target:call("get_DamageOwner") or storage.target:call("get_GameObject")
        local who, info = owner and people[owner:get_address()], storage.info
        local damage = info:call("get_Damage")
        if not who or damage <= 0 then return end
        local rate = 1.0
        if who == "player" then rate = cfg.god_mode and 0.0 or cfg.damage_taken
        elseif who == "partner" then rate = cfg.god_partner and 0.0 or 1.0
        elseif cfg.one_hit_kill then info:call("set_Damage", KILL) return
        else rate = cfg.damage_dealt end
        if rate ~= 1.0 then info:call("set_Damage", math.floor(math.min(damage * rate, KILL) + 0.5)) end
    end)
    return ret
end)

-- Everything else that costs health, such as fire.
hook("chainsaw.HitPoint", "addDamage", function(args)
    if not cfg.god_mode and not cfg.god_partner then return end
    local who = people[sdk.to_int64(args[2])]
    if (who == "player" and cfg.god_mode) or (who == "partner" and cfg.god_partner) then return SKIP end
end, pass)

hook("chainsaw.HitController", "get_Invincible", function(args)
    if not cfg.no_hits then return end
    local owner = this_of(args):call("get_DamageOwner")
    thread.get_hook_storage().mine = owner ~= nil and people[owner:get_address()] == "player"
end, function(ret)
    if cfg.no_hits and thread.get_hook_storage().mine then return TRUE end
    return ret
end)

-- Blocking and dodging. While an attack is near, the game reports it here every frame. ActTiming is the moment at which
-- a press counts. By then the game has noted whether it is also the moment for a perfect parry (JustTiming).
-- So that is when the button is "pressed", and the same report is given again, which now finds it pressed.
do
    local BLOCK = { option = "auto_block", info = "get_ParryInfo", reserve = "requestReserveParry", accept = "updateParryRequest" }
    local DODGE = { option = "auto_dodge", info = "get_AvoidInfo", reserve = "requestReserveAvoid", accept = "updateAvoidRequest" }
    hook("chainsaw.PlayerHeadActionSign", "onHitActionSign", function(args)
        if not cfg.auto_block and not cfg.auto_dodge then return end
        local storage = thread.get_hook_storage()
        guarded("auto block", function()
            local attack = sdk.to_managed_object(args[3])
            if not attack or not attack:get_field("ActTiming") then return end
            local way = attack:get_field("ButtonType") == 1 and DODGE or BLOCK -- chainsaw.ActionSignButton
            if not cfg[way.option] then return end
            local signs = this_of(args)
            local info = signs:call(way.info)
            if not info or info:call("get_Accepting") then return end -- pressed already
            -- The game sets this again if the attack can be answered, for example if it comes from the front.
            storage.enabled = info:call("get_RequestEnable")
            info:call("set_RequestEnable", false)
            storage.signs, storage.attack, storage.info, storage.way = signs, attack, info, way
        end)
    end, function(ret)
        local s = thread.get_hook_storage()
        if not s.info then return ret end
        guarded("auto block", function()
            if not s.info:call("get_RequestEnable") then
                if s.enabled then s.info:call("set_RequestEnable", true) end
                return
            end
            s.signs:call(s.way.reserve) -- refuses when the player cannot, such as without a knife
            if not s.info:call("get_RequestReserve") then return end
            s.signs:call(s.way.accept)
            s.info:call("addTarget", s.attack)
        end)
        return ret
    end)
end

-- Ammo. The game has this flag for weapons with unlimited ammo.
hook("chainsaw.WeaponItem", "get_IsBulletFull", nil, function(ret)
    if cfg.infinite_clip then return TRUE end
    return ret
end)

-- Items. What is used up is decided inside these methods, so a flag marks that one is running.
-- Selling and dropping go other ways and stay as they are.
local using = { weapon = {}, craft = {}, fire = {} } -- thread -> depth

local function enter(kind)
    return function()
        local id = thread.get_id()
        using[kind][id] = (using[kind][id] or 0) + 1
    end
end

local function leave(kind)
    return function(ret)
        local id = thread.get_id()
        local depth = (using[kind][id] or 1) - 1
        using[kind][id] = depth > 0 and depth or nil
        return ret
    end
end

local INVENTORY = "chainsaw.gui.inventory.CsInventory"
hook(INVENTORY, "use(chainsaw.EquipType, System.Int32, System.Int32)", enter("weapon"), leave("weapon"))
hook(INVENTORY, "craft", enter("craft"), leave("craft"))

-- Healing and other items used from the case.
hook(INVENTORY, "use(chainsaw.InventorySlotType, chainsaw.CsSlotIndex, System.Int32)", function()
    if not cfg.infinite_items then return end
    thread.get_hook_storage().kept = true
    return SKIP
end, function(ret)
    if thread.get_hook_storage().kept then return TRUE end
    return ret
end)

-- Materials.
hook(INVENTORY, "reduce(System.Guid, System.Int32)", function()
    if not cfg.infinite_items or not using.craft[thread.get_id()] then return end
    thread.get_hook_storage().kept = true
    return SKIP
end, function(ret)
    if thread.get_hook_storage().kept then return TRUE end
    return ret
end)

hook(INVENTORY, "reload", function(args)
    if cfg.free_reload then args[5] = TRUE end -- noCost
end, pass)
-- Asked before: with noCost, only whether the clip has room, not whether there is ammo.
hook(INVENTORY, "enableReloadItem", function(args)
    if cfg.free_reload then args[4] = TRUE end -- noCost
end, pass)

local function int_of(arg)
    local n = sdk.to_int64(arg) & 0xFFFFFFFF
    return n >= 0x80000000 and n - 0x100000000 or n
end

-- The ammo in reserve then shows as the infinity symbol, in the game's own states for it (INFINITE_DEFAULT, _EMPTY and
-- _FULL): in the counter of the gun in hand, and in the quick slots, where a sum of -1 means there is no reserve.
hook("chainsaw.gui.RemainingBulletSlotGui", "setAmmoColorPanel", function(args)
    if cfg.free_reload then args[6] = TRUE end -- infiniteAmmo
end, pass)
hook("chainsaw.gui.WeaponShortcutHudSlotGui.SlotGui.AmmoGui", "draw", function(args)
    if cfg.free_reload and int_of(args[5]) >= 0 then args[8] = TRUE end -- sum, ammoInfinite
end, pass)

-- Grenades and other thrown weapons.
hook("chainsaw.Item", "setItemCount", function(args)
    if not cfg.infinite_items or not using.weapon[thread.get_id()] then return end
    local now = this_of(args):call("get_CurrentItemCount")
    if int_of(args[3]) < now then args[3] = sdk.to_ptr(now) end
end, pass)

-- Knives.
hook("chainsaw.Item", "setDurability", function(args)
    if not cfg.unbreakable or not using.weapon[thread.get_id()] then return end
    local now = this_of(args):call("get_CurrentDurability")
    if int_of(args[3]) < now then args[3] = sdk.to_ptr(now) end
end, pass)

-- Body armor.
hook("chainsaw.UniqueInventory", "useDurability", function(args)
    if cfg.unbreakable then args[4] = sdk.to_ptr(0) end
end, pass)

hook("chainsaw.ItemCraftMaterial", "getCurrentRequiredNum", nil, function(ret)
    if cfg.easy_craft then return FALSE end -- 0
    return ret
end)

-- Handling. Both are speeds of an animation.
for _, t in ipairs({ { "get_ReloadSpeedRate", "reload_speed" }, { "get_PumpActionRapidSpeed", "fire_rate" } }) do
    hook("chainsaw.Gun", t[1], store_mine, function(ret)
        if cfg[t[2]] == 1.0 or not thread.get_hook_storage().mine then return ret end
        return sdk.float_to_ptr(sdk.to_float(ret) * cfg[t[2]])
    end)
end

-- This action runs during the firing animation, and holds the next shot back for some of its frames.
-- Faster frames shorten both. The game speeds up pumping and reloading in the same way.
local rapid = { TYPE = "chainsaw.WeaponBehaviorTreeAction_Rapid", sped = {} }

function rapid.set_speed(action, arg, speed)
    local head, motion = action:get_field("_Head"), action:get_field("_Motion")
    if not motion or not head or not player or head:get_address() ~= player.head:get_address() then return end
    local layer = motion:call("getLayer", arg:call("get_HandleID"))
    if layer then layer:call("set_Speed", speed) end
    rapid.layer = speed ~= 1.0 and layer or nil
end

hook(rapid.TYPE, "update", function(args)
    local id = sdk.to_int64(args[2])
    if cfg.fire_rate == 1.0 and not rapid.sped[id] then return end
    guarded("rate of fire", rapid.set_speed, this_of(args), sdk.to_managed_object(args[3]), cfg.fire_rate)
    rapid.sped[id] = cfg.fire_rate ~= 1.0 or nil
end, pass)

hook(rapid.TYPE, "end", function(args)
    local id = sdk.to_int64(args[2])
    if not rapid.sped[id] then return end
    rapid.sped[id] = nil
    guarded("rate of fire", rapid.set_speed, this_of(args), sdk.to_managed_object(args[3]), 1.0)
end, pass)

-- A bullet asks these for its spread. 0 would mean: use the bullet's own.
for _, name in ipairs({ "getRandomRadius_Normal", "getRandomRadius_Fit" }) do
    hook("chainsaw.WeaponCustomManager", name, function(args)
        thread.get_hook_storage().mine = cfg.no_spread and is_mine(sdk.to_managed_object(args[3]))
    end, function(ret)
        if thread.get_hook_storage().mine then return sdk.float_to_ptr(0.0001) end
        return ret
    end)
end

-- A shot turns the view and shakes it: two requests, both from execFire. Other things shake it too.
hook("chainsaw.PlayerEquipment", "execFire", enter("fire"), leave("fire"))
hook("chainsaw.PlayerCameraController", "requestRecoil", function()
    if cfg.no_recoil then return SKIP end
end, pass)
hook("chainsaw.CameraShakeController", "request", function()
    if cfg.no_recoil and using.fire[thread.get_id()] then return SKIP end
end, pass)
hook("chainsaw.PlayerCameraController", "updateHandShake", function()
    if cfg.no_sway then return SKIP end
end, pass)
-- With some weapons, how much of the swaying animation is mixed into the body.
hook("chainsaw.PlayerCameraController", "getHandShakeRate", nil, function(ret)
    if cfg.no_sway then return sdk.float_to_ptr(0.0) end
    return ret
end)

-- With all weapons, a breathing animation (cha0_wp4000H_0163_hold_breath_loop_add) is added to the
-- aiming pose in a layer of its own. It moves the whole body, and the camera with it.
local sway = { ADD = 1, muted = {} } -- ADD: via.motion.BlendMode.AddBlend; muted: number of the layer -> { id, bank, rate }

function sway.update()
    if not player then sway.muted, sway.motion = {}, nil return end
    if not cfg.no_sway and not next(sway.muted) then return end
    if sway.go ~= player.go or not sway.motion then
        sway.go, sway.muted = player.go, {}
        sway.motion = player.go:call("getComponent(System.Type)", sdk.typeof("via.motion.Motion"))
        if not sway.motion then return end
    end
    for i = 0, sway.motion:call("getLayerCount") - 1 do
        local layer = sway.motion:call("getLayer", i)
        local muted = sway.muted[i]
        if muted then
            -- A muted layer no longer has a node to ask for its name.
            if not cfg.no_sway or not layer or layer:call("get_MotionID") ~= muted.id or layer:call("get_MotionBankID") ~= muted.bank then
                if layer then layer:call("set_BlendRate", muted.rate) end
                sway.muted[i], muted = nil, nil
            end
        end
        if cfg.no_sway and not muted and layer and layer:call("get_BlendMode") == sway.ADD then
            local node = layer:call("get_HighestWeightMotionNode")
            local name = node and node:call("get_MotionName")
            if name and name:find("hold_breath", 1, true) then
                muted = { id = layer:call("get_MotionID"), bank = layer:call("get_MotionBankID"), rate = layer:call("get_BlendRate") }
                sway.muted[i] = muted
            end
        end
        if muted then layer:call("set_BlendRate", 0.0) end
    end
end

function sway.reset()
    for i, muted in pairs(sway.muted) do sway.motion:call("getLayer", i):call("set_BlendRate", muted.rate) end
end

-- Shop.
hook("chainsaw.InventoryManager", "reducePTAS", function()
    if cfg.free_shop then return SKIP end
end, pass)

-- The Mercenaries.
local added_time = 0 -- seconds for the next update of the clock
local function keep_timer(type_name, field, option)
    hook(type_name, "update", function(args)
        local more = option == "merc_time" and added_time or 0
        if not cfg[option] and more == 0 then return end
        local storage = thread.get_hook_storage()
        storage.obj = this_of(args)
        if more ~= 0 then
            added_time = 0
            storage.obj:set_field(field, storage.obj:get_field(field) + more)
        end
        if not cfg[option] then storage.obj = nil return end
        storage.time = storage.obj:get_field(field)
    end, function(ret)
        local storage = thread.get_hook_storage()
        if storage.obj and storage.obj:get_field(field) < storage.time then storage.obj:set_field(field, storage.time) end
        return ret
    end)
end
keep_timer("chainsaw.MercenariesTimer", "_RemainTimer", "merc_time")
keep_timer("chainsaw.MercenariesComboCounter", "_Timer", "merc_combo")
keep_timer("chainsaw.MercenariesBulletRushMultiCounter", "_RushTimer", "merc_mayhem")

hook("chainsaw.MercenariesScoreCounter", "requestAddScore", function(args)
    if cfg.merc_score == 1.0 then return end
    local score = int_of(args[3])
    if score > 0 then args[3] = sdk.to_ptr(math.floor(math.min(score * cfg.merc_score, 99999999))) end
end, pass)

---------------------------------------------------------------- unlocks and ranking
-- The results of a playthrough, made once at its end and then copied, saved and shown.
hook("chainsaw.GameStatsManager", "createCampaignClearStatsCurrent", nil, function(ret)
    if not cfg.best_rank and not cfg.result_time then return ret end
    guarded("results", function()
        local record = sdk.to_managed_object(ret)
        if not record then return end
        if cfg.best_rank then record:call("get_Rank"):call("set_Value", 6) end -- GameClearRank.SS, shown as S+
        if cfg.result_time then
            record:call("get_GameClearTime"):call("set_Time", math.floor(cfg.result_minutes) * 60000000)
        end
    end)
    return ret
end)

hook("chainsaw.CampaignManager", "addSaveCount(chainsaw.ChapterID, System.Int32)", store_this, function(ret)
    if cfg.first_save then
        guarded("first save", function() sdk.to_managed_object(thread.get_hook_storage().this):call("set_SaveCount", 1) end)
    end
    return ret
end)

hook("chainsaw.GameRecordManager", "isUnlockBonus", nil, function(ret)
    if cfg.unlock_extras then return TRUE end
    return ret
end)

local function add_points(amount)
    local records = singleton("chainsaw.GameRecordManager")
    if records then records:call("addExPoint", amount) end
end

-- The game ignores those of the other campaign. Its list also has entries that are no challenges: empty
-- ones, one that is no longer used and the trophy for all trophies. It skips those when it checks for all.
local function unlock_challenges()
    local records, count = singleton("chainsaw.GameRecordManager"), 0
    local list = records and records:get_field("GameRecordDataList")
    for _, record in ipairs(list and list:get_elements() or {}) do
        local id = record:call("get_RecordID")
        -- Separate Ways has the ids from 200.
        local unused = records:call(id >= 200 and "ignoreRecordIDCp1011" or "ignoreRecordID", id)
        if not unused and not record:call("get_IsUnlock") then
            records:call("unlockRecord", id)
            if record:call("get_IsUnlock") then count = count + 1 end
        end
    end
    last_message = tr("%d challenges completed", count)
end

---------------------------------------------------------------- crosshair
local crosshair = {
    labels = { "Game default", "Custom", "None" },
    looks = { "The gun's own" },
    -- Name, a weapon that has it, chainsaw.ReticleGuiType of its first variant, number of variants.
    TYPES = { { "Handgun", 4000, 0, 7 }, { "Shotgun", 4100, 100, 7 }, { "Submachine gun", 4200, 200, 4 }, { "Rifle", 4400, 400, 2 },
        { "Magnum", 4500, 500, 3 }, { "Bolt thrower", 4600, 800, 5 }, { "Rocket launcher", 4900, 900, 3 }, { "Knife", 5000, 1000, 2 } },
}
for i, t in ipairs(crosshair.TYPES) do crosshair.looks[i + 1] = t[1] end

function crosshair.is_custom() return cfg.crosshair == 2 end
function crosshair.replaced() return not crosshair.off and cfg.crosshair ~= 1 end

-- The picked type, or nil for the gun's own.
function crosshair.look() return not crosshair.off and crosshair.TYPES[cfg.crosshair_look - 1] or nil end

-- The game picks a type by the kind of weapon and then a variant of it.
hook("chainsaw.ReticleGuiBehavior", "setTypePanelState", function(args)
    local look, gui = crosshair.look(), this_of(args)
    crosshair.forced = nil
    if not look then return end
    local weapon = gui:call("get_CurrTargetWeaponID")
    if weapon < 4000 or weapon > 9999 or gui:call("hasScope") then return end
    crosshair.forced = look
    local storage = thread.get_hook_storage()
    storage.gui, storage.weapon = gui, weapon
    gui:call("set_CurrTargetWeaponID", look[2])
end, function(ret)
    local storage = thread.get_hook_storage()
    if storage.gui then storage.gui:call("set_CurrTargetWeaponID", storage.weapon) end
    return ret
end)

hook("chainsaw.WeaponCustomManager", "getReticleGuiType", nil, function(ret)
    local look = crosshair.forced
    if not look then return ret end
    return sdk.to_ptr(look[3] + math.max(1, math.min(cfg.crosshair_variant, look[4])) - 1)
end)

-- How focused the crosshair looks, 0 to 100. The shots have their own value.
hook("chainsaw.ReticleGuiBehavior", "applyConcentrate", function(args)
    if not cfg.crosshair_fixed or crosshair.off then return end
    this_of(args):call("set_CurrConcentrateRatio", 100.0 * (1.0 - math.max(0.0, math.min(1.0, cfg.crosshair_size))))
end, pass)

-- The game sets the type only when the weapon changes.
function crosshair.refresh(gui)
    local key = crosshair.look() and cfg.crosshair_look * 100 + cfg.crosshair_variant or 0
    if key == (crosshair.shown_look or 0) or not gui:get_field("_OpenParam") then return end
    crosshair.shown_look = key
    gui:call("setTypePanelState")
    gui:call("setTypePanelStatePattern")
end

function crosshair.rgb()
    if cfg.crosshair_rave then return math.random(), math.random(), math.random() end
    if cfg.crosshair_color then return cfg.crosshair_r, cfg.crosshair_g, cfg.crosshair_b end
    return 1.0, 1.0, 1.0
end

-- ColorPanel is around all types. The game's own color is multiplied with ours.
function crosshair.style(gui)
    local panel = gui:get_field("ColorPanel")
    if not panel then return end
    local width, height, r, g, b, alpha = cfg.crosshair_width, cfg.crosshair_height, crosshair.rgb()
    alpha = crosshair.replaced() and 0.0 or 1.0
    if crosshair.off then width, height, r, g, b = 1.0, 1.0, 1.0, 1.0, 1.0 end
    panel:call("set_Scale", Vector3f.new(width, height, 1.0))
    panel:call("set_ColorScale", Vector4f.new(r, g, b, alpha))
end

hook("chainsaw.ReticleGuiBehavior", "lateUpdate", store_this, function(ret)
    local c = crosshair
    if c.look() or c.shown_look then
        guarded("crosshair type", function()
            c.gui = sdk.to_managed_object(thread.get_hook_storage().this)
            if c.gui then c.refresh(c.gui) end
        end)
    end
    -- Once on, keep going to set it back.
    c.styled = c.styled or cfg.crosshair ~= 1 or cfg.crosshair_color or cfg.crosshair_rave
        or cfg.crosshair_width ~= 1.0 or cfg.crosshair_height ~= 1.0
    if c.styled then
        guarded("crosshair", function()
            c.gui = sdk.to_managed_object(thread.get_hook_storage().this)
            if c.gui then c.style(c.gui) end
        end)
    end
    return ret
end)

function crosshair.reset()
    crosshair.off = true
    if not crosshair.gui or not crosshair.gui:call("get_Valid") then return end
    if crosshair.styled then crosshair.style(crosshair.gui) end
    crosshair.refresh(crosshair.gui)
end

---------------------------------------------------------------- weapons
-- Upgrades. The levels are read from the weapon, and changed by what the merchant calls. Ids are
-- chainsaw.gui.ItemCustomCategory; those without a name are repairs and the like.
local upgrades = { NAMES = {
    [0] = "Power", [1] = "Stability", [2] = "Ammo capacity", [3] = "Critical rate", [4] = "Penetration", [9] = "Durability",
    [10] = "Reload speed", [11] = "Rate of fire", [12] = "Ammo use", [13] = "Flame reach",
    [15] = "Exclusive: critical rate", [16] = "Exclusive: power", [17] = "Exclusive: pellet power", [18] = "Exclusive: penetration",
    [19] = "Exclusive: ammo capacity", [20] = "Exclusive: rate of fire", [21] = "Exclusive: durability", [22] = "Exclusive: reload",
    [23] = "Exclusive: attack speed", [24] = "Exclusive: unbreakable", [25] = "Exclusive: blast radius" },
    -- Field of the list, field of the category, type of the category, its first id, how many of it have one.
    KINDS = { { "_CommonLevelInWeapon", "_CommonCustomCategory", "chainsaw.CommonCustomCategory", 0, 3 },
        { "_IndividualLevelInWeapon", "_IndividualCustomCategory", "chainsaw.IndividualCustomCategory", 3, 12 },
        { "_LimitBreakLevelInWeapon", "_LimitBreakCustomCategory", "chainsaw.LimitBreakCustomCategory", 15, 11 } } }

-- The engine's own errors say nothing, so this adds what was being done.
function upgrades.step(name, fn)
    log.info("[re4_trainer] upgrades: " .. name)
    local ok, res = xpcall(fn, with_line)
    if not ok then error("upgrades, " .. name .. ": " .. tostring(res), 0) end
    return res
end

-- -> { { id, name, level, max }, ... }
function upgrades.read(item)
    local list, levels, custom = {}, item:call("get_CustomLevelInWeapon"), singleton("chainsaw.WeaponCustomManager")
    if not levels or not custom then return list end
    local weapon = item:call("get_WeaponId")
    for _, kind in ipairs(upgrades.KINDS) do
        each(levels:get_field(kind[1]), function(entry)
            local category = entry:get_field(kind[2])
            local id = kind[4] + category
            if category < 0 or category >= kind[5] or not upgrades.NAMES[id] then return end
            local max = custom:call("getMaxCustomLevel(chainsaw.WeaponID, " .. kind[3] .. ")", weapon, category)
            local level = entry:get_field("_NowLevel")
            if max > 0 and level >= 0 then list[#list + 1] = { id = id, name = upgrades.NAMES[id], level = level, max = max } end
        end)
    end
    return list
end

-- REFramework cannot create a list of CustomApplyInfo, so the shop makes one for the weapon, with an
-- entry for each of its upgrades. It makes none while one of them is invalid.
function upgrades.new_list(item, count)
    local shop = sdk.find_type_definition("chainsaw.gui.shop.InGameShopGuiUtil")
    local holder = shop:get_method("createCustomParamHolder"):call(nil, item)
    if not holder then error("no holder", 0) end
    local params = holder:get_field("_Params") -- getParams would give copies
    for i = params:call("get_Count") - 1, 0, -1 do
        local param = params:call("get_Item", i)
        if not param or not param:call("get_IsValid") then params:call("RemoveAt", i) end
    end
    local list = shop:get_method("generateCustomApplyInfos"):call(nil, holder)
    local have = list and list:call("get_Count") or 0
    if have < count then error(string.format("%d entries for %d changes", have, count), 0) end
    for i = have - 1, count, -1 do list:call("RemoveAt", i) end
    return list
end

-- The merchant does the exclusive upgrades apart from the rest. changes: { { id, now, new }, ... }
function upgrades.apply(case, item, changes, exclusive)
    if #changes == 0 then return end
    local text, level = {}, 0
    local list = upgrades.step("make the list", function() return upgrades.new_list(item, #changes) end)
    upgrades.step("fill in the list", function()
        for i, c in ipairs(changes) do
            local change = list:call("get_Item", i - 1)
            change:set_field("CustomCategory", c[1])
            change:set_field("NowLevel", c[2])
            change:set_field("ApplyLevel", c[3])
            level, text[i] = math.max(level, c[3]), string.format("%d: %d to %d", c[1], c[2], c[3])
        end
    end)
    local id = item:call("get_ID")
    local done = upgrades.step("customize " .. item:call("get_ItemId") .. " (" .. table.concat(text, ", ") .. ")",
        function() return case:call("customize", id, list) end)
    if not done then last_message = "The game refused the upgrade" return end
    -- How it was paid for: 0 not at all, 1 with money.
    if exclusive then
        upgrades.step("exclusive", function() case:call("setLimitBreakCustomPattern", id, level > 0 and 1 or 0) end)
    end
end

-- pick(stat) gives the new level, or nil to leave it.
function upgrades.set(key, pick)
    local case, item = stored.case(), stored.find(key)
    if not case or not item then last_message = "You no longer carry that weapon" return end
    local normal, exclusive = {}, {}
    for _, stat in ipairs(upgrades.read(item)) do
        local new = pick(stat)
        new = new and math.max(0, math.min(stat.max, new))
        if new and new ~= stat.level then table.insert(stat.id >= 15 and exclusive or normal, { stat.id, stat.level, new }) end
    end
    upgrades.apply(case, item, normal, false)
    upgrades.apply(case, item, exclusive, true)
end

-- Values of a gun beyond its upgrades, until the game is closed. by_weapon is for what the game asks for
-- during play: weapon id -> { clip, critical, pierce }. tuned is for its data, shared by all guns of a
-- kind: key -> { undo }.
local gun_stats = { by_weapon = {}, tuned = {} }

function gun_stats.hook(type_name, method, key, id_of, convert)
    hook(type_name, method, function(args)
        if next(gun_stats.by_weapon) then thread.get_hook_storage().weapon = id_of(args) end
    end, function(ret)
        local stats = gun_stats.by_weapon[thread.get_hook_storage().weapon or -1]
        if stats and stats[key] then return convert(stats[key]) end
        return ret
    end)
end
function gun_stats.of_arms(args)
    local arms = sdk.to_managed_object(args[3])
    return is_mine(arms) and arms:call("get_WeaponID") or nil
end
gun_stats.hook("chainsaw.WeaponItem", "get_CurrentAmmoMax", "clip", function(args) return this_of(args):call("get_WeaponId") end, sdk.to_ptr)
for _, kind in ipairs({ "_Normal", "_Fit" }) do
    -- 0 would mean: use the bullet's own.
    gun_stats.hook("chainsaw.WeaponCustomManager", "getCriticalRate" .. kind, "critical", gun_stats.of_arms,
        function(v) return sdk.float_to_ptr(math.max(v, 0.0001)) end)
    gun_stats.hook("chainsaw.WeaponCustomManager", "getThroughNum" .. kind, "pierce", gun_stats.of_arms, sdk.to_ptr)
end

-- The gun in hand and the data of its shots: { arms, id, lives, around, scatter }.
function gun_stats.current()
    local arms = current_gun() and player.equipment:call("getEquipWeapon")
    if not arms or not is_a(arms, "chainsaw.Gun") then return nil end
    local gun = { arms = arms, id = arms:call("get_WeaponID"), lives = {}, scatter = {} }
    local generator = arms:call("get_ShellGenerator")
    local data = generator and generator:call("get_UserData")
    local function add_life(info)
        local life = info and info:call("get_LifeInfo")
        if life and life:get_field("_Type") == 2 then gun.lives[#gun.lives + 1] = life end -- ends after a distance
    end
    if data and is_a(data, "chainsaw.ShotgunShellGeneratorUserData") then
        add_life(data:call("get_CenterShellInfoUserData"))
        add_life(data:call("get_AroundShellInfoUserData"))
        gun.around = data:call("get_AroundShellSetting")
        if gun.around then gun.scatter = { gun.around:call("get_CenterScatterParam"), gun.around:call("get_AroundScatterParam") } end
    elseif data and is_a(data, "chainsaw.BulletShellGeneratorUserData") then
        add_life(data:call("get_ShellInfoUserData"))
    end
    return gun
end

-- Keeps how to undo the first change of something.
function gun_stats.remember(key, undo)
    if not gun_stats.tuned[key] then gun_stats.tuned[key] = { undo = undo } end
    return gun_stats.tuned[key]
end

function gun_stats.set_field(obj, field, value)
    local old = obj:get_field(field)
    gun_stats.remember(obj:get_address() .. field, function() obj:set_field(field, old) end)
    obj:set_field(field, value)
end

-- A ScatterParam is two ranges of angles, so four floats after the object's header.
function gun_stats.scale_scatter(obj, rate)
    local old = {}
    for i = 0, 3 do old[i] = obj:read_float(0x10 + i * 4) end
    local entry = gun_stats.remember(obj:get_address() .. "scatter", function()
        for i = 0, 3 do obj:write_float(0x10 + i * 4, old[i]) end
    end)
    entry.old, entry.rate = entry.old or old, rate
    for i = 0, 3 do obj:write_float(0x10 + i * 4, entry.old[i] * rate) end
end

function gun_stats.set(key, value)
    local gun = gun_stats.current()
    if not gun then return end
    if key == "range" then
        for _, life in ipairs(gun.lives) do gun_stats.set_field(life, "_Distance", value) end
    elseif key == "pellets" then
        if gun.around then gun_stats.set_field(gun.around, "_AroundBulletCount", value) end
    elseif key == "scatter" then
        for _, param in ipairs(gun.scatter) do gun_stats.scale_scatter(param, value) end
    else
        local stats = gun_stats.by_weapon[gun.id] or {}
        gun_stats.by_weapon[gun.id] = stats
        stats[key] = value
        local item = key == "clip" and stored.gun()
        if item then item:call("onCustomized") stored.changed() end -- takes out rounds that no longer fit
    end
end

function gun_stats.reset()
    gun_stats.by_weapon = {}
    for _, entry in pairs(gun_stats.tuned) do pcall(entry.undo) end
    gun_stats.tuned = {}
    local item = stored.gun()
    if item then item:call("onCustomized") stored.changed() end
end

-- For the menu.
function gun_stats.read()
    local gun = gun_stats.current()
    if not gun then return nil end
    local stats, scatter = gun_stats.by_weapon[gun.id] or {}, gun.scatter[1] or gun.scatter[2]
    local tuned = scatter and gun_stats.tuned[scatter:get_address() .. "scatter"]
    local custom = singleton("chainsaw.WeaponCustomManager")
    return { id = gun.id, clip = current_gun():call("get_CurrentAmmoMax"),
        critical = stats.critical or math.max(0.0, custom and custom:call("getCriticalRate_Normal", gun.arms) or 0.0),
        pierce = stats.pierce or math.max(1, custom and custom:call("getThroughNum_Normal", gun.arms) or 1),
        range = gun.lives[1] and gun.lives[1]:get_field("_Distance"),
        pellets = gun.around and gun.around:get_field("_AroundBulletCount"),
        scatter = scatter and (tuned and tuned.rate or 1.0) }
end

---------------------------------------------------------------- items
local ARMOR = 124001600 -- UniqueInventoryController._ArmorItemId. The game counts it as unique, and type 8 is never used.
local ITEM_TYPES = { -- chainsaw.ItemType, name. The menu sorts them by name.
    { 1, "Ammo" }, { "armor", "Armor" }, { "case", "Case designs" }, { 2, "Healing" }, { 0, "Key items" }, { "charm", "Keychains" },
    { MELEE, "Knives" }, { 4, "Materials" }, { 7, "Throwables" }, { "token", "Tokens" }, { 9, "Treasures" },
    { 10, "Treasures to fill" }, { 14, "Unique" }, { 3, "Weapon parts" }, { GUN, "Weapons" },
}
local types_sorted = nil -- the language they are sorted for
local function sort_item_types()
    if types_sorted == lang.active then return end
    types_sorted = lang.active
    -- Japanese and Chinese have no simple order by character, so they keep the English one.
    local english = types_sorted == "ja" or types_sorted == "zh_cn" or types_sorted == "zh_tw"
    local function key(c)
        local name = (english and c[2] or tr(c[2])):lower()
        for letter, plain in pairs({ ["É"] = "e", ["Ú"] = "u", ["ä"] = "a", ["أ"] = "ا" }) do name = name:gsub(letter, plain) end
        return name
    end
    table.sort(ITEM_TYPES, function(a, b) return key(a) < key(b) end)
end
-- The game counts these as unique or key items.
local SUBTYPES = { { "isToken", "token" }, { "isCharm", "charm" }, { "isAttacheCaseSkin", "case" } }
local ONE_ONLY = { [0] = true, [GUN] = true, [MELEE] = true, [3] = true, [10] = true, [14] = true, armor = true, charm = true, case = true }
local catalog = nil -- type -> { { id, name, label, type, tip }, ... }
local item_names = {}
function lang.forget_names() catalog, item_names = nil, {} end

-- A text of the game in its language, without its formatting, or nil.
local function message_text(guid)
    local get_message = sdk.find_type_definition("via.gui.message"):get_method("get(System.Guid)")
    local ok, text = pcall(function() return get_message:call(nil, guid) end)
    text = ok and text_of(text)
    text = text and text:gsub("<[bB][rR]%s*/?>", " "):gsub("<ICON[^>]*>", tr("[button]")):gsub("<[^>]*>", "")
        :gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    return text and text ~= "" and not text:find("#Rejected#", 1, true) and text or nil
end

local function item_name(id)
    if item_names[id] ~= nil then return item_names[id] or nil end
    local items = singleton("chainsaw.ItemManager")
    local messages = items and items:call("get_ItemMessageManager")
    if not messages then return nil end
    item_names[id] = message_text(messages:call("getItemNameMsgId", id)) or false
    return item_names[id] or nil
end

-- What a keychain does. The captions of some name another effect than they have, so ask for the effect, as the case does.
local function charm_text(id)
    local effects, message = singleton("chainsaw.StatusEffectManager"), sdk.find_type_definition("via.gui.message")
    local list, lines = effects and effects:call("getItemEffects", id), {}
    for i = 0, (list and list:call("get_Count") or 0) - 1 do
        local effect = list:call("get_Item", i)
        local value = effects:call("getStatusEffectValue(chainsaw.ItemID, chainsaw.StatusEffectID)", id, effect)
        -- 100700 is more bolts from crafting, but has no text. 150000 has it.
        local digits = string.format("%07d", effect == 100700 and 150000 or effect)
        local name = "CH_Mes_Main_StatusEffectID_00_" .. digits:gsub("^(...)(...)(.)$", "%1_%2_%3")
        local text = message_text(message:get_method("getGuidByName(System.String)"):call(nil, name))
        if text then
            -- "{0}% off" is stored as a negative number.
            value = math.floor(text:find("{0}%", 1, true) and math.abs(value) or value)
            lines[#lines + 1] = text:gsub("{0}", tostring(value))
        end
    end
    return #lines > 0 and table.concat(lines, " ") or nil
end

local function item_tip(id, kind)
    local ok, text = pcall(function()
        if kind == "charm" then return charm_text(id) end
        return message_text(singleton("chainsaw.ItemManager"):call("get_ItemMessageManager"):call("getItemCaptionMsgId", id))
    end)
    return ok and text or nil
end

local function build_catalog()
    if not singleton("chainsaw.ItemManager") then return end
    item_names = {}
    local found = {}
    for _, field in ipairs(sdk.find_type_definition("chainsaw.ItemID"):get_fields()) do
        local id = field:is_static() and field:get_data(nil)
        local name = id and id ~= -1 and item_name(id)
        if name then -- the rest is unused
            local kind, define = item_type(id), sdk.find_type_definition("chainsaw.ItemIDDefine")
            for _, t in ipairs(SUBTYPES) do
                if define:get_method(t[1]):call(nil, id) then kind = t[2] end
            end
            if id == ARMOR then kind = "armor" end
            found[kind] = found[kind] or {}
            table.insert(found[kind], { id = id, name = name, type = kind, tip = item_tip(id, kind) })
        end
    end
    if not next(found) then return end
    for _, list in pairs(found) do
        table.sort(list, function(a, b) return a.name < b.name or a.name == b.name and a.id < b.id end)
        -- A few recipes share a name. Keychains have the names of other items, but a list of their own.
        for i, e in ipairs(list) do
            local before, after = list[i - 1], list[i + 1]
            e.nth = before and before.name == e.name and before.nth + 1 or 1
            e.label = (e.nth > 1 or after and after.name == e.name) and e.name .. " (" .. e.nth .. ")" or e.name
        end
    end
    catalog = found
end

-- The inventories a picked up item can go to: the case, and those for keys, treasures and unique items.
local function add_item(entry, count)
    if not player then last_message = "Load a save first" return end
    local util = sdk.find_type_definition("chainsaw.ChainsawGuiUtil")
    local all = util:get_method("getInventoryControllers(chainsaw.ContextID)"):call(nil, player.ctx:call("get_ID"))
    if not all or not all:call("isValid") then last_message = "Your inventory is not ready" return end
    local case, keys, treasures, unique = all:get_field("InventoryController"), all:get_field("KeyItemInventoryController"),
        all:get_field("TreasureInventoryController"), all:get_field("UniqueInventoryController")
    local generate, fits, add = util:get_method("generateItem"), util:get_method("enableAddAppropriateInventory"),
        util:get_method("addAppropriateInventory")
    if ONE_ONLY[entry.type] then count = 1 end
    local left = count
    while left > 0 do
        -- -1: the durability and kind of ammo a new one has. 0: rounds, so guns are filled below, as the game does for bonus weapons.
        local item = generate:call(nil, entry.id, left, -1, -1, 0, false)
        if not item then last_message = tr("The game cannot make %s", entry.name) return end
        if entry.type == GUN then item:call("setAmmoCount", item:call("get_CurrentAmmoMax")) end
        local stack = math.max(1, item:call("get_StackMax"))
        if left > stack then item:call("setItemCount", stack) end
        local n = math.min(left, stack)
        if not fits:call(nil, item, case, keys, treasures, unique) then break end
        if not add:call(nil, item, case, keys, treasures, unique) then break end
        left = left - n
    end
    local added = count - left
    last_message = added == count and tr("Added %s x%d", entry.name, added)
        or tr("No room: added %d of %d %s", added, count, entry.name)
    return added == count
end

-- For keychains and case designs: one of each that the player does not have.
local function add_missing(list)
    if not player then last_message = "Load a save first" return end
    local util, charms = sdk.find_type_definition("chainsaw.ChainsawGuiUtil"), singleton("chainsaw.CharmManager")
    local all = util:get_method("getInventoryControllers(chainsaw.ContextID)"):call(nil, player.ctx:call("get_ID"))
    if not all or not all:call("isValid") or not charms then last_message = "Your inventory is not ready" return end
    local unique, added = all:get_field("UniqueInventoryController"), 0
    for _, entry in ipairs(list) do
        local fitted = entry.type == "charm" and charms:call("checkEquipCharm", entry.id)
        if not fitted and not unique:call("existsItem(chainsaw.ItemID)", entry.id) then
            if not add_item(entry, 1) then return end -- add_item says why
            added = added + 1
        end
    end
    last_message = added > 0 and tr("Added %d you did not have", added) or "You have all of them"
end

local function set_case_size(size)
    local case = player and player.equipment and player.equipment:call("get_InventoryController")
    if not case then last_message = "Load a save first" return end
    -- true: only to a larger size. In a smaller one, the game removes the items that do not fit.
    last_message = case:call("changeSize", size, true) and "Attache case changed" or "Your case is not smaller than that"
end

local function add_money(amount)
    local inventory = player and singleton("chainsaw.InventoryManager")
    if not inventory then last_message = "Load a save first" return end
    inventory:call("addPTAS", amount, false)
end

local function add_spinels(amount)
    local shop = player and singleton("chainsaw.InGameShopManager")
    if not shop then last_message = "Load a save first" return end
    shop:call("addSpinelCount", amount)
end

local function current_scene()
    return sdk.find_type_definition("via.SceneManager"):get_method("get_CurrentScene"):call(nil)
end

local function update_player()
    if cfg.game_speed ~= 1.0 or game_speed_applied then
        local scene = current_scene()
        if scene then
            scene:call("set_TimeScale", cfg.game_speed)
            game_speed_applied = cfg.game_speed ~= 1.0
        end
    end
end

local function refresh_view()
    local v = { items = {}, weapons = {} }
    local records = singleton("chainsaw.GameRecordManager")
    v.points = records and records:call("getExPoint")
    if player then
        v.health, v.max_health = player.hp:call("get_CurrentHitPoint"), player.hp:call("get_DefaultHitPoint")
        v.position = player.ctx:call("get_Position")
        local gun = current_gun()
        if gun then v.loaded, v.capacity = gun:call("get_CurrentAmmoCount"), gun:call("get_CurrentAmmoMax") end
        v.gun = guarded("gun in hand", gun_stats.read)
        local inventory, shop = singleton("chainsaw.InventoryManager"), singleton("chainsaw.InGameShopManager")
        v.money = inventory and inventory:call("get_CurrPTAS")
        v.spinels = shop and shop:call("get_CurrSpinelCount")
        local ctx = partner()
        local hp = ctx and ctx:call("get_HitPoint")
        if hp then v.partner = string.format("%d / %d", hp:call("get_CurrentHitPoint"), hp:call("get_DefaultHitPoint")) end
        local case = player.equipment and player.equipment:call("get_InventoryController")
        if case then v.case = case:call("get_CurrInventorySize") end
        if not catalog then build_catalog() end
        stored.each(function(item)
            local id = item:call("get_ItemId")
            v.items[#v.items + 1] = { key = stored.key(item), name = item_name(id) or tostring(id), type = item_type(id),
                count = item:call("get_CurrentItemCount"), max = item:call("get_StackMax") }
            local kind = v.items[#v.items]
            if kind.type == GUN or kind.type == MELEE then
                v.weapons[#v.weapons + 1] = { key = kind.key, name = kind.name, stats = guarded("upgrades", upgrades.read, item) or {} }
            end
        end)
        table.sort(v.items, function(a, b) return a.name < b.name end)
        table.sort(v.weapons, function(a, b) return a.name < b.name end)
    end
    view = v
end

---------------------------------------------------------------- ESP, aimbot, triggerbot
local AIM_POINTS = { "Head", "Body", "Nearest" }
local HEAD_JOINTS = { "head", "neck_1", "neck_0", "neck" }
local BODY_JOINTS = { "spine_2", "spine_1", "chest", "spine_0", "hip", "cog" }

-- From what the classes of each kind do. Not compared with the game yet.
local ENEMY_NAMES = { -- chainsaw.CharacterKindID
    [200000] = "Ganado",       -- ch1_c0z0
    [200001] = "Ganado",
    [200002] = "Ganado",
    [200003] = "Chainsaw Ganado", -- ch1_d1z1: the engine can stall
    [200004] = "Colmillos",    -- ch1_d2z0: tentacles, garden
    [200005] = "Novistador",   -- ch1_d3z0: wings, camouflage
    [200006] = "El Gigante",   -- ch1_f0z0: throws a house, the dog helps
    [200007] = "Del Lago",     -- ch1_f1z0: harpoons, boat
    [200008] = "Garrador",     -- ch1_d0z0: goes by hearing
    [200009] = "Plaga",        -- ch1_e0z0: jumps, comes out of bodies
    [200010] = "Brute",        -- ch1_c8z0
    [200011] = "Krauser",      -- ch1_b7z0: knife, bow, parry
    [200012] = "Regenerador",  -- ch1_d4z0: grows parts back
    [200013] = "Krauser",      -- ch1_f7z0: mutated
    [200014] = "Iron Maiden",  -- ch1_d5z0
    [200015] = "Verdugo",      -- ch1_f2z0: tail, can be frozen
    [200016] = "Armadura",     -- ch1_d6z0: sword, a parasite comes out
    [200017] = "Salazar",      -- ch1_f6z0
    [200018] = "Saddler",      -- ch1_f8z0
    [200019] = "Mendez",       -- ch1_b5z1: can carry Ashley off
    [200020] = "Mendez",       -- ch1_f4z1: stretches
    [200021] = "Mendez",       -- ch1_f5z1: hangs from beams, barrels
}

local targets = {}      -- living enemies: those of refresh_people, with name, head and body
local foes = {}         -- address of an enemy's object or transform, also of dead ones -> context address
local aim_target = nil  -- the entry of targets the aimbot is following
-- aim: where silent aim sends a shot fired now: { target, body }. False: nowhere, the crosshair is
-- on an object the player may want to shoot. Nil: no target.
local silent = { aim = nil }
local last_aim = 0
local esp_view = nil    -- snapshot for drawing: { fov, enemies }
local cast_ray, cast_query, cast_result, bullet_filter, damage_filter
local trigger = nil     -- while the triggerbot is on an enemy: { pressed, since }

-- Enemies do not share one skeleton, so look for the usual names.
local function find_joints(target)
    local by_name = {}
    local joints = target.transform:call("get_Joints")
    if not joints then return end
    for _, joint in ipairs(joints:get_elements()) do
        local name = joint:call("get_Name")
        if name then by_name[name:lower()] = joint end
    end
    local function first(names)
        for _, name in ipairs(names) do
            if by_name[name] then return by_name[name] end
        end
    end
    target.head, target.body = first(HEAD_JOINTS), first(BODY_JOINTS)
    target.searched = true
end

-- Who is in the world, for the damage options and for targeting.
local enemies = {} -- { key, ctx, hp, go, transform, kind }
local function refresh_people()
    people, foes, enemies = {}, {}, {}
    local characters = player and manager()
    if not characters then return end
    remember(player.ctx, "player")
    local ctx = partner()
    if ctx then remember(ctx, "partner") end
    each(characters:call("get_EnemyContextList"), function(enemy)
        local kind = enemy:call("get_KindID")
        if kind >= 80000 and kind <= 81108 then return end -- animals
        local go = enemy:call("get_Valid") and enemy:call("get_BodyGameObject")
        local hp = go and go:call("get_Valid") and enemy:call("get_HitPoint")
        if not hp then return end
        remember(enemy, "enemy")
        local key, transform, head_go = enemy:get_address(), go:call("get_Transform"), enemy:call("get_HeadGameObject")
        foes[go:get_address()], foes[transform:get_address()] = key, key
        if head_go then
            foes[head_go:get_address()], foes[head_go:call("get_Transform"):get_address()] = key, key
        end
        enemies[#enemies + 1] = { key = key, ctx = enemy, hp = hp, go = go, transform = transform, kind = kind }
    end)
end

-- After this, a real typewriter gives the camera back to the player. Without one the game would hang, so close
-- like the normal case does, which gives it back itself.
hook("chainsaw.AttacheCaseSetupController", "close", function(args)
    if not typewriter_open then return end
    typewriter_open = false
    guarded("typewriter", function()
        local param = sdk.to_managed_object(args[3])
        if param and param:get_field("OpenType") == 4 then param:set_field("OpenType", 0) end -- Gimmick_Armoury, Default
    end)
end, function(ret) return ret end)

-- At the end of this, every frame, the game sets the time of each character's body to that of all characters
-- (-1, or slower for a moment after a heavy hit). Head and mind go on, which does not matter without a body.
hook("chainsaw.CharacterBodyUpdater", "update", function(args)
    if player and (freeze_enemies or cfg.move_speed ~= 1.0) then
        thread.get_hook_storage().body = this_of(args)
    end
end, function(ret)
    local updater = thread.get_hook_storage().body
    if updater then
        guarded("speed of characters", function()
            local go = updater:call("get_GameObject")
            if not go then return end
            if go == player.go then
                -- Not in events: they would lose their timing.
                if cfg.move_speed ~= 1.0 and not in_cutscene() then go:call("set_TimeScale", cfg.move_speed) end
            elseif freeze_enemies and foes[go:get_address()] then
                go:call("set_TimeScale", 0.0)
            end
        end)
    end
    return ret
end)

local function refresh_targets()
    local old, list, still_active = {}, {}, false
    for _, t in ipairs(targets) do old[t.key] = t end
    for _, e in ipairs(enemies) do
        local t = old[e.key]
        if not t or t.go ~= e.go then
            t = e
            t.name = ENEMY_NAMES[e.kind] or tr("Enemy %s", e.kind)
        end
        -- Enemies the game has put aside are not drawn.
        if t.go:call("get_Draw") and t.hp:call("get_CurrentHitPoint") > 0 then
            if not t.searched then find_joints(t) end
            list[#list + 1] = t
            still_active = still_active or t == aim_target
        end
    end
    targets = list
    if not still_active then aim_target = nil end
end

local function is_alive(t)
    return t.go:call("get_Valid") and t.hp:call("get_CurrentHitPoint") > 0
end

-- Animations of enemies can change the damage they take, down to none at all. The game sets this rate anew every
-- frame and resets it in between, so it is noted here when it is set.
silent.rates = {} -- address of an enemy's rate -> until when it takes no damage
hook("chainsaw.EnemyBodyUpdater.EnemyMotionDamageRate", "setRate", store_this, function(ret)
    if not cfg.aimbot and not cfg.triggerbot then return ret end
    guarded("damage rate", function()
        local this = thread.get_hook_storage().this
        local rate = this and sdk.to_managed_object(this):call("get_DamageRate")
        if rate then silent.rates[this] = rate <= 0 and os.clock() + 0.15 or nil end
    end)
    return ret
end)
function silent.no_damage(t)
    local body = next(silent.rates) and t.ctx:call("get_BodyUpdater")
    local rate = body and is_a(body, "chainsaw.EnemyBodyUpdater") and body:call("get_MotionDamageRate")
    return rate and (silent.rates[rate:get_address()] or 0) > os.clock()
end

-- States in which the code of a kind takes all damage out of every hit. None of the flags of its health tells.
silent.UNHURT = {
    -- Some Ganados only fake their death: the deadly hit gives them full health back, until they get up again.
    { "chainsaw.Ch1c0HeadUpdaterCommon", function(head) return head:call("get_CurrentRevivalState") == 2 end }, -- RevivalFakeDead
    { "chainsaw.Ch1b5z1HeadUpdater", function() return true end }, -- Mendez before his fight
    { "chainsaw.Ch1b7z0HeadUpdater", function(head) -- Krauser, when he leaves
        return head:call("get__ExitModeState") ~= 0 or head:call("get__LastGranadeThrow")
    end },
    { "chainsaw.Ch1f7z0HeadUpdater", function(head, t) -- Krauser, mutated: JumpHide, FallAttack
        local action = head:call("get_CurrentAction")
        return action == 2310969366 or (action == 1207400636 and not t.ctx:call("isThinkType2"))
    end },
}
function silent.unhurt(t)
    local head = t.ctx:call("get_HeadUpdater")
    for _, kind in ipairs(head and silent.UNHURT or {}) do
        if is_a(head, kind[1]) then return kind[2](head, t) end
    end
    return false
end

-- The story can keep any enemy from being hurt until something has happened.
function silent.spared(t)
    local spawn = t.ctx:call("get_CharacterSpawnParam")
    return spawn ~= nil and is_a(spawn, "chainsaw.EnemySpawnParam") and spawn:call("isConditionEnableNoDamageCtrlFlag")
end

-- Whether shooting at a living enemy is of use. Hits on invincible ones are dropped by the game.
-- NoDeath: it bleeds and keeps 1 health, so there is something to shoot at until then. Ganados that are to get a parasite have
-- it all their life, and the deadly hit is what brings the parasite out.
-- Immortal: gets full health back instead of dying. Ordinary enemies are left alone then, bosses not.
silent.ORDINARY = { [200000] = true, [200001] = true, [200002] = true, [200003] = true, [200004] = true, [200005] = true,
    [200008] = true, [200009] = true, [200010] = true, [200016] = true }
silent.PARASITES = { [200012] = true, [200014] = true } -- Regenerador, Iron Maiden: their parasites must be shot
function silent.can_hurt(t)
    if t.hp:call("get_Invincible") or t.hp:call("get_NoDamage") or silent.spared(t) then return false end
    if silent.PARASITES[t.kind] then return true end
    if silent.no_damage(t) or silent.unhurt(t) then return false end
    if t.hp:call("get_Immortal") and silent.ORDINARY[t.kind] then return false end
    if t.hp:call("get_CurrentHitPoint") > 1 or not (t.hp:call("get_NoDeath") or t.hp:call("get_Immortal")) then return true end
    local head = t.ctx:call("get_HeadUpdater")
    return head ~= nil and is_a(head, "chainsaw.Ch1c0HeadUpdaterCommon") and head:get_field("parasiteState") == 1 -- Wait
end

-- The enemy a ray hit, as the key of its target.
local function foe_of(hit, root)
    return foes[hit:get_address()] or (root and foes[root:get_address()]) or nil
end

local function target_points(t)
    local root = t.transform:call("get_Position")
    local head = t.head and t.head:call("get_Position")
    local body = t.body and t.body:call("get_Position")
    local fallback = Vector3f.new(root.x, root.y + 1.0, root.z)
    return head or body or fallback, body or head or fallback, root
end

-- Position and axes of the camera. Cameras look along their negative Z axis.
local function camera_pose()
    local camera = sdk.get_primary_camera()
    if not camera then return nil end
    local m = camera:call("get_WorldMatrix")
    return Vector3f.new(m[3].x, m[3].y, m[3].z), Vector3f.new(-m[2].x, -m[2].y, -m[2].z), camera
end

-- The engine does not check the object behind a hit: when it was just destroyed, its address leads
-- nowhere and REFramework raises "is not a managed object". Such a hit counts as nothing there.
-- Any other error is passed on, see targeting().
local function hit_object(index)
    local ok, hit, root = pcall(function()
        local collidable = cast_result:call("getContactCollidable", index)
        local go = collidable and collidable:call("get_GameObject")
        if not go or not go:call("get_Valid") then return nil end
        local transform = go:call("get_Transform")
        return go, transform and transform:call("get_Root")
    end)
    if ok then return hit, root end
    if not tostring(hit):find("is not a managed object", 1, true) then error(hit, 0) end
    return nil
end

-- A ray like the ones of the game's aim assist.
-- Calls visit(object, its root transform, index) for everything the ray hits except the
-- player, nearest first, until it returns something other than nil.
local function cast(from, to, filter, visit)
    cast_query:call("set_FilterInfo", filter)
    cast_query:call("setRay(via.vec3, via.vec3)", from, to)
    cast_result:call("clear")
    cast_ray:call(nil, cast_query, cast_result)
    local own = player.own
    for i = 0, math.min(cast_result:call("get_NumContactPoints"), 16) - 1 do
        local hit, root = hit_object(i)
        if hit and not own[hit:get_address()] and not (root and own[root:get_address()]) then
            local result = visit(hit, root, i)
            if result ~= nil then return result end
        end
    end
    return nil
end

local function prepare_cast()
    if cast_ray then return end
    bullet_filter = static_value("chainsaw.CollisionUtil.Filter", "EffectCheckShell")
    damage_filter = static_value("chainsaw.CollisionUtil.Filter", "DamageCheckOtherThanPlayer")
    cast_result = sdk.create_instance("via.physics.CastRayResult"):add_ref()
    cast_query = sdk.create_instance("via.physics.CastRayQuery"):add_ref()
    cast_query:call("clearOptions")
    cast_query:call("enableAllHits")
    cast_query:call("enableNearSort")
    cast_ray = sdk.find_type_definition("via.physics.System")
        :get_method("castRay(via.physics.CastRayQuery, via.physics.CastRayResult)")
end

local function can_see(from, to, t)
    prepare_cast()
    -- The first thing that is not the player decides.
    return cast(from, to, bullet_filter, function(hit, root)
        return hit == t.go or root == t.transform or (t.key ~= nil and foe_of(hit, root) == t.key)
    end) ~= false
end

-- Rays are not free, so each enemy is checked ten times a second.
local function update_visible(t, from, to)
    local now = os.clock()
    if t.visible == nil or now >= t.next_check then
        t.visible = can_see(from, to, t)
        t.next_check = now + 0.1
    end
    return t.visible
end

local function wrap_degrees(a) return (a + 180.0) % 360.0 - 180.0 end

-- Turn needed to look from the camera at a point, in degrees: yaw (left is positive),
-- pitch (up is positive) and the angle between the point and the crosshair.
local function angles_to(from, forward, to)
    local x, y, z = to.x - from.x, to.y - from.y, to.z - from.z
    local length = math.sqrt(x * x + y * y + z * z)
    if length < 0.01 then return nil end
    x, y, z = x / length, y / length, z / length
    local function clamp(v) return math.max(-1.0, math.min(1.0, v)) end
    local yaw = math.deg(math.atan(-x, -z) - math.atan(-forward.x, -forward.z))
    local pitch = math.deg(math.asin(clamp(y)) - math.asin(clamp(forward.y)))
    local off = math.deg(math.acos(clamp(x * forward.x + y * forward.y + z * forward.z)))
    return wrap_degrees(yaw), pitch, off
end

local function aim_at(t, from, forward, max_angle)
    if not is_alive(t) or not silent.can_hurt(t) then return nil end
    local head, body = target_points(t)
    local at_body = cfg.aim_point == 2
    local point = at_body and body or head
    local yaw, pitch, off = angles_to(from, forward, point)
    if cfg.aim_point == 3 then
        local yaw2, pitch2, off2 = angles_to(from, forward, body)
        if off2 and (not off or off2 < off) then
            at_body, point, yaw, pitch, off = true, body, yaw2, pitch2, off2
        end
    end
    if not off or off > max_angle then return nil end
    if cfg.aim_visible and not update_visible(t, from, point) then return nil end
    return { yaw = yaw, pitch = pitch, off = off, body = at_body }
end

function silent.reacts(go)
    for _, c in ipairs(go:call("get_Components"):get_elements()) do
        if is_a(c, "chainsaw.HitController") then return true end
    end
    return false
end

-- Whether the crosshair is on something other than an enemy that can be shot, such as a gas
-- cylinder, a bomb or a crate. Checked ten times a second, like the enemies.
silent.on_object, silent.next_check = false, 0
function silent.object_under_crosshair(from, forward)
    local now = os.clock()
    if now < silent.next_check then return silent.on_object end
    silent.next_check = now + 0.1
    prepare_cast()
    local to = Vector3f.new(from.x + forward.x * 100.0, from.y + forward.y * 100.0, from.z + forward.z * 100.0)
    local point, object
    cast(from, to, damage_filter, function(hit, root, i)
        local foe = foe_of(hit, root)
        if foe then
            -- A living enemy in front counts as the target, a dead one is looked past.
            for _, t in ipairs(targets) do
                if t.key == foe and is_alive(t) then return false end
            end
            return nil
        end
        local root_go = root and root:call("get_GameObject")
        -- The partner reacts to shots too, but is nothing to aim at.
        if people[hit:get_address()] or (root_go and people[root_go:get_address()]) then return nil end
        if not silent.reacts(hit) and not (root_go and root_go ~= hit and silent.reacts(root_go)) then return nil end
        point = cast_result:call("getContactPoint", i):get_field("Position")
        object = { go = hit, transform = root }
        return true
    end)
    silent.on_object = object ~= nil and can_see(from, point, object)
    return silent.on_object
end

-- The camera controller keeps its direction as two angles, in radians, which the player's input
-- moves. Setting them goes through the game's own limits.
local function update_aimbot()
    local now = os.clock()
    local dt = math.min(now - last_aim, 0.1)
    last_aim = now
    silent.aim = nil
    local view_camera = cfg.aimbot and player and camera_controller()
    if not view_camera or (not cfg.aim_always and not is_aiming()) or in_cutscene() then
        aim_target = nil
        return
    end
    local from, forward = camera_pose()
    if not from then return end

    -- Stay on the current enemy until it dies, hides or leaves the area. With silent aim the
    -- player chooses, so it is always the one nearest to the crosshair.
    local aim = aim_target and not cfg.aim_silent and aim_at(aim_target, from, forward, cfg.aim_fov * 1.25)
    if not aim then
        aim_target = nil
        for _, t in ipairs(targets) do
            local found = aim_at(t, from, forward, cfg.aim_fov)
            if found and (not aim or found.off < aim.off) then aim, aim_target = found, t end
        end
    end
    if not aim then return end
    if cfg.aim_silent then
        if silent.object_under_crosshair(from, forward) then aim_target, silent.aim = nil, false return end
        silent.aim = { target = aim_target, body = aim.body }
        return
    end
    local share = cfg.aim_smooth <= 0 and 1.0 or 1.0 - math.exp(-dt * 30.0 / cfg.aim_smooth)
    view_camera:call("setYawPitch", view_camera:call("get_Yaw") + math.rad(aim.yaw) * share,
        view_camera:call("get_Pitch") + math.rad(aim.pitch) * share)
end

-- The living enemy under the crosshair, or nil. The bullet filter only stops at the world, enemies'
-- hit areas need the damage filter. The partner in the way counts as no enemy.
local function enemy_under_crosshair()
    local from, forward = camera_pose()
    if not from then return nil end
    prepare_cast()
    local to = Vector3f.new(from.x + forward.x * 100.0, from.y + forward.y * 100.0, from.z + forward.z * 100.0)
    local point
    local target = cast(from, to, damage_filter, function(hit, root, i)
        local root_go = root and root:call("get_GameObject")
        if people[hit:get_address()] == "partner" or (root_go and people[root_go:get_address()] == "partner") then return false end
        local foe = foe_of(hit, root)
        for _, t in ipairs(foe and targets or {}) do
            if t.key == foe and is_alive(t) then
                if not silent.can_hurt(t) then return false end
                point = cast_result:call("getContactPoint", i):get_field("Position")
                return t
            end
        end
    end)
    return target and can_see(from, point, target) and target or nil
end

-- Whether a shot fired now would hit an enemy. Silent aim may have a target behind a wall, when
-- "Only visible" is off: that one is not worth the ammo.
function silent.would_hit()
    if silent.aim == false then return false end
    if silent.aim and is_alive(silent.aim.target) and silent.can_hurt(silent.aim.target) then
        local from = camera_pose()
        local head, body = target_points(silent.aim.target)
        if from and update_visible(silent.aim.target, from, silent.aim.body and body or head) then return true end
    end
    return enemy_under_crosshair() ~= nil
end

-- Decides whether the fire button counts as pressed this frame; the hook below does the
-- pressing. The button is let go between shots, for the guns that need that.
local function update_triggerbot()
    local old = trigger
    trigger = nil
    if not cfg.triggerbot or not player then return end
    if (not is_aiming() and not cfg.trigger_always) or in_cutscene() then return end
    -- An empty gun would only click. Without a gun, the button would swing the knife.
    local gun = current_gun()
    if not gun or (gun:call("get_CurrentAmmoCount") + gun:call("get_CurrentTacticalAmmoCount") < 1
        and not gun:call("get_IsBulletFull")) then return end
    if not silent.would_hit() then return end
    local now = os.clock()
    if not old then
        trigger = { pressed = true, since = now }
    elseif now - old.since >= 0.05 then
        trigger = { pressed = not old.pressed, since = now }
    else
        trigger = old
    end
end

-- The game collects the player's input here, every frame.
-- chainsaw.PlayerCommandType. A gun only fires when both are pressed: with a mouse one button is both, and Combat
-- without aiming is the knife.
local PRESS = { hold = 1385585625, shot = 1785394695, combat = 2736506089 }
hook("chainsaw.PlayerHeadUpdater", "updateCommand", store_this, function(ret)
    if trigger and player and thread.get_hook_storage().this == player.head:get_address() then
        guarded("triggerbot", function()
            local command = player.head:call("get_Command")
            if not command then return end
            if cfg.trigger_always then command:call("setValue(System.UInt32)", PRESS.hold) end
            if trigger.pressed and is_aiming() then
                command:call("setValue(System.UInt32)", PRESS.shot)
                command:call("setValue(System.UInt32)", PRESS.combat)
            end
        end)
    end
    return ret
end)

local function update_visibility()
    if not cfg.esp or not player then return end
    local from = camera_pose()
    if not from then return end
    for _, t in ipairs(targets) do
        if is_alive(t) then
            local head, body, root = target_points(t)
            local x, y, z = root.x - from.x, root.y - from.y, root.z - from.z
            if x * x + y * y + z * z <= cfg.esp_distance * cfg.esp_distance then
                update_visible(t, from, cfg.aim_point == 2 and body or head)
            end
        end
    end
end

local function update_esp()
    if not player or not (cfg.esp or (cfg.aimbot and cfg.aim_circle)) or in_cutscene() then
        esp_view = nil
        return
    end
    local from, _, camera = camera_pose()
    if not from then esp_view = nil return end
    local v = { fov = camera:call("get_FOV"), aiming = is_aiming(), enemies = {} }
    for _, t in ipairs(cfg.esp and targets or {}) do
        if is_alive(t) then
            local head, _, root = target_points(t)
            local x, y, z = root.x - from.x, root.y - from.y, root.z - from.z
            local distance = math.sqrt(x * x + y * y + z * z)
            if distance <= cfg.esp_distance then
                v.enemies[#v.enemies + 1] = {
                    -- At least 0.6 m tall, for anything lying down or on all fours.
                    top = Vector3f.new(root.x, math.max(head.y + 0.2, root.y + 0.6), root.z),
                    bottom = root,
                    name = t.name,
                    distance = distance,
                    health = t.hp:call("get_CurrentHitPoint"),
                    max_health = t.hp:call("get_DefaultHitPoint"),
                    visible = t.visible,
                    aimed = t == aim_target,
                }
            end
        end
    end
    esp_view = v
end

local WHITE, BLACK = 0xFFFFFFFF, 0xC0000000 -- colours are 0xAABBGGRR
local VISIBLE, HIDDEN, AIMED = 0xFF40FF40, 0xFF4060FF, 0xFF00FFFF

local function draw_enemy(e, screen)
    local top, bottom = draw.world_to_screen(e.top), draw.world_to_screen(e.bottom)
    if not top or not bottom then return end -- behind the camera
    local height = math.max(bottom.y - top.y, 4.0)
    local width = height * 0.5
    local left = (top.x + bottom.x - width) * 0.5
    local color = e.aimed and AIMED or e.visible and VISIBLE or HIDDEN
    if cfg.esp_box then draw.outline_rect(left, top.y, width, height, color) end
    if cfg.esp_line then draw.line(screen.x * 0.5, screen.y, bottom.x, bottom.y, color) end
    if cfg.esp_health and e.max_health > 0 then
        local share = math.max(0.0, math.min(1.0, e.health / e.max_health))
        draw.filled_rect(left - 7, top.y, 4, height, BLACK)
        draw.filled_rect(left - 7, top.y + height * (1.0 - share), 4, height * share, VISIBLE)
    end
    local label = {}
    if cfg.esp_name then label[1] = string.format("%s  %.0f m", tr(e.name), e.distance) end
    if cfg.esp_health then label[#label + 1] = string.format("%.0f / %.0f", e.health, e.max_health) end
    if #label > 0 then draw.text(lang.visual(table.concat(label, "  ")), left, bottom.y + 2, WHITE) end
end

local function draw_esp()
    local v = esp_view
    if not v then return end
    local screen = imgui.get_display_size()
    for _, e in ipairs(v.enemies) do draw_enemy(e, screen) end
    if cfg.aimbot and cfg.aim_circle and (v.aiming or silent.editing()) and v.fov and v.fov > 0 then
        local radius = math.tan(math.rad(cfg.aim_fov)) / math.tan(math.rad(v.fov * 0.5)) * screen.y * 0.5
        draw.outline_circle(screen.x * 0.5, screen.y * 0.5, radius, 0x80FFFFFF, 64)
    end
end

-- Traps, medallions and hanging treasure for the ESP, one kind per slow tick, as the game has no list of them.
local marks = { found = {}, kind = 0, stores = {} }

-- Medallions and cages hang on a string, about 0.5 m under the position of the object, and swing. This is the part to hit.
function marks.hit_part_at(c)
    local part = c:get_field("_BreakObj")
    local colliders = part and part:call("getComponent(System.Type)", sdk.typeof("via.physics.Colliders"))
    local box = colliders and colliders:call("calculateBoundingAabb")
    if not box then return nil end
    local a, b = box:get_field("minpos"), box:get_field("maxpos")
    return Vector3f.new((a.x + b.x) * 0.5, (a.y + b.y) * 0.5, (a.z + b.z) * 0.5)
end

-- Component, name, whether it still counts, setting, color, and where it is if not at the position of the object.
marks.kinds = {
    { "chainsaw.GmLegHoldTrap", "Bear trap", function(c)
        local state = c:call("get_Routine")
        return state == 0 or state == 7 -- Wait, OpenByEm: an enemy sets it up
    end, "esp_traps", 0xFF20A0FF },
    { "chainsaw.GmSensorBomb", "Tripwire bomb", function(c) return c:get_field("_Routine") == 0 end, "esp_traps", 0xFF20A0FF }, -- Wait
    { "chainsaw.GmLaserTurret", "Laser turret", function(c) return c:get_field("_Available") end, "esp_traps", 0xFF20A0FF },
    { "chainsaw.GmBlueCoin", "Medallion", function(c) return c:call("get_Routine") == 0 end, "esp_medallions", 0xFFFFC878, marks.hit_part_at }, -- Wait
    -- Also finds GmShootObj4DLC, the birdcages of the treasure map expansion.
    { "chainsaw.GmShootObj", "Hanging treasure", function(c) return c:call("get_Routine") == 0 end, "esp_hanging", 0xFFFF80FF, marks.hit_part_at }, -- Wait
}

function marks.spot(p) return string.format("%.1f %.1f %.1f", p.x, p.y, p.z) end

function marks.wanted() return cfg.esp and player ~= nil end

function marks.search()
    if not marks.wanted() then marks.found = {} return end
    marks.kind = marks.kind % #marks.kinds + 1
    local list, scene = {}, current_scene()
    marks.found[marks.kind] = list -- also when the search fails
    if not cfg[marks.kinds[marks.kind][4]] then return end
    local found = scene and scene:call("findComponents(System.Type)", sdk.typeof(marks.kinds[marks.kind][1]))
    for _, c in ipairs(found and found:get_elements() or {}) do
        local go = c:call("get_GameObject")
        if go then list[#list + 1] = { obj = c, go = go, transform = go:call("get_Transform") } end
    end
    -- Those that enemies set up later wait on one spot under the ground. It stays known when only one is left.
    local seen = {}
    for _, t in ipairs(list) do
        local at = marks.spot(t.transform:call("get_Position"))
        if seen[at] then marks.stores[at] = true end
        seen[at] = true
    end
end

function marks.update()
    marks.view = nil
    if not marks.wanted() or in_cutscene() then return end
    local from = camera_pose()
    if not from then return end
    local view = {}
    for i, list in pairs(marks.found) do
        for _, t in ipairs(cfg[marks.kinds[i][4]] and list or {}) do
            -- The game does not draw those that are not there yet.
            if t.go:call("get_Valid") and t.go:call("get_Draw") and marks.kinds[i][3](t.obj) then
                local p, place = t.transform:call("get_Position"), marks.kinds[i][6]
                p = place and place(t.obj) or p
                local x, y, z = p.x - from.x, p.y - from.y, p.z - from.z
                local distance = math.sqrt(x * x + y * y + z * z)
                if distance <= cfg.esp_distance and not marks.stores[marks.spot(p)] then
                    view[#view + 1] = { at = p, top = Vector3f.new(p.x, p.y + 0.3, p.z), name = marks.kinds[i][2], distance = distance, color = marks.kinds[i][5] }
                end
            end
        end
    end
    marks.view = view
end

function marks.draw()
    local screen = imgui.get_display_size()
    for _, t in ipairs(marks.view or {}) do
        local at, top, color = draw.world_to_screen(t.at), draw.world_to_screen(t.top), t.color
        if at and top then
            local half = math.max(math.abs(at.y - top.y) * 0.5, 4.0)
            if cfg.esp_box then draw.outline_rect(at.x - half, at.y - half, half * 2, half * 2, color) end
            if cfg.esp_line then draw.line(screen.x * 0.5, screen.y, at.x, at.y, color) end
            if cfg.esp_name then draw.text(lang.visual(string.format("%s  %.0f m", tr(t.name), t.distance)), at.x - half, at.y + half + 2, color) end
        end
    end
end

-- The custom crosshair shows when the game's own would.
function crosshair.update_custom()
    local c, now = crosshair, os.clock()
    c.showing = false -- also when the next line fails
    c.showing = c.is_custom() and player ~= nil and player.ctx:call("get_IsReticleDisp") and not in_cutscene()
    c.kick = cfg.crosshair_kick * math.max(0.0, 1.0 - (now - (c.fired or -1.0)) / 0.15)
end

function crosshair.draw_custom()
    local c, screen = crosshair, imgui.get_display_size()
    local x, y, scale = screen.x * 0.5, screen.y * 0.5, screen.y / 1080.0
    local r, g, b = c.rgb()
    local function byte(v) return math.floor(math.max(0.0, math.min(1.0, v)) * 255.0 + 0.5) end
    local color = 0xFF000000 | byte(b) << 16 | byte(g) << 8 | byte(r)
    local thick = math.max(1.0, cfg.crosshair_thickness * scale)
    local gap = (cfg.crosshair_gap + (c.kick or 0.0)) * scale
    local across, down = cfg.crosshair_length_x * scale, cfg.crosshair_length_y * scale
    local lines = {}
    if across > 0 then
        lines[1] = { x - gap - across, y - thick * 0.5, across, thick }
        lines[2] = { x + gap, y - thick * 0.5, across, thick }
    end
    if down > 0 then
        lines[#lines + 1] = { x - thick * 0.5, y + gap, thick, down }
        if not cfg.crosshair_no_top then lines[#lines + 1] = { x - thick * 0.5, y - gap - down, thick, down } end
    end
    local dot, circle = cfg.crosshair_dot * scale * 0.5, cfg.crosshair_circle * scale
    -- The outline is the same shape, larger and black, below everything else.
    local function shapes(edge, shade)
        if circle > 0 then
            -- There is no thickness for circles, so this is several, half a pixel apart.
            for i = 0, math.ceil((thick + 2 * edge) * 2) do
                local radius = circle - thick * 0.5 - edge + i * 0.5
                if radius > 0 then draw.outline_circle(x, y, radius, shade, 64) end
            end
        end
        for _, l in ipairs(lines) do
            draw.filled_rect(l[1] - edge, l[2] - edge, l[3] + 2 * edge, l[4] + 2 * edge, shade)
        end
        if dot > 0 then draw.filled_circle(x, y, dot + edge, shade, 32) end
    end
    local outline = cfg.crosshair_outline * scale
    if outline > 0 then shapes(outline, 0xFF000000) end
    shapes(0.0, color)
end

-- An error that is not a Lua error was raised inside the engine, which may be left in a bad
-- state. Repeating it every frame can crash the game, so stop at the first one.
local targeting_stopped, failures = false, {}

local function targeting(what, fn)
    if targeting_stopped then return end
    local ok, err = xpcall(fn, with_line)
    if ok then failures[what] = 0 return end
    failures[what] = (failures[what] or 0) + 1
    last_error = what .. ": " .. tostring(err)
    log.error("[re4_trainer] " .. last_error)
    if failures[what] >= 10 or tostring(err):find("(...)", 1, true) then
        targeting_stopped, targets, aim_target, esp_view, trigger = true, {}, nil, nil, nil
        silent.aim = nil
        log.error("[re4_trainer] ESP, aimbot and triggerbot stopped")
    end
end

-- The rotation b after a, both as { x, y, z, w }.
function silent.multiply(b, a)
    return { b[4] * a[1] + b[1] * a[4] + b[2] * a[3] - b[3] * a[2], b[4] * a[2] - b[1] * a[3] + b[2] * a[4] + b[3] * a[1],
        b[4] * a[3] + b[1] * a[2] - b[2] * a[1] + b[3] * a[4], b[4] * a[4] - b[1] * a[1] - b[2] * a[2] - b[3] * a[3] }
end

-- Where the positive Z axis of a rotation points.
function silent.axis(q)
    local x, y, z, w = q[1], q[2], q[3], q[4]
    return { 2 * (x * z + w * y), 2 * (y * z - w * x), 1 - 2 * (x * x + y * y) }
end

-- Turns a rotation the shortest way until its axis, sign times Z, points along dir. The rest of it
-- stays, so the pellets of a shotgun keep their pattern.
function silent.turn(q, sign, dir)
    local a = silent.axis(q)
    local x, y, z = a[1] * sign, a[2] * sign, a[3] * sign
    local w = 1 + x * dir[1] + y * dir[2] + z * dir[3]
    if w < 0.001 then return nil end -- straight behind
    local turn = { y * dir[3] - z * dir[2], z * dir[1] - x * dir[3], x * dir[2] - y * dir[1], w }
    local length = math.sqrt(turn[1] ^ 2 + turn[2] ^ 2 + turn[3] ^ 2 + w * w)
    for i = 1, 4 do turn[i] = turn[i] / length end
    return silent.multiply(turn, q)
end

-- Whether this generator makes the shots of the player's gun.
function silent.is_my_shot(generator)
    if not generator then return false end
    local held = player.equipment and player.equipment:call("getEquipWeapon")
    local own = held and is_a(held, "chainsaw.Gun") and held:call("get_ShellGenerator")
    if own and own:get_address() == generator:get_address() then return true end
    return is_mine(try_call(generator, "get_OwnerArms"))
end

-- Silent aim: the shot keeps its start and gets another direction. The game passes the rotation by
-- address, so it is given the address of a changed copy.
function silent.redirect(args)
    if not player or not silent.is_my_shot(this_of(args)) then return end
    crosshair.fired = os.clock()
    if not silent.aim then return end
    targeting("silent aim", function()
        if not is_alive(silent.aim.target) then return end
        local _, forward = camera_pose()
        if not forward then return end
        local head, body = target_points(silent.aim.target)
        local to = silent.aim.body and body or head
        local at, rotation = sdk.to_valuetype(args[3], "via.vec3"), sdk.to_valuetype(args[4], "via.Quaternion")
        local x, y, z = to.x - at:read_float(0), to.y - at:read_float(4), to.z - at:read_float(8)
        local length = math.sqrt(x * x + y * y + z * z)
        if length < 0.01 then return end
        local q = {}
        for i = 1, 4 do q[i] = rotation:read_float((i - 1) * 4) end
        -- Shots go where the camera looks, which tells whether they fly along Z or against it.
        local axis = silent.axis(q)
        local sign = axis[1] * forward.x + axis[2] * forward.y + axis[3] * forward.z >= 0 and 1 or -1
        local turned = silent.turn(q, sign, { x / length, y / length, z / length })
        if not turned then return end
        for i = 1, 4 do rotation:write_float((i - 1) * 4, turned[i]) end
        thread.get_hook_storage().rotation = rotation -- the game reads it after this hook
        args[4] = sdk.to_ptr(rotation:address())
    end)
end

-- The gun has a value for how focused the aim is, 0 to 100, which the crosshair shows. A shot copies it: it decides
-- between two spreads, two critical rates and how far the bullet goes through. The gun works it out every frame.
hook("chainsaw.Gun", "updateReticleFitPoin", function(args)
    thread.get_hook_storage().gun = cfg.focused_shots and this_of(args) or nil
end, function(ret)
    local gun = thread.get_hook_storage().gun
    if gun then
        guarded("focused shots", function()
            if not is_mine(gun) then return end
            gun:set_field("_CurrentReticleFitPoint", 100.0)
            gun:set_field("_IsReticleFitting", true)
        end)
    end
    return ret
end)

-- Moving resets it between that and a shot, so it is also set while the shot copies it.
function silent.focus(args)
    if not cfg.focused_shots or not player then return end
    guarded("focused shots", function()
        if not silent.is_my_shot(this_of(args)) then return end
        local gun = player.equipment:call("getEquipWeapon")
        if not gun or not is_a(gun, "chainsaw.Gun") then return end
        thread.get_hook_storage().focus = { gun, gun:get_field("_CurrentReticleFitPoint"), gun:get_field("_IsReticleFitting") }
        gun:set_field("_CurrentReticleFitPoint", 100.0)
        gun:set_field("_IsReticleFitting", true)
    end)
end

function silent.unfocus(ret)
    local old = thread.get_hook_storage().focus
    if old then
        old[1]:set_field("_CurrentReticleFitPoint", old[2])
        old[1]:set_field("_IsReticleFitting", old[3])
    end
    return ret
end

hook("chainsaw.BulletShellGenerator", "getGenerateInfo", silent.focus, silent.unfocus)
hook("chainsaw.BulletShellGenerator", "requestGenerate", silent.redirect, pass)
hook("chainsaw.BulletShellGenerator", "requestFire", function(args)
    silent.focus(args)
    silent.redirect(args)
end, silent.unfocus)
hook("chainsaw.ShotgunShellGenerator", "requestGenerate", silent.redirect, pass)
hook("chainsaw.ShotgunShellGenerator", "requestFire", silent.redirect, pass)

-- Taken after the animations, so the boxes sit on this frame's pose.
re.on_application_entry("BeginRendering", function() targeting("esp", update_esp) end)
re.on_application_entry("BeginRendering", function() guarded("marks", marks.update) end)
re.on_frame(function() guarded("mark drawing", lang.with_font, marks.draw) end)
re.on_frame(function() targeting("esp drawing", function() lang.with_font(draw_esp) end) end)

re.on_pre_application_entry("UpdateBehavior", function()
    guarded("player", resolve_player)
    guarded("player options", update_player)
    guarded("sway", sway.update)

    local now = os.clock()
    if now >= next_slow_tick then
        next_slow_tick = now + 0.25
        guarded("language", lang.update)
        guarded("characters", refresh_people)
        targeting("targets", refresh_targets)
        guarded("mark search", marks.search)
        if reframework:is_drawing_ui() then guarded("view", refresh_view) end
    end

    targeting("aimbot", update_aimbot)
    targeting("triggerbot", update_triggerbot)
    targeting("visibility", update_visibility)
    guarded("custom crosshair", crosshair.update_custom)

    if #jobs > 0 then
        local pending = jobs
        jobs = {}
        for _, job in ipairs(pending) do guarded("action", job) end
        next_slow_tick = 0
    end
end)

re.on_script_reset(function()
    pcall(crosshair.reset)
    pcall(gun_stats.reset)
    pcall(sway.reset)
    if rapid.layer then pcall(rapid.layer.call, rapid.layer, "set_Speed", 1.0) end
    if game_speed_applied then
        pcall(function() current_scene():call("set_TimeScale", 1.0) end)
    end
end)

---------------------------------------------------------------- hotkeys
local ACTIONS = {
    { "god_mode",       "God mode" },
    { "infinite_clip",  "No reload" },
    { "infinite_items", "Unlimited items" },
    { "one_hit_kill",   "One-hit kills" },
    { "unbreakable",    "Unbreakable knives and armor" },
    { "freeze_enemies", "Freeze enemies", function()
        freeze_enemies = not freeze_enemies
        last_message = tr("Freeze enemies") .. ": " .. tr(freeze_enemies and "ON" or "OFF")
    end },
    { "heal",           "Heal",          function() queue(heal) end },
    { "save_pos",       "Save position", function() queue(save_position) end },
    { "load_pos",       "Load position", function() queue(load_position) end },
    { "undo_pos",       "Undo teleport", function() queue(undo_teleport) end },
    { "partner_here",   "Bring your partner here", function() queue(partner_here) end },
    { "esp",            "ESP" },
    { "aimbot",         "Aimbot" },
    { "aim_silent",     "Silent aim" },
    { "triggerbot",     "Triggerbot" },
}

local held, rebinding = {}, nil

local function key_name(vk)
    if vk >= 0x60 and vk <= 0x69 then return "Numpad " .. (vk - 0x60) end
    local pad = { [0x6A] = "*", [0x6B] = "+", [0x6D] = "-", [0x6E] = ".", [0x6F] = "/" }
    if pad[vk] then return "Numpad " .. pad[vk] end
    if vk >= 0x70 and vk <= 0x87 then return "F" .. (vk - 0x6F) end
    if (vk >= 0x30 and vk <= 0x39) or (vk >= 0x41 and vk <= 0x5A) then return string.char(vk) end
    return string.format("Key 0x%02X", vk)
end

re.on_frame(function()
    if rebinding then
        local vk = reframework:get_first_key_down()
        -- Mouse buttons are VK 1-6; the click on "Rebind" must not count.
        if vk and vk > 6 then
            if vk ~= 0x1B then cfg.keys[rebinding] = vk save_cfg() end -- Esc cancels
            held[vk] = true
            rebinding = nil
        end
        return
    end
    -- Sample each key once so two actions sharing a key both fire.
    local down, pressed = {}, {}
    for _, vk in pairs(cfg.keys) do
        if down[vk] == nil then
            down[vk] = reframework:is_key_down(vk)
            pressed[vk] = down[vk] and not held[vk]
        end
    end
    held = down
    if not cfg.hotkeys_enabled then return end
    for _, a in ipairs(ACTIONS) do
        if pressed[cfg.keys[a[1]]] then
            if a[3] then
                a[3]()
            else
                cfg[a[1]] = not cfg[a[1]]
                last_message = tr(a[2]) .. ": " .. tr(cfg[a[1]] and "ON" or "OFF")
                save_cfg()
            end
        end
    end
end)

---------------------------------------------------------------- UI toolkit
-- The bindings do not name imgui's colour slots. Only numbers below 33 are used: those are
-- the same in every REFramework build so far. Draw lists and font sizes are missing from the
-- stable release (1.5.9.1), where plain widgets are used instead.
-- Widgets look up their texts themselves. Only texts with values in them need tr().
local ui = { page = "Player", inset = 0, heights = {}, slides = {}, wraps = {}, columns = {}, title = "" }

local function rgb(hex, alpha) -- 0xRRGGBB to imgui's 0xAABBGGRR
    return (alpha or 255) << 24 | (hex & 0xFF) << 16 | (hex & 0xFF00) | hex >> 16
end

local COLOR = {
    text = rgb(0xEAE2D8), dim = rgb(0x9C908A), gold = rgb(0xD0AC6C), red = rgb(0xA8222F),
    bright = rgb(0xD2394A), green = rgb(0x74B56E), window = rgb(0x0F0C0D, 248), side = rgb(0x151112),
    card = rgb(0x1C1718), line = rgb(0x352A2C), off = rgb(0x3A3032), hover = rgb(0xFFFFFF, 10),
}

local STYLE_COLORS = {
    [0] = COLOR.text, [1] = COLOR.dim, [2] = COLOR.window, [3] = 0, [4] = rgb(0x1C1718, 252),
    [5] = COLOR.line, [7] = rgb(0x2A2224), [8] = rgb(0x382B2E), [9] = rgb(0x472F34),
    [14] = 0, [15] = rgb(0x43363A), [16] = rgb(0x5C464B), [17] = COLOR.red,
    [18] = COLOR.bright, [19] = COLOR.red, [20] = COLOR.bright,
    [21] = rgb(0x2F2527), [22] = rgb(0x5A2029), [23] = COLOR.red,
    [24] = rgb(0x3D1C22), [25] = rgb(0x5A2029), [26] = COLOR.red,
    [30] = rgb(0x43363A), [31] = COLOR.red, [32] = COLOR.bright,
}
local STYLE_VARS = {
    { "Alpha", 1.0 }, { "WindowPadding", 0, 0 }, { "WindowRounding", 0 }, { "WindowBorderSize", 1 },
    { "WindowMinSize", 600, 420 }, { "ChildRounding", 0 }, { "ChildBorderSize", 0 },
    { "PopupRounding", 4 }, { "FramePadding", 9, 5 }, { "FrameRounding", 4 }, { "FrameBorderSize", 0 },
    { "ItemSpacing", 8, 7 }, { "ItemInnerSpacing", 6, 5 }, { "ScrollbarSize", 9 },
    { "ScrollbarRounding", 5 }, { "GrabRounding", 3 }, { "GrabMinSize", 12 },
}

-- Runs fn, then always finish: anything left open in imgui breaks every other window.
function ui.scope(finish, fn, ...)
    local ok, err = pcall(fn, ...)
    finish()
    if not ok then error(err, 0) end
end

function ui.px(n) return math.floor(n * ui.scale + 0.5) end

function ui.styled(fn)
    local colors, vars = 0, 0
    ui.scope(function()
        imgui.pop_style_var(vars)
        imgui.pop_style_color(colors)
    end, function()
        for slot, color in pairs(STYLE_COLORS) do
            ui.push_color(slot, color)
            colors = colors + 1
        end
        for _, v in ipairs(STYLE_VARS) do
            local id = imgui.ImGuiStyleVar and imgui.ImGuiStyleVar[v[1]]
            if id then
                local scale = v[1] == "Alpha" and 1.0 or ui.scale
                imgui.push_style_var(id, v[3] and Vector2f.new(v[2] * scale, v[3] * scale) or v[2] * scale)
                vars = vars + 1
            end
        end
        fn()
    end)
end

-- As a signed number, because the binding reads the colour as a 32-bit int.
function ui.push_color(slot, color)
    imgui.push_style_color(slot, color >= 0x80000000 and color - 0x100000000 or color)
end

function ui.canvas() return imgui.get_window_draw_list and imgui.get_window_draw_list() end

function ui.font(size, fn, ...)
    if not imgui.push_font_size then return fn(...) end
    imgui.push_font_size(ui.px(size))
    ui.scope(imgui.pop_font_size, fn, ...)
end

function ui.child(id, width, height, fn)
    imgui.begin_child_window(id, { width, height }, false, 0)
    ui.scope(imgui.end_child_window, fn)
end

-- Width left on the current line, inside the page's or card's margin.
function ui.avail()
    local bar = imgui.get_scroll_max_y() > 0 and ui.px(9) or 0
    return math.max(imgui.get_window_size().x - imgui.get_cursor_pos().x - ui.inset - bar, 40)
end

-- The parts of a word between which a line may break. Chinese and Japanese have no spaces: there it may break
-- after every character, but not before closing punctuation, nor after opening. Korean (EA to ED) has spaces.
function ui.parts(word)
    if not word:find("[\xE3-\xE9\xEF]") then return { word } end
    local parts, last = {}, nil
    for c in word:gmatch("[\0-\x7F\xC2-\xF4][\x80-\xBF]*") do
        local wide = c:byte() >= 0xE3 and c:byte() <= 0xE9 or c:byte() == 0xEF
        if last and ((wide or last.wide) and not ui.CLOSING[c] and not ui.OPENING[last.char]) then
            parts[#parts + 1] = c
        else
            parts[math.max(#parts, 1)] = (parts[#parts] or "") .. c
        end
        last = { char = c, wide = wide }
    end
    return parts
end

ui.CLOSING, ui.OPENING = {}, {}
for c in ("、 。 ， ！ ？ ： ； ） 」 』 》 】 ” ’ … — ％ · ー ・ っ ゃ ゅ ょ ッ ャ ュ ョ ァ ィ ゥ ェ ォ , . ! ? : ; ) %"):gmatch("[^ ]+") do ui.CLOSING[c] = true end
for c in ("（ 「 『 《 【 “ ‘ ("):gmatch("[^ ]+") do ui.OPENING[c] = true end

function ui.wrap(text, width)
    local key = string.format("%d|%d|%s", width, ui.size("A").y, text)
    local lines = ui.wraps[key]
    if lines then return lines end
    lines = {}
    local line
    for word in text:gmatch("[^ \t\r\n]+") do
        for i, part in ipairs(ui.parts(word)) do
            local longer = line and line .. (i == 1 and " " or "") .. part or part
            if line and ui.size(longer).x > width then
                lines[#lines + 1] = line
                line = part
            else
                line = longer
            end
        end
    end
    lines[#lines + 1] = line
    ui.wraps[key] = lines
    return lines
end

function ui.text(text, color) imgui.text_colored(lang.visual(text), color or COLOR.text) end

function ui.size(text) return imgui.calc_text_size(lang.visual(text)) end

function ui.paint(canvas, at, color, text) canvas:add_text(at, color, lang.visual(text)) end

-- How far to move a text to the right within width: Arabic starts there.
function ui.start(text, width) return lang.active == "ar" and math.max(0, width - ui.size(text).x) or 0 end

-- A line of text at the start of the line.
function ui.line(text, color)
    local shift = ui.start(text, ui.avail())
    if shift > 0 then
        local at = imgui.get_cursor_screen_pos()
        imgui.set_cursor_screen_pos({ at.x + shift, at.y })
    end
    ui.text(text, color)
end

function ui.note(text, color)
    for _, line in ipairs(ui.wrap(tr(text), ui.avail())) do ui.line(line, color or COLOR.dim) end
end

-- Runs fn(size) in the normal font size, or in the largest one in which text is not wider than width.
function ui.fit(text, width, fn, base)
    base = base or 16
    local needed = ui.size(text).x
    if needed <= width or width <= 0 then fn(base) return end
    local size = math.max(10, math.floor(base * width / needed))
    ui.font(size, fn, size)
end

-- Width for texts in front of widgets: the same for all in the card that ask for the same base, and wider than
-- it if one of them needs that. Later texts only count from the next frame on.
function ui.column(text, base)
    local key = table.concat({ lang.active, ui.title, base, ui.scale }, "|")
    ui.columns[key] = math.max(ui.columns[key] or base, ui.size(tr(text)).x + ui.px(12))
    return math.max(base, math.min(ui.columns[key], math.floor(ui.avail() * 0.5)))
end

-- Text in front of a framed widget, on the same line.
function ui.label(text, width, color)
    text = tr(text)
    local canvas, at = ui.canvas(), imgui.get_cursor_screen_pos()
    if canvas then
        ui.fit(text, width - ui.px(6), function(size)
            ui.paint(canvas, { at.x + ui.start(text, width - ui.px(10)), at.y + ui.px(5 + (16 - size) * 0.5) }, color or COLOR.text, text)
        end)
        imgui.set_cursor_screen_pos({ at.x + width, at.y })
    else
        ui.text(text, color)
        imgui.same_line()
    end
end

function ui.field(text, base, color) ui.label(text, ui.column(text, base), color) end

-- Text that takes the height of a framed widget and ends the line.
function ui.value(text, color)
    text = tr(text)
    if not ui.canvas() then ui.text(text, color) return end
    local at = imgui.get_cursor_screen_pos()
    ui.label(text, 0, color)
    local size = ui.size(text)
    imgui.item_size({ at.x, at.y }, { at.x + size.x, at.y + size.y + ui.px(10) })
end

function ui.card(title, fn)
    local canvas, at, width, pad = ui.canvas(), imgui.get_cursor_screen_pos(), ui.avail(), ui.px(14)
    local height = ui.heights[title] -- of the last frame: the background goes under the content
    if canvas and height then
        canvas:add_rect_filled({ at.x, at.y }, { at.x + width, at.y + height }, COLOR.card, ui.px(6), 0)
        canvas:add_rect({ at.x, at.y }, { at.x + width, at.y + height }, COLOR.line, ui.px(6), 0, 1.0)
    end
    local inset = ui.inset
    ui.inset, ui.title = inset + pad, title
    imgui.set_cursor_screen_pos({ at.x + pad, at.y + pad })
    imgui.begin_group()
    ui.scope(function()
        imgui.end_group()
        ui.inset = inset
        local bottom = imgui.get_cursor_screen_pos().y - ui.px(7) + pad
        ui.heights[title] = bottom - at.y
        imgui.set_cursor_screen_pos({ at.x, bottom + ui.px(5) })
        imgui.spacing()
    end, function()
        ui.line(tr(title), COLOR.gold)
        fn()
    end)
end

-- Returns changed, value, like imgui.checkbox. hotkey is a name in cfg.keys.
function ui.switch(label, value, tip, hotkey, width)
    local canvas = ui.canvas()
    tip = tip and tr(tip)
    if not canvas then
        local changed, v = imgui.checkbox(lang.label(label), value)
        if tip and imgui.is_item_hovered() then imgui.set_tooltip(lang.visual(tip)) end
        return changed, v
    end
    width = width or ui.avail()
    local at, track_w, track_h = imgui.get_cursor_screen_pos(), ui.px(34), ui.px(18)
    local right = at.x + width - track_w
    local cap = hotkey and cfg.hotkeys_enabled and cfg.keys[hotkey] and ui.key_cap(cfg.keys[hotkey])
    local cap_w, line_h, small_h = 0, ui.size("A").y, 0
    local lines = {}
    ui.font(14, function()
        small_h = ui.size("A").y
        if cap then cap_w = ui.size(cap).x + ui.px(12) end
        if tip then lines = ui.wrap(tip, width - track_w - cap_w - ui.px(24)) end
    end)
    local pad = ui.px(4)
    local height = math.max(line_h + #lines * (small_h + 1), track_h) + pad * 2
    local pressed = imgui.invisible_button(label, { width, height }, 8) -- 8: reachable by keyboard
    if imgui.is_item_hovered() then
        canvas:add_rect_filled({ at.x - ui.px(6), at.y }, { at.x + width + ui.px(6), at.y + height },
            COLOR.hover, ui.px(4), 0)
    end
    if pressed then value = not value end

    ui.fit(tr(label), width - track_w - cap_w - ui.px(cap and 20 or 8), function(size)
        ui.paint(canvas, { at.x + ui.start(tr(label), width - track_w - cap_w - ui.px(24)), at.y + pad + ui.px((16 - size) * 0.5) }, value and COLOR.text or rgb(0xC9BFB7), tr(label))
    end)
    local top = at.y + pad + math.max(0, (line_h - track_h) * 0.5)
    ui.font(14, function()
        for i, line in ipairs(lines) do
            ui.paint(canvas, { at.x + ui.start(line, width - track_w - cap_w - ui.px(24)), at.y + pad + line_h + 1 + (i - 1) * (small_h + 1) }, COLOR.dim, line)
        end
        if cap then
            local x = right - cap_w - ui.px(10)
            canvas:add_rect({ x, top }, { x + cap_w, top + track_h }, COLOR.off, ui.px(3), 0, 1.0)
            ui.paint(canvas, { x + ui.px(6), top + (track_h - small_h) * 0.5 }, COLOR.dim, cap)
        end
    end)

    local slide = ui.slides[label] or (value and 1.0 or 0.0)
    slide = slide + ((value and 1.0 or 0.0) - slide) * 0.3
    ui.slides[label] = slide
    canvas:add_rect_filled({ right, top }, { right + track_w, top + track_h },
        value and COLOR.red or COLOR.off, track_h * 0.5, 0)
    canvas:add_circle_filled({ right + track_h * 0.5 + (track_w - track_h) * slide, top + track_h * 0.5 },
        track_h * 0.5 - ui.px(3), value and COLOR.text or COLOR.dim, 24)
    return pressed, value
end

function ui.toggle(label, key, tip, width)
    local changed, v = ui.switch(label, cfg[key], tip, key, width)
    if changed then cfg[key] = v save_cfg() end
end

-- Toggles in two columns, or in one if a label is too long: { { label, key }, ... }
function ui.toggles(list)
    local gap = ui.px(28)
    local width = math.floor((ui.avail() - gap) * 0.5)
    local left = imgui.get_cursor_screen_pos().x
    for _, t in ipairs(list) do
        if ui.size(tr(t[1])).x > width - ui.px(42) then
            for _, row in ipairs(list) do ui.toggle(row[1], row[2]) end
            return
        end
    end
    for i, t in ipairs(list) do
        if i % 2 == 0 then
            imgui.same_line()
            imgui.set_cursor_screen_pos({ left + width + gap, imgui.get_cursor_screen_pos().y })
        end
        ui.toggle(t[1], t[2], nil, width)
    end
end

function ui.slider(label, key, lo, hi, format, neutral)
    ui.field(label, ui.px(140), neutral and cfg[key] ~= neutral and COLOR.gold or nil)
    local reset_w = math.max(ui.px(60), ui.size(tr("Reset")).x + ui.px(20))
    imgui.set_next_item_width(ui.avail() - (neutral and reset_w + ui.px(8) or 0))
    local changed, v = imgui.slider_float("##" .. key, cfg[key], lo, hi, lang.visual(tr(format)))
    if changed then cfg[key] = v save_cfg() end
    if neutral then
        imgui.same_line()
        if ui.button("Reset##" .. key) then cfg[key] = neutral save_cfg() end
    end
end

function ui.multiplier(label, key, lo, hi) ui.slider(label, key, lo, hi, "%.2fx", 1.0) end

-- As wide as the line, if without a width.
function ui.button(label, width)
    width = width or ui.avail()
    local height, pressed = ui.size("A").y + ui.px(10), false
    ui.fit(tr(label:match("^(.-)##") or label), width - ui.px(10), function()
        pressed = imgui.button(lang.label(label), { width, height })
    end)
    return pressed
end

-- Calls fn(i, width) for equally wide buttons that fill the line, or several lines if their texts need it.
function ui.grid(labels, fn)
    local avail, gap, widest = ui.avail(), ui.px(8), 0
    for _, l in ipairs(labels) do widest = math.max(widest, ui.size(tr(l:match("^(.-)##") or l)).x + ui.px(10)) end
    local per_line
    for lines = 1, #labels do
        per_line = math.ceil(#labels / lines)
        if (avail - gap * (per_line - 1)) / per_line >= widest then break end
    end
    for i = 1, #labels do
        local column = (i - 1) % per_line
        local here = math.min(per_line, #labels - (i - 1 - column))
        if column > 0 then imgui.same_line() end
        fn(i, math.floor((avail - gap * (here - 1)) / here))
    end
end

-- Buttons that queue their action: { { label, fn, tip }, ... }
function ui.buttons(list)
    local labels = {}
    for i, b in ipairs(list) do labels[i] = b[1] end
    ui.grid(labels, function(i, width)
        local b = list[i]
        if ui.button(b[1], width) then queue(b[2]) end
        if b[3] and imgui.is_item_hovered() then imgui.set_tooltip(lang.visual(tr(b[3]))) end
    end)
end

-- One of several, as buttons with the picked one in red: the bindings have no radio buttons.
function ui.choice(key, labels)
    ui.grid(labels, function(i, width)
        ui.push_color(21, cfg[key] == i and COLOR.red or rgb(0x2F2527))
        ui.scope(function() imgui.pop_style_color(1) end, function()
            if ui.button(labels[i] .. "##" .. key, width) then cfg[key] = i save_cfg() end
        end)
    end)
end

function ui.main_button(label, fn)
    ui.push_color(21, rgb(0x7A1C27))
    ui.scope(function() imgui.pop_style_color(1) end, ui.buttons, { { label, fn } })
end

function ui.amounts(label, value, id, amounts, fn)
    ui.field(label, ui.px(60), COLOR.dim)
    ui.label(value, ui.px(100))
    local list = {}
    for i, n in ipairs(amounts) do list[i] = { "+" .. n .. "##" .. id, function() fn(n) end } end
    ui.buttons(list)
end

function ui.combo(label, index, labels)
    ui.field(label, ui.px(90))
    imgui.set_next_item_width(ui.avail())
    local shown = {}
    for i, text in ipairs(labels) do shown[i] = lang.visual(tr(text)) end
    return imgui.combo("##" .. label, index, shown)
end

-- The game's own text about something, wrapped. "%" could be read as a format there.
function ui.tip(text)
    if text and imgui.is_item_hovered() then
        local lines = {}
        for i, line in ipairs(ui.wrap((text:gsub("%%", tr(" percent"))), ui.px(320))) do lines[i] = lang.visual(line) end
        imgui.set_tooltip(table.concat(lines, "\n"))
    end
end

-- A combo with a tooltip for each entry, which imgui.combo cannot do. entries: { { label, tip }, ... }
function ui.picker(label, index, entries)
    ui.field(label, ui.px(90))
    local width, id, picked = ui.avail(), "picker##" .. label, nil
    local canvas, at, text = ui.canvas(), imgui.get_cursor_screen_pos(), entries[index].label
    local line_h = ui.size("A").y
    -- As high as its entries, 7 is the space between them, and scrolling beyond 360.
    local height, list_h = line_h + ui.px(10), math.min(math.ceil(#entries * (line_h + ui.px(7))), ui.px(360))
    if canvas then -- drawn like a closed combo
        if imgui.invisible_button("##" .. label, { width, height }) then imgui.open_popup(id) end
        local hot, right = imgui.is_item_hovered(), at.x + width
        local mid_x, mid_y, r = right - height * 0.5, at.y + height * 0.5, line_h * 0.4
        canvas:add_rect_filled({ at.x, at.y }, { right, at.y + height }, STYLE_COLORS[hot and 8 or 7], ui.px(4), 0)
        canvas:add_rect_filled({ right - height, at.y }, { right, at.y + height }, STYLE_COLORS[hot and 22 or 21], ui.px(4), 0)
        ui.paint(canvas, { at.x + ui.px(9), at.y + ui.px(5) }, COLOR.text, text)
        canvas:add_triangle_filled({ mid_x - r, mid_y - r * 0.6 }, { mid_x + r, mid_y - r * 0.6 }, { mid_x, mid_y + r * 0.8 }, COLOR.text)
    elseif imgui.button(text .. "##" .. label, { width, height }) then
        imgui.open_popup(id)
    end
    ui.tip(entries[index].tip)
    -- Under the box, or above it where the screen ends. 8: only when it opens.
    local below = at.y + height + list_h < imgui.get_display_size().y
    imgui.set_next_window_pos({ at.x, below and at.y + height or math.max(0, at.y - list_h) }, 8)
    if not imgui.begin_popup(id) then return index end
    ui.scope(imgui.end_popup, function()
        imgui.begin_child_window(id, { width, list_h }, false, 0)
        ui.scope(imgui.end_child_window, function()
            for i, e in ipairs(entries) do
                if imgui.menu_item(lang.visual(e.label), "", i == index, true) then picked = i end
                ui.tip(e.tip)
            end
        end)
        if picked then imgui.close_current_popup() end
    end)
    return picked or index
end

function ui.key_cap(vk) return (key_name(vk):gsub("Numpad", "Num")) end

function ui.dot(color, text, width)
    text = tr(text)
    local canvas, at, size = ui.canvas(), imgui.get_cursor_screen_pos(), ui.size("A").y
    if canvas then
        canvas:add_circle_filled({ at.x + ui.px(5), at.y + size * 0.5 }, ui.px(4), color, 16)
        imgui.set_cursor_screen_pos({ at.x + ui.px(16), at.y })
        ui.fit(text, width or 0, function() ui.text(text, COLOR.dim) end)
    else
        ui.text(text, color)
    end
end

function ui.bar(at, width, height, share, color)
    local canvas = ui.canvas()
    share = math.max(0.0, math.min(1.0, share))
    canvas:add_rect_filled({ at.x, at.y }, { at.x + width, at.y + height }, COLOR.off, height * 0.5, 0)
    if width * share >= height then
        canvas:add_rect_filled({ at.x, at.y }, { at.x + width * share, at.y + height }, color, height * 0.5, 0)
    end
end

---------------------------------------------------------------- UI pages
local function page_player()
    ui.card("Survival", function()
        ui.toggle("God mode", "god_mode", "Hits cost no health. Scripted deaths and falls still kill.")
        ui.toggle("Protect your partner", "god_partner", "The same for Ashley, or whoever is with you.")
        ui.toggle("Ignore hits", "no_hits", "Attacks do not register at all. May break scripted grabs.")
        ui.toggle("Auto block", "auto_block", "Parries with the knife at the last moment, whenever the game lets you. Needs a knife, and wears it out as usual.")
        ui.toggle("Auto dodge", "auto_dodge", "Dodges attacks for which the game shows the button to evade.")
        ui.multiplier("Damage taken", "damage_taken", 0.0, 3.0)
        ui.main_button("Heal", heal)
        ui.note(view.partner and tr("Your partner: %s", view.partner) or "Also heals your partner.")
        ui.buttons({ { "+100 max health", function() add_max_health(100) end },
            { "+500 max health", function() add_max_health(500) end } })
        ui.note("Works like a yellow herb and is kept in your save.")
    end)
    ui.card("Movement and view", function()
        ui.multiplier("Move speed", "move_speed", 0.5, 5.0)
        ui.multiplier("Game speed", "game_speed", 0.1, 3.0)
        ui.note("Move speed is everything you do, so reloading and knife attacks too.")
    end)
end

local function page_combat()
    ui.card("Ammo and items", function()
        ui.toggle("No reload", "infinite_clip", "The clip never empties. The game's own flag for unlimited ammo.")
        ui.toggle("Reloading is free", "free_reload", "Reloading takes no ammo from your case, and works without any.")
        ui.toggle("Unlimited items", "infinite_items", "Healing items, thrown weapons and crafting materials are not used up.")
        ui.toggle("Unbreakable knives and armor", "unbreakable")
        ui.field(view.loaded and tr("Clip: %d / %d", view.loaded, view.capacity) or "No gun in hand", ui.px(140))
        ui.buttons({ { "Fill##clip", set_clip }, { "+1##clip", function() set_clip(1) end },
            { "+10##clip", function() set_clip(10) end } })
    end)
    ui.card("Handling", function()
        ui.toggle("No recoil", "no_recoil", "Shots neither turn nor shake your view.")
        ui.toggle("No sway", "no_sway", "Aiming no longer makes the body and the view sway, with or without a scope.")
        ui.toggle("No spread", "no_spread", "Shotguns keep their pattern of pellets: see Gun in hand, under Weapons.")
        ui.toggle("Always focused shots", "focused_shots", "The crosshair is closed from the start, and every shot counts as a focused one, also for critical hits.")
        ui.multiplier("Reload speed", "reload_speed", 1.0, 10.0)
        ui.multiplier("Rate of fire", "fire_rate", 1.0, 10.0)
    end)
    ui.card("Crosshair", function()
        ui.choice("crosshair", crosshair.labels)
        if crosshair.is_custom() then
            ui.slider("Line width", "crosshair_length_x", 0.0, 100.0, "%.0f")
            ui.slider("Line height", "crosshair_length_y", 0.0, 100.0, "%.0f")
            ui.slider("Thickness", "crosshair_thickness", 1.0, 20.0, "%.1f")
            ui.slider("Gap", "crosshair_gap", 0.0, 100.0, "%.0f")
            ui.slider("Dot", "crosshair_dot", 0.0, 30.0, "%.1f")
            ui.slider("Circle", "crosshair_circle", 0.0, 150.0, "%.0f")
            ui.slider("Outline", "crosshair_outline", 0.0, 5.0, "%.1f")
            ui.slider("Kick when firing", "crosshair_kick", 0.0, 50.0, "%.0f")
            ui.toggle("No top line", "crosshair_no_top")
            ui.note("Shown in the middle of the screen while this page is open. 0 leaves a part out.")
        elseif cfg.crosshair == 1 then
            local changed, v = ui.combo("Type", cfg.crosshair_look, crosshair.looks)
            if changed then cfg.crosshair_look, cfg.crosshair_variant = v, 1 save_cfg() end
            local look = crosshair.look()
            if look then
                ui.field("Variant", ui.px(140))
                imgui.set_next_item_width(ui.avail())
                changed, v = imgui.slider_int("##crosshair_variant", math.min(cfg.crosshair_variant, look[4]), 1, look[4])
                if changed then cfg.crosshair_variant = v save_cfg() end
                ui.note("Guns with a scope keep their own.")
            end
            ui.toggle("Fixed size", "crosshair_fixed", "The crosshair stays this wide, also when moving or firing. Does not change your shots.")
            if cfg.crosshair_fixed then ui.slider("Size", "crosshair_size", 0.0, 1.0, "%.2f") end
            ui.multiplier("Width", "crosshair_width", 0.25, 4.0)
            ui.multiplier("Height", "crosshair_height", 0.25, 4.0)
        end
        ui.toggle("Custom color", "crosshair_color")
        if cfg.crosshair_color then
            ui.field("Color", ui.px(140))
            imgui.set_next_item_width(ui.avail())
            local picked, color = imgui.color_edit3("##crosshair_color", Vector3f.new(cfg.crosshair_r, cfg.crosshair_g, cfg.crosshair_b))
            if picked then
                cfg.crosshair_r, cfg.crosshair_g, cfg.crosshair_b = color.x, color.y, color.z
                save_cfg()
            end
            ui.note("The game's own crosshair is multiplied with it, so pick white in the game's options.")
        end
        ui.toggle("Rave mode", "crosshair_rave", "A random color every frame. Warning: this flashes very fast.")
    end)
    ui.card("Enemies", function()
        ui.toggle("One-hit kills", "one_hit_kill", "Bosses can get stuck when they skip a phase.")
        ui.multiplier("Damage dealt", "damage_dealt", 0.1, 100.0)
        local changed, v = ui.switch("Freeze enemies", freeze_enemies, "Their time stands still.", "freeze_enemies")
        if changed then freeze_enemies = v end
    end)
end

function upgrades.draw(i, weapon)
    if #weapon.stats == 0 then ui.note("The game has no upgrades for this weapon.") return end
    for _, stat in ipairs(weapon.stats) do
        local id = "##up" .. i .. "_" .. stat.id
        local function step(n)
            queue(function()
                upgrades.set(weapon.key, function(s) return s.id == stat.id and s.level + n or nil end)
            end)
        end
        ui.field(stat.name, ui.px(190))
        if imgui.button("-" .. id, { ui.px(28), 0 }) then step(-1) end
        imgui.same_line()
        if imgui.button("+" .. id, { ui.px(28), 0 }) then step(1) end
        imgui.same_line()
        ui.value(string.format("%d / %d", stat.level, stat.max), stat.level == stat.max and COLOR.gold or COLOR.dim)
    end
    ui.buttons({
        { "Max all##up" .. i, function() upgrades.set(weapon.key, function(s) return s.max end) end },
        { "Stock##up" .. i, function() upgrades.set(weapon.key, function() return 0 end) end },
    })
end

local function page_weapons()
    ui.card("Upgrades", function()
        if #view.weapons == 0 then ui.note("No weapons in your case.") return end
        for i, weapon in ipairs(view.weapons) do
            if imgui.tree_node(lang.visual(weapon.name) .. "##weapon" .. i) then ui.scope(imgui.tree_pop, upgrades.draw, i, weapon) end
        end
        ui.note("Free, and kept in your save.")
    end)
    ui.card("Gun in hand", function()
        local gun = view.gun
        if not gun then ui.note("No gun in hand.") return end
        for _, s in ipairs({ { "Clip size", "clip", 1, 999 }, { "Critical chance", "critical", 0.0, 100.0, "%.1f" },
            { "Penetration", "pierce", 1, 50 }, { "Range", "range", 1.0, 500.0, "%.0f m" },
            { "Pellets", "pellets", 1, 16 }, { "Pellet spread", "scatter", 0.0, 3.0, "%.2fx" } }) do
            local key = s[2]
            if gun[key] then
                ui.field(s[1], ui.px(140))
                imgui.set_next_item_width(ui.avail())
                local changed, v
                if s[5] then changed, v = imgui.slider_float("##gun_" .. key, gun[key], s[3], s[4], s[5])
                else changed, v = imgui.slider_int("##gun_" .. key, gun[key], s[3], s[4]) end
                if changed then gun[key] = v queue(function() gun_stats.set(key, v) end) end
            end
        end
        ui.buttons({ { "Reset all guns", gun_stats.reset } })
        ui.note("Beyond the upgrades. For all guns of this kind, until you close the game. Range also sets how fast damage drops.")
    end)
end

local function page_targeting()
    ui.card("ESP", function()
        ui.toggle("ESP", "esp", "Shows enemies through walls: green when you can hit them, red when not.")
        if not cfg.esp then return end
        ui.toggles({ { "Boxes", "esp_box" }, { "Names", "esp_name" }, { "Health", "esp_health" }, { "Lines", "esp_line" } })
        ui.toggle("Traps", "esp_traps", "Bear traps, tripwire bombs and laser turrets, in orange. Gone once they are used up.")
        ui.toggle("Medallions", "esp_medallions", "The blue ones to shoot for the merchant's requests, in light blue. Gone once you shot them.")
        ui.toggle("Hanging treasure", "esp_hanging", "Birdcages and other things that drop an item when you shoot them, in pink. Gone once you shot them.")
        ui.slider("Distance", "esp_distance", 5.0, 200.0, "%.0f m")
    end)
    ui.card("Aimbot", function()
        ui.toggle("Aimbot", "aimbot")
        if cfg.aimbot then
            ui.toggle("Silent aim", "aim_silent", "Your view stays free. Shots go to the enemy nearest to the crosshair, unless you aim at something else that can be shot, such as a barrel.")
            ui.toggles({ { "Without aiming", "aim_always" }, { "Only visible", "aim_visible" }, { "Show area", "aim_circle" } })
            ui.choice("aim_point", AIM_POINTS)
            ui.slider("Area", "aim_fov", 1.0, 60.0, "%.0f degrees")
            if not cfg.aim_silent then ui.slider("Smoothness", "aim_smooth", 0.0, 20.0, "%.1f") end
        end
        ui.toggle("Triggerbot", "triggerbot", "Fires when an enemy is under the crosshair. With silent aim: as soon as a visible enemy is in its area.")
        if cfg.triggerbot then ui.toggle("Also without aiming", "trigger_always", "Aims for you as soon as an enemy is there.") end
    end)
end

local function page_teleport()
    ui.card("Your position", function()
        local p = view.position
        ui.note(p and string.format("%.2f, %.2f, %.2f", p.x, p.y, p.z) or "Load a save first.")
        ui.buttons({ { "Save position", save_position }, { "Load position", load_position },
            { "Undo teleport", undo_teleport } })
        ui.note("Only go to an area the game has loaded, or you fall through the floor. The position is forgotten when the game closes.")
    end)
    ui.card("Your partner", function()
        ui.main_button("Bring your partner here", partner_here)
        ui.note("For Ashley and others who stayed behind.")
    end)
end

local item_kind, item_index, item_count = 1, 1, 10
local function page_items()
    ui.card("Add items", function()
        if not catalog then ui.note("Load a save first.") return end
        sort_item_types()
        local labels, lists, kinds, at = {}, {}, {}, 1
        for _, c in ipairs(ITEM_TYPES) do
            if catalog[c[1]] then
                kinds[#kinds + 1] = c[1]
                if c[1] == item_kind then at = #kinds end
                labels[#labels + 1] = c[2]
                lists[#lists + 1] = catalog[c[1]]
            end
        end
        if #lists == 0 then ui.note("The game lists no items here.") return end
        local changed, i = ui.combo("Category", at, labels)
        if changed then at, item_index = i, 1 end
        item_kind = kinds[at]
        item_index = ui.picker("Item", math.min(item_index, #lists[at]), lists[at])
        local entry = lists[at][item_index]
        if not ONE_ONLY[entry.type] then
            ui.field("Count", ui.px(90))
            imgui.set_next_item_width(ui.avail())
            changed, i = imgui.slider_int("##count", item_count, 1, 100)
            if changed then item_count = i end
        end
        local count = item_count
        ui.main_button("Add to inventory", function() add_item(entry, count) end)
        if entry.type == "charm" or entry.type == "case" then
            local list = lists[at]
            ui.buttons({ { "Add all", function() add_missing(list) end, "One of each that you do not have." } })
        end
        ui.buttons({ { "Read the item list again", build_catalog } })
        ui.note("Goes to the case, or to the treasures or key items. Key items can confuse the story, and items of another "
            .. "campaign may not work.")
    end)
    ui.card("Crafting", function()
        ui.toggle("Craft without materials", "easy_craft", "Recipes need no materials.")
    end)
    ui.card("Attache case", function()
        if #view.items == 0 then ui.note("Nothing here.") end
        for i, row in ipairs(view.items) do
            ui.label(row.name, ui.avail() - math.min(ui.px(260), math.floor(ui.avail() * 0.6)))
            ui.label(string.format("%d / %d", row.count, row.max), ui.px(80), COLOR.gold)
            if row.max > 1 and not ONE_ONLY[row.type] then
                ui.buttons({ { "+10##case" .. i, function() stored.set_count(row.key, math.min(row.count + 10, row.max)) end },
                    { "Fill##case" .. i, function() stored.set_count(row.key, math.max(row.max, row.count)) end } })
            else
                ui.value("")
            end
        end
    end)
    ui.card("Case size", function()
        ui.note(view.case and tr("Now: %s", ({ [0] = "S", "M", "L", "XL", "XXL" })[view.case] or view.case) or "Load a save first.")
        local list = {}
        for i, name in ipairs({ "S", "M", "L", "XL", "XXL" }) do
            if view.case and i - 1 > view.case then list[#list + 1] = { name .. "##case_size", function() set_case_size(i - 1) end } end
        end
        if #list > 0 then
            ui.buttons(list)
            ui.note("It can only grow: a smaller case would lose the items that do not fit.")
        elseif view.case then
            ui.note("The largest the game has.")
        end
    end)
end

local function page_world()
    ui.card("Save the game", function()
        ui.main_button("Open typewriter (save)", open_typewriter)
        ui.note("Save, load and storage, anywhere. Loading such a save may not put you where you made it. Keep an older save too.")
    end)
end

local function page_money()
    ui.card("Money", function()
        ui.amounts("Pesetas", tostring(view.money or "-"), "money", { 1000, 10000, 100000 }, add_money)
        ui.amounts("Spinels", tostring(view.spinels or "-"), "spinels", { 1, 10, 50 }, add_spinels)
    end)
    ui.card("Merchant", function()
        ui.toggle("Everything is free", "free_shop", "Buying, tuning and repairs take no pesetas. The merchant still checks that you have enough.")
    end)
    ui.card("Extra Content Shop", function()
        ui.amounts("Points", tostring(view.points or "-"), "points", { 1000, 10000, 100000 }, add_points)
        ui.toggle("Everything can be bought", "unlock_extras", "The extra content shop shows all of it as unlocked. It still costs points.")
    end)
end

local sure = false -- asked before completing the challenges
local function page_unlocks()
    ui.card("End of the game", function()
        ui.toggle("Always rank S+", "best_rank")
        ui.toggle("Change the clear time", "result_time")
        if cfg.result_time then
            ui.slider("Clear time", "result_minutes", 30.0, 900.0, "%.0f min")
            ui.note(tr("%d h %02d min", cfg.result_minutes // 60, math.floor(cfg.result_minutes) % 60))
        end
        ui.toggle("Every save is the first", "first_save", "The number of saves stays 1.")
    end)
    ui.card("Challenges", function()
        if not sure then
            if ui.button("Complete all challenges") then sure = true end
        else
            ui.note("This cannot be undone, and gives you the Steam achievements that belong to them.", COLOR.bright)
            if ui.button("Yes, complete them") then sure = false queue(unlock_challenges) end
            if ui.button("Cancel##challenges") then sure = false end
        end
        ui.note("For those of Separate Ways, do this while playing it.")
    end)
end

local function page_mercenaries()
    ui.card("The Mercenaries", function()
        ui.toggle("Time stands still", "merc_time")
        ui.buttons({ { "+1 minute", function() added_time = added_time + 60.0 end },
            { "+5 minutes", function() added_time = added_time + 300.0 end } })
        ui.toggle("Combos never end", "merc_combo")
        ui.toggle("Mayhem never ends", "merc_mayhem", "Once you have started it.")
        ui.multiplier("Score", "merc_score", 1.0, 100.0)
        ui.note("Scores made like this count for ranks and unlocks.")
    end)
end

local function page_hotkeys()
    ui.card("Hotkeys", function()
        ui.toggle("Enable hotkeys", "hotkeys_enabled")
        for _, a in ipairs(ACTIONS) do
            local waiting = rebinding == a[1]
            local right = math.min(ui.px(230), math.floor(ui.avail() * 0.5))
            ui.label(a[2], ui.avail() - right)
            ui.label((key_name(cfg.keys[a[1]]):gsub("Numpad", tr("Numpad"))), math.floor(right * 0.48), COLOR.gold)
            if ui.button((waiting and "Press a key" or "Rebind") .. "##" .. a[1]) then
                rebinding = a[1]
            end
        end
        ui.note("Esc cancels a rebind.")
    end)
end

local function page_status()
    ui.card("Language", function()
        if not lang.supported() then ui.note("Other languages need a nightly build of REFramework.") return end
        local names, index = {}, 1
        for i, l in ipairs(lang.LIST) do
            names[i] = lang.active == "ar" and l[3] or l[2]
            if l[1] == cfg.language then index = i end
        end
        local changed, i = ui.combo("Language", index, names)
        if changed then cfg.language = lang.LIST[i][1] save_cfg() end
    end)
    if last_error then
        ui.card("Last error", function()
            ui.note(last_error, COLOR.bright)
            if imgui.button(lang.label("Clear error")) then last_error = nil end
        end)
    end
    local attached = 0
    for _, h in ipairs(hook_status) do if h[2] then attached = attached + 1 end end
    ui.card("Game hooks", function()
        ui.note(tr("%d of %d attached", attached, #hook_status))
        for _, h in ipairs(hook_status) do
            ui.dot(h[2] and COLOR.green or COLOR.bright, h[2] and h[1] or tr("MISSING") .. "  " .. h[1])
        end
    end)
end

-- Name, page, and the settings counted in the badge.
local PAGES = {
    { "Player", page_player, { "god_mode", "god_partner", "no_hits", "auto_block", "auto_dodge", "damage_taken", "move_speed", "game_speed" } },
    { "Combat", page_combat, { "infinite_clip", "free_reload", "infinite_items", "unbreakable", "no_recoil", "no_sway", "no_spread",
        "focused_shots", "reload_speed", "fire_rate", "one_hit_kill", "damage_dealt", "crosshair", "crosshair_look", "crosshair_fixed",
        "crosshair_color", "crosshair_rave" } },
    { "Weapons", page_weapons, {} },
    { "ESP and aimbot", page_targeting, { "esp", "aimbot", "triggerbot" } },
    { "Teleport", page_teleport, {} },
    { "Items", page_items, { "easy_craft" } },
    { "World", page_world, {} },
    { "Money and shop", page_money, { "free_shop", "unlock_extras" } },
    { "Unlocks and ranking", page_unlocks, { "best_rank", "result_time", "first_save" } },
    { "Mercenaries", page_mercenaries, { "merc_time", "merc_combo", "merc_mayhem", "merc_score" } },
    { "Hotkeys", page_hotkeys, {} },
    { "Status", page_status, {} },
}

---------------------------------------------------------------- UI window
local function draw_nav(page, width)
    local name, active = page[1], 0
    for _, key in ipairs(page[3]) do
        if cfg[key] == true or (type(cfg[key]) == "number" and cfg[key] ~= 1.0) then active = active + 1 end
    end
    if name == "Combat" and freeze_enemies then active = active + 1 end
    local canvas, selected = ui.canvas(), ui.page == name
    if not canvas then
        ui.push_color(21, selected and COLOR.red or rgb(0x2F2527))
        ui.scope(function() imgui.pop_style_color(1) end, function()
            if imgui.button(lang.label(name .. "##nav"), { width, 0 }) then ui.page = name end
        end)
        return
    end
    local at, height = imgui.get_cursor_screen_pos(), ui.px(34)
    if imgui.invisible_button(name .. "##nav", { width, height }, 8) then ui.page, selected = name, true end
    local hovered = imgui.is_item_hovered()
    if selected then
        canvas:add_rect_filled_multi_color({ at.x, at.y }, { at.x + width, at.y + height },
            rgb(0xA8222F, 110), rgb(0xA8222F, 0), rgb(0xA8222F, 0), rgb(0xA8222F, 110))
        canvas:add_rect_filled({ at.x, at.y }, { at.x + ui.px(3), at.y + height }, COLOR.bright, 0, 0)
    elseif hovered then
        canvas:add_rect_filled({ at.x, at.y }, { at.x + width, at.y + height }, COLOR.hover, 0, 0)
    end
    local line_h = ui.size("A").y
    ui.fit(tr(name), width - ui.px(50), function(size)
        ui.paint(canvas, { at.x + ui.px(18) + ui.start(tr(name), width - ui.px(52)), at.y + (height - line_h) * 0.5 + ui.px((16 - size) * 0.5) },
            (selected or hovered) and COLOR.text or COLOR.dim, tr(name))
    end)
    local error_here = name == "Status" and last_error
    if active > 0 or error_here then
        local badge = error_here and "!" or tostring(active)
        local x, y = at.x + width - ui.px(20), at.y + height * 0.5
        ui.font(14, function()
            local size = ui.size(badge)
            canvas:add_circle_filled({ x, y }, ui.px(9), COLOR.red, 20)
            ui.paint(canvas, { x - size.x * 0.5, y - size.y * 0.5 }, COLOR.text, badge)
        end)
    end
end

local function draw_header(origin, width, height)
    local canvas = ui.canvas()
    local health = player and view.health
    local status = health and tr("Health: %.0f / %.0f", health, view.max_health)
        or tr("Load a save to use the trainer.")
    if canvas then
        canvas:add_rect_filled_multi_color({ origin.x, origin.y }, { origin.x + width, origin.y + height },
            rgb(0x4A121A), rgb(0x171112), rgb(0x171112), rgb(0x2A0D12))
        canvas:add_rect_filled({ origin.x, origin.y + height - 1 }, { origin.x + width, origin.y + height },
            COLOR.red, 0, 0)
        ui.font(25, function()
            ui.paint(canvas, { origin.x + ui.px(18), origin.y + ui.px(9) }, COLOR.text, "RE4 TRAINER")
        end)
        ui.font(14, function()
            ui.paint(canvas, { origin.x + ui.px(19), origin.y + ui.px(39) }, COLOR.gold, "Resident Evil 4")
            local bar_w = ui.px(200)
            local x = origin.x + width - bar_w - ui.px(56)
            ui.fit(status, width - ui.px(240), function()
                local text_w = ui.size(status).x
                ui.paint(canvas, { x + bar_w - text_w, origin.y + ui.px(16) }, health and COLOR.text or COLOR.dim, status)
            end, 14)
            if health then
                local share = view.max_health > 0 and health / view.max_health or 0
                ui.bar({ x = x, y = origin.y + ui.px(38) }, bar_w, ui.px(7), share,
                    share > 0.35 and COLOR.green or COLOR.bright)
            end
        end)
    else
        imgui.set_cursor_screen_pos({ origin.x + ui.px(18), origin.y + ui.px(9) })
        ui.text("RE4 TRAINER   " .. status, COLOR.gold)
    end
    imgui.set_cursor_screen_pos({ origin.x + width - ui.px(40), origin.y + ui.px(16) })
    if imgui.button("X##close", { ui.px(28), ui.px(28) }) then cfg.show_window = false save_cfg() end
    if imgui.is_item_hovered() then
        imgui.set_tooltip(lang.visual(tr("Close. To reopen: Script Generated UI, RE4 Trainer.")))
    end
end

local function draw_window()
    local origin, size = imgui.get_window_pos(), imgui.get_window_size()
    local header, footer, side = ui.px(62), ui.px(30), ui.px(170)
    for _, page in ipairs(PAGES) do side = math.max(side, ui.size(tr(page[1])).x + ui.px(52)) end
    side = math.min(side, ui.px(230))
    local body = math.max(size.y - header - footer, 50)
    local canvas = ui.canvas()
    draw_header(origin, size.x, header)
    if canvas then
        canvas:add_rect_filled({ origin.x, origin.y + header }, { origin.x + side, origin.y + size.y }, COLOR.side, 0, 0)
    end

    imgui.set_cursor_screen_pos({ origin.x, origin.y + header + ui.px(10) })
    ui.child("##nav", side, body - ui.px(10), function()
        for _, page in ipairs(PAGES) do draw_nav(page, side) end
    end)

    imgui.set_cursor_screen_pos({ origin.x + side, origin.y + header })
    ui.child("##page_" .. ui.page, size.x - side - 1, body, function() -- one per page keeps its scroll position
        local margin = ui.px(16)
        ui.inset = margin
        local at = imgui.get_cursor_screen_pos()
        imgui.set_cursor_screen_pos({ at.x + margin, at.y + margin })
        imgui.begin_group()
        ui.scope(imgui.end_group, function()
            for _, page in ipairs(PAGES) do
                if page[1] == ui.page then guarded("ui " .. page[1], page[2]) end
            end
            imgui.spacing()
        end)
    end)

    imgui.set_cursor_screen_pos({ origin.x + side + ui.px(16), origin.y + size.y - footer + ui.px(6) })
    local room = size.x - side - ui.px(56)
    if last_message or not last_error then
        ui.dot(last_message and COLOR.gold or COLOR.off, last_message or "Ready", last_error and room * 0.5 or room)
        if last_error then
            room = room - math.min(room * 0.5, ui.size(tr(last_message or "Ready")).x) - ui.px(24)
            imgui.same_line()
        end
    end
    if last_error then ui.dot(COLOR.bright, "An error occurred, see Status.", room) end
end

-- Its own window, shown together with REFramework's.
re.on_frame(function()
    if not cfg.show_window or not reframework:is_drawing_ui() then return end
    guarded("window", lang.with_font, function()
        ui.scale = ui.size("A").y / 16.0
        ui.styled(function()
            local screen = imgui.get_display_size()
            local width, height = math.min(ui.px(780), screen.x), math.min(ui.px(700), screen.y)
            imgui.set_next_window_size({ width, height }, 4) -- 4: only the first time
            imgui.set_next_window_pos({ math.max(screen.x - width - 60, 0), math.max((screen.y - height) * 0.5, 0) }, 4)
            -- No title bar, scrollbar, wheel scrolling or collapsing.
            imgui.begin_window("RE4 Trainer", nil, 1 | 8 | 16 | 32)
            ui.scope(imgui.end_window, draw_window)
        end)
    end)
end)

-- The area also shows without aiming while its slider is on the screen.
function silent.editing()
    return cfg.show_window and reframework:is_drawing_ui() and ui.page == "ESP and aimbot"
end

re.on_frame(function()
    local editing = cfg.show_window and reframework:is_drawing_ui() and ui.page == "Combat"
    if crosshair.is_custom() and (crosshair.showing or editing) then
        guarded("crosshair drawing", crosshair.draw_custom)
    end
end)

re.on_draw_ui(function()
    if not imgui.tree_node("RE4 Trainer") then return end
    guarded("menu", lang.with_font, function()
        local changed, v = imgui.checkbox(lang.label("Show the trainer window"), cfg.show_window)
        if changed then cfg.show_window = v save_cfg() end
    end)
    imgui.tree_pop()
end)

-- For tools/re4_dev.lua, which is not in the release.
if re4_dev then re4_dev.roots = { PAGES, ACTIONS, update_triggerbot, update_aimbot, refresh_targets, refresh_people } end
