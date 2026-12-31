--!nonstrict
-- Logic only: injected store, clock, random. No game/native access.
local T = require("vise_test")
local Records = require("lfr/records/records")
local Schema = require("lfr/records/schema")
local Memory = require("lfr/records/memory")
local Person = require("lfr/stop/person")

local OFFICER = "officer-1"
local SPEED = "lfr.offense.speeding"
local SIGN = "lfr.offense.stop_sign"
local DUI = "lfr.offense.dui"
local BATTERY = "lfr.offense.aggravated_battery"

local function profile(name, personality, license)
    return {name=name or "Alex Rivera",age=35,personality=personality or "lfr.personality.friendly",
        license=license or "license.valid",registration="registration.valid",insurance="insurance.valid",visible={},papers={}}
end

local function car(plate, stolen)
    return {plate=plate or "LFR 123",model="Stanier",owner_is_driver=true,registration="registration.valid",
        insurance="insurance.valid",stolen=stolen or "clear"}
end

local function fake(seed)
    local disk, writes, removed = {}, {}, {}
    disk[Records.KEY] = seed
    local faults = {}
    local store = {
        get=function(key)
            if faults.read then error("read error") end
            return disk[key]
        end,
        set=function(key,value)
            if faults.write == "reject" then return false end
            table.insert(writes,key)
            -- Exact core/store ownership contract: it copies the queued value.
            disk[key] = Schema.copy(value)
            if faults.write == "throw_after" then error("ambiguous write") end
            return nil
        end,
        remove=function(key) table.insert(removed,key); disk[key]=nil end,
    }
    local time, roll, randomCalls = 100, 0.5, 0
    local function openRaw()
        return Records.new(store,function() return time end,function()
            randomCalls = randomCalls+1
            return roll
        end)
    end
    local function open()
        local r=openRaw()
        while r.status()=="loading" do T.wait(0); r.loadStep() end
        return r
    end
    return {open=open,openRaw=openRaw,disk=disk,writes=writes,removed=removed,faults=faults,
        clock=function(n) time=n end,roll=function(n) roll=n end,calls=function() return randomCalls end}
end

local function close(r, e, o, completed)
    if completed == nil then completed=true end
    local ok,err = r.finish(e.stop_id,o or Schema.emptyOutcome(),completed)
    T.truthy(ok,err)
end

local function contact(r,name,vehicle,personality,warrant)
    local e,err = r.begin(profile(name,personality),vehicle,OFFICER,nil,warrant)
    T.truthy(e,err)
    T.wait(0); close(r,e)
    return e
end

local function near(a,b)
    T.truthy(math.abs(a-b)<0.00001,tostring(a).." ~= "..tostring(b))
end

T.test("records: actual generator profile is accepted only after contact; no transient handles or evidence saved",function()
    local f = fake()
    local r = f.open()
    local candidate = Person.make(function() return 0.8 end)
    candidate.handle = "0xABC"
    candidate.visible = {SPEED}
    candidate.papers = {SIGN}
    T.equal(#f.writes,0)
    T.equal(r.pickRepeat(),nil)
    T.equal(#f.writes,0)
    local e = r.begin(candidate,car(),OFFICER)
    T.truthy(e)
    T.equal(e.person.name,candidate.name)
    T.equal(e.person.personality,candidate.personality)
    T.equal(e.person.license,candidate.license)
    T.equal(e.person.handle,nil); T.equal(e.person.visible,nil); T.equal(e.person.papers,nil)
    T.truthy(string.match(e.person.id,"^p%-%d+$"))
    T.truthy(e.vehicle.owner_id == e.person.id)
    T.equal(e.vehicle.owner_name,candidate.name)
    T.equal(#f.writes,1); T.equal(f.writes[1],Records.KEY)
    close(r,e)
    T.equal(#f.writes,2)
    T.equal(#f.removed,0)
end)

T.test("records: stable durable IDs; same name and duplicate plates do not merge identity",function()
    local f = fake()
    local r = f.open()
    local a = contact(r,"Alex Rivera",car("lfr 123"))
    local b = contact(r,"Alex Rivera",car("LFR 123"))
    T.truthy(a.person.id~=b.person.id)
    T.truthy(a.vehicle.id~=b.vehicle.id)
    T.truthy(a.stop_id~=b.stop_id)
    local after = f.open()
    T.equal(#after.searchName("rIvErA"),2)
    T.equal(after.getPerson(a.person.id).id,a.person.id)
    T.equal(after.getVehicle(b.vehicle.id).id,b.vehicle.id)
    local hit = after.lookupPlate("  lfr 123  ")
    T.equal(hit.status,"ambiguous"); T.equal(#hit.matches,2); T.equal(#hit.situations,0)
    local c = contact(after,"Alex Rivera",nil)
    T.truthy(c.person.id~=a.person.id and c.person.id~=b.person.id)
end)

T.test("records: existing vehicle requires explicit ID; driver does not become owner",function()
    local f = fake()
    local r = f.open()
    local a = contact(r,"Owner",car())
    local b = contact(r,"Driver",{id=a.vehicle.id,plate="LFR 123",model="Stanier"})
    T.equal(b.vehicle.id,a.vehicle.id)
    T.equal(b.vehicle.owner_id,a.person.id)
    T.equal(b.vehicle.owner_name,"Owner")
    local n=#f.writes
    local invalid,err=r.begin(profile(),{id=a.vehicle.id,model="Different model"},OFFICER)
    T.equal(invalid,nil); T.equal(err,"vehicle_mismatch"); T.equal(#f.writes,n)
    local outsider = car("OTHER")
    outsider.owner_is_driver=nil; outsider.owner_name="Unencountered Owner"
    local c=contact(r,"Borrower",outsider)
    T.equal(c.vehicle.owner_id,nil); T.equal(c.vehicle.owner_name,"Unencountered Owner")
    T.equal(#r.searchName("Unencountered Owner"),0)
end)

T.test("records: a full stop saves warnings, citations and charges, not convictions",function()
    local f=fake()
    local r=f.open()
    local e=r.begin(profile(),car(),OFFICER)
    local o=Schema.emptyOutcome()
    o.warnings={SIGN}; o.citations={{id=SPEED,fine=145}}; o.charges={DUI}; o.treatment="respectful"
    f.clock(120)
    close(r,e,o)
    local h=f.open().getPerson(e.person.id).history[1]
    T.equal(h.id,e.stop_id); T.equal(h.vehicle_id,e.vehicle.id); T.equal(h.plate,"LFR 123")
    T.equal(h.started_at,100); T.equal(h.ended_at,120); T.equal(h.status,"completed")
    T.equal(h.outcome.warnings[1],SIGN); T.equal(h.outcome.citations[1].id,SPEED)
    T.equal(h.outcome.citations[1].fine,145); T.equal(h.outcome.charges[1],DUI)
    T.equal(h.outcome.convictions,nil); T.equal(h.convictions,nil)
    local count=#f.writes
    T.equal(r.finish(e.stop_id,o,true),false)
    T.equal(#f.writes,count)
end)

T.test("records: unsupported enforcement, duplicate, unknown and bad fine rejected atomically",function()
    local f=fake()
    local r=f.open()
    local e=r.begin(profile(),nil,OFFICER)
    local cases={
        {warnings={BATTERY}},
        {citations={{id=DUI,fine=500}}},
        {charges={SPEED}},
        {charges={"lfr.offense.outstanding_warrant"}},
        {warnings={"lfr.offense.not_real"}},
        {citations={{id=SPEED,fine=99999}}},
        {citations={{id=SPEED,fine=100},{id=SPEED,fine=100}}},
        {warnings={[2]=SIGN}},
    }
    for _, bad in ipairs(cases) do
        local o=Schema.emptyOutcome()
        for k,v in pairs(bad) do o[k]=v end
        local success,err=r.checkpoint(e.stop_id,o)
        T.equal(success,false); T.equal(err,"invalid_outcome")
    end
    T.equal(#f.writes,1); T.equal(r.getPerson(e.person.id).history[1].status,"open")
    close(r,e)
end)

T.test("records: license and plate clear, suspended, stolen, and no false clear",function()
    local f=fake()
    local r=f.open()
    local a=contact(r,"Valid",car())
    T.equal(r.lookupPlate(" lfr 123 ").situations[1],"plate_clear")
    T.equal(r.lookupLicense(a.person.id).situations[1],"license_clear")
    T.truthy(r.setLicense(a.person.id,"license.suspended_unaware"))
    T.equal(r.lookupLicense(a.person.id).situations[1],"license_suspended")
    T.truthy(r.setLicense(a.person.id,"license.none")); T.equal(#r.lookupLicense(a.person.id).situations,0)
    T.truthy(r.setLicense(a.person.id,"license.not_carried"))
    T.equal(r.lookupLicense(a.person.id).situations[1],"license_clear")
    T.truthy(r.setVehicleStatus(a.vehicle.id,"registration.expired","insurance.none","clear"))
    T.equal(#r.lookupPlate("LFR 123").situations,0)
    T.truthy(r.setVehicleStatus(a.vehicle.id,"registration.valid","insurance.valid","stolen"))
    T.equal(r.lookupPlate("LFR 123").situations[1],"stolen_vehicle")
    T.truthy(r.setVehicleStatus(a.vehicle.id,"registration.valid","insurance.valid","unknown"))
    T.equal(#r.lookupPlate("LFR 123").situations,0)
    T.equal(r.lookupPlate("ABSENT").status,"not_found"); T.equal(#r.lookupPlate("ABSENT").situations,0)
    T.equal(r.lookupLicense("p-999999999").status,"not_found")
    T.equal(r.lookupPlate("bad!").status,"invalid")
end)

T.test("records: possible warrant needs confirmation, active warrant permits independent arrest",function()
    local f=fake()
    local r=f.open()
    local e=r.begin(profile(),nil,OFFICER,nil,{status="possible",reference="W-12"})
    T.equal(r.lookupLicense(e.person.id).situations[1],"warrant_hit")
    local o=Schema.emptyOutcome(); o.warrant_arrest=true
    local ok,err=r.checkpoint(e.stop_id,o)
    T.equal(ok,false); T.equal(err,"warrant_not_confirmed")
    local changed,situation=r.setWarrant(e.person.id,{status="active",reference="W-12"})
    T.truthy(changed); T.equal(situation,"warrant_confirmed")
    T.equal(r.lookupLicense(e.person.id).situations[1],"warrant_hit")
    close(r,e,o)
    local p=f.open().getPerson(e.person.id)
    T.equal(p.warrant.status,"active"); T.truthy(p.history[1].outcome.warrant_arrest)
    T.equal(#p.history[1].outcome.charges,0)
    T.equal(r.setWarrant(p.id,{status="none"}),false)
end)

T.test("records: a served warrant and the booking are one snapshot even on an ambiguous write",function()
    for _, ambiguous in {false,true} do
        local f=fake(); local r=f.open()
        local e=r.begin(profile(),nil,OFFICER,nil)
        T.truthy(r.setWarrant(e.person.id,{status="active",reference="W-12"}))
        local o=Schema.emptyOutcome(); o.warrant_arrest=true
        local before=#f.writes
        if ambiguous then f.faults.write="throw_after" end
        local ok,why=r.finish(e.stop_id,o,true,"W-12")
        T.equal(ok,not ambiguous)
        if ambiguous then T.equal(why,"write_uncertain") end
        T.equal(#f.writes,before+1)
        local p=f.open().getPerson(e.person.id)
        T.equal(p.warrant,{status="cleared",reference="W-12"})
        T.equal(p.history[1].status,"completed"); T.truthy(p.history[1].outcome.warrant_arrest)
    end
end)

T.test("records: a stale booking cannot clear a replacement warrant or count a completed arrest",function()
    local f=fake(); local r=f.open()
    local e=r.begin(profile(),nil,OFFICER,nil)
    T.truthy(r.setWarrant(e.person.id,{status="active",reference="W-12"}))
    T.truthy(r.setWarrant(e.person.id,{status="active",reference="W-13"}))
    local o=Schema.emptyOutcome(); o.warrant_arrest=true
    local ok,why=r.finish(e.stop_id,o,true,"W-12")
    T.equal(ok,false); T.equal(why,"warrant_not_confirmed")
    local p=f.open().getPerson(e.person.id)
    T.equal(p.warrant,{status="active",reference="W-13"})
    T.equal(p.history[1].status,"interrupted"); T.equal(p.history[1].outcome.warrant_arrest,false)
end)

T.test("records: stored active warrant alone is not confirmation and clearing revokes authorization",function()
    local f=fake()
    local r=f.open()
    local a=contact(r,"Active",nil,nil,{status="active",reference="W-1"})
    local after=f.open()
    local b=after.begin(nil,nil,OFFICER,a.person.id)
    local o=Schema.emptyOutcome(); o.warrant_arrest=true
    T.equal(after.checkpoint(b.stop_id,o),false)
    T.truthy(after.setWarrant(a.person.id,{status="active",reference="W-1"}))
    local ok,situation=after.setWarrant(a.person.id,{status="cleared",reference="W-1"})
    T.truthy(ok); T.equal(situation,"warrant_cleared")
    T.equal(after.finish(b.stop_id,o,true),false)
    T.equal(after.getPerson(a.person.id).history[2].status,"interrupted")
    T.equal(after.lookupLicense(a.person.id).situations[1],"license_clear")
end)

T.test("records: suspension and warrant hit can coexist without a no-flags radio line",function()
    local f=fake(); local r=f.open()
    local e=r.begin(profile(nil,nil,"license.suspended"),nil,OFFICER,nil,{status="possible"})
    local result=r.lookupLicense(e.person.id)
    T.equal(result.situations[1],"license_suspended"); T.equal(result.situations[2],"warrant_hit")
    close(r,e)
end)

T.test("records: repeat rolls rare once per candidate, excludes last contact and survives reload cooldown",function()
    local f=fake(); local r=f.open()
    local a=contact(r,"First",nil)
    local b=contact(r,"Second",nil)
    f.roll(0.025)
    local no,reason=r.pickRepeat()
    T.equal(no,nil); T.equal(reason,"new")
    local calls=f.calls()
    T.equal(r.pickRepeat(),nil); T.equal(f.calls(),calls)
    r.discardCandidate(); f.roll(0)
    local match,why=r.pickRepeat()
    T.equal(why,"repeat"); T.equal(match.id,a.person.id); T.truthy(match.id~=b.person.id)
    local e=r.begin(nil,nil,OFFICER,match.id); T.truthy(e.repeat_encounter)
    close(r,e)
    local after=f.open()
    local nextPick,status=after.pickRepeat()
    T.equal(nextPick,nil); T.equal(status,"cooldown")
    contact(after,"Third",nil)
    T.truthy(after.pickRepeat())
end)

T.test("records: random invalid values and no encounter don't persist anything",function()
    local f=fake(); local r=f.open()
    contact(r,"First",nil); contact(r,"Second",nil)
    local count=#f.writes
    f.roll(0/0)
    local p,reason=r.pickRepeat()
    T.equal(p,nil); T.equal(reason,"invalid_random"); T.equal(#f.writes,count)
    r.discardCandidate(); f.roll(0); T.truthy(r.pickRepeat())
    r.discardCandidate(); T.equal(#f.writes,count)
end)

T.test("records: same-officer memory applies largest disposition and treatment once, clamps and persists",function()
    local f=fake(); local r=f.open()
    local e=r.begin(profile("Hostile","lfr.personality.hostile"),nil,OFFICER)
    near(e.cooperation,0.35)
    local o=Schema.emptyOutcome(); o.general_warning=true; o.citations={{id=SPEED,fine=100}}
    o.charges={BATTERY}; o.treatment="rude"
    close(r,e,o)
    local after=f.open()
    local b=after.begin(nil,nil,OFFICER,e.person.id)
    near(b.cooperation,0.09); T.equal(b.again,"bad")
    close(after,b,o)
    local c=after.begin(nil,nil,OFFICER,e.person.id)
    near(c.cooperation,0)
    local pleasant=Schema.emptyOutcome(); pleasant.warnings={SIGN}; pleasant.treatment="respectful"
    close(after,c,pleasant)
    local d=after.begin(nil,nil,OFFICER,e.person.id)
    near(d.cooperation,0.18); T.equal(d.again,"good")
    close(after,d,pleasant)
    local other=after.begin(nil,nil,"officer-2",e.person.id)
    near(other.cooperation,0.35); T.equal(other.again,nil)
    close(after,other)
end)

T.test("records: every memory row matches source content base and warning plus respectful clamp",function()
    local expected={
        friendly={0.9,0.04,0.08}, nervous={0.75,0.04,0.08}, hostile={0.35,0.06,0.12},
        reserved={0.75,0.04,0.08}, hurried={0.65,0.04,0.08}, confused={0.75,0.04,0.08},
        charming={0.85,0.04,0.08}, by_the_book={0.8,0.04,0.08},
    }
    for name,values in pairs(expected) do
        local f=fake(); local r=f.open()
        local id="lfr.personality."..name
        local rule=Memory[id]; near(rule.base,values[1]); near(rule.warning,values[2]); near(rule.respectful,values[3])
        local e=r.begin(profile(name,id),nil,OFFICER)
        local o=Schema.emptyOutcome(); o.general_warning=true; o.treatment="respectful"; close(r,e,o)
        local again=r.begin(nil,nil,OFFICER,e.person.id)
        near(again.cooperation,math.min(1,values[1]+values[2]+values[3])); T.equal(again.again,"good")
        close(r,again)
    end
end)

T.test("records: interrupted stop retains recorded actions without applying memory",function()
    local f=fake(); local r=f.open()
    local e=r.begin(profile(),nil,OFFICER)
    local o=Schema.emptyOutcome(); o.citations={{id=SPEED,fine=100}}; o.treatment="rude"
    close(r,e,o,false)
    local p=f.open().getPerson(e.person.id)
    T.equal(p.history[1].status,"interrupted"); T.equal(p.history[1].outcome.citations[1].id,SPEED)
    T.equal(p.memory,nil)
end)

T.test("records: reload during open stop preserves identity, interrupts, refuses stale finalize",function()
    local f=fake(); local r=f.open()
    local e=r.begin(profile(),car(),OFFICER)
    local after=f.open()
    T.equal(after.status(),"recovered_interrupted")
    local p=after.getPerson(e.person.id)
    T.equal(p.history[1].status,"interrupted")
    T.equal(after.finish(e.stop_id,Schema.emptyOutcome(),true),false)
    local nextE=after.begin(nil,nil,OFFICER,e.person.id); T.truthy(nextE.stop_id~=e.stop_id)
    close(after,nextE)
    T.equal(f.open().status(),"ready")
end)

T.test("records: history is capped with monotonic IDs and memory survives pruning",function()
    local f=fake(); local r=f.open()
    local e=contact(r,"History",nil)
    for i=1,Schema.MAX_HISTORY+3 do
        local a=r.begin(nil,nil,OFFICER,e.person.id)
        local o=Schema.emptyOutcome(); o.treatment="rude"; close(r,a,o)
    end
    local p=f.open().getPerson(e.person.id)
    T.equal(#p.history,Schema.MAX_HISTORY)
    T.truthy(p.history[1].id~=e.stop_id)
    T.equal(p.memory.cooperation,0)
    T.equal(p.memory.again,"bad")
end)

T.test("records: full retention prunes oldest unprotected record and preserves warrant holders",function()
    local f=fake(); local r=f.open()
    local active=contact(r,"Active",car("ACTIVE"),nil,{status="active"})
    local possible=contact(r,"Possible",car("POSSIBLE"),nil,{status="possible"})
    local old=contact(r,"Old",car("OLD"))
    for i=4,Schema.MAX_PEOPLE do
        contact(r,"Driver "..i,car("CAR "..i))
        T.wait(0)
    end
    local newest=contact(r,"Newest",car("NEWEST"))
    local after=f.open()
    T.equal(#f.disk[Records.KEY].people,Schema.MAX_PEOPLE)
    T.equal(#f.disk[Records.KEY].vehicles,Schema.MAX_VEHICLES)
    T.truthy(after.getPerson(active.person.id)); T.truthy(after.getPerson(possible.person.id))
    T.equal(after.getPerson(old.person.id),nil)
    local kept=after.getVehicle(old.vehicle.id)
    T.truthy(kept); T.equal(kept.owner_id,nil); T.equal(kept.owner_name,"Old")
    T.truthy(after.getPerson(newest.person.id))
    T.truthy(newest.person.id~=old.person.id)
end)

T.test("records: pending cases get priority until every eligible contact has a pending case",function()
    local f=fake(); local r=f.open()
    local first=contact(r,"Old pending",nil)
    local second=contact(r,"Old settled",nil)
    local ids={[first.person.id]=true}
    for i=3,Schema.MAX_PEOPLE do
        local other=contact(r,"Driver "..i,nil)
        ids[other.person.id]=true
    end
    r.setPending(ids)
    local last=contact(r,"New case",nil)
    T.truthy(r.getPerson(first.person.id))
    T.equal(r.getPerson(second.person.id),nil)
    ids[last.person.id]=true
    r.setPending(ids)
    contact(r,"Another case",nil)
    T.equal(r.getPerson(first.person.id),nil)
    T.truthy(r.getPerson(last.person.id))
    T.truthy(Schema.encodedSize(f.disk[Records.KEY])<=Schema.MAX_ENCODED_BYTES)
end)

T.test("records: full protected save refuses write, clear one warrant then admit",function()
    local f=fake(); local r=f.open()
    local first
    for i=1,Schema.MAX_PEOPLE do
        local e=contact(r,"Warrant "..i,nil,nil,{status="active",reference="W-"..i})
        if i==1 then first=e.person.id end
        T.wait(0)
    end
    local count=#f.writes
    local nextId=f.disk[Records.KEY].next_id
    local refused,err=r.begin(profile("No capacity"),nil,OFFICER)
    T.equal(refused,nil); T.equal(err,"people_full_protected"); T.equal(#f.writes,count)
    T.equal(f.disk[Records.KEY].next_id,nextId)
    local after=f.open(); T.truthy(after.getPerson(first))
    T.truthy(after.setWarrant(first,{status="cleared"}))
    contact(after,"New",nil)
    T.equal(after.getPerson(first),nil)
end)

T.test("records: byte budget prunes oldest stops before people, full save round-trips",function()
    local f=fake(); local r=f.open()
    local all={}
    local o=Schema.emptyOutcome()
    o.warnings={SIGN,"lfr.offense.seat_belt","lfr.offense.no_signal"}
    o.citations={{id=SPEED,fine=100},{id="lfr.offense.red_light",fine=150}}
    o.charges={DUI,BATTERY,"lfr.offense.fleeing"}
    local maxBytes=0
    local pruned=false
    for i=1,Schema.MAX_PEOPLE do
        local e=r.begin(profile("Full "..i),car("FULL "..i),OFFICER)
        T.truthy(e); T.wait(0); close(r,e,o); table.insert(all,e.person.id)
        T.wait(0)
        for j=2,Schema.MAX_HISTORY do
            local repeated=r.begin(nil,{id=e.vehicle.id},OFFICER,e.person.id)
            T.truthy(repeated); T.wait(0); close(r,repeated,o)
            local size=Schema.encodedSize(f.disk[Records.KEY])
            T.truthy(size and size<=Schema.MAX_ENCODED_BYTES)
            maxBytes=math.max(maxBytes,size)
            T.wait(0)
        end
        local first=r.getPerson(all[1])
        if first and #first.history<Schema.MAX_HISTORY and i>1 then pruned=true end
    end
    T.truthy(pruned,"history must be pruned")
    local after=f.open(); T.equal(after.status(),"ready")
    for _,id in ipairs(all) do
        local p=after.getPerson(id)
        if p then
            T.truthy(#p.history>=1 and #p.history<=Schema.MAX_HISTORY)
            T.equal(#p.history[#p.history].outcome.charges,3)
            T.equal(#p.history[#p.history].outcome.citations,2)
        end
        T.wait(0)
    end
    local last=r.recent(1)[1]
    T.equal(after.recent(1)[1].id,last.id)
    T.equal(after.recent(1)[1].history[#last.history].id,last.history[#last.history].id)
    T.truthy(maxBytes>15000)
end)

T.test("records: damaged and future saves remain untouched, never report clear",function()
    local seed=fake(); local r=seed.open()
    contact(r,"Protected",nil,nil,{status="active"})
    local raw=Schema.copy(seed.disk[Records.KEY])
    local cases={false,"bad",{}, {version=99}, Schema.copy(raw), Schema.copy(raw), Schema.copy(raw), Schema.copy(raw)}
    cases[5].people[1]=string.gsub(cases[5].people[1],"\tactive\t","\ttypo\t",1)
    cases[6].next_id=1
    cases[7].people[2]=cases[7].people[1]
    cases[8].people[1]=cases[8].people[1].."\tunexpected"
    for i,damaged in ipairs(cases) do
        local f=fake(damaged); local closed=f.open()
        local status,writable=closed.status()
        T.equal(writable,false)
        if i==4 then T.equal(status,"future_version") else T.equal(status,"damaged") end
        T.equal(closed.lookupPlate("LFR 123").status,"unavailable")
        T.equal(closed.lookupLicense("p-000000001").status,"unavailable")
        T.equal(closed.begin(profile(),nil,OFFICER),nil)
        T.equal(#f.writes,0); T.equal(#f.removed,0); T.equal(f.disk[Records.KEY],damaged)
    end
end)

T.test("records: read failures and ambiguous writes fail closed without resetting save",function()
    local f=fake()
    f.faults.read=true
    local r=f.open(); T.equal(r.status(),"read_failed")
    T.equal(r.begin(profile(),nil,OFFICER),nil); T.equal(#f.writes,0)
    f.faults.read=nil
    local after=f.open()
    local e=contact(after,"Safe",nil,nil,{status="active"})
    f.faults.write="reject"
    T.equal(after.begin(profile("Refused"),nil,OFFICER),nil); T.equal(after.status(),"write_uncertain")
    T.equal(f.open().getPerson(e.person.id).warrant.status,"active")
    f.faults.write="throw_after"
    local fresh=f.open(); T.equal(fresh.begin(profile("Enqueued"),nil,OFFICER),nil)
    T.equal(fresh.status(),"write_uncertain")
    f.faults.write=nil
    local recovered=f.open()
    T.equal(recovered.status(),"recovered_interrupted")
    T.equal(#recovered.searchName("Enqueued"),1)
    T.equal(recovered.getPerson(e.person.id).warrant.status,"active")
end)

T.test("records: copies, invalid inputs, and single open contact protect authoritative data",function()
    local f=fake(); local r=f.open()
    local e=r.begin(profile(),car(),OFFICER)
    local copy=r.getPerson(e.person.id); copy.name="Tampered"; copy.warrant.status="active"
    e.person.name="Also tampered"; e.vehicle.plate="CHANGED"
    T.equal(r.getPerson(copy.id).name,"Alex Rivera")
    T.equal(r.getVehicle(e.vehicle.id).plate,"LFR 123")
    T.equal(r.begin(profile(),nil,OFFICER),nil)
    T.equal(r.setLicense(copy.id,"bad"),false)
    T.equal(r.setWarrant(copy.id,{status="bad"}),false)
    f.clock(0/0); T.equal(r.finish(e.stop_id,Schema.emptyOutcome(),true),false)
    T.equal(r.getPerson(copy.id).history[1].ended_at,100)
    T.equal(r.getPerson(copy.id).history[1].status,"interrupted")
    f.clock(50); local next=r.begin(nil,nil,OFFICER,copy.id)
    T.truthy(next); close(r,next)
end)

T.test("records: checkpoints are cumulative, identical checkpoints do not write, reload keeps actions",function()
    local f=fake(); local r=f.open()
    local e=r.begin(profile(),nil,OFFICER)
    local o=Schema.emptyOutcome(); o.warnings={SIGN}
    T.truthy(r.checkpoint(e.stop_id,o))
    local n=#f.writes
    T.truthy(r.checkpoint(e.stop_id,o)); T.equal(#f.writes,n)
    T.equal(r.checkpoint(e.stop_id,Schema.emptyOutcome()),false)
    o.citations={{id=SPEED,fine=100}}
    T.truthy(r.checkpoint(e.stop_id,o))
    local after=f.open(); T.equal(after.status(),"recovered_interrupted")
    local h=after.getPerson(e.person.id).history[1]
    T.equal(h.status,"interrupted"); T.equal(h.outcome.warnings[1],SIGN)
    T.equal(h.outcome.citations[1].fine,100)
    T.equal(after.getPerson(e.person.id).memory,nil)
end)

T.test("records: warrant arrest checkpoint remains history after warrant clearance",function()
    local f=fake(); local r=f.open()
    local e=r.begin(profile(),nil,OFFICER,nil,{status="active"})
    local o=Schema.emptyOutcome(); o.warrant_arrest=true
    T.equal(r.checkpoint(e.stop_id,o),false)
    T.truthy(r.setWarrant(e.person.id,{status="active"}))
    T.truthy(r.checkpoint(e.stop_id,o))
    T.truthy(r.setWarrant(e.person.id,{status="cleared"}))
    close(r,e,o)
    local p=f.open().getPerson(e.person.id)
    T.equal(p.warrant.status,"cleared"); T.truthy(p.history[1].outcome.warrant_arrest)
end)

T.test("records: bounded loader does not expose partial data or mutate while validating",function()
    local f=fake(); local r=f.open()
    local ids={}
    for i=1,6 do
        local e=contact(r,"Batch "..i,car("BATCH "..i))
        table.insert(ids,e.person.id)
    end
    local before=#f.writes
    local loading=f.openRaw()
    T.equal(loading.status(),"loading")
    T.equal(loading.getPerson(ids[1]),nil)
    T.equal(loading.lookupLicense(ids[1]).status,"unavailable")
    T.equal(loading.begin(profile(),nil,OFFICER),nil)
    local steps=0
    while loading.status()=="loading" do
        T.wait(0)
        loading.loadStep()
        steps=steps+1
        T.truthy(steps<=7)
        if loading.status()=="loading" then
            T.equal(loading.getPerson(ids[1]),nil)
            T.equal(loading.lookupPlate("BATCH 1").status,"unavailable")
        end
    end
    T.equal(steps,7); T.equal(loading.status(),"ready")
    T.truthy(loading.getPerson(ids[1])); T.equal(#f.writes,before)
    -- Damaged last vehicle must not publish the otherwise valid earlier rows.
    local raw=Schema.copy(f.disk[Records.KEY]); raw.vehicles[6]=string.gsub(raw.vehicles[6],"\tclear\t","\tbad\t",1)
    local corrupted=fake(raw)
    local closed=corrupted.open()
    T.equal(closed.status(),"damaged"); T.equal(closed.getPerson(ids[1]),nil)
    T.equal(#corrupted.writes,0)
end)

T.test("records: refused finish always interrupts with checkpoint, stale finish does not close unrelated contact",function()
    local f=fake(); local r=f.open()
    local a=r.begin(profile(),nil,OFFICER)
    local o=Schema.emptyOutcome(); o.citations={{id=SPEED,fine=100}}
    T.truthy(r.checkpoint(a.stop_id,o))
    local invalid=Schema.emptyOutcome(); invalid.charges={SPEED}
    local ok,why=r.finish(a.stop_id,invalid,true)
    T.equal(ok,false); T.equal(why,"invalid_outcome")
    local h=r.getPerson(a.person.id).history[1]
    T.equal(h.status,"interrupted"); T.equal(h.outcome.citations[1].fine,100); T.equal(#h.outcome.charges,0)
    T.equal(r.getPerson(a.person.id).memory,nil)
    local b=r.begin(profile("Next"),nil,OFFICER); T.truthy(b)
    T.equal(r.finish(a.stop_id,o,true),false)
    T.equal(r.getPerson(b.person.id).history[1].status,"open")
    T.truthy(r.checkpoint(b.stop_id,o))
    local ok2,why2=r.finish(b.stop_id,Schema.emptyOutcome(),true)
    T.equal(ok2,false); T.equal(why2,"action_already_recorded")
    T.equal(r.getPerson(b.person.id).history[1].outcome.citations[1].id,SPEED)
    local c=r.begin(nil,nil,OFFICER,b.person.id); T.truthy(c)
    T.truthy(r.checkpoint(c.stop_id,o)); f.clock(0/0)
    local ok3,why3=r.finish(c.stop_id,o,true)
    T.equal(ok3,false); T.equal(why3,"invalid_clock")
    local last=r.getPerson(b.person.id).history[2]
    T.equal(last.status,"interrupted"); T.equal(last.ended_at,last.started_at)
    T.equal(last.outcome.citations[1].id,SPEED)
    f.clock(200); T.truthy(r.begin(profile("After"),nil,OFFICER))
end)

T.test("records: unknown saved personality and retired offense survive, neutral memory survives reload",function()
    local f=fake(); local r=f.open()
    local e=r.begin(profile(),nil,OFFICER)
    local o=Schema.emptyOutcome(); o.warnings={SIGN}; o.treatment="respectful"; close(r,e,o)
    local raw=Schema.copy(f.disk[Records.KEY])
    raw.people[1]=string.gsub(raw.people[1],"\tfriendly\t","\tretired-personality\t",1)
    raw.people[1]=string.gsub(raw.people[1],"\tstop_sign$","\tretired_offense",1)
    local g=fake(raw); local reopened=g.open()
    T.equal(reopened.status(),"ready")
    local p=reopened.getPerson(e.person.id)
    T.equal(p.personality,"lfr.personality.retired-personality")
    T.equal(p.history[1].outcome.warnings[1],"lfr.offense.retired_offense")
    local next=reopened.begin(nil,nil,OFFICER,p.id); T.truthy(next)
    near(next.cooperation,0.75); T.equal(next.again,nil)
    close(reopened,next,o)
    local stored=g.open().getPerson(p.id)
    T.equal(stored.personality,p.personality); near(stored.memory.cooperation,0.75); T.equal(stored.memory.again,nil)
end)

T.test("records: recent returns detached newest-first identities, survives a backwards clock and a repeat",function()
    local f=fake(); local r=f.open()
    local a=contact(r,"First",nil)
    local b=contact(r,"Second",nil)
    f.clock(5); local c=r.begin(nil,nil,OFFICER,a.person.id); close(r,c)
    local recent=r.recent(2)
    T.equal(#recent,2); T.equal(recent[1].id,a.person.id); T.equal(recent[2].id,b.person.id)
    T.equal(#r.recent(0),0); T.equal(#r.recent(0/0),0)
    T.equal(#r.recent(1000),2)
    recent[1].name="tampered"; T.equal(r.recent(1)[1].name,"First")
    T.equal(f.open().recent(1)[1].id,a.person.id)
end)

T.test("records: packed strings omit implicit prefixes, exact escape-accounted size and invalid oversized saves",function()
    local f=fake(); local r=f.open()
    local name='A"\\é'
    local e=r.begin(profile(name),nil,OFFICER)
    local o=Schema.emptyOutcome(); o.citations={{id=SPEED,fine=100}}; close(r,e,o)
    local packed=f.disk[Records.KEY]
    T.equal(packed.version,1); T.equal(type(packed.people[1]),"string")
    T.equal(string.find(packed.people[1],"lfr.offense.",1,true),nil)
    T.equal(string.find(packed.people[1],"lfr.personality.",1,true),nil)
    local row=packed.people[1]
    local escaped=string.gsub(row,'[\\"\t\n]',function(s)
        if s=="\t" then return "\\t" elseif s=="\n" then return "\\n" else return "\\"..s end
    end)
    local expected='{"lfr.records":{"version":1,"next_id":'..packed.next_id..',"last_person_id":"'..packed.last_person_id
        ..'","last_repeat":false,"people":["'..escaped..'"],"vehicles":[]}}'
    T.equal(Schema.encodedSize(packed),#expected)
    T.equal(f.open().getPerson(e.person.id).name,name)
    local big=Schema.copy(packed); big.people[1]=string.rep("X",16001)
    local bad=fake(big); T.equal(bad.open().status(),"damaged"); T.equal(#bad.writes,0)
end)

T.test("records: byte-full protected population rejects expansion and closes refused finish",function()
    local f=fake(); local r=f.open()
    local o=Schema.emptyOutcome()
    o.warnings={SIGN,"lfr.offense.seat_belt","lfr.offense.no_signal"}
    o.citations={{id=SPEED,fine=100},{id="lfr.offense.red_light",fine=150}}
    o.charges={DUI,BATTERY,"lfr.offense.fleeing"}
    local protected={}
    local refusedFinish=false
    local refusedBegin=false
    for i=1,Schema.MAX_PEOPLE do
        local vehicle=car("PROT "..i)
        vehicle.model=string.rep("M",64)
        local e,why=r.begin(profile(string.rep("N",77)..string.format("%03d",i)),vehicle,string.rep("O",64),nil,
            {status=i%2==0 and "possible" or "active",reference=string.rep("W",64)})
        if not e then T.equal(why,"people_full_protected"); refusedBegin=true; break end
        protected[#protected+1]=e.person.id
        T.wait(0)
        local ok,err=r.finish(e.stop_id,o,true)
        if not ok then
            T.equal(err,"people_full_protected")
            local h=r.getPerson(e.person.id).history[1]
            T.equal(h.status,"interrupted"); T.equal(#h.outcome.charges,0)
            refusedFinish=true
        end
        T.truthy(Schema.encodedSize(f.disk[Records.KEY])<=16000)
        T.wait(0)
    end
    T.truthy(refusedBegin,"must reach the byte cap before person count cap")
    T.truthy(#protected<Schema.MAX_PEOPLE)
    local reopened=f.open()
    for _,id in ipairs(protected) do
        local p=reopened.getPerson(id)
        T.truthy(p and (p.warrant.status=="active" or p.warrant.status=="possible"))
    end
    -- The last accepted contact must be terminal even at capacity.
    T.equal(r.status(),"ready")
    local previous=r.getPerson(protected[#protected])
    T.truthy(previous.history[#previous.history].status~="open")
    T.truthy(refusedFinish,"must exercise rejected final outcome at byte cap")
    T.truthy(r.setWarrant(protected[1],{status="cleared"}))
    T.wait(0)
    local e,err=r.begin(profile("Replacement"),nil,OFFICER)
    T.truthy(e,err); T.wait(0); close(r,e)
    T.truthy(r.getPerson(protected[2]))
end)
