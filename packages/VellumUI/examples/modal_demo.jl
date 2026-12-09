# GTK owns native controls; application state and actions remain Julia.
mutable struct ModalDemoState
    name::String
    role::String
end
ModalDemoState() = ModalDemoState("John Doe","user")
const MODAL_GTK = "libgtk-4.so.1"
modal_box(vertical=true) = ccall((:gtk_box_new,MODAL_GTK),Ptr{Cvoid},(Cint,Cint),vertical ? 1 : 0,8)
modal_label(text) = ccall((:gtk_label_new,MODAL_GTK),Ptr{Cvoid},(Cstring,),text)
modal_button(text) = ccall((:gtk_button_new_with_label,MODAL_GTK),Ptr{Cvoid},(Cstring,),text)
modal_append(box,child) = ccall((:gtk_box_append,MODAL_GTK),Cvoid,(Ptr{Cvoid},Ptr{Cvoid}),box,child)
function modal_content()
    box = modal_box()
    ccall((:gtk_widget_set_margin_top,MODAL_GTK),Cvoid,(Ptr{Cvoid},Cint),box,16)
    ccall((:gtk_widget_set_margin_bottom,MODAL_GTK),Cvoid,(Ptr{Cvoid},Cint),box,16)
    ccall((:gtk_widget_set_margin_start,MODAL_GTK),Cvoid,(Ptr{Cvoid},Cint),box,16)
    ccall((:gtk_widget_set_margin_end,MODAL_GTK),Cvoid,(Ptr{Cvoid},Cint),box,16)
    box
end
const MODAL_PROGRESS = Dict{Ptr{Cvoid},Tuple{Ptr{Cvoid},Base.RefValue{Int}}}()
function modal_progress(window::Ptr{Cvoid})::Cint
    item = get(MODAL_PROGRESS,window,nothing)
    isnothing(item) && return 0
    progress, count = item
    count[] += 1
    ccall((:gtk_progress_bar_set_fraction,MODAL_GTK),Cvoid,(Ptr{Cvoid},Cdouble),progress,min(count[]/20,1))
    if count[] >= 20
        delete!(MODAL_PROGRESS,window)
        dialog = get(VellumUI.GTK_MODALS,window,nothing)
        isnothing(dialog) || gtk_modal_finish!(dialog,:saved)
        return 0
    end
    return 1
end
function modal_saving(parent)
    timer = Ref{Cuint}(0)
    window = Ref{Ptr{Cvoid}}(C_NULL)
    try
        gtk_modal_dialog(parent;title="Saving…",dismissible=false) do dialog
            window[] = dialog.window
            box = modal_content()
            modal_append(box,modal_label("Saving…"))
            progress = ccall((:gtk_progress_bar_new,MODAL_GTK),Ptr{Cvoid},())
            modal_append(box,progress)
            MODAL_PROGRESS[dialog.window] = (progress,Ref(0))
            timer[] = ccall((:g_timeout_add,MODAL_GTK),Cuint,(Cuint,Ptr{Cvoid},Ptr{Cvoid}),50,
                @cfunction(modal_progress,Cint,(Ptr{Cvoid},)),dialog.window)
            box
        end
    finally
        if haskey(MODAL_PROGRESS,window[])
            delete!(MODAL_PROGRESS,window[])
            iszero(timer[]) || ccall((:g_source_remove,MODAL_GTK),Cint,(Cuint,),timer[])
        end
    end
end
function modal_for(build,parent;kwargs...)
    isnothing(parent) ? gtk_modal_dialog(build;kwargs...) : gtk_modal_dialog(build,parent;kwargs...)
end
function modal_save(parent)
    modal_for(parent;title="Save?") do dialog
        box = modal_content()
        modal_append(box,modal_label("Save? Are you sure?"))
        row = modal_box(false)
        yes, no = modal_button("Yes Please"),modal_button("No Thanks")
        modal_append(row,yes); modal_append(row,no); modal_append(box,row)
        gtk_modal_on_click!(dialog,yes,d -> begin
            modal_saving(d.window) === :saved && gtk_modal_finish!(d,:saved)
        end)
        gtk_modal_on_click!(dialog,no,d -> gtk_modal_finish!(d))
        box
    end
end
function modal_user(parent,state)
    modal_for(parent;title="Edit User") do dialog
        box = modal_content()
        modal_append(box,modal_label("Name:"))
        entry = ccall((:gtk_entry_new,MODAL_GTK),Ptr{Cvoid},())
        ccall((:gtk_editable_set_text,MODAL_GTK),Cvoid,(Ptr{Cvoid},Cstring),entry,state.name)
        modal_append(box,entry)
        gtk_modal_on_change!(dialog,entry,d -> (state.name = unsafe_string(ccall((:gtk_editable_get_text,MODAL_GTK),Cstring,(Ptr{Cvoid},),entry))))
        modal_append(box,modal_label("Role"))
        roles = ccall((:gtk_combo_box_text_new,MODAL_GTK),Ptr{Cvoid},())
        for role in ("user","admin")
            ccall((:gtk_combo_box_text_append_text,MODAL_GTK),Cvoid,(Ptr{Cvoid},Cstring),roles,role)
        end
        ccall((:gtk_combo_box_set_active,MODAL_GTK),Cvoid,(Ptr{Cvoid},Cint),roles,state.role == "admin" ? 1 : 0)
        modal_append(box,roles)
        gtk_modal_on_change!(dialog,roles,d -> (state.role = ccall((:gtk_combo_box_get_active,MODAL_GTK),Cint,(Ptr{Cvoid},),roles) == 1 ? "admin" : "user"))
        row = modal_box(false)
        save, cancel = modal_button("Save"),modal_button("Cancel")
        modal_append(row,save); modal_append(row,cancel); modal_append(box,row)
        gtk_modal_on_click!(dialog,save,d -> begin
            state.name = unsafe_string(ccall((:gtk_editable_get_text,MODAL_GTK),Cstring,(Ptr{Cvoid},),entry))
            state.role = ccall((:gtk_combo_box_get_active,MODAL_GTK),Cint,(Ptr{Cvoid},),roles) == 1 ? "admin" : "user"
            modal_save(d.window) === :saved && gtk_modal_finish!(d,:saved)
        end)
        gtk_modal_on_click!(dialog,cancel,d -> gtk_modal_finish!(d))
        box
    end
end
function modal_demo_page(state=ModalDemoState())
    Page(:modals,"Modals",
         Button(:modal_user,"Open User Modal"; command=_ -> modal_user(nothing,state)),
         Button(:modal_save,"Open Save Modal"; command=_ -> modal_save(nothing)),
         Label(:modal_help,"Click one of the buttons to open a modal."))
end
