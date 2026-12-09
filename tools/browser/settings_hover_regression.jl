module SettingsHoverRegression
include("settings_regression.jl")
using .SettingsRegression
using .SettingsRegression: cdp, node, pointer, shot, control_point, keypress, run_replays, read_property
using Test, VellumUI
function check(ws,page)
 cdp(ws,"Emulation.setDeviceMetricsOverride",(width=1920,height=936,deviceScaleFactor=1,mobile=false))
 cdp(ws,"Page.navigate",(url="file://"*abspath(page),))
 @test timedwait(()->try node(ws,"main[data-state=ready][data-frames]:not([data-frames='0'])")!=0 catch;false end,30)==:ok
 pointer(ws,1450,165)
 @test read_property(ws,"Module.readProperty(243)")==200
 @test read_property(ws,"Module.readProperty(244)")==100
 @test read_property(ws,"Module.readProperty(245)")==false
 @test read_property(ws,"Module.readProperty(246)")==2
 pointer(ws,control_point(ws,238)...)
 @test read_property(ws,"Module.readProperty(245)")==true
 x,y=control_point(ws,1)
 before=shot(ws,1381,154,371,420)
 cdp(ws,"Input.dispatchMouseEvent",(type="mouseMoved",x=x,y=y));sleep(.5)
 tip=shot(ws,1381,154,371,420);@test tip.data!=before.data
 # Scrolling at the top cancels the tooltip even when the content cannot move.
 cdp(ws,"Input.dispatchMouseEvent",(type="mouseWheel",x=x,y=y,deltaX=0,deltaY=-20));sleep(.3)
 @test shot(ws,1381,154,371,420).data==before.data
 cdp(ws,"Input.dispatchMouseEvent",(type="mouseMoved",x=1400,y=165));sleep(.2)
 @test shot(ws,1381,154,371,420).data!=tip.data
end
function run()
 mktempdir() do dir
  page=VellumUI.save_desktop(joinpath(dir,"desktop.html");target=:canvas)
  if haskey(ENV,"VELLUM_BROWSER_PROGRAMS")
   shipped=read(joinpath(pkgdir(VellumUI),"assets","wasm","browser-programs.js"),String)
   write(page,replace(read(page,String),shipped=>read(ENV["VELLUM_BROWSER_PROGRAMS"],String)))
  end
  run_replays([page];check=check)
 end
end
if abspath(PROGRAM_FILE)==@__FILE__
 run()
end
end
