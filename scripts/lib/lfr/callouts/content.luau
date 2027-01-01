--!strict
-- Incremental validation of injected content; no generated game data here.
local Content = {}
export type PersonSlot = {id: string, role: string, personality_id: string}
export type Update = {person_id: string, disposition: string, offense_ids: {string}, note: string, conviction: boolean}
export type Followup = {person_id: string, trigger: string, require_same_persistent_person: boolean}
export type Outcome = {id: string, description: string, record_updates: {Update}, later_encounter: Followup?}
export type Callout = {id: string, title: string, priority: string, location_type: string,
    dispatch_line: string, setup: string, people_involved: {PersonSlot}, outcomes: {Outcome}}
export type Line = {id: string, speaker: string, situation: string, text_en: string}
-- What people say at a callout, content/callout-scenes.json. Not looked at here: tools/content.py checks it.
export type Statement = {person_id: string, outcome_id: string, text_en: {string}}
export type Question = {opening: string, topic: string, question: string}
export type Scene = {id: string, subject: string, titles: {[string]: string}, statements: {Statement}, summary: {[string]: string},
    inquiry: {[string]: Question}?, greetings: {[string]: {reply: string, text_en: string}}?}
export type Index = {calls: {Callout}, byId: {[string]: Callout}, radio: {[string]: {Line}}}
export type Step = () -> (Index?, string)
export type Input = {callouts: any, radio_lines: any, offenses: any, personalities: any}

Content.MAX_CALLS = 32
Content.MAX_LINES = 256
Content.MAX_GROUP = 8
Content.MAX_ID = 112
Content.MAX_RENDERED = 160
local PLACEHOLDERS = {unit=true,plate=true,location=true,offense=true}
local PRIORITY = {low=true,medium=true,high=true}
local DISPOSITION = {contact=true,warning=true,citation=true,arrest=true}
local REQUIRED_RADIO = {"callout_accept","callout_decline","plate_check_request","plate_clear","warrant_hit"}

function Content.text(v: any, limit: number): boolean
    return type(v)=="string" and #v>0 and #v<=limit and string.find(v,"%c")==nil and string.find(v,"%S")~=nil
end

function Content.id(v: any, prefix: string): boolean
    return type(v)=="string" and #v<=Content.MAX_ID and string.sub(v,1,#prefix)==prefix
        and string.match(string.sub(v,#prefix+1),"^[a-z0-9_]+[a-z0-9_.]*$")~=nil
        and not string.find(v,"..",1,true) and string.sub(v,-1)~="."
end

function Content.atom(v: any): boolean
    return type(v)=="string" and #v<=40 and string.match(v,"^[a-z][a-z0-9_]*$")~=nil
end

function Content.array(v: any, cap: number): number?
    if type(v)~="table" then return nil end
    local n, high = 0,0
    for k in pairs(v) do
        if type(k)~="number" or k<1 or k>cap or k~=math.floor(k) then return nil end
        n=n+1; high=math.max(high,k)
        if n>cap then return nil end
    end
    if high~=n then return nil end
    return n
end

-- Called only on validated, bounded trees, never arbitrary input.
function Content.copy(v: any): any
    if type(v)~="table" then return v end
    local out: any = {}
    for k,x in pairs(v) do out[k]=Content.copy(x) end
    return out
end

local function fields(v: any, allowed: {[string]: boolean}): boolean
    if type(v)~="table" then return false end
    for k in pairs(v) do if type(k)~="string" or not allowed[k] then return false end end
    return true
end

local function literal(v: any, limit: number): boolean
    return Content.text(v,limit) and not string.find(v,"[{}]")
end

-- A malformed opening/closing brace, unknown token or nested brace is invalid.
function Content.template(v: any): boolean
    if not Content.text(v,Content.MAX_RENDERED) then return false end
    local invalid=false
    local rest=string.gsub(v,"{([a-z_]+)}",function(key)
        if not PLACEHOLDERS[key] then invalid=true end
        return ""
    end)
    return not invalid and not string.find(rest,"[{}]")
end

local function bad(path: string, why: string): string
    return path..": "..why
end

local function offenseRow(row: any, known: {[string]: {[string]: boolean}}): string?
    if type(row)~="table" or not Content.id(row.id,"lfr.offense.") or known[row.id] then return "invalid or duplicate offense ID" end
    local how: {[string]: boolean} = {}
    if row.enforcement~=nil then
        local n=Content.array(row.enforcement,3)
        if not n or n==0 then return "invalid enforcement" end
        for _,action in ipairs(row.enforcement) do
            if action~="warning" and action~="citation" and action~="arrest" then return "invalid enforcement" end
            if how[action] then return "duplicate enforcement" end
            how[action]=true
        end
    else
        for _,action in ipairs({"warning","citation","arrest"}) do
            if type(row[action])~="boolean" then return "invalid generated enforcement" end
            if row[action] then how[action]=true end
        end
    end
    if next(how)==nil then return "no enforcement" end
    known[row.id]=how
    return nil
end

local function callRow(row: any, index: Index, peopleIds: {[string]: boolean}, offenses: {[string]: {[string]: boolean}}): string?
    if not fields(row,{id=true,title=true,priority=true,location_type=true,dispatch_line=true,setup=true,people_involved=true,outcomes=true})
        or not Content.id(row.id,"lfr.callout.") or index.byId[row.id] then return "invalid/duplicate callout ID or fields" end
    if not literal(row.title,100) or type(row.priority)~="string" or not PRIORITY[row.priority]
        or not Content.atom(row.location_type) or not literal(row.dispatch_line,160) or not literal(row.setup,600) then
        return "invalid title, priority, location_type, dispatch_line or setup"
    end
    local np,no=Content.array(row.people_involved,4),Content.array(row.outcomes,4)
    if not np or np<1 or not no or no<2 then return "expected 1-4 people and 2-4 outcomes" end
    local people: {[string]: boolean} = {}
    for i,p in ipairs(row.people_involved) do
        if not fields(p,{id=true,role=true,personality_id=true}) or not Content.atom(p.id) or people[p.id]
            or not Content.atom(p.role) or type(p.personality_id)~="string" or not peopleIds[p.personality_id] then
            return bad("people_involved["..i.."]","invalid/duplicate slot, role or personality ID")
        end
        people[p.id]=true
    end
    local outcomeIds: {[string]: boolean} = {}
    for i,o in ipairs(row.outcomes) do
        local path="outcomes["..i.."]"
        if not fields(o,{id=true,description=true,record_updates=true,later_encounter=true})
            or not Content.id(o.id,row.id..".outcome.") or outcomeIds[o.id] or not literal(o.description,300) then
            return bad(path,"invalid/duplicate outcome ID, fields or description")
        end
        outcomeIds[o.id]=true
        local nu=Content.array(o.record_updates,4)
        if not nu then return bad(path,"invalid record_updates array") end
        local subjects: {[string]: boolean} = {}
        for j,u in ipairs(o.record_updates) do
            local at=path..".record_updates["..j.."]"
            if not fields(u,{person_id=true,disposition=true,offense_ids=true,note=true,conviction=true})
                or type(u.person_id)~="string" or not people[u.person_id] or subjects[u.person_id]
                or type(u.disposition)~="string" or not DISPOSITION[u.disposition] or u.conviction~=false
                or not literal(u.note,240) then return bad(at,"invalid person, disposition, note or conviction") end
            subjects[u.person_id]=true
            local n=Content.array(u.offense_ids,8)
            if not n or (u.disposition=="contact" and n~=0)
                or ((u.disposition=="citation" or u.disposition=="warning") and n==0) then return bad(at,"invalid offense count") end
            -- An arrest without an offense is allowed for a verified warrant;
            -- no pseudo-offense is generated and host must confirm authority.
            local seen: {[string]: boolean} = {}
            for _,id in ipairs(u.offense_ids) do
                if type(id)~="string" or seen[id] or not offenses[id] or not offenses[id][u.disposition] then
                    return bad(at,"unknown, duplicate or disallowed offense ID")
                end
                seen[id]=true
            end
        end
        local f=o.later_encounter
        if f~=nil and (not fields(f,{person_id=true,trigger=true,require_same_persistent_person=true})
            or type(f.person_id)~="string" or not people[f.person_id] or not literal(f.trigger,240)
            or f.require_same_persistent_person~=true) then return bad(path,"invalid later_encounter") end
    end
    local validated: Callout=Content.copy(row)
    table.insert(index.calls,validated); index.byId[validated.id]=validated
    return nil
end

function Content.group(speaker: string,situation: string): string
    return speaker.."/"..situation
end

local function radioRow(row: any, index: Index, seen: {[string]: boolean}, situations: {[string]: boolean}): string?
    if not fields(row,{id=true,speaker=true,situation=true,text_en=true}) or (row.speaker~="officer" and row.speaker~="dispatcher")
        or not Content.atom(row.situation) or not Content.id(row.id,"lfr.radio."..row.speaker.."."..row.situation..".")
        or seen[row.id] or not Content.template(row.text_en) then return "invalid/duplicate radio ID, speaker, situation or template" end
    local key=Content.group(row.speaker,row.situation)
    local list=index.radio[key]
    if not list then list={}; index.radio[key]=list end
    if #list>=Content.MAX_GROUP then return "too many alternatives in speaker/situation" end
    for _,line in ipairs(list) do if line.text_en==row.text_en then return "duplicate alternative text" end end
    local validated: Line=Content.copy(row)
    table.insert(list,validated); seen[row.id]=true; situations[row.situation]=true
    return nil
end

-- Input tables remain immutable until step finishes. Check bounded root array
-- shapes once, then at most one callout / four radio lines / eight IDs per step.
-- A rejected item leaves no usable partial index.
function Content.prepare(input: Input): (Step?, string?)
    if type(input)~="table" then return nil,"content: expected table" end
    local roots: {any}={input.offenses,input.personalities,input.callouts,input.radio_lines}
    local labels={"offenses","personalities","callouts","radio_lines"}
    local limits={128,32,Content.MAX_CALLS,Content.MAX_LINES}
    local counts: {number}={}
    for i=1,4 do
        local n=Content.array(roots[i],limits[i])
        if not n or n==0 then return nil,labels[i]..": invalid or empty array" end
        counts[i]=n
    end
    local index: Index={calls={},byId={},radio={}}
    local offenses: {[string]: {[string]: boolean}}={}
    local people: {[string]: boolean}={}
    local seen: {[string]: boolean}={}
    local situations: {[string]: boolean}={}
    local phase, cursor=1,1
    local terminal=""
    return function(): (Index?, string)
        if terminal~="" then
            if terminal=="ready" then return index,terminal end
            return nil,terminal
        end
        local take=8
        if phase==3 then take=1 elseif phase==4 then take=4 end
        for _=1,take do
            if cursor>counts[phase] then
                phase=phase+1; cursor=1
                if phase==5 then
                    for situation in pairs(situations) do
                        if not index.radio[Content.group("officer",situation)] or not index.radio[Content.group("dispatcher",situation)] then
                            terminal="radio_lines: missing speaker for "..situation; return nil,terminal
                        end
                    end
                    for _,situation in ipairs(REQUIRED_RADIO) do
                        if not situations[situation] then terminal="radio_lines: missing "..situation; return nil,terminal end
                    end
                    terminal="ready"; return index,terminal
                end
                return nil,"loading"
            end
            local row=roots[phase][cursor]
            local err: string?=nil
            if phase==1 then err=offenseRow(row,offenses)
            elseif phase==2 then
                if type(row)~="table" or not Content.id(row.id,"lfr.personality.") or people[row.id] then err="invalid or duplicate personality ID"
                else people[row.id]=true end
            elseif phase==3 then err=callRow(row,index,people,offenses)
            else err=radioRow(row,index,seen,situations) end
            if err then
                terminal=bad(labels[phase].."["..cursor.."]",err)
                return nil,terminal
            end
            cursor=cursor+1
        end
        return nil,"loading"
    end,nil
end
return Content
