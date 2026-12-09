# Verify the normal desktop export's Wasm text cursor through real browser input.
using Test, Base64, VellumUI
import Vellum, HTTP, JSON
include("window_chrome_wasm_replay.jl")

function check_caret(ws)
    @test timedwait(()->try node(ws,"main[data-state=ready][data-frames]:not([data-frames='0'])")!=0 catch; false end,30)==:ok
    property(id)=read_property(ws,"Module.readProperty($id)")
    function frames()
        a=cdp(ws,"DOM.getAttributes",(nodeId=node(ws,"main[data-state=ready]"),))["attributes"]
        parse(Int,a[findfirst(==("data-frames"),a)+1])
    end
    # Open the Visuals > Text cursor section and disable blinking for pixel comparisons.
    pointer(ws,control_point(ws,63)...)
    pointer(ws,control_point(ws,110)...)
    pointer(ws,control_point(ws,119)...)
    @test property(188)==false || property(188)==0
    function focus_editor()
        pointer(ws,900,164)
        @test timedwait(()->node(ws,"textarea[aria-label='Gallery text']")!=0,5)==:ok
        sleep(.25)
    end
    focus_editor();original=shot(ws,830,145,200,40)
    before=property(186)
    for _ in 1:8;pointer(ws,control_point(ws,112)...);end
    @test property(186)==before+4
    focus_editor();wider=shot(ws,830,145,200,40)
    @test original.data!=wider.data
    color=property(187)
    for _ in 1:16;pointer(ws,control_point(ws,114)...);end
    @test property(187)==color+16*65536
    focus_editor();recolored=shot(ws,830,145,200,40)
    @test wider.data!=recolored.data
    # Exercise duration controls and enable blinking while unfocused.
    on=property(189);off=property(190)
    pointer(ws,control_point(ws,121)...);pointer(ws,control_point(ws,123)...)
    @test property(189)==on+100 && property(190)==off+100
    pointer(ws,control_point(ws,119)...);focus_editor()
    start=frames();sleep(1.5);@test frames()>=start+2
    # A frozen background page stays idle across the next blink deadline.
    cdp(ws,"Page.setWebLifecycleState",(state="frozen",));sleep(.3)
    start=frames();sleep(1.3);@test frames()==start
    cdp(ws,"Page.setWebLifecycleState",(state="active",));sleep(.3)
    pointer(ws,650,600)
    @test timedwait(()->node(ws,"textarea[aria-label='Gallery text']")==0,5)==:ok
    sleep(.3);start=frames();sleep(1.3);@test frames()==start

end

function check_caret_page(ws,page)
    cdp(ws,"Page.navigate",(url="file://"*abspath(page),))
    check_caret(ws)
end

if abspath(PROGRAM_FILE)==@__FILE__
    mktempdir() do dir
        pages=isempty(ARGS) ? [save_desktop(joinpath(dir,"$target.html");target) for target in (:canvas,:webgl2,:webgpu)] : ARGS
        # Each replay freezes its page. Start the next presenter in a fresh browser.
        for page in pages
            run_replays([page];check=check_caret_page)
        end
    end
end
