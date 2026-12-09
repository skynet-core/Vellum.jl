using Dates, Test, Vellum, GLFW_jll
include("ci_wsi.jl")
include("x11_test_input.jl")
include(joinpath(pkgdir(Vellum),"tutorials","binance","BinanceChart.jl"))

"""Verify the hovered candle fields and the rendered tooltip and crosshair against the same frame without hover."""
function check_chart_hover(view,bars,model,image)
    cursor = only(model.cursor)
    candle = bars[cursor.index+1]
    price(value) = string(round(value;digits=2))
    @test cursor.stamp == Dates.format(unix2datetime(candle.time/1000),"yyyy-mm-dd HH:MM")*" UTC"
    @test cursor.ohl == "O   $(price(candle.open))    H   $(price(candle.high))"
    @test cursor.lcl == "L   $(price(candle.low))    C   $(price(candle.price))"
    @test cursor.vol == "Vol   $(candle.volume)   ·   "*(candle.closed ? "Closed" : "Open")

    plot = BinanceChart.plot
    position_x(x) = floor(Int,x*image.width/plot.width)+1
    position_y(y) = floor(Int,y*image.height/plot.height)+1
    center = plot.left+(cursor.index+0.5)*(plot.right-plot.left)/model.count
    card_left = max(14,min(center+12,plot.right-230))
    card = (position_y(215),position_x(card_left+216))
    without_hover = merge(model,(cursor=empty(model.cursor),))
    plain = rasterize(drawing(view,without_hover);size=(image.width,image.height))
    @test image[card...] == rgbx(0x26,0x31,0x40,0xff)
    @test image[card...] != plain[card...]
    x,y = position_x(center),position_y(267)
    @test any(i->image[y,i]!=plain[y,i],x-1:x+2)
end

"""Present live candles, then verify an updated candle and the pointer-driven tooltip before closing the native window."""
function check_market_window(platform)
    H = Vellum.GLHost
    window_handle = Ref{Union{Nothing,H.Window}}(nothing)
    moved = false
    previous = nothing
    updated = false
    hovered = false
    expired = false
    view = BinanceChart.chart_view()
    pointer_position = (0.78,0.51)
    pointer_y = last(pointer_position)*BinanceChart.plot.height
    stop = Timer(45) do _
        expired = true
        isnothing(window_handle[]) || H.request_close!(window_handle[])
    end
    try
        @testset "$platform live candlesticks" begin
            BinanceChart.native_window("BTCUSDT",view,platform;before_swap=(window,bars,model,image)->begin
                window_handle[] = window
                expired && return H.request_close!(window)
                isempty(bars) && return
                if !moved
                    @test H.backend(window) === platform
                    @test (image.width,image.height) == H.framebuffer_size(window)
                    @test length(bars) == 48
                    with_test_input() do display
                        move_test_pointer(display,window,pointer_position)
                    end
                    moved = true
                end
                latest = last(bars)
                if !updated && !isnothing(previous) && latest.time==previous.time && latest.trades>previous.trades
                    @test latest.volume >= previous.volume
                    updated = true
                end
                previous = latest
                if !hovered && !isempty(model.cursor) && abs(only(model.cursor).y-pointer_y)<8
                    check_chart_hover(view,bars,model,image)
                    hovered = true
                end
                updated && hovered && H.request_close!(window)
            end)
            @test updated
            @test hovered
        end
    finally
        close(stop)
    end
end

with_private_x11(;extent=(1024,768)) do directory,_,environment
    withenv(environment...) do
        check_market_window(:x11)
        with_nested_weston(directory,environment;extent=(1024,768),input=true) do socket
            withenv("WAYLAND_DISPLAY"=>socket) do
                check_market_window(:wayland)
            end
        end
    end
end
