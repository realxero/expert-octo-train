-- Optional standalone Lua fake draw trace. Run via ui-kit-offline.py.
local Kit=require("lfr/ui/kit/kit")
local state=Kit.new()
Kit.resize(state,1920,1080)
local values={["lights.active"]=true,["lights.siren"]=false,["lights.tone"]=3,["lights.direction"]=2}
local out
local ui={viewport_size=function() return 1920,1080 end,
draw_rect=function(x,y,w,h,r,g,b,a,rad) out:write(string.format("R\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\n",x,y,w,h,r,g,b,a,rad)) end,
draw_text_px=function(x,y,t,s,r,g,b,a,weight,align) out:write(string.format("T\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\t%d\t%d\t%s\n",x,y,s,r,g,b,a,weight,align,t));return true end}
local function render(name)
 out=assert(io.open(traceDir.."/"..name..".tsv","w"));assert(Kit.draw(state,ui));out:close()
end
assert(Kit.open(state,ui,true));Kit.prepareMenu(state,values);render("main")
Kit.input(state,"down",values);Kit.input(state,"down",values);Kit.input(state,"select",values)
Kit.prepareMenu(state,values);render("submenu")
Kit.close(state)
assert(Kit.open(state,ui,true))
for _=1,6 do Kit.input(state,"down",{}) end
Kit.input(state,"select",{});Kit.input(state,"select",{});Kit.input(state,"select",{})
Kit.prepareMenu(state,{});render("edit")
Kit.close(state);Kit.prepareHud(state,{visible=true, unit="LFR-12", status="ON PATROL",lights="on",siren="off",direction="left",stopStage="ID CHECK",subtitle={speaker="DISPATCH / RADIO",text="Dispatch, the vehicle's pulling away from the intersection of South Ocean Drive and the eastbound Palmetto Expressway near the marina entrance. Driver's refusing to stop."}})
render("hud")
