--!nonstrict
-- Real VISE storage in the isolated mod-test runner. The compatibility harness
-- runs a separate, explicitly simulated adapter for the same deterministic
-- scenario; only the native runner proves VISE accepted the writes.
local T = require("vise_test")
local Records = require("lfr/records/records")
local Schema = require("lfr/records/schema")
local Store = require("lfr/core/store")

local function open(store)
    local r = Records.new(store,function() return 12345678.25 end,function() return 0.5 end)
    while r.status()=="loading" do T.wait(0); r.loadStep() end
    return r
end

T.test("records: real VISE storage accepts 15998-byte peak, long names and eight-action stops",function()
    -- Each test file runs in its own offline VISE context. Preserve keys in
    -- case the runner gives this file a pre-seeded snapshot.
    local keys = {Records.KEY,"records.test.padding1","records.test.padding2","records.test.padding3"}
    local old = {}
    for _,key in ipairs(keys) do old[key]=vise.storage.get(key) end
    if old[Records.KEY] ~= nil then T.truthy(vise.storage.remove(Records.KEY)) end
    for i=2,#keys do
        -- 48,000 additional bytes, three independent values beneath the
        -- per-string limit. Checks the real shared-file budget, not just
        -- node-count validation or a stubbed store.
        T.truthy(vise.storage.set(keys[i],string.rep("x",16000)))
    end
    local function adapter()
        return Store.new({get=vise.storage.get,set=vise.storage.set,remove=vise.storage.remove},
            function() return 0 end,function() end)
    end
    local store=adapter()
    local r=open(store)
    T.equal(r.status(),"new")
    local high,highDisk=0,0
    local sawHistoryPruning, sawPersonPruning=false,false
    local active,possible
    local ids={}
    local outcome=Schema.emptyOutcome()
    outcome.warnings={"lfr.offense.stop_sign","lfr.offense.seat_belt","lfr.offense.no_signal"}
    outcome.citations={{id="lfr.offense.speeding",fine=100},{id="lfr.offense.red_light",fine=150}}
    outcome.charges={"lfr.offense.dui","lfr.offense.aggravated_battery","lfr.offense.fleeing"}
    outcome.treatment="rude"
    local officer=string.rep('O"\\',20).."1234" -- 64 bytes, escaped
    for i=1,40 do
        local name=string.rep('N"\\',25)..string.format("%05d",i) -- 80 bytes
        local candidate={name=name,age=35,personality="lfr.personality.hostile",license="license.valid"}
        local vehicle={plate=string.format("LONG%012d",i),model=string.rep('M"\\',21).."X",
            owner_is_driver=true,registration="registration.valid",insurance="insurance.valid",stolen="clear"}
        local warrant=nil
        if i==1 then warrant={status="active",reference=string.rep('W"\\',21).."X"}
        elseif i==2 then warrant={status="possible",reference=string.rep('W"\\',21).."Y"} end
        local e,err=r.begin(candidate,vehicle,officer,nil,warrant)
        T.truthy(e,err)
        ids[i]=e.person.id
        if i==1 then active=e.person.id elseif i==2 then possible=e.person.id end
        T.wait(0)
        local queued=store.get(Records.KEY)
        local size=Schema.encodedSize(queued)
        T.truthy(size and size<=Schema.MAX_ENCODED_BYTES)
        high=math.max(high,size)
        T.wait(0)
        for j=1,Schema.MAX_HISTORY do
            if j>1 then
                e,err=r.begin(nil,{id=e.vehicle.id},officer,e.person.id)
                T.truthy(e,err)
                T.wait(0)
                size=Schema.encodedSize(store.get(Records.KEY))
                T.truthy(size and size<=Schema.MAX_ENCODED_BYTES)
                high=math.max(high,size)
                T.wait(0)
            end
            local ok,why=r.finish(e.stop_id,outcome,true); T.truthy(ok,why)
            T.wait(0)
            size=Schema.encodedSize(store.get(Records.KEY))
            T.truthy(size and size<=Schema.MAX_ENCODED_BYTES)
            high=math.max(high,size)
            -- Queue was coalesced, flush goes through the real VISE adapter.
            T.wait(0)
            T.truthy(store.flush()); T.equal(store.pending_count(),0)
            T.wait(0)
            local onDisk=vise.storage.get(Records.KEY)
            local diskSize=Schema.encodedSize(onDisk)
            T.equal(diskSize,size); T.truthy(diskSize<=16000)
            highDisk=math.max(highDisk,diskSize)
            T.wait(0)
        end
        local first=r.getPerson(active)
        T.truthy(first and first.warrant.status=="active")
        if i>1 and #first.history<Schema.MAX_HISTORY then sawHistoryPruning=true end
        if i>2 then
            T.equal(r.getPerson(possible).warrant.status,"possible")
            for k=3,i do
                if not r.getPerson(ids[k]) then sawPersonPruning=true; break end
            end
        end
        T.wait(0)
    end
    T.truthy(sawHistoryPruning); T.truthy(sawPersonPruning)
    T.truthy(high>15500); T.truthy(highDisk>15500)
    local final=vise.storage.get(Records.KEY)
    T.equal(final.version,1)
    T.truthy(#final.people+#final.vehicles+7<=1024)
    for _,list in ipairs({final.people,final.vehicles}) do
        for _,row in ipairs(list) do
            T.equal(type(row),"string"); T.truthy(#row<=16000)
            T.equal(string.find(row,"lfr.offense.",1,true),nil)
            T.equal(string.find(row,"lfr.personality.",1,true),nil)
        end
    end
    T.wait(0)
    local restarted=open(adapter())
    T.equal(restarted.status(),"ready")
    local originals=r.recent(Schema.MAX_PEOPLE)
    local loaded=restarted.recent(Schema.MAX_PEOPLE)
    T.equal(#loaded,#originals)
    for i,p in ipairs(originals) do
        T.equal(loaded[i],p)
        T.wait(0)
    end
    for _,row in ipairs(final.vehicles) do
        local id=string.sub(row,1,11)
        T.equal(restarted.getVehicle(id),r.getVehicle(id))
        T.wait(0)
    end
    for i=2,#keys do T.equal(vise.storage.get(keys[i]),string.rep("x",16000)) end
    T.equal(high,15998,"largest encoded bytes")
    T.equal(highDisk,15998,"largest persisted bytes")
    for _,key in ipairs(keys) do
        if old[key] ~= nil then T.truthy(vise.storage.set(key,old[key]))
        else T.truthy(vise.storage.remove(key)) end
    end
end)
