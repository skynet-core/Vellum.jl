using Test, Base64, VellumUI
import Vellum, HTTP, JSON
include(joinpath(pwd(),"tools/browser/window_chrome_wasm_replay.jl"))
browser=ENV["VELLUM_BROWSER"]
mktempdir() do dir
 profile=joinpath(dir,"profile");process=run(pipeline(`$browser --headless --no-sandbox --disable-dev-shm-usage --use-angle=swiftshader --user-data-dir=$profile --remote-debugging-port=0 about:blank`;stderr=devnull);wait=false)
 try
  portfile=joinpath(profile,"DevToolsActivePort");timedwait(()->isfile(portfile),15)==:ok || error("Chrome did not start")
  port=parse(Int,first(readlines(portfile)));tabs=JSON.parse(String(HTTP.get("http://127.0.0.1:$port/json/list").body))
  HTTP.WebSockets.open(only(t for t in tabs if t["type"]=="page")["webSocketDebuggerUrl"]) do ws
   cdp(ws,"Page.enable");cdp(ws,"DOM.enable");cdp(ws,"Emulation.setDeviceMetricsOverride",(width=1920,height=936,deviceScaleFactor=1,mobile=false))
   page=save_desktop(joinpath(dir,"test.html");target=:canvas)
   if haskey(ENV,"VELLUM_BROWSER_PROGRAMS")
    shipped=read(joinpath(pkgdir(VellumUI),"assets","wasm","browser-programs.js"),String)
    write(page,replace(read(page,String),shipped=>read(ENV["VELLUM_BROWSER_PROGRAMS"],String)))
   end
   cdp(ws,"Page.navigate",(url="file://"*page,))
   @test timedwait(()->try node(ws,"main[data-state=ready][data-frames]:not([data-frames='0'])")!=0 catch; false end,30)==:ok
   # The hierarchy starts collapsed; the stable action lookup scrolls as needed.
   pointer(ws,control_point(ws,150)...)
   before=shot(ws,830,240,200,65)
   for i in 1:4;pointer(ws,control_point(ws,152)...);end
   after=shot(ws,830,240,200,65)
   @test before.data != after.data
   pointer(ws,control_point(ws,163)...);keypress(ws,"Enter",13);sleep(.3)
   @test shot(ws,830,240,200,65).data != after.data
   pointer(ws,control_point(ws,161)...)
   @test shot(ws,830,240,200,65).data == before.data
   pointer(ws,control_point(ws,229)...);pointer(ws,control_point(ws,229)...)
   @test shot(ws,830,240,200,65).data != before.data
   pointer(ws,control_point(ws,229)...)
   @test shot(ws,830,240,200,65).data == before.data
   pointer(ws,control_point(ws,230)...)
   @test shot(ws,830,240,200,65).data != before.data
   for i in 1:5;pointer(ws,control_point(ws,230)...);end
   @test shot(ws,830,240,200,65).data == before.data
   pointer(ws,control_point(ws,231)...)
   @test shot(ws,830,240,200,65).data != before.data
   for i in 1:3;pointer(ws,control_point(ws,231)...);end
   drag=shot(ws,837,357,55,25)
   pointer(ws,control_point(ws,232)...)
   @test shot(ws,837,357,55,25).data != drag.data
   for i in 1:4;pointer(ws,control_point(ws,232)...);end
   @test shot(ws,837,357,55,25).data == drag.data
   gallery=window_path(ws,"gallery")
   gx=read_property(ws,"$gallery.x");gy=read_property(ws,"$gallery.y")
   gw=read_property(ws,"$gallery.w");gh=read_property(ws,"$gallery.h")
   pointer(ws,gx+gw-3,gy+gh-3;dx=-120)
   for i in 1:4;pointer(ws,control_point(ws,233)...);end
   narrow=shot(ws,gx+145,gy+31,95,25)
   pointer(ws,control_point(ws,233)...);pointer(ws,control_point(ws,233)...)
   wrapped=shot(ws,gx+145,gy+31,95,25)
   @test wrapped.data != narrow.data
   pointer(ws,control_point(ws,233)...);pointer(ws,control_point(ws,233)...)
   @test shot(ws,gx+145,gy+31,95,25).data == narrow.data

  end
 finally
  process_running(process) && kill(process);wait(process)
 end
end
