--!strict
local Content = require("lfr/callouts/content")
local Radio={}
export type Random=()->number
export type Values={unit: string?,plate: string?,location: string?,offense: string?}
export type Message={id: string,speaker: string,situation: string,text: string}
export type Picker={pick: (string,string,Values)->(Message?,string?)}
local ALLOWED={unit=true,plate=true,location=true,offense=true}
local DISPATCH_FIRST={plate_clear=true,license_clear=true,license_suspended=true,warrant_hit=true,
    stolen_vehicle=true,warrant_confirmed=true,warrant_cleared=true,backup_en_route=true,backup_unavailable=true}

function Radio.first(situation: string): string
    if DISPATCH_FIRST[situation] then return "dispatcher" end
    return "officer"
end

function Radio.roll(random: Random): number?
    local ok,n=pcall(random)
    if not ok or type(n)~="number" or n~=n or n<0 or n>=1 then return nil end
    return n
end

-- Only known values, bounded and free of braces/control characters.
local function valid(values: any): boolean
    if type(values)~="table" then return false end
    for k,v in pairs(values) do
        local limit=48
        if k=="offense" then limit=Content.MAX_RENDERED end
        if type(k)~="string" or not ALLOWED[k] or not Content.text(v,limit) or string.find(v,"[{}]") then return false end
    end
    return true
end

local function render(line: Content.Line, values: Values): string?
    local missing=false
    local result=string.gsub(line.text_en,"{([a-z_]+)}",function(key)
        local v=(values :: any)[key]
        if v==nil then missing=true; return "" end
        return v
    end)
    if missing or #result>Content.MAX_RENDERED or string.find(result,"[{}]") then return nil end
    return result
end

function Radio.new(index: Content.Index, random: Random): Picker
    -- One remembered alternative per bounded group. No repeated line if a
    -- different eligible variant exists; otherwise reuse the only fitting line.
    local last: {[string]: string}={}
    local API={}
    function API.pick(speaker: string,situation: string,values: Values): (Message?,string?)
        if (speaker~="officer" and speaker~="dispatcher") or not Content.atom(situation) then return nil,"invalid_speaker_or_situation" end
        if not valid(values) then return nil,"invalid_radio_values" end
        local key=Content.group(speaker,situation)
        local lines=index.radio[key]
        if not lines then return nil,"unknown_radio_group" end
        local eligible: {Message}={}
        local repeated: Message?=nil
        for _,line in ipairs(lines) do
            local msg=render(line,values)
            if msg then
                local message: Message={id=line.id,speaker=line.speaker,situation=line.situation,text=msg}
                if last[key]~=line.id then table.insert(eligible,message)
                else repeated=message end
            end
        end
        if #eligible==0 then
            if repeated then return repeated,nil end
            return nil,"missing_radio_values"
        end
        local n=Radio.roll(random)
        if n==nil then return nil,"invalid_random" end
        local selected=eligible[math.floor(n*#eligible)+1]
        last[key]=selected.id
        return selected,nil
    end
    return API
end
return Radio
