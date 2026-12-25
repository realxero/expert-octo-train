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
    local values={s=false,c=2,r=0.9}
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
    T.equal(Paint.fit("ééééé",4),"é...")
    T.equal(Paint.fit("éclair",8),"éclair")
    T.equal(Paint.fit(string.char(255),8),"?")
    local first, second = Paint.wrap("éé hi there",5)
    T.equal(first,"éé");T.equal(second,"hi...")
end)
