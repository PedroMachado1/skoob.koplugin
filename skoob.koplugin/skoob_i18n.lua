local function detectLanguage()
    local lang = nil
    if G_reader_settings ~= nil and type(G_reader_settings.readSetting) == "function" then
        local ok, value = pcall(function()
            return G_reader_settings:readSetting("language")
        end)
        if ok and type(value) == "string" and value ~= "" then
            lang = value
        end
    end
    if not lang then
        local ok, gt = pcall(require, "gettext")
        if ok and type(gt) == "table" and type(gt.current_lang) == "string" and gt.current_lang ~= "" then
            lang = gt.current_lang
        end
    end
    if not lang then
        for _i, env_name in ipairs({ "LC_ALL", "LC_MESSAGES", "LANG" }) do
            local val = os.getenv(env_name)
            if type(val) == "string" and val ~= "" then
                lang = val
                break
            end
        end
        lang = lang or ""
    end
    lang = tostring(lang):gsub("%..*$", ""):gsub("-", "_")
    return lang
end

local function loadCatalog(lang)
    if type(lang) ~= "string" or lang == "" or lang == "C" or lang == "POSIX" or lang:match("^en") then
        return nil
    end

    local candidates = { lang }
    local base = lang:match("^([a-zA-Z]+)_")
    if base then
        if base:lower() == "pt" and lang ~= "pt_BR" then
            candidates[#candidates + 1] = "pt_BR"
        end
        candidates[#candidates + 1] = base
    elseif lang:lower() == "pt" then
        candidates[#candidates + 1] = "pt_BR"
    end

    local base_dir = nil
    local src = debug and debug.getinfo and debug.getinfo(1, "S")
    if src and type(src.source) == "string" and src.source:sub(1, 1) == "@" then
        base_dir = src.source:sub(2):match("^(.*)/[^/]+$")
    end

    for _i, code in ipairs(candidates) do
        if base_dir then
            local path = base_dir .. "/l10n/" .. code .. ".lua"
            local chunk = loadfile(path)
            if chunk then
                local lok, tbl = pcall(chunk)
                if lok and type(tbl) == "table" then
                    return tbl
                end
            end
        end
        local ok, mod = pcall(require, "l10n/" .. code)
        if ok and type(mod) == "table" then
            return mod
        end
    end

    return nil
end

local current_lang = detectLanguage()
local catalog = loadCatalog(current_lang)

local I18n = {}

function I18n.setLanguage(lang)
    current_lang = lang or detectLanguage()
    catalog = loadCatalog(current_lang)
end

function I18n.language()
    return current_lang
end

function I18n.translate(text)
    if catalog ~= nil and catalog[text] ~= nil then
        return catalog[text]
    end
    return text
end

function I18n.template(text, ...)
    local args = { ... }
    return (tostring(text):gsub("%%(%d+)", function(n)
        local idx = tonumber(n)
        if idx and args[idx] ~= nil then
            return tostring(args[idx])
        end
        return "%" .. n
    end))
end

I18n._ = I18n.translate
I18n.T = I18n.template

return I18n
