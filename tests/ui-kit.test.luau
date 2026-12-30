--!nonstrict
local T = require("vise_test")
local Kit = require("lfr/ui/kit/kit")
local Menu = require("lfr/ui/kit/menu")
local Paint = require("lfr/ui/kit/paint")
local Hud = require("lfr/ui/kit/hud")
local Pages = require("lfr/ui/kit/pages")

local function fake(w, h)
    local calls = {}
    local ui = {
        viewport_size = function() return w, h end,
        draw_rect = function(...) table.insert(calls, {"rect", ...}) end,
        draw_text_px = function(...) table.insert(calls, {"text", ...}); return true end,
    }
    return ui, calls
end

local function open(w, h, pages)
    -- VISE runs the whole file in one tick unless we yield between scenarios.
    -- The standalone Lua preview runner has no tick scheduler.
    if T.wait then T.wait(1) end
    local ui, calls = fake(w, h)
    local state = Kit.new(pages)
    Kit.resize(state, w, h)
    T.truthy(Kit.open(state, ui, true))
    return state, ui, calls
end

local function move(state, n, values)
    for _ = 1, n do Kit.input(state, "down", values or {}) end
end

local function frame(state)
    return state.menu.stack[#state.menu.stack]
end

T.test("kit: nested folders, breadcrumb, back and root close", function()
    local state, ui, calls = open(1920, 1080)
    move(state, 6)
    Kit.input(state, "select", {})
    T.equal(frame(state).page, "settings")
    Kit.input(state, "select", {})
    T.equal(frame(state).page, "hud")
    Kit.input(state, "select", {})
    T.equal(frame(state).page, "hud.unit")
    Kit.prepareMenu(state, {})
    T.truthy(Kit.draw(state, ui))
    local found = false
    for _, c in ipairs(calls) do
        if c[1] == "text" and string.find(c[4], "Main menu / Settings / Patrol HUD", 1, true) then found = true end
    end
    T.truthy(found)
    Kit.input(state, "back", {})
    T.equal(frame(state).page, "hud")
    Kit.input(state, "back", {})
    Kit.input(state, "back", {})
    T.equal(frame(state).selected, 7)
    Kit.input(state, "back", {})
    T.equal(state.menu.opened, false)
end)

T.test("kit: selectable back row, no recursive cycles, empty page", function()
    local pages = {root={title="Root",rows={{id="a",kind="folder",label="A",page="a"}}},
        a={title="A",rows={{id="loop",kind="folder",label="Root",page="root"},{id="empty",kind="folder",label="Empty",page="empty"}}},
        empty={title="Empty",rows={}}}
    local s = open(1280,720,pages)
    Kit.input(s,"select",{}); Kit.input(s,"select",{})
    T.equal(#s.menu.stack,2)
    move(s,1);Kit.input(s,"select",{})
    T.equal(frame(s).page,"empty")
    Kit.input(s,"select",{})
    T.equal(frame(s).page,"a")
    move(s,1);Kit.input(s,"select",{})
    T.equal(frame(s).page,"root")
end)

T.test("kit: scrolling draws only the visible rows, and restores parent selection", function()
    local pages = {root={title="Long",rows={}}}
    for i=1,25 do table.insert(pages.root.rows,{id="r"..i,kind="button",label="Row "..i}) end
    local s,ui,calls=open(1280,720,pages)
    move(s,24)
    local f=frame(s)
    T.equal(f.selected,25);T.truthy(f.first>1)
    Kit.prepareMenu(s,{})
    T.truthy(Kit.draw(s,ui))
    local count,first,last=0,false,false
    for _,c in ipairs(calls) do
        if c[1]=="text" and string.match(c[4],"^Row %d+$") then
            count=count+1;first=first or c[4]=="Row 1";last=last or c[4]=="Row 25"
        end
    end
    T.equal(count,s.layout.capacity);T.equal(first,false);T.truthy(last)
    for _=1,24 do Kit.input(s,"up",{}) end
    T.equal(f.first,1)
end)

T.test("kit: switch, choice, button, slider requests and disabled rows", function()
    local pages = {root={title="Controls",rows={
        {id="s",kind="switch",label="Switch"},
        {id="c",kind="choice",label="Choice",options={"A","B"}},
        {id="r",kind="slider",label="Slider",min=0,max=1,step=0.25},
        {id="b",kind="button",label="Button"},
    }}}
    local s=open(1920,1080,pages)
    local values={s=false,c=2,r=0.9,["b.enabled"]=true}
    T.equal(Kit.input(s,"select",values).value,true);T.equal(values.s,false)
    move(s,1,values);T.equal(Kit.input(s,"right",values).value,1)
    move(s,1,values);T.equal(Kit.input(s,"right",values).value,1)
    T.equal(Kit.input(s,"select",values),nil)
    values.r=0
    T.equal(Kit.input(s,"left",values),nil)
    move(s,1,values);T.equal(Kit.input(s,"select",values).id,"b")
    values["b.enabled"]=false;T.equal(Kit.input(s,"select",values),nil)
end)

local snapshot={visible=true,unit="LFR-12",status="AVAILABLE",lights="on",siren="off",direction="left",stopStage="ID CHECK",
    subtitle={speaker="DISPATCH / RADIO",text="Plate comes back clear. No flags on that vehicle."}}
local sizes={{1280,720},{1920,1080},{3840,2160},{3440,1440},{5120,1440}}
for _,size in ipairs(sizes) do
    T.test("kit: menu and HUD fit "..size[1].."x"..size[2],function()
        local w,h=size[1],size[2]
        local s,ui,calls=open(w,h)
        Kit.prepareMenu(s,{})
        T.truthy(Kit.draw(s,ui))
        Kit.close(s); Kit.prepareHud(s,snapshot)
        T.truthy(Kit.draw(s,ui))
        for _,c in ipairs(calls) do
            T.truthy(c[2]>=0 and c[2]<=w and c[3]>=0 and c[3]<=h)
            if c[1]=="rect" then T.truthy(c[2]+c[4]<=w+0.01 and c[3]+c[5]<=h+0.01) end
        end
        T.truthy(#calls<180)
        T.truthy(Kit.setWidget(s,"subtitle","x",99));T.truthy(Kit.setWidget(s,"subtitle","y",-1))
        T.truthy(Kit.setWidget(s,"subtitle","scale",99))
        Kit.prepareHud(s,snapshot)
        local b=s.bounds.subtitle
        T.truthy(b.x>=0 and b.y>=0 and b.x+b.w<=w+0.01 and b.y+b.h<=h+0.01)
        T.equal(s.hud.subtitle.x,1);T.equal(s.hud.subtitle.y,0);T.equal(s.hud.subtitle.scale,1.5)
        Kit.setWidget(s,"subtitle","visible",false);Kit.prepareHud(s,snapshot)
        for _,cmd in ipairs(s.hudCommands) do T.truthy(cmd.text~="COMMUNICATIONS") end
    end)
end

T.test("kit: optional text, input isolation, wrong viewport and failed draw",function()
    local s,ui=open(1920,1080)
    Kit.prepareMenu(s,{})
    ui.draw_text_px=nil
    T.equal(Kit.draw(s,ui),false)
    T.equal(Kit.open(s,ui,true),false)
    T.equal(s.menu.opened,false)
    ui.draw_text_px=function() return false end
    T.equal(Kit.open(s,ui,false),false)
    T.truthy(Kit.open(s,ui,true))
    Kit.prepareMenu(s,{})
    T.equal(Kit.draw(s,ui),false)
    ui.viewport_size=function() return 1280,720 end
    T.equal(Kit.draw(s,ui),false)
    Kit.resize(s,0,0);T.equal(s.menu.opened,false)
end)

T.test("kit: cached draw list does not rebuild layout or edit state",function()
    local s,ui=open(1920,1080)
    Kit.prepareMenu(s,{})
    local commands,layout=s.menuCommands,s.layout
    for _=1,5 do T.truthy(Kit.draw(s,ui)) end
    T.truthy(s.menuCommands==commands);T.truthy(s.layout==layout)
    Kit.close(s);Kit.prepareHud(s,snapshot)
    local bounds=s.bounds
    Kit.prepareHud(s,snapshot)
    T.truthy(s.bounds==bounds)
    Kit.prepareHud(s,nil);T.equal(#s.hudCommands,0)
end)

T.test("kit: unknown data stays distinct; invalid placement rejected",function()
    local s=open(1920,1080)
    Kit.close(s);Kit.prepareHud(s,{visible=true})
    local unknown=0
    for _,cmd in ipairs(s.hudCommands) do if cmd.text=="UNKNOWN" then unknown=unknown+1 end end
    T.truthy(unknown>=4)
    T.equal(Kit.setWidget(s,"unit","x",0/0),false)
    T.equal(Kit.setWidget(s,"missing","x",0),false)
end)

T.test("kit: text handling requires no Unicode library and preserves full code points", function()
    T.equal(Paint.fit("ééééé", 25, 10),"é...")
    T.equal(Paint.fit("éclair", 80, 10),"éclair")
    T.equal(Paint.fit(string.char(255), 80, 10),"?")
    local lines = Paint.wrap("éé hi there", 35, 10, 3)
    T.equal(lines[1],"éé hi");T.equal(lines[2],"there")
end)

-- These are actual content fixtures pinned to the source blobs, as VISE's test
-- runner cannot read repository JSON from outside packaged scripts.
local longLines = {
    -- content/traffic-stop-dialogue.json, blob 691dca23372b24b7fda725da014724afb1455415: three longest English/dispatch templates by character count.
    {id="lfr.dialogue.officer.firm.citation.any.03", text="The citation is issued. You can contest it through the listed process."},
    {id="lfr.dialogue.officer.firm.id_request.any.01", text="Provide your license and registration. Tell me before reaching."},
    {id="lfr.dialogue.officer.neutral.approach.any.03", text="I'm conducting a traffic stop. Please keep your hands visible."},
    -- content/radio-lines.json, blob df7928baa8fe5952fe9b2febe0b8cec165d1a1ba: three longest English/dispatch templates by character count.
    {id="lfr.radio.officer.driver_fleeing.02", text="Dispatch, the vehicle's pulling away from {location}. Driver's refusing to stop."},
    {id="lfr.radio.dispatcher.stolen_vehicle.02", text="Stolen vehicle alert on {plate}, {unit}. Check the vehicle description."},
    {id="lfr.radio.dispatcher.traffic_stop.03", text="Traffic stop acknowledged, {unit}. Go ahead with the plate when ready."},
    -- content/callouts.json, blob fef69d3f9930c15dc4b83cb219a0876f3b6b7c2a: three longest English/dispatch templates by character count.
    {id="lfr.callout.parking_lot_bump", text="Report of a parking lot collision; one driver may have left."},
    {id="lfr.callout.pool_float", text="Caller reports a giant inflatable flamingo blocking a lane."},
    {id="lfr.callout.missing_sedan", text="Possible stolen sedan located; caller requests an officer."},
}

local function findText(commands, value)
    for _, c in ipairs(commands) do
        if c.kind == "text" and c.text == value then return c end
    end
    return nil
end

local function enterHud(state)
    move(state,6)
    Kit.input(state,"select",{})
    Kit.input(state,"select",{})
end

T.test("kit: actual choice labels and full HUD breadcrumb fit at all supported sizes",function()
    for _, size in ipairs(sizes) do
        local state=open(size[1],size[2])
        local values={["lights.tone"]=3,["lights.direction"]=4,["stop.tone"]=1}
        move(state,2,values); Kit.input(state,"select",values); Kit.prepareMenu(state,values)
        T.truthy(findText(state.menuCommands,"< Priority >"))
        T.truthy(findText(state.menuCommands,"< Outward >"))
        Kit.input(state,"back",values); move(state,1,values); Kit.input(state,"select",values)
        Kit.prepareMenu(state,values)
        T.truthy(findText(state.menuCommands,"< Friendly >"))
        Kit.input(state,"back",values); move(state,3); Kit.input(state,"select",{})
        Kit.input(state,"select",{}); Kit.input(state,"select",{})
        Kit.prepareMenu(state,{})
        T.truthy(findText(state.menuCommands,"Main menu / Settings / Patrol HUD / Unit status"))
    end
end)

T.test("kit: longest actual content lines fit the subtitle and expanded radio uses all three lines",function()
    local state=open(1920,1080)
    Kit.close(state)
    local three = false
    for _, fixture in ipairs(longLines) do
        local text = fixture.text:gsub("{unit}", "LFR-12"):gsub("{plate}", "27LFR12"):gsub("{location}",
            "the intersection of South Ocean Drive and the eastbound Palmetto Expressway near the marina entrance")
        local lines=Paint.wrap(text,740-28,18,3)
        T.truthy(#lines>=1 and #lines<=3,fixture.id)
        T.equal(table.concat(lines," "),text)
        if #lines==3 then three=true end
        Kit.prepareHud(state,{visible=true,subtitle={speaker="DISPATCH",text=text}})
        for _, line in ipairs(lines) do
            local c=findText(state.hudCommands,line)
            T.truthy(c,fixture.id)
            T.truthy(c.y+c.size<=state.bounds.subtitle.y+state.bounds.subtitle.h)
        end
    end
    T.truthy(three)
    -- A short real line now fits in one line instead of splitting at half width.
    T.equal(#Paint.wrap(longLines[1].text,740-28,18,3),1)
    local excessive=Paint.wrap(string.rep("Priority ",100),120,18,3)
    T.equal(#excessive,3)
    T.truthy(string.sub(excessive[3],-3)=="...")
end)

T.test("kit: HUD settings preview follows movement and resize, including hidden and inactive parts",function()
    local state,ui=open(1280,720)
    enterHud(state)
    Kit.prepareMenu(state,{})
    T.truthy(findText(state.menuCommands,"HUD PREVIEW  /  SAMPLE DATA"))
    T.truthy(findText(state.menuCommands,"TRAFFIC STOP"))
    Kit.input(state,"select",{})
    Kit.prepareMenu(state,{})
    local before=findText(state.menuCommands,"LFR-12")
    T.truthy(before)
    T.truthy(before.x>state.layout.x+state.layout.width)
    local initialSize=before.size
    move(state,1)
    local intent=Kit.input(state,"left",{})
    T.equal(intent.id,"hud.unit.x"); T.equal(intent.kind,"hud_layout")
    T.equal(intent.value,state.hud.unit.x)
    Kit.prepareMenu(state,{})
    local moved=findText(state.menuCommands,"LFR-12")
    T.truthy(moved.x<before.x)
    move(state,2)
    intent=Kit.input(state,"right",{})
    T.equal(intent.kind,"hud_layout"); T.equal(intent.id,"hud.unit.scale")
    Kit.prepareMenu(state,{})
    local resized=findText(state.menuCommands,"LFR-12")
    T.truthy(resized.size>initialSize)
    for _=1,3 do Kit.input(state,"up",{}) end
    intent=Kit.input(state,"select",{})
    T.equal(intent.kind,"hud_layout"); T.equal(intent.value,false)
    Kit.prepareMenu(state,{})
    T.equal(findText(state.menuCommands,"LFR-12"),nil)
    T.truthy(findText(state.menuCommands,"UNIT STATUS  /  HIDDEN"))
    for _, c in ipairs(state.menuCommands) do
        if c.kind=="rect" then
            T.truthy(c.x>=0 and c.y>=0 and c.x+c.w<=1280.01 and c.y+c.h<=720.01)
        end
    end
    T.truthy(Kit.draw(state,ui))
    Kit.input(state,"back",{}); Kit.input(state,"back",{})
    Kit.prepareMenu(state,{})
    T.equal(findText(state.menuCommands,"HUD PREVIEW  /  SAMPLE DATA"),nil)
end)

T.test("kit: absent stop and explicit inactive stop hide the stop box",function()
    local state=open(1920,1080)
    Kit.close(state)
    local function stopShown(snapshot)
        snapshot.unit, snapshot.status = "VCPD 12", "ON DUTY"
        snapshot.lights, snapshot.siren, snapshot.direction = "off", "off", "off"
        Kit.prepareHud(state,snapshot)
        return findText(state.hudCommands,"ID CHECK") ~= nil or findText(state.hudCommands,"UNKNOWN") ~= nil
    end
    T.equal(stopShown({visible=true}),false)
    T.equal(stopShown({visible=true,stopStage=""}),false)
    T.equal(stopShown({visible=true,stopActive=false,stopStage="ID CHECK"}),false)
    T.equal(stopShown({visible=true,stopActive=true}),true)
    T.truthy(findText(state.hudCommands,"UNKNOWN"))
    T.equal(stopShown({visible=true,stopStage="ID CHECK"}),true)
    T.truthy(findText(state.hudCommands,"ID CHECK"))
    T.equal(stopShown({visible=true,stopActive=false}),false)
end)

T.test("kit: default unit and stop positions are clear of upper-left tip region and each other",function()
    for _, size in ipairs(sizes) do
        local b=Hud.bounds(Hud.defaults(),size[1],size[2])
        for _, id in ipairs({"unit","stop"}) do
            T.truthy(b[id].x>size[1]/2)
            T.truthy(b[id].y >= 90 * Paint.scale(size[1],size[2]))
        end
        local ids={"unit","stop","lights","direction","radar","subtitle"}
        for i=1,#ids do
            for j=i+1,#ids do
                local a,d=b[ids[i]],b[ids[j]]
                T.truthy(a.x+a.w<=d.x or d.x+d.w<=a.x or a.y+a.h<=d.y or d.y+d.h<=a.y)
            end
        end
    end
end)

T.test("kit: unconnected actual buttons show unavailable, connected intent is returned",function()
    local state=open(1920,1080)
    move(state,5); Kit.input(state,"select",{})
    Kit.prepareMenu(state,{})
    T.truthy(findText(state.menuCommands,"Plate check"))
    T.truthy(findText(state.menuCommands,"UNAVAILABLE"))
    T.equal(Kit.input(state,"select",{}),nil)
    T.equal(Kit.input(state,"select",{["records.plate.enabled"]=false}),nil)
    local values={["records.plate.enabled"]=true}
    Kit.prepareMenu(state,values)
    T.truthy(findText(state.menuCommands,"SELECT"))
    local intent=Kit.input(state,"select",values)
    T.equal(intent.id,"records.plate"); T.equal(intent.kind,"button")
    move(state,1)
    T.equal(Kit.input(state,"select",values),nil)
end)

T.test("kit: input block drains through the first confirmed release tick",function()
    local state,ui=open(1920,1080)
    T.truthy(Kit.inputBusy(state)); T.truthy(Kit.blockInputTick(state,false))
    Kit.input(state,"back",{})
    T.equal(state.menu.opened,false)
    T.truthy(Kit.inputBusy(state)); T.truthy(Kit.blockInputTick(state,true))
    T.truthy(Kit.blockInputTick(state,nil)); T.truthy(Kit.inputBusy(state))
    T.truthy(Kit.blockInputTick(state,false)); T.equal(Kit.inputBusy(state),false)
    T.equal(Kit.blockInputTick(state,false),false)
    T.truthy(Kit.open(state,ui,true)); Kit.close(state)
    T.truthy(Kit.blockInputTick(state,false))
    T.equal(Kit.inputBusy(state),false)
end)

T.test("kit: scaled equipment stacks without clipping or moving a manual anchor", function()
    for _, size in ipairs({{1280,720}, {1280,1024}, {1440,1080}, {1920,1080}, {5120,1440}}) do
        local w, h = size[1], size[2]
        local config = Hud.defaults()
        for _, id in ipairs({"unit", "lights", "direction", "radar", "stop", "subtitle"}) do
            Hud.set(config, id, "scale", 1.5)
        end
        local b = Hud.bounds(config, w, h)
        local bottom = 0
        for _, id in ipairs({"unit", "lights", "direction", "radar", "stop", "subtitle"}) do
            local item = b[id]
            T.truthy(item.y >= bottom and item.x >= 0 and item.x+item.w <= w+0.01)
            bottom = item.y + item.h
            T.truthy(bottom <= h)
        end
        Hud.set(config, "unit", "x", 0.975)
        local shifted = Hud.bounds(config,w,h)
        T.truthy(shifted.unit.x < b.unit.x)
        T.equal(shifted.lights.y, b.lights.y)
        T.truthy(shifted.unit.y + shifted.unit.h <= shifted.lights.y)
        Hud.set(config, "direction", "x", 0.17)
        Hud.set(config, "direction", "y", 0.62)
        local custom = Hud.bounds(config,w,h).direction
        Hud.set(config, "lights", "scale", 0.65)
        local again = Hud.bounds(config,w,h).direction
        T.equal(again.x, custom.x)
        T.equal(again.y, custom.y)
    end
end)

T.test("kit: the previous saved layout keeps its anchors and clears the taller radar",function()
    local config = Hud.defaults()
    local legacy = {unit=0.27, lights=0, direction=0.12, stop=0.39, radar=0.515}
    for id, y in pairs(legacy) do Hud.set(config,id,"y",y) end
    for _, size in ipairs(sizes) do
        local w, h = size[1], size[2]
        local margin = 32 * Paint.scale(w,h)
        local b = Hud.bounds(config,w,h)
        local bottom = 0
        for _,id in ipairs({"lights","direction","unit","stop","radar"}) do
            local item = b[id]
            T.equal(item.y, margin+(h-2*margin-item.h)*legacy[id])
            T.truthy(item.y >= bottom)
            bottom = item.y + item.h
        end
    end
end)

T.test("kit: idle equipment expands on command and releases its space on foot", function()
    local s = Kit.new()
    Kit.resize(s,1920,1080)
    local snap = {visible=true, vehicle=true, lights="off", siren="off", direction="off", unit="VCPD 12",
        status="TRAFFIC STOP", stopStage="STOPPED", radar={limit=40, posted=true, front={mph=0, limit=40, posted=true}}}
    Kit.prepareHud(s,snap)
    local idle = s.bounds.radar.y
    T.truthy(findText(s.hudCommands,"ADVISOR") and findText(s.hudCommands,"STOPPED"))
    T.equal(findText(s.hudCommands,"TRAFFIC STOP"),nil)
    T.truthy(findText(s.hudCommands,"0"))
    for _, mode in ipairs({"left","right","out","hazard","bad"}) do
        snap.direction = mode
        Kit.prepareHud(s,snap)
        local wanted = ({left="LEFT",right="RIGHT",out="BOTH",hazard="BOTH",bad="UNKNOWN"})[mode]
        T.truthy(findText(s.hudCommands,wanted))
        T.truthy(s.bounds.radar.y > idle)
        T.truthy(#s.hudCommands < 110)
    end
    Kit.setWidget(s,"unit","visible",false)
    snap.vehicle = false
    Kit.prepareHud(s,snap)
    T.truthy(findText(s.hudCommands,"STOPPED"))
    for _, value in ipairs({"ADVISOR","R/B","SIREN","RADAR / MPH","VCPD 12"}) do
        T.equal(findText(s.hudCommands,value),nil)
    end
end)

T.test("kit: hidden parts never leak into a combined header or idle strip",function()
    local s = Kit.new()
    Kit.resize(s,1920,1080)
    local snap = {visible=true, lights="off", siren="off", direction="off", unit="VCPD 12", status="BUSY",
        stopStage="STOPPED", radar={limit=40}, subtitle={speaker="Radio",text="Dispatch reply"}}
    for id, value in pairs({lights="SIREN",direction="ADVISOR",unit="VCPD 12",stop="STOPPED",radar="RADAR / MPH",subtitle="Dispatch reply"}) do
        Kit.setWidget(s,id,"visible",false)
        Kit.prepareHud(s,snap)
        T.equal(findText(s.hudCommands,value),nil)
        if id=="subtitle" then T.equal(#s.captionCommands,0) end
        Kit.setWidget(s,id,"visible",true)
    end
end)

T.test("kit: CAD and menu keep real captions clear of the sample view",function()
    local s,ui,calls = open(1280,1024)
    enterHud(s)
    Kit.setWidget(s,"subtitle","y",0)
    Kit.prepareHud(s,snapshot)
    Kit.prepareMenu(s,{})
    local top = s.captionCommands[1].y
    T.truthy(top >= 870*1280/1920)
    for _,cmd in ipairs(s.menuCommands) do
        if cmd.kind=="rect" then T.truthy(cmd.y+cmd.h<=top) end
    end
    T.truthy(Kit.draw(s,ui))
    T.truthy(Kit.draw(s,ui,true))
    local last = calls[#calls]
    T.equal(last[4],snapshot.subtitle.text)
    ui.draw_text_px=function(_,_,v) return v~=snapshot.subtitle.text end
    T.equal(Kit.draw(s,ui,true),false)
    Kit.prepareHud(s,nil)
    T.equal(#s.captionCommands,0)
end)
