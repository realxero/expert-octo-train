--!strict
-- Independent dispatch owner, driven by host updates/actions. No game calls,
-- events registration, handles, rendering, or direct records mutations.
local Content=require("lfr/callouts/content")
local History=require("lfr/callouts/history")
local Radio=require("lfr/callouts/radio")
local Dispatch={}
Dispatch.KEY=History.KEY
Dispatch.MIN_GAP=45
Dispatch.MAX_GAP=120
Dispatch.OFFER_TIMEOUT=30
Dispatch.RECENT_COUNT=3
local RETRY_GAP=15
local WEIGHT: {[string]: number}={low=1,medium=3,high=5}
local CANCEL: {[string]: boolean}={player_cancelled=true,scene_unavailable=true,entity_lost=true,
    off_duty=true,death=true,reload=true,unload=true,unavailable=true,clock_reset=true}

export type Context={on_duty: boolean,available: boolean,location_types: {[string]: boolean}}
export type Clock=()->number
export type Active={token: number,state: string,definition: Content.Callout,
    deadline: number,people: {[string]: string}}
export type RecordUpdate={slot_id: string,person_id: string,disposition: string,offense_ids: {string},note: string,conviction: boolean}
export type LaterEncounter={slot_id: string,person_id: string,trigger: string,require_same_persistent_person: boolean}
export type Event={kind: string,token: number,callout_id: string,state: string,previous: string?,
    reason: string?,radio_situation: string?,definition: Content.Callout?,outcome_id: string?,
    record_updates: {RecordUpdate}?,later_encounter: LaterEncounter?,save_error: string?}

local function context(v: any): boolean
    if type(v)~="table" or type(v.on_duty)~="boolean" or type(v.available)~="boolean" or type(v.location_types)~="table" then return false end
    local n=0
    for k,allowed in pairs(v.location_types) do
        n=n+1
        if n>32 or not Content.atom(k) or type(allowed)~="boolean" then return false end
    end
    return true
end

local function personId(id: any): boolean
    return type(id)=="string" and #id==11 and id~="p-000000000" and string.match(id,"^p%-%d%d%d%d%d%d%d%d%d$")~=nil
end

function Dispatch.new(store: History.Store,clock: Clock,random: Radio.Random,input: Content.Input)
    local history=History.new(store)
    local loader,problem=Content.prepare(input)
    local index: Content.Index?=nil
    local radio: Radio.Picker?=nil
    local loadStatus="loading"
    if not loader then loadStatus=problem or "invalid_content" end
    local active: Active?=nil
    local nextAt: number?=nil
    local lastClock: number?=nil
    local token=0
    local API={}

    function API.status(): string
        if loadStatus~="ready" then return loadStatus end
        local h=history.status()
        if h~="new" and h~="ready" then return h end
        return "ready"
    end

    -- Bounded content loading and no partial access. Host calls once/tick.
    function API.loadStep(): string
        local step=loader
        if not step then return API.status() end
        local ok,complete,detail=pcall(step)
        if not ok then loadStatus="content_validation_failed"; loader=nil
        elseif complete then
            index=complete; radio=Radio.new(complete,random); loader=nil; loadStatus="ready"
        elseif detail~="loading" then loadStatus=detail; loader=nil end
        return API.status()
    end

    local function now(): (number?,string?)
        local ok,n=pcall(clock)
        if not ok or type(n)~="number" or n~=n or n<0 or n>1e12 then return nil,"invalid_clock" end
        local previous=lastClock
        lastClock=n
        if previous and n<previous then return nil,"clock_reset" end
        return n,nil
    end

    local function event(a: Active,state: string,previous: string?): Event
        return {kind="callout_state",token=a.token,callout_id=a.definition.id,state=state,previous=previous}
    end

    -- Terminal event always exists even if persistence fails. Host MUST
    -- process it for cleanup and never retry enforcement from a save error.
    local function close(a: Active,state: string,reason: string?,outcome: Content.Outcome?,
        updates: {RecordUpdate}?,follow: LaterEncounter?): Event
        local e=event(a,state,a.state)
        e.reason=reason
        if state=="declined" then e.radio_situation="callout_decline" end
        if outcome then e.outcome_id=outcome.id; e.record_updates=updates; e.later_encounter=follow end
        active=nil; nextAt=nil
        e.save_error=history.finish(a.definition.id,state,e.outcome_id)
        return e
    end

    local function requireActive(id: number): (Active?,string?)
        local a=active
        if not a or a.token~=id then return nil,"call_not_open" end
        return a,nil
    end

    local function offer(c: Content.Callout,time: number): (Event?,string?)
        local err=history.offer(c.id)
        if err then return nil,err end
        token=token+1
        local a: Active={token=token,state="offered",definition=c,deadline=time+Dispatch.OFFER_TIMEOUT,people={}}
        active=a; nextAt=nil
        local e=event(a,"offered",nil)
        e.definition=Content.copy(c)
        return e,nil
    end

    function API.current(): Active?
        return Content.copy(active)
    end
    function API.recent(limit: number): {History.Entry}
        return history.recent(limit)
    end
    function API.getDefinition(id: string): Content.Callout?
        local content=index
        if not content then return nil end
        return Content.copy(content.byId[id])
    end

    -- Host provides actual duty/availability and currently usable location
    -- types. Availability going false cancels only an outstanding offer,
    -- not an already accepted call (the officer is naturally busy).
    function API.tick(ctx: Context): (Event?,string?)
        if type(ctx)=="table" and ctx.on_duty==false then
            nextAt=nil
            local a=active
            if a then return close(a,"cancelled","off_duty",nil,nil,nil),nil end
            return nil,nil
        end
        if not context(ctx) then return nil,"invalid_context" end
        local a=active
        if a and a.state~="offered" then return nil,nil end
        if a and not ctx.location_types[a.definition.location_type] then
            return close(a,"cancelled","scene_unavailable",nil,nil,nil),nil
        end
        if not ctx.available then
            nextAt=nil
            if a then return close(a,"cancelled","unavailable",nil,nil,nil),nil end
            return nil,nil
        end
        local status=API.status()
        if status~="ready" then return nil,status end
        local time,why=now()
        if not time then
            nextAt=nil
            if a then return close(a,"cancelled",why,nil,nil,nil),why end
            return nil,why
        end
        if a then
            if time>=a.deadline then return close(a,"expired","offer_timeout",nil,nil,nil),nil end
            return nil,nil
        end
        local due=nextAt
        if not due then
            local n=Radio.roll(random)
            if n==nil then return nil,"invalid_random" end
            nextAt=time+Dispatch.MIN_GAP+(Dispatch.MAX_GAP-Dispatch.MIN_GAP)*n
            return nil,nil
        end
        if time<due then return nil,nil end
        local content=index
        if not content then return nil,"loading" end
        local recent: {[string]: boolean}={}
        for _,r in ipairs(history.recent(Dispatch.RECENT_COUNT)) do recent[r.callout_id]=true end
        local choices: {Content.Callout}={}
        local total=0
        for _,c in ipairs(content.calls) do
            if ctx.location_types[c.location_type] and not recent[c.id] then
                table.insert(choices,c); total=total+WEIGHT[c.priority]
            end
        end
        -- Do not silently bypass recent history even when only one type fits.
        -- A short retry prevents a per-frame search or RNG storm.
        if total==0 then nextAt=time+RETRY_GAP; return nil,"no_eligible_callout" end
        local n=Radio.roll(random)
        if n==nil then nextAt=time+RETRY_GAP; return nil,"invalid_random" end
        local pick=n*total
        for _,c in ipairs(choices) do
            pick=pick-WEIGHT[c.priority]
            if pick<0 then return offer(c,time) end
        end
        return nil,"selection_failed"
    end

    -- Test/manual scenario injection bypasses timer and recent history only.
    -- Host must still be on duty, available, capable of the location, idle.
    function API.startById(id: string,ctx: Context): (Event?,string?)
        if active then return nil,"contact_open" end
        if not context(ctx) then return nil,"invalid_context" end
        if not ctx.on_duty or not ctx.available then return nil,"not_available" end
        local status=API.status()
        if status~="ready" then return nil,status end
        local content=index
        if not content then return nil,"loading" end
        local c=content.byId[id]
        if not c then return nil,"unknown_callout" end
        if not ctx.location_types[c.location_type] then return nil,"location_unavailable" end
        local time,err=now()
        if not time then return nil,err end
        return offer(c,time)
    end

    -- Accept/decline check deadline themselves, not only the polling tick.
    local function answer(id: number,accepted: boolean): (Event?,string?)
        local a,err=requireActive(id)
        if not a then return nil,err end
        if a.state~="offered" then return nil,"invalid_transition" end
        local time,why=now()
        if not time then
            return close(a,"cancelled",why,nil,nil,nil),why
        end
        if time>=a.deadline then return close(a,"expired","offer_timeout",nil,nil,nil),"offer_expired" end
        if not accepted then return close(a,"declined","player_declined",nil,nil,nil),nil end
        local e=event(a,"accepted","offered")
        e.radio_situation="callout_accept"
        a.state="accepted"
        return e,nil
    end
    function API.accept(id: number): (Event?,string?) return answer(id,true) end
    function API.decline(id: number): (Event?,string?) return answer(id,false) end
    function API.advance(id: number,state: string): (Event?,string?)
        local a,err=requireActive(id)
        if not a then return nil,err end
        if not ((a.state=="accepted" and state=="en_route") or (a.state=="en_route" and state=="on_scene")) then
            return nil,"invalid_transition"
        end
        local e=event(a,state,a.state)
        a.state=state
        return e,nil
    end

    -- Only records-system persistent person IDs. Distinct scenario slots may
    -- not silently alias or be rebound to another person mid-call.
    function API.bindPerson(id: number,slot: string,permanent: string): (boolean,string?)
        local a,err=requireActive(id)
        if not a then return false,err end
        if a.state=="offered" then return false,"invalid_transition" end
        if not personId(permanent) then return false,"invalid_person_id" end
        local exists=false
        for _,p in ipairs(a.definition.people_involved) do if p.id==slot then exists=true; break end end
        if not exists then return false,"unknown_slot" end
        if a.people[slot] then
            if a.people[slot]==permanent then return true,nil end
            return false,"slot_already_bound"
        end
        for _,pid in pairs(a.people) do if pid==permanent then return false,"person_already_bound" end end
        a.people[slot]=permanent
        return true,nil
    end

    -- Explicit outcome chosen by the host from actual player action and
    -- independently established evidence. No RNG and no records writes.
    function API.resolve(id: number,outcomeId: string): (Event?,string?)
        local a,err=requireActive(id)
        if not a then return nil,err end
        if a.state~="on_scene" then return nil,"invalid_transition" end
        local chosen: Content.Outcome?=nil
        for _,o in ipairs(a.definition.outcomes) do if o.id==outcomeId then chosen=o; break end end
        if not chosen then return nil,"unknown_outcome" end
        local updates: {RecordUpdate}={}
        for _,u in ipairs(chosen.record_updates) do
            local pid=a.people[u.person_id]
            if not pid then return nil,"unbound_person:"..u.person_id end
            local mapped: RecordUpdate={slot_id=u.person_id,person_id=pid,disposition=u.disposition,
                offense_ids=Content.copy(u.offense_ids),note=u.note,conviction=false}
            table.insert(updates,mapped)
        end
        local follow: LaterEncounter?=nil
        local f=chosen.later_encounter
        if f then
            local pid=a.people[f.person_id]
            if not pid then return nil,"unbound_person:"..f.person_id end
            follow={slot_id=f.person_id,person_id=pid,trigger=f.trigger,require_same_persistent_person=true}
        end
        return close(a,"resolved",nil,chosen,updates,follow),nil
    end

    function API.cancel(id: number,reason: string): (Event?,string?)
        local a,err=requireActive(id)
        if not a then return nil,err end
        if not CANCEL[reason] then return nil,"invalid_reason" end
        return close(a,"cancelled",reason,nil,nil,nil),nil
    end

    -- Call on actual death, duty end or teardown before discarding the owner.
    -- No clock, content, RNG or current availability dependency.
    function API.shutdown(reason: string): (Event?,string?)
        if reason~="off_duty" and reason~="death" and reason~="reload" and reason~="unload" then return nil,"invalid_reason" end
        nextAt=nil; lastClock=nil
        local a=active
        if not a then return nil,nil end
        return close(a,"cancelled",reason,nil,nil,nil),nil
    end

    function API.radio(speaker: string,situation: string,values: Radio.Values): (Radio.Message?,string?)
        local picker=radio
        if not picker then return nil,loadStatus end
        return picker.pick(speaker,situation,values)
    end
    return API
end
return Dispatch
