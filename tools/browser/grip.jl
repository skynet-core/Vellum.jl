"""A filled body must not cover the window's resize-grip overlay."""
function check_populated_grip(ws,out,target)
    mktempdir() do dir
        pages = map((false,true)) do resizable
            panel = VellumUI.mount(VellumUI.Button(:fill,"Filled body");size=(280,152),
                          layout=VellumUI.BoxLayout(:fill=>(0.0,0.0,1.0,1.0)))
            desktop = VellumUI.mount_desktop(VellumUI.floating_window(:grip,"Filled",(100,100,280,180);body=panel,resizable);size=(720,560))
            try
                Vellum.savehtml(joinpath(dir,"grip-$resizable.html"),desktop;target=Symbol(target))
            finally
                close(desktop); close(panel)
            end
        end
        shots = map(pages) do page
            set_replay_viewport(ws,1;width=720,height=560)
            navigate(ws,"file://"*page)
            @test timedwait(()->evaluate(ws,@browser(document.querySelector("main[data-state=ready]")!==nothing))===true,30)===:ok
            desktop_settle(ws,"filled grip")
            desktop_shot(ws,out,target,endswith(page,"true.html") ? "grip-on" : "grip-off")
        end
        before,after = shots
        box = desktop_rect(ws,desktop_window("grip"))
        x,y,w,h = round.(Int,box)
        changed = [(col,row) for row in y+h-18:y+h-1, col in x+w-18:x+w-1
                   if maximum(abs(Int(getproperty(after[row,col],ch))-Int(getproperty(before[row,col],ch))) for ch in (:r,:g,:b)) > 10]
        @test length(changed) >= 8
        sums = sort!(unique(first(p)+last(p) for p in changed))
        groups = isempty(sums) ? 0 : 1+count(>(1),diff(sums))
        @test groups >= 3
        @test maximum(first.(changed))-minimum(first.(changed)) >= 7
        @test maximum(last.(changed))-minimum(last.(changed)) >= 7
    end
end
