--!strict
-- One compact string, no live scene/entity data, and no automatic repair of
-- damaged saves. Only the newest row can be offered; reload cancels that row.
local Content=require("lfr/callouts/content")
local History={}
History.KEY="lfr.callouts"
History.MAX_BYTES=2000
History.MAX_ROWS=24
export type Store={get: (string)->any,set: (string,any)->...any}
export type Entry={callout_id: string,state: string,outcome_id: string?}
local STATES={offered=true,resolved=true,declined=true,expired=true,cancelled=true}

-- Every ID is ASCII, separators are the only escapable characters. Count
-- actual JSON key/braces/quotes and escaped newlines/tabs, not raw string size.
function History.encodedSize(raw: string): number
    local _,esc=string.gsub(raw,"[\t\n]","")
    return #raw+esc+#'{"lfr.callouts":""}'
end

local function encode(rows: {Entry}): string
    local lines={"1"}
    for _,r in ipairs(rows) do
        table.insert(lines,r.callout_id.."\t"..r.state.."\t"..(r.outcome_id or ""))
    end
    return table.concat(lines,"\n")
end

local function decode(raw: any): ({Entry}?,string)
    if raw==nil then return {},"new" end
    if type(raw)~="string" or #raw>History.MAX_BYTES or History.encodedSize(raw)>History.MAX_BYTES then return nil,"damaged_history" end
    if raw=="1" then return {},"ready" end
    if string.sub(raw,1,2)~="1\n" then return nil,"unsupported_history_version" end
    local rows: {Entry}={}
    local cursor=3
    while cursor<=#raw do
        if #rows>=History.MAX_ROWS then return nil,"damaged_history" end
        local stop=string.find(raw,"\n",cursor,true)
        local line=string.sub(raw,cursor,(stop or (#raw+1))-1)
        local id,state,outcome=string.match(line,"^([^\t]+)\t([^\t]+)\t([^\t]*)$")
        if not id or not state or not outcome or not Content.id(id,"lfr.callout.") or not STATES[state]
            or (state=="resolved" and not Content.id(outcome,id..".outcome."))
            or (state~="resolved" and outcome~="") or (state=="offered" and stop~=nil) then return nil,"damaged_history" end
        local entry: Entry={callout_id=id,state=state}
        if state=="resolved" then entry.outcome_id=outcome end
        if state=="offered" then entry.state="cancelled" end
        table.insert(rows,entry)
        if not stop then break end
        cursor=stop+1
        if cursor>#raw then return nil,"damaged_history" end
    end
    if #rows==0 then return nil,"damaged_history" end
    return rows,"ready"
end

function History.new(store: Store)
    local ok,raw=pcall(store.get,History.KEY)
    local rows: {Entry}={}
    local state="history_read_failed"
    if ok then
        local decoded,err=decode(raw)
        state=err
        if decoded then rows=decoded end
    end
    -- Never overwrite an unreadable/damaged/future-version save. Admit and
    -- finish contacts against a bounded in-memory list for this owner.
    local memoryOnly=state~="new" and state~="ready"
    local API={}
    function API.status(): string return state end
    function API.canDispatch(): boolean return memoryOnly or state=="new" or state=="ready" end
    function API.recent(limit: number): {Entry}
        local result: {Entry}={}
        if type(limit)~="number" or limit~=limit or limit<1 then return result end
        for i=#rows,math.max(1,#rows-math.floor(limit)+1),-1 do table.insert(result,Content.copy(rows[i])) end
        return result
    end
    local function commit(candidate: {Entry}): string?
        if not API.canDispatch() then return state end
        while #candidate>History.MAX_ROWS do table.remove(candidate,1) end
        local packed=encode(candidate)
        while History.encodedSize(packed)>History.MAX_BYTES and #candidate>1 do
            table.remove(candidate,1); packed=encode(candidate)
        end
        if History.encodedSize(packed)>History.MAX_BYTES then return "history_full" end
        if memoryOnly then rows=candidate; return nil end
        local accepted,result=pcall(store.set,History.KEY,packed)
        if not accepted or result==false then state="history_write_uncertain"; return state end
        rows=candidate; state="ready"
        return nil
    end
    function API.offer(id: string): string?
        if not Content.id(id,"lfr.callout.") then return "invalid_callout_id" end
        local prior=rows[#rows]
        if prior and prior.state=="offered" then return "history_open" end
        local candidate: {Entry}=Content.copy(rows)
        table.insert(candidate,{callout_id=id,state="offered"})
        return commit(candidate)
    end
    function API.finish(id: string,terminal: string,outcome: string?): string?
        if not STATES[terminal] or terminal=="offered" or (terminal=="resolved" and not Content.id(outcome,id..".outcome."))
            or (terminal~="resolved" and outcome~=nil) then return "invalid_history_outcome" end
        local candidate: {Entry}=Content.copy(rows)
        local last=candidate[#candidate]
        if not last or last.callout_id~=id or last.state~="offered" then return "history_not_open" end
        last.state=terminal; last.outcome_id=outcome
        return commit(candidate)
    end
    return API
end
return History
