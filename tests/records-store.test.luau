--!nonstrict
-- Integration with the existing core Store.new queue using a fake backend.
-- No native or real disk access. The host remains responsible for tick/flush.
local T = require("vise_test")
local Store = require("lfr/core/store")
local Records = require("lfr/records/records")
local Schema = require("lfr/records/schema")

T.test("records and core store: pending snapshot coalesces, failed disk write retries, restart gets newest",function()
    local disk, writes, failure = {},0,true
    local function newStore()
        return Store.new({
            get=function(key) return disk[key] end,
            set=function(key,value)
                writes=writes+1
                if failure then return false end
                disk[key]=value
                return true
            end,
            remove=function(key) error("records must not remove the snapshot") end,
        },function() return 0 end,function() end)
    end
    local function open(store, time)
        local r=Records.new(store,function() return time end,function() return 0.5 end)
        while r.status()=="loading" do T.wait(0); r.loadStep() end
        return r
    end
    local store=newStore()
    local r=open(store,10)
    local e=r.begin({name="Queue Test",age=30,personality="lfr.personality.nervous",license="license.valid"},nil,"officer-1")
    T.truthy(e)
    local outcome=Schema.emptyOutcome(); outcome.warnings={"lfr.offense.stop_sign"}
    T.truthy(r.checkpoint(e.stop_id,outcome)); T.truthy(r.finish(e.stop_id,outcome,true))
    T.equal(store.pending_count(),1); T.equal(writes,0)
    T.equal(disk[Records.KEY],nil)
    local pending=open(store,10)
    T.equal(pending.getPerson(e.person.id).history[1].status,"completed")
    store.tick(1); T.equal(store.pending_count(),1); T.equal(writes,1)
    failure=false
    T.truthy(store.flush()); T.equal(store.pending_count(),0); T.equal(writes,2)
    local restarted=open(newStore(),11)
    local p=restarted.getPerson(e.person.id)
    T.equal(p.id,e.person.id); T.equal(p.history[1].outcome.warnings[1],"lfr.offense.stop_sign")
end)
