export GtkModal, gtk_modal_dialog, gtk_modal_finish!, gtk_modal_on_click!, gtk_modal_on_change!

const GTK_MODAL_LIB = "libgtk-4.so.1"

"""A running GTK modal; its window and controls are owned until the dialog returns."""
mutable struct GtkModal
    window::Ptr{Cvoid}
    done::Bool
    dismissible::Bool
    destroyed::Bool
    result::Any
    failure::Any
    callbacks::Vector{Ptr{Cvoid}}
end

const GTK_MODALS = Dict{Ptr{Cvoid},GtkModal}()
const GTK_MODAL_ACTIONS = Dict{Ptr{Cvoid},Tuple{GtkModal,Any}}()

"""Finish a running dialog and return `result` to its caller."""
function gtk_modal_finish!(dialog::GtkModal, result=nothing)
    dialog.done && return nothing
    dialog.result = result
    dialog.done = true
    return nothing
end

function gtk_modal_close(window::Ptr{Cvoid}, ::Ptr{Cvoid})::Cint
    dialog = get(GTK_MODALS,window,nothing)
    (isnothing(dialog) || !dialog.dismissible) || gtk_modal_finish!(dialog)
    return 1
end

function gtk_modal_destroy(window::Ptr{Cvoid}, ::Ptr{Cvoid})::Cvoid
    dialog = get(GTK_MODALS,window,nothing)
    if !isnothing(dialog)
        dialog.destroyed = true
        gtk_modal_finish!(dialog)
    end
    return nothing
end

function gtk_modal_key(controller::Ptr{Cvoid}, key::Cuint, ::Cuint, ::Cuint, ::Ptr{Cvoid})::Cint
    key == 0xff1b || return 0
    dialog = get(GTK_MODALS,controller,nothing)
    isnothing(dialog) && return 0
    dialog.dismissible && gtk_modal_finish!(dialog)
    return 1
end

function gtk_modal_click(widget::Ptr{Cvoid}, ::Ptr{Cvoid})::Cvoid
    item = get(GTK_MODAL_ACTIONS,widget,nothing)
    isnothing(item) && return nothing
    dialog, action = item
    try
        action(dialog)
    catch err
        dialog.failure = CapturedException(err,catch_backtrace())
        gtk_modal_finish!(dialog)
    end
    return nothing
end

function gtk_modal_connect(widget, signal, callback)
    ccall((:g_signal_connect_data,GTK_MODAL_LIB),Culong,
          (Ptr{Cvoid},Cstring,Ptr{Cvoid},Ptr{Cvoid},Ptr{Cvoid},Cint),
          widget,signal,callback,C_NULL,C_NULL,0) != 0 || error("could not connect GTK signal $signal")
    return nothing
end

function gtk_modal_action!(dialog::GtkModal, button::Ptr{Cvoid}, action, signal)
    button == C_NULL && throw(ArgumentError("a GTK button is required"))
    haskey(GTK_MODAL_ACTIONS,button) && throw(ArgumentError("button already has a modal action"))
    GTK_MODAL_ACTIONS[button] = (dialog,action)
    push!(dialog.callbacks,button)
    gtk_modal_connect(button,signal,@cfunction(gtk_modal_click,Cvoid,(Ptr{Cvoid},Ptr{Cvoid})))
    return button
end

"""Attach a Julia action to a GTK button for the lifetime of `dialog`."""
gtk_modal_on_click!(dialog::GtkModal, button::Ptr{Cvoid}, action) = gtk_modal_action!(dialog,button,action,"clicked")
"""Attach a Julia action to a GTK control's `changed` signal."""
gtk_modal_on_change!(dialog::GtkModal, control::Ptr{Cvoid}, action) = gtk_modal_action!(dialog,control,action,"changed")

"""
    gtk_modal_dialog(build, parent; title="Dialog", dismissible=true)

Create a modal GTK window transient for the caller-owned `GtkWindow*` parent.
`build(dialog)` returns a GTK widget to install as the dialog child. Register
button actions with `gtk_modal_on_click!`; finish with `gtk_modal_finish!`.
Close and Escape return `nothing` when `dismissible` is true; when false, only
`gtk_modal_finish!` or destruction of the parent ends the dialog. GTK events dispatch until the
modal finishes. Call on the GTK owner thread while the parent is alive.
"""
function gtk_modal_dialog(build, parent::Ptr{Cvoid}; title::AbstractString="Dialog", dismissible::Bool=true)
    (Sys.islinux() || Sys.isfreebsd()) || throw(ArgumentError("GTK modal dialogs require Linux or FreeBSD"))
    parent == C_NULL && throw(ArgumentError("a GTK parent window is required"))
    window = ccall((:gtk_window_new,GTK_MODAL_LIB),Ptr{Cvoid},())
    window == C_NULL && error("could not create GTK dialog")
    dialog = GtkModal(window,false,dismissible,false,nothing,nothing,Ptr{Cvoid}[])
    GTK_MODALS[window] = dialog
    controller = Ptr{Cvoid}(C_NULL)
    try
        ccall((:gtk_window_set_title,GTK_MODAL_LIB),Cvoid,(Ptr{Cvoid},Cstring),window,title)
        ccall((:gtk_window_set_transient_for,GTK_MODAL_LIB),Cvoid,(Ptr{Cvoid},Ptr{Cvoid}),window,parent)
        ccall((:gtk_window_set_modal,GTK_MODAL_LIB),Cvoid,(Ptr{Cvoid},Cint),window,1)
        ccall((:gtk_window_set_deletable,GTK_MODAL_LIB),Cvoid,(Ptr{Cvoid},Cint),window,dismissible ? 1 : 0)
        ccall((:gtk_window_set_destroy_with_parent,GTK_MODAL_LIB),Cvoid,(Ptr{Cvoid},Cint),window,1)
        gtk_modal_connect(window,"close-request",@cfunction(gtk_modal_close,Cint,(Ptr{Cvoid},Ptr{Cvoid})))
        gtk_modal_connect(window,"destroy",@cfunction(gtk_modal_destroy,Cvoid,(Ptr{Cvoid},Ptr{Cvoid})))
        controller = ccall((:gtk_event_controller_key_new,GTK_MODAL_LIB),Ptr{Cvoid},())
        GTK_MODALS[controller] = dialog
        gtk_modal_connect(controller,"key-pressed",@cfunction(gtk_modal_key,Cint,(Ptr{Cvoid},Cuint,Cuint,Cuint,Ptr{Cvoid})))
        ccall((:gtk_widget_add_controller,GTK_MODAL_LIB),Cvoid,(Ptr{Cvoid},Ptr{Cvoid}),window,controller)
        child = build(dialog)
        child isa Ptr{Cvoid} && child != C_NULL || throw(ArgumentError("dialog builder must return a GTK widget pointer"))
        ccall((:gtk_window_set_child,GTK_MODAL_LIB),Cvoid,(Ptr{Cvoid},Ptr{Cvoid}),window,child)
        ccall((:gtk_window_present,GTK_MODAL_LIB),Cvoid,(Ptr{Cvoid},),window)
        while !dialog.done
            ccall((:g_main_context_iteration,GTK_MODAL_LIB),Cint,(Ptr{Cvoid},Cint),C_NULL,1)
        end
        isnothing(dialog.failure) || throw(dialog.failure.ex)
        return dialog.result
    finally
        dialog.destroyed || ccall((:gtk_window_destroy,GTK_MODAL_LIB),Cvoid,(Ptr{Cvoid},),window)
        delete!(GTK_MODALS,window)
        controller == C_NULL || delete!(GTK_MODALS,controller)
        foreach(widget -> delete!(GTK_MODAL_ACTIONS,widget),dialog.callbacks)
    end
end
