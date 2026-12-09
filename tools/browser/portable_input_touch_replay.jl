using Test, Base64, VellumUI
import HTTP, JSON
include_string(Main,first(split(read(joinpath(pwd(),"tools/browser/demo_windows_smoke.jl"),String),"const DEMOS =")),joinpath(pwd(),"tools/browser/demo_helpers.jl"))
mktempdir() do dir
 browser=get(ENV,"VELLUM_BROWSER","google-chrome");profile=joinpath(dir,"profile")
 process=run(pipeline(`$browser --headless --no-sandbox --disable-dev-shm-usage --remote-debugging-port=0 --user-data-dir=$profile --use-angle=swiftshader --use-vulkan=swiftshader --enable-features=Vulkan --enable-unsafe-webgpu --enable-unsafe-swiftshader about:blank`;stderr=devnull);wait=false)
 try
  pf=joinpath(profile,"DevToolsActivePort");timedwait(()->isfile(pf),15)==:ok || error("browser failed")
  port=parse(Int,first(readlines(pf)));tabs=JSON.parse(String(HTTP.get("http://127.0.0.1:$port/json/list").body))
  HTTP.WebSockets.open(only(filter(t->t["type"]=="page",tabs))["webSocketDebuggerUrl"]) do ws
   cdp(ws,"Page.enable");cdp(ws,"Emulation.setDeviceMetricsOverride",(width=1920,height=936,deviceScaleFactor=1,mobile=false));target=isempty(ARGS) ? :canvas : Symbol(only(ARGS));page=VellumUI.save_desktop(joinpath(dir,"touch.html");target);cdp(ws,"Page.navigate",(url="file://"*page,));ready(ws)
   mouse(ws,"mouseMoved",565,14);mouse(ws,"mousePressed",565,14;buttons=1);mouse(ws,"mouseReleased",565,14);sleep(0.5)
   cdp(ws,"Emulation.setTouchEmulationEnabled",(enabled=true,maxTouchPoints=2))
   capture()=cdp(ws,"Page.captureScreenshot",(format="png",clip=(x=900,y=450,width=200,height=150,scale=1)))["data"]
   before=capture()
   cdp(ws,"Input.dispatchTouchEvent",(type="touchStart",touchPoints=[(x=1000,y=500,id=1)]))
   cdp(ws,"Input.dispatchTouchEvent",(type="touchMove",touchPoints=[(x=1050,y=540,id=1)]))
   sleep(0.3);during=capture();@test during != before
   cdp(ws,"Input.dispatchTouchEvent",(type="touchCancel",touchPoints=[]));sleep(0.3);after=capture();@test after == before
   tail()=cdp(ws,"Page.captureScreenshot",(format="png",clip=(x=1040,y=530,width=20,height=20,scale=1)))["data"]
   tailbefore=tail()
   cdp(ws,"Input.dispatchTouchEvent",(type="touchStart",touchPoints=[(x=1000,y=500,id=1)]))
   cdp(ws,"Input.dispatchTouchEvent",(type="touchMove",touchPoints=[(x=1020,y=516,id=1)]))
   cdp(ws,"Input.dispatchTouchEvent",(type="touchStart",touchPoints=[(x=1020,y=516,id=1),(x=1150,y=500,id=2)]))
   cdp(ws,"Input.dispatchTouchEvent",(type="touchEnd",touchPoints=[(x=1150,y=500,id=2)]))
   cdp(ws,"Input.dispatchTouchEvent",(type="touchMove",touchPoints=[(x=1050,y=540,id=1)]))
   cdp(ws,"Input.dispatchTouchEvent",(type="touchEnd",touchPoints=[]));sleep(0.4)
   @test tail()!=tailbefore
  end
 finally
  process_running(process) && kill(process);wait(process)
 end
end
