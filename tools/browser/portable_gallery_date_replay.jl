using Test, VellumUI, Base64
import HTTP, JSON
include_string(Main,first(split(read(joinpath(pwd(),"tools/browser/demo_windows_smoke.jl"),String),"const DEMOS =")))
mktempdir() do dir
 browser=get(ENV,"VELLUM_BROWSER","google-chrome");profile=joinpath(dir,"profile")
 process=run(pipeline(`$browser --headless --no-sandbox --disable-dev-shm-usage --remote-debugging-port=0 --user-data-dir=$profile --use-angle=swiftshader --use-vulkan=swiftshader --enable-features=Vulkan --enable-unsafe-webgpu --enable-unsafe-swiftshader about:blank`;stderr=devnull);wait=false)
 try
  pf=joinpath(profile,"DevToolsActivePort");timedwait(()->isfile(pf),15)==:ok || error("browser failed")
  port=parse(Int,first(readlines(pf)));tabs=JSON.parse(String(HTTP.get("http://127.0.0.1:$port/json/list").body))
  HTTP.WebSockets.open(only(filter(t->t["type"]=="page",tabs))["webSocketDebuggerUrl"]) do ws
   cdp(ws,"Page.enable");cdp(ws,"Emulation.setDeviceMetricsOverride",(width=1920,height=936,deviceScaleFactor=1,mobile=false));target=isempty(ARGS) ? :canvas : Symbol(only(ARGS));page=VellumUI.save_desktop(joinpath(dir,"gallery.html");target,date="2024-01-31");cdp(ws,"Page.navigate",(url="file://"*page,));ready(ws)
   function tap(x,y)
    mouse(ws,"mouseMoved",x,y);mouse(ws,"mousePressed",x,y;buttons=1);mouse(ws,"mouseReleased",x,y);sleep(0.3)
   end
   function snap(name)
    bytes=base64decode(cdp(ws,"Page.captureScreenshot",(format="png",clip=(x=700,y=64,width=360,height=550,scale=1)))["data"])
    bytes
   end
   crop()=cdp(ws,"Page.captureScreenshot",(format="png",clip=(x=840,y=490,width=140,height=24,scale=1)))["data"]
   @test isnothing(box(ws,"[data-window=gallery] [data-key=date-open]"))
   initial=crop();tap(850,499);opened=snap("date-open")
   @test isnothing(box(ws,"[data-window=gallery] [data-key=date-next-month]"))
   tap(1000,285);next=snap("date-next");@test opened!=next
   tap(925,469);@test crop()==initial
   tap(850,499);tap(1000,285);tap(995,469);@test crop()!=initial
   saved=crop();tap(850,499);tap(1000,285);tap(925,469);@test crop()==saved
   tap(850,499);tap(960,285);years=snap("years");tap(875,386);changed=snap("year-choice");@test years!=changed;tap(995,469);@test crop()!=saved

  end
 finally
  process_running(process) && kill(process);wait(process)
 end
end
