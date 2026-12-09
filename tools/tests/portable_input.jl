using Test
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","browser_wire.jl"))
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","fractal_clock_kernel.jl"))
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","paint_geometry_kernel.jl"))
module PortableProperties
const values=Dict{Int32,Float64}()
const ROOT_SYNC=Int32(1); const ROOT_THEME=Int32(2)
const GALLERY_SCROLL=Int32(247); const GALLERY_SCROLL_MAX=Int32(248)
gallery_id(which::Int32,field::Int32)=Int32(3)+which*Int32(19)+field-Int32(1)
number_at(id::Int32)=get(values,id,0.0)
bool_at(id::Int32)=number_at(id)!=0.0
set_number!(id::Int32,v::Float64)=(values[id]=v;Int32(1))
set_bool!(id::Int32,v::Bool)=(values[id]=v ? 1.0 : 0.0;Int32(1))
end
# The geometry fixture has no browser host. Tab traversal through a text field
# would start a platform editing session and belongs to the browser replay.
module PortableHTTP
end
module PortableText
start!(args...) = error("Unexpected editor focus in geometry fixture")
end
for file in ("portable_widget_registry.jl",
             "portable_widget_input.jl",
             "portable_table_input.jl",
             "portable_settings_caret.jl",
             "portable_settings_style.jl",
             "portable_settings_hover.jl",
             "portable_settings_typography.jl",
             "portable_gallery_choices.jl",
             "portable_gallery_input.jl",
             "portable_gallery_date.jl",
             "portable_gallery_viewport.jl",
             "picker_core.jl",
             "portable_groups.jl",
             "portable_picker_input.jl",
             "portable_window_manager.jl",
             "portable_navigation.jl",
             "portable_settings_extra.jl",
             "portable_settings.jl",
             "portable_toolbar.jl",
             "portable_panels.jl",
             "portable_options.jl",
             "portable_clock_input.jl",
             "portable_picker_paint.jl",
             "portable_modal.jl",
             "portable_input.jl")
    include(joinpath(@__DIR__,"..","..","packages","VellumUI","src",file))
end
# Native geometry tests have no Embind registry; supply the selected-tab predicate.
@eval PortableWidgetInput tab_selected(data::Int32) = (data & Int32(65535)) == Int32(2)
const I=PortableInput
const K=FractalClockKernel
const C=PortableGalleryChoices
@testset "Gallery viewport follows content and window size" begin
    viewport = PortableGalleryViewport
    @test viewport.arrange!(900.0,400.0) == 0.0
    @test viewport.limit() == 500.0
    @test viewport.scroll_to!(620.0)
    @test viewport.offset() == 500.0
    @test viewport.arrange!(900.0,800.0) == 100.0
    @test viewport.arrange!(450.0,800.0) == 0.0
    @test !viewport.scroll_to!(NaN)
    @test !viewport.scroll_to!(80.0)
end
@testset "Paint popup input ownership" begin
    @test I.paint_wheel_delta(3.0,0.0,300.0)==3.0
    @test I.paint_wheel_delta(3.0,1.0,300.0)==48.0
    @test I.paint_wheel_delta(3.0,2.0,300.0)==900.0
    data=zeros(UInt8,Int(PaintGeometryKernel.WORKSPACE_SIZE))
    GC.@preserve data begin
        p=pointer(data);G=PaintGeometryKernel
        G.paint_render(p,0f0,100f0,400f0,300f0)
        G.paint_ui_layout(p,10f0,20f0,320f0,1f0)
        G.paint_ui_pointer(p,Int32(0),305f0,48f0)
        G.paint_ui_pointer(p,Int32(2),305f0,48f0)
        @test G.paint_get(p,Int32(6))==1
        K.i32!(p,I.COUNT,Int32(3))
        for (i,(x,y,w,h,kind)) in enumerate(((0.,100.,400.,300.,2),(130.,74.,200.,70.,30),(162.,76.,160.,20.,3)))
            at=I.RECORDS+Int32(i-1)*I.STRIDE
            K.f64!(p,at,x);K.f64!(p,at+Int32(8),y);K.f64!(p,at+Int32(16),w);K.f64!(p,at+Int32(24),h)
            K.i32!(p,at+Int32(32),Int32(kind)<<16)
        end
        @test I.top_hit(p,135.,110.)==1
        @test I.top_hit(p,170.,80.)==2
        before=G.paint_get(p,Int32(1))
        I.paint_canvas_begin!(p,50f0,150f0)
        @test G.paint_get(p,Int32(6))==0
        G.paint_pointer(p,Int32(2),80f0,160f0)
        @test G.paint_get(p,Int32(1))>before
    end
end
@testset "Wasm input geometry, z order, selection and keyboard focus" begin
    data=zeros(UInt8,Int(PaintGeometryKernel.WORKSPACE_SIZE))
    GC.@preserve data begin
        p=pointer(data)
        K.i32!(p,I.WINCOUNT,Int32(2))
        for (i,(x,y,w,h,which)) in enumerate(((0.,0.,100.,100.,0),(50.,0.,100.,100.,2)))
            at=I.WINDOWS+Int32(i-1)*I.WINSTRIDE
            K.f64!(p,at,x);K.f64!(p,at+Int32(8),y);K.f64!(p,at+Int32(16),w);K.f64!(p,at+Int32(24),h);K.i32!(p,at+Int32(32),Int32(which))
        end
        K.i32!(p,I.COUNT,Int32(2))
        for (i,(x,which,kind)) in enumerate(((10.,0,1),(60.,0,1)))
            at=I.RECORDS+Int32(i-1)*I.STRIDE
            K.f64!(p,at,x);K.f64!(p,at+Int32(8),10.);K.f64!(p,at+Int32(16),20.);K.f64!(p,at+Int32(24),20.)
            K.i32!(p,at+Int32(32),(Int32(1)<<24)|(Int32(kind)<<16)|Int32(i));K.i32!(p,at+Int32(36),Int32(which))
        end
        @test I.top_hit(p,15.,15.)==0
        @test I.allowed_window(p,Int32(0),15.,15.)
        focus=K.i32(p,I.RECORDS+Int32(32))
        @test I.focus_valid(p,focus)
        K.f64!(p,I.RECORDS+I.STRIDE,10.0)
        @test !I.focus_valid(p,focus)
        K.f64!(p,I.RECORDS+I.STRIDE,60.0)
        @test !I.allowed_window(p,Int32(1),65.,15.)
        @test I.top_hit(p,200.,15.) == -1
        I.choose(p,Int32(2),Int32(0));@test C.selected(p,Int32(0)) == 1
        I.choose(p,Int32(7),Int32(0));@test C.opened(p,Int32(0)) == 1
        K.i32!(p,I.FOCUS_INDEX,Int32(0))
        @test I.tab_focus(p,false)
        @test K.i32(p,I.FOCUS_INDEX) == 1
        @test !I.tab_focus(p,false)
    end
end

@testset "Consumer page keyboard targets" begin
    @test PortableWidgetInput.PAGE_TAB != I.SCENE_VIEW
    tab=PortableWidgetInput.tab_target
    @test tab(Int32(0),Int32(3),Int32(37)) == 2
    @test tab(Int32(2),Int32(3),Int32(39)) == 0
    @test tab(Int32(1),Int32(3),Int32(38)) == 0
    @test tab(Int32(1),Int32(3),Int32(40)) == 2
    @test tab(Int32(1),Int32(3),Int32(36)) == 0
    @test tab(Int32(1),Int32(3),Int32(35)) == 2
    @test tab(Int32(0),Int32(1),Int32(37)) == 0
    @test tab(Int32(0),Int32(0),Int32(39)) == -1
    @test tab(Int32(0),Int32(3),Int32(13)) == -1
end

@testset "Page tabs are one keyboard stop" begin
    data=zeros(UInt8,Int(PaintGeometryKernel.WORKSPACE_SIZE))
    GC.@preserve data begin
        p=pointer(data)
        K.i32!(p,I.COUNT,Int32(3))
        for i in Int32(0):Int32(2)
            at=I.RECORDS+i*I.STRIDE
            K.f64!(p,at,Float64(i*30));K.f64!(p,at+Int32(8),0.0)
            K.f64!(p,at+Int32(16),20.0);K.f64!(p,at+Int32(24),20.0)
            K.i32!(p,at+Int32(32),(PortableWidgetInput.PAGE_TAB<<16)|(i+Int32(1)))
            K.i32!(p,at+Int32(36),Int32(-1))
        end
        @test I.tab_focus(p,false)
        @test K.i32(p,I.FOCUS_INDEX) == 2
        @test !I.tab_focus(p,false)
    end
end

@testset "HTTP button is keyboard focusable" begin
    data=zeros(UInt8,Int(PaintGeometryKernel.WORKSPACE_SIZE))
    GC.@preserve data begin
        p=pointer(data)
        K.i32!(p,I.COUNT,Int32(1))
        K.f64!(p,I.RECORDS,0.0); K.f64!(p,I.RECORDS+Int32(8),0.0)
        K.f64!(p,I.RECORDS+Int32(16),20.0); K.f64!(p,I.RECORDS+Int32(24),20.0)
        K.i32!(p,I.RECORDS+Int32(32),(I.HTTP_BUTTON<<16)|Int32(1))
        K.i32!(p,I.RECORDS+Int32(36),Int32(-1))
        @test I.tab_focus(p,false)
        @test K.i32(p,I.FOCUS_INDEX)==1
        @test !I.tab_focus(p,false)
    end
end
