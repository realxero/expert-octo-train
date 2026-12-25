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
    close(r,e)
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
        local success,err=r.finish(e.stop_id,o,true)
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
    local ok,err=r.finish(e.stop_id,o,true)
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

T.test("records: stored active warrant alone is not confirmation and clearing revokes authorization",function()
    local f=fake()
    local r=f.open()
    local a=contact(r,"Active",nil,nil,{status="active",reference="W-1"})
    local after=f.open()
    local b=after.begin(nil,nil,OFFICER,a.person.id)
    local o=Schema.emptyOutcome(); o.warrant_arrest=true
    T.equal(after.finish(b.stop_id,o,true),false)
    T.truthy(after.setWarrant(a.person.id,{status="active",reference="W-1"}))
    local ok,situation=after.setWarrant(a.person.id,{status="cleared",reference="W-1"})
    T.truthy(ok); T.equal(situation,"warrant_cleared")
    T.equal(after.finish(b.stop_id,o,true),false)
    close(after,b)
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
        if i%4==0 then T.wait(0) end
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

T.test("records: full protected save refuses write, clear one warrant then admit",function()
    local f=fake(); local r=f.open()
    local first
    for i=1,Schema.MAX_PEOPLE do
        local e=contact(r,"Warrant "..i,nil,nil,{status="active",reference="W-"..i})
        if i==1 then first=e.person.id end
        if i%4==0 then T.wait(0) end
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

T.test("records: maximum history and actions round-trip in a full save",function()
    local f=fake(); local r=f.open()
    local all={}
    local o=Schema.emptyOutcome()
    o.warnings={SIGN,"lfr.offense.seat_belt","lfr.offense.no_signal"}
    o.citations={{id=SPEED,fine=100},{id="lfr.offense.red_light",fine=150}}
    o.charges={DUI,BATTERY,"lfr.offense.fleeing"}
    for i=1,Schema.MAX_PEOPLE do
        local e=r.begin(profile("Full "..i),car("FULL "..i),OFFICER)
        close(r,e,o); table.insert(all,e.person.id)
        for j=2,Schema.MAX_HISTORY do
            local repeated=r.begin(nil,{id=e.vehicle.id},OFFICER,e.person.id); close(r,repeated,o)
            T.wait(0)
        end
    end
    local after=f.open(); T.equal(after.status(),"ready")
    for _,id in ipairs(all) do
        local p=after.getPerson(id); T.equal(#p.history,Schema.MAX_HISTORY)
        T.equal(#p.history[1].outcome.charges,3)
        T.equal(#p.history[1].outcome.citations,2)
    end
    T.equal(#f.disk[Records.KEY].people,Schema.MAX_PEOPLE)
end)

T.test("records: damaged and future saves remain untouched, never report clear",function()
    local seed=fake(); local r=seed.open()
    contact(r,"Protected",nil,nil,{status="active"})
    local raw=Schema.copy(seed.disk[Records.KEY])
    local cases={false,"bad",{}, {version=99}, Schema.copy(raw), Schema.copy(raw), Schema.copy(raw), Schema.copy(raw)}
    cases[5].people[1].warrant.status="typo"
    cases[6].next_id=1
    cases[7].people[2]=cases[7].people[1]
    cases[8].people[1].history[1].outcome.citations={[10]={id=SPEED,fine=100}}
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

T.test("records: v1 upgrade keeps IDs, history and active warrant, queues v2 only on a mutation",function()
    local f=fake()
    local r=f.open()
    local a=contact(r,"Legacy",car(),nil,{status="active"})
    local v1=Schema.copy(f.disk[Records.KEY])
    v1.version=1; v1.people[1].warrant="active"; v1.people[1].memory=nil
    v1.people[1].history[1].outcome.treatment=nil
    local prior=fake(v1); local upgraded=prior.open()
    T.equal(upgraded.status(),"upgraded"); T.equal(#prior.writes,0); T.equal(prior.disk[Records.KEY].version,1)
    local p=upgraded.getPerson(a.person.id)
    T.equal(p.id,a.person.id); T.equal(p.warrant.status,"active"); T.equal(p.history[1].id,a.stop_id)
    T.equal(p.history[1].outcome.treatment,"neutral"); T.equal(p.memory,nil)
    local nextE=contact(upgraded,"New",nil)
    T.truthy(nextE.person.id~=a.person.id)
    T.equal(prior.disk[Records.KEY].version,2); T.equal(prior.open().status(),"ready")
    T.equal(prior.open().getPerson(a.person.id).warrant.status,"active")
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
    f.clock(50); close(r,e)
    T.equal(r.getPerson(copy.id).history[1].ended_at,100)
end)

T.test("records: checkpoints are cumulative, identical checkpoints do not write, reload keeps actions",function()
    local f=fake(); local r=f.open()
    local e=r.begin(profile(),nil,OFFICER)
    local o=Schema.emptyOutcome(); o.warnings={SIGN}
    T.truthy(r.checkpoint(e.stop_id,o))
    local n=#f.writes
    T.truthy(r.checkpoint(e.stop_id,o)); T.equal(#f.writes,n)
    T.equal(r.checkpoint(e.stop_id,Schema.emptyOutcome()),false)
    T.equal(r.finish(e.stop_id,Schema.emptyOutcome(),true),false)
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
    local raw=Schema.copy(f.disk[Records.KEY]); raw.vehicles[6].stolen="bad"
    local corrupted=fake(raw)
    local closed=corrupted.open()
    T.equal(closed.status(),"damaged"); T.equal(closed.getPerson(ids[1]),nil)
    T.equal(#corrupted.writes,0)
end)
