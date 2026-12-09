using Test
import HTTP, JSON
include_string(Main,first(split(read(joinpath(pwd(),"tools/browser/window_consumer_wasm_replay.jl"),String),"mktempdir() do dir")))
mktempdir() do dir
 browser=get(ENV,"VELLUM_BROWSER","google-chrome");profile=joinpath(dir,"profile")
 process=run(pipeline(`$browser --headless --no-sandbox --disable-dev-shm-usage --remote-debugging-port=0 --user-data-dir=$profile --use-angle=swiftshader --use-vulkan=swiftshader --enable-features=Vulkan --enable-unsafe-webgpu --enable-unsafe-swiftshader about:blank`;stderr=devnull);wait=false)
 try
  pf=joinpath(profile,"DevToolsActivePort");timedwait(()->isfile(pf),15)==:ok || error("browser failed")
  port=parse(Int,first(readlines(pf)));tabs=JSON.parse(String(HTTP.get("http://127.0.0.1:$port/json/list").body))
  HTTP.WebSockets.open(only(filter(t->t["type"]=="page",tabs))["webSocketDebuggerUrl"]) do ws
   cdp(ws,"Page.enable");cdp(ws,"DOM.enable");cdp(ws,"Page.navigate",(url="file://"*abspath(only(ARGS)),))
   @test timedwait(()->try node(ws,"main[data-state=ready]")!=0 catch;false end,30)==:ok
   @test node(ws,"[data-window=sample] [data-key=flag]")==0
   @test node(ws,"[data-window=sample] [data-key=level-2]")==0
   x,y,w,h=box(ws,"canvas");snap()=cdp(ws,"Page.captureScreenshot",(format="png",clip=(x=x+108,y=y+240,width=200,height=35,scale=1)))["data"]
   before=snap();mouse(ws,"mousePressed",x+120,y+155,1);mouse(ws,"mouseReleased",x+120,y+155);sleep(.3);after=snap();@test before!=after
   before=after;mouse(ws,"mousePressed",x+350,y+208,1);mouse(ws,"mouseReleased",x+350,y+208);sleep(.3);@test before!=snap()
   old=snap();cdp(ws,"Input.dispatchKeyEvent",(type="keyDown",key="ArrowLeft",code="ArrowLeft",windowsVirtualKeyCode=37));sleep(.2);@test old!=snap()
   old=snap();cdp(ws,"Input.dispatchKeyEvent",(type="keyDown",key="ArrowRight",code="ArrowRight",windowsVirtualKeyCode=39));sleep(.2);@test old!=snap()
  end
 finally
  process_running(process) && kill(process);wait(process)
 end
end
