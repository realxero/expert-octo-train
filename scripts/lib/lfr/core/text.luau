--!strict
-- Every line the player reads, looked up by id. English (text/en) is the source; other languages fill in later and
-- fall back to English line by line.
--
--   t("duty.on.body", { agency = "Vice City Police Department" })
local Log = require("lfr/core/log")
local English = require("lfr/text/en")

local Text = {}

local catalogs: { [string]: { [string]: string } } = { en = English }
local current = English

function Text.t(id: string, values: { [string]: any }?): string
    local line = current[id] or English[id]
    if line == nil then
        Log.once("text." .. id, "text: no line with the id " .. id)
        return id
    end
    if values == nil then
        return line
    end
    return (string.gsub(line, "{([%w_]+)}", function(name: string): string
        local v = values[name]
        return if v ~= nil then tostring(v) else "{" .. name .. "}"
    end))
end

function Text.add_language(code: string, lines: { [string]: string })
    catalogs[code] = lines
end

-- False when that language is not there; the current one stays.
function Text.use(code: string): boolean
    local catalog = catalogs[code]
    if catalog == nil then
        return false
    end
    current = catalog
    return true
end

return Text
