# Run on a private X11 or Wayland display with VellumUI in the environment.
using Test, VellumUI
const GTK = "libgtk-4.so.1"
const X11 = "libX11.so.6"
const observations = Dict{Symbol,Any}()
const button_ref = Ref{Ptr{Cvoid}}(C_NULL)
const parent_ref = Ref{Ptr{Cvoid}}(C_NULL)
const dialog_ref = Ref{Ptr{Cvoid}}(C_NULL)
const failure = Ref{Any}(nothing)

function inspect_and_click(::Ptr{Cvoid})::Cint
    try
        dialog, parent = dialog_ref[], parent_ref[]
        observations[:modal] = ccall((:gtk_window_get_modal,GTK),Cint,(Ptr{Cvoid},),dialog) != 0
        observations[:parent] = ccall((:gtk_window_get_transient_for,GTK),Ptr{Cvoid},(Ptr{Cvoid},),dialog) == parent
        observations[:mapped] = ccall((:gtk_widget_get_mapped,GTK),Cint,(Ptr{Cvoid},),dialog) != 0
        surface(w) = ccall((:gtk_native_get_surface,GTK),Ptr{Cvoid},(Ptr{Cvoid},),w)
        child_surface, parent_surface = surface(dialog), surface(parent)
        if get(ENV,"GDK_BACKEND","") == "wayland"
            wl(s) = ccall((:gdk_wayland_surface_get_wl_surface,GTK),Ptr{Cvoid},(Ptr{Cvoid},),s)
            observations[:wayland_surfaces] = wl(parent_surface) != C_NULL &&
                wl(child_surface) != C_NULL && wl(child_surface) != wl(parent_surface)
        elseif get(ENV,"GDK_BACKEND","") == "x11"
            display = ccall((:gdk_surface_get_display,GTK),Ptr{Cvoid},(Ptr{Cvoid},),child_surface)
            xdpy = ccall((:gdk_x11_display_get_xdisplay,GTK),Ptr{Cvoid},(Ptr{Cvoid},),display)
            xid(s) = ccall((:gdk_x11_surface_get_xid,GTK),Culong,(Ptr{Cvoid},),s)
            transient = Ref{Culong}(0)
            ok = ccall((:XGetTransientForHint,X11),Cint,(Ptr{Cvoid},Culong,Ref{Culong}),xdpy,xid(child_surface),transient)
            observations[:x11_transient] = ok != 0 && transient[] == xid(parent_surface)
            atom(name) = ccall((:XInternAtom,X11),Culong,(Ptr{Cvoid},Cstring,Cint),xdpy,name,0)
            function atom_property(name)
                kind = Ref{Culong}(0); format = Ref{Cint}(0); count = Ref{Culong}(0)
                remaining = Ref{Culong}(0); data = Ref{Ptr{Cuchar}}(C_NULL)
                result = ccall((:XGetWindowProperty,X11),Cint,
                    (Ptr{Cvoid},Culong,Culong,Clong,Clong,Cint,Culong,Ref{Culong},Ref{Cint},Ref{Culong},Ref{Culong},Ref{Ptr{Cuchar}}),
                    xdpy,xid(child_surface),atom(name),0,1024,0,4,kind,format,count,remaining,data)
                try
                    result == 0 && format[] == 32 && data[] != C_NULL || return Culong[]
                    return copy(unsafe_wrap(Vector{Culong},Ptr{Culong}(data[]),Int(count[])))
                finally
                    data[] == C_NULL || ccall((:XFree,X11),Cint,(Ptr{Cvoid},),data[])
                end
            end
            observations[:x11_dialog] = atom("_NET_WM_WINDOW_TYPE_DIALOG") in atom_property("_NET_WM_WINDOW_TYPE")
            observations[:x11_modal] = atom("_NET_WM_STATE_MODAL") in atom_property("_NET_WM_STATE")
        end
        ccall((:g_signal_emit_by_name,GTK),Cvoid,(Ptr{Cvoid},Cstring),button_ref[],"clicked")
    catch err
        failure[] = CapturedException(err,catch_backtrace())
        d = get(VellumUI.GTK_MODALS,dialog_ref[],nothing)
        isnothing(d) || gtk_modal_finish!(d)
    end
    return 0
end

function destroy_parent(::Ptr{Cvoid})::Cint
    ccall((:gtk_window_destroy,GTK),Cvoid,(Ptr{Cvoid},),parent_ref[])
    return 0
end

ccall((:gtk_init,GTK),Cvoid,())
parent_ref[] = ccall((:gtk_window_new,GTK),Ptr{Cvoid},())
ccall((:gtk_window_present,GTK),Cvoid,(Ptr{Cvoid},),parent_ref[])
result = gtk_modal_dialog(parent_ref[];title="Modal test") do dialog
    dialog_ref[] = dialog.window
    button_ref[] = ccall((:gtk_button_new_with_label,GTK),Ptr{Cvoid},(Cstring,),"OK")
    gtk_modal_on_click!(dialog,button_ref[],d -> gtk_modal_finish!(d,:ok))
    ccall((:g_timeout_add,GTK),Cuint,(Cuint,Ptr{Cvoid},Ptr{Cvoid}),100,
          @cfunction(inspect_and_click,Cint,(Ptr{Cvoid},)),C_NULL)
    button_ref[]
end
@test isnothing(failure[])
@test result === :ok
@test all(get(observations,k,false) for k in (:modal,:parent,:mapped))
if get(ENV,"GDK_BACKEND","") == "x11"
    @test observations[:x11_transient]
    @test observations[:x11_dialog]
    @test observations[:x11_modal]
elseif get(ENV,"GDK_BACKEND","") == "wayland"
    @test observations[:wayland_surfaces]
end
@test isempty(VellumUI.GTK_MODALS)
@test isempty(VellumUI.GTK_MODAL_ACTIONS)
@test_throws ErrorException gtk_modal_dialog(parent_ref[];title="Builder failure") do dialog
    error("expected builder failure")
end
@test isempty(VellumUI.GTK_MODALS)
@test isempty(VellumUI.GTK_MODAL_ACTIONS)

function attempt_dismiss(::Ptr{Cvoid})::Cint
    dialog = VellumUI.GTK_MODALS[dialog_ref[]]
    observations[:not_deletable] = iszero(ccall((:gtk_window_get_deletable,GTK),Cint,(Ptr{Cvoid},),dialog.window))
    ccall((:gtk_window_close,GTK),Cvoid,(Ptr{Cvoid},),dialog.window)
    observations[:close_ignored] = !dialog.done
    controller = only([key for (key,value) in VellumUI.GTK_MODALS if value === dialog && key != dialog.window])
    VellumUI.gtk_modal_key(controller,Cuint(0xff1b),Cuint(0),Cuint(0),C_NULL)
    observations[:escape_ignored] = !dialog.done
    gtk_modal_finish!(dialog,:complete)
    return 0
end
result = gtk_modal_dialog(parent_ref[];title="Progress",dismissible=false) do dialog
    dialog_ref[] = dialog.window
    ccall((:g_timeout_add,GTK),Cuint,(Cuint,Ptr{Cvoid},Ptr{Cvoid}),100,
          @cfunction(attempt_dismiss,Cint,(Ptr{Cvoid},)),C_NULL)
    ccall((:gtk_label_new,GTK),Ptr{Cvoid},(Cstring,),"Working")
end
@test result === :complete
@test all(get(observations,k,false) for k in (:not_deletable,:close_ignored,:escape_ignored))

# The callback-facing API selects the host parent and restores its Vellum focus.
panel = mount(Button(:launch,"Launch"))
focus!(panel,:launch)
host = VellumUI.GtkPanelHost(panel,parent_ref[],C_NULL,C_NULL,(0.0,0.0),UInt8[],0,0,false,nothing,Base.Event(true),Set{Cuint}())
VellumUI.GTK_HOST_STATES[parent_ref[]] = host
function finish_after_blur(::Ptr{Cvoid})::Cint
    host = VellumUI.GTK_HOST_STATES[parent_ref[]]
    focus!(host.panel,nothing)
    gtk_modal_finish!(VellumUI.GTK_MODALS[dialog_ref[]],:ok)
    return 0
end
try
    local result = task_local_storage(:vellum_gtk_parent,parent_ref[]) do
        gtk_modal_dialog(;title="Panel callback") do dialog
            dialog_ref[] = dialog.window
            ccall((:g_timeout_add,GTK),Cuint,(Cuint,Ptr{Cvoid},Ptr{Cvoid}),100,
                  @cfunction(finish_after_blur,Cint,(Ptr{Cvoid},)),C_NULL)
            ccall((:gtk_label_new,GTK),Ptr{Cvoid},(Cstring,),"Focus")
        end
    end
    @test result === :ok
    @test focused(panel) === :launch
finally
    delete!(VellumUI.GTK_HOST_STATES,parent_ref[])
    close(panel)
end

result = gtk_modal_dialog(parent_ref[];title="Parent destruction") do dialog
    ccall((:g_timeout_add,GTK),Cuint,(Cuint,Ptr{Cvoid},Ptr{Cvoid}),100,
          @cfunction(destroy_parent,Cint,(Ptr{Cvoid},)),C_NULL)
    ccall((:gtk_label_new,GTK),Ptr{Cvoid},(Cstring,),"Close parent")
end
@test isnothing(result)
@test isempty(VellumUI.GTK_MODALS)
@test isempty(VellumUI.GTK_MODAL_ACTIONS)
