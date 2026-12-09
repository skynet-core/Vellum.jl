module VellumMeshUIExt

import Vellum as V
import VellumUI as UI
import VellumMeshIO as M

"""A host-owned path field, command strip, status and optional pickable raster on one retained canvas."""
mutable struct MeshEditor{T}
    tool::T
    panel::UI.Panel
    allow_loss::Bool
    pressed::Union{Nothing,Symbol}
    status::String
    message::UInt64
    preview::UInt64
    image::Union{Nothing,V.ImageData}
    image_ref::Union{Nothing,V.ResourceRef}
    commands::Tuple
end

buttons(editor) = isnothing(editor.tool.viewport) ? (:import,:export,:loss) : (:import,:export,:preview,:loss)
enabled(editor,key) = key === :loss || key in M.meshcommands(editor.tool)
inside((left,top,width,height),x,y) = left <= x < left+width && top <= y < top+height

"""Lay out the path field and public buttons in the existing command strip."""
function control_bounds(tool,size,key)
    row = UI.row_bounds(size,1,1)
    key === :path && return row
    x,y,w,h = row
    toolbar_top = y+h+min(6,y)
    room = max(0,size[2]-toolbar_top-y)
    bh = min(36,room/3)
    gap = min(6,w/32,room/32)
    keys = isnothing(tool.viewport) ? (:import,:export,:loss) : (:import,:export,:preview,:loss)
    index = findfirst(==(key),keys)
    isnothing(index) && throw(KeyError(key))
    bw = (w-gap*(length(keys)-1))/length(keys)
    return (x+(index-1)*(bw+gap),toolbar_top,bw,bh)
end

"""Logical rectangles shared by public controls, status and viewport."""
function UI.bounds(editor::MeshEditor,key::Symbol)
    key in (:path,buttons(editor)...) && return UI.bounds(editor.panel,key)
    x,y,w,h = UI.bounds(editor.panel,:path)
    toolbar_top = y+h+min(6,y)
    room = max(0,editor.panel.size[2]-toolbar_top-y)
    bh = min(36,room/3)
    gap = min(6,w/32,room/32)
    message_top = toolbar_top+bh+gap
    mh = min(34,bh)
    key === :status && return (x,message_top,w,mh)
    key === :viewport && !isnothing(editor.tool.viewport) || throw(KeyError(key))
    top = message_top+mh+gap
    sw,sh = editor.tool.viewport.size
    scale = max(0,min(w/sw,(editor.panel.size[2]-y-top)/sh))
    return (x+(w-scale*sw)/2,top,scale*sw,scale*sh)
end

struct EditorPaint
    editor::MeshEditor
    part::Symbol
    image::Union{Nothing,V.ResourceRef}
end

function caption!(edit,font,text,(x,y,w,h),fill)
    min(w,h)>0 || return
    px = min(15,h*0.46)
    V.with_state(edit;font,font_size=px,fill) do line
        V.clip(line,V.rectangle_path(x,y,w,h))
        V.capture_text!(line,text,(x+min(8,w/10),y+h/2+px/3))
    end
end

function V.lower!(edit::V.CanvasEdit,paint::EditorPaint)
    ed = paint.editor
    return V.with_group(edit) do group
        if paint.part === :status
            rect = UI.bounds(ed,:status)
            min(rect[3:4]...) > 0 || return
            V.rectangle!(group,rect...;fill=V.Solid(0.94,0.95,0.96))
            caption!(group,ed.panel.font,ed.status,rect,V.Solid(0.09,0.14,0.16))
        elseif !isnothing(ed.tool.viewport)
            rect = UI.bounds(ed,:viewport)
            min(rect[3:4]...) > 0 || return
            if isnothing(paint.image)
                V.rectangle!(group,rect...;fill=V.Solid(17/255,24/255,39/255))
            else
                V.draw_image!(group,paint.image,rect)
            end
        end
    end
end

"""Update only changed nodes, keeping one raster revision alive in the current UI frame."""
function sync!(ed,status=ed.status;layout=false)
    image = isnothing(ed.tool.viewport) ? nothing : ed.tool.viewport.image
    commands = M.meshcommands(ed.tool)
    changed = false
    for key in buttons(ed)
        changed = UI.set_enabled!(ed.panel,key,key === :loss || key in commands) || changed
    end
    message = layout || status != ed.status
    raster = layout || image !== ed.image
    message || raster || return changed
    ed.status = status
    ref = V.transaction!(ed.panel.canvas) do edit
        message && V.replace_node!(edit,ed.message,EditorPaint(ed,:status,nothing))
        ref = ed.image_ref
        if raster
            if image !== ed.image
                ref = isnothing(image) ? nothing : V.resource!(edit,:image,image)
            end
            V.replace_node!(edit,ed.preview,EditorPaint(ed,:viewport,ref))
            ref != ed.image_ref && !isnothing(ed.image_ref) && V.release_resource!(edit,ed.image_ref)
        end
        ref
    end
    ed.image,ed.image_ref,ed.commands = image,ref,commands
    V.invalidate!(ed.panel.view)
    return true
end

"""
    mount_mesh_editor(tool; path="", size=(560,400), kwargs...)

Mount the path field and commands. Edit the field, click Import, enter an output
path and click Export. Preview and click geometry to inspect object ID and depth.
Allow loss explicitly permits flattened previews and lossy exports. Enter imports,
F5 previews, F6 toggles Allow loss and Ctrl/Cmd+S exports. Closing the editor leaves the supplied tool
owned by its caller. Extra keywords are passed to VellumUI.mount.
"""
function M.mount_mesh_editor(tool::M.MeshTool; path="",size=(560,400),kwargs...)
    tool.closed && throw(ArgumentError("the mesh tool is closed"))
    holder = Ref{Any}(nothing)
    keys = isnothing(tool.viewport) ? (:import,:export,:loss) : (:import,:export,:preview,:loss)
    controls = [UI.Button(key,key === :loss ? "Allow loss: off" : uppercasefirst(String(key));
                          enabled=key === :loss || key in M.meshcommands(tool),
                          command=_ -> activate!(holder[],key)) for key in keys]
    panel = UI.mount(UI.TextField(:path;text=path),controls...;size,
                     layout=(key,dimensions)->control_bounds(tool,dimensions,key),kwargs...)
    try
        empty_id = UInt64(0)
        ed = MeshEditor(tool,panel,false,nothing,"Enter a mesh file path above.",
                        empty_id,empty_id,nothing,nothing,M.meshcommands(tool))
        holder[] = ed
        ed.message,ed.preview = V.transaction!(panel.canvas) do edit
            map(part -> V.draw(edit,EditorPaint(ed,part,nothing)),(:status,:viewport))
        end
        sync!(ed)
        UI.focus!(panel,:path)
        return ed
    catch
        close(panel)
        rethrow()
    end
end

M.meshcommands(ed::MeshEditor) = ed.panel.closed ? () : M.meshcommands(ed.tool)
Base.close(ed::MeshEditor) = close(ed.panel)
function UI.run_window(ed::MeshEditor;title="Mesh assets",kwargs...)
    return UI.with_standalone_panel(ed.panel) do
        sync!(ed)
        UI.run_panel_window(ed.panel,ed;title,kwargs...)
    end
end
UI.input_text!(ed::MeshEditor,text::AbstractString) = UI.input_text!(ed.panel,text)

source_name(source) = source isa AbstractString ? basename(source) : "stream"

function M.importmesh!(ed::MeshEditor,source;kwargs...)
    UI.require_open(ed.panel)
    asset = M.importmesh!(ed.tool,source;kwargs...)
    sync!(ed,"Imported "*source_name(source)*".")
    return asset
end

function M.exportmesh!(ed::MeshEditor,source;allow_loss=ed.allow_loss,kwargs...)
    UI.require_open(ed.panel)
    result = M.exportmesh!(ed.tool,source;allow_loss,kwargs...)
    sync!(ed,"Exported "*source_name(source)*".")
    return result
end

function M.previewmesh!(ed::MeshEditor;allow_loss=ed.allow_loss,kwargs...)
    UI.require_open(ed.panel)
    result = M.previewmesh!(ed.tool;allow_loss,kwargs...)
    sync!(ed,"Preview ready. Click an object to pick it.")
    return result
end

function M.pickmesh!(ed::MeshEditor,x::Integer,y::Integer)
    UI.require_open(ed.panel)
    hit = M.pickmesh!(ed.tool,x,y)
    sync!(ed,isnothing(hit) ? "Background." : "Object $(hit.id), depth $(round(hit.depth;sigdigits=5)).")
    return hit
end

function Base.resize!(ed::MeshEditor,size::Tuple{Real,Real})
    resize!(ed.panel,size) || return false
    return sync!(ed;layout=true)
end

function activate!(ed,key)
    enabled(ed,key) || return false
    if key === :loss
        ed.allow_loss = !ed.allow_loss
        UI.set_caption!(ed.panel,:loss,ed.allow_loss ? "Allow loss: on" : "Allow loss: off")
        msg = ed.allow_loss ? "Lossy export and flat preview allowed." : "Full-fidelity export and preview required."
        return sync!(ed,msg)
    end
    path = UI.value(ed.panel,:path)
    try
        if key === :import
            M.importmesh!(ed,path)
        elseif key === :export
            M.exportmesh!(ed,path)
        elseif key === :preview
            M.previewmesh!(ed)
        end
        return true
    catch err
        err isa Union{InterruptException,OutOfMemoryError,StackOverflowError} && rethrow()
        return sync!(ed,replace(sprint(showerror,err),r"[\r\n\t]+" => " "))
    end
end

function UI.key!(ed::MeshEditor,key::Symbol)
    UI.require_open(ed.panel)
    key === :enter && UI.focused(ed.panel) === :path && return UI.activate!(ed.panel,:import)
    key === :save && return UI.activate!(ed.panel,:export)
    key === :preview && return haskey(ed.panel.rows,:preview) && UI.activate!(ed.panel,:preview)
    key === :toggle_loss && return UI.activate!(ed.panel,:loss)
    return UI.key!(ed.panel,key)
end

function UI.pointer!(ed::MeshEditor,phase::Symbol,x::Real,y::Real)
    UI.require_open(ed.panel)
    if phase === :down
        ed.pressed = :pick in M.meshcommands(ed.tool) && inside(UI.bounds(ed,:viewport),x,y) ? :viewport : nothing
        ed.pressed === :viewport && return false
    elseif phase in (:cancel,:up) && ed.pressed === :viewport
        ed.pressed = nothing
        phase === :up && inside(UI.bounds(ed,:viewport),x,y) || return false
        left,top,w,h = UI.bounds(ed,:viewport)
        sw,sh = ed.tool.viewport.size
        previous = ed.tool.selection
        hit = M.pickmesh!(ed,floor(Int,(x-left)*sw/w),floor(Int,(y-top)*sh/h))
        return hit != previous
    end
    return UI.pointer!(ed.panel,phase,x,y)
end

function UI.blur_window!(ed::MeshEditor)
    UI.pointer!(ed,:cancel,0,0)
    UI.blur_window!(ed.panel)
end

const COMMAND_KEYS = Dict(257=>:enter,294=>:preview,295=>:toggle_loss)

function UI.native_inputs!(ed::MeshEditor,window,events,position)
    for event in events
        kind,args = event
        if kind === :glfwSetCursorPosCallback
            position[] = args
            UI.pointer!(ed,:move,args...)
        elseif kind === :glfwSetMouseButtonCallback
            button,action,_ = args
            button == 0 && UI.pointer!(ed,iszero(action) ? :up : :down,position[]...)
        elseif kind === :glfwSetWindowSizeCallback
            minimum(args) > 0 && resize!(ed,args)
        elseif kind === :glfwSetWindowFocusCallback && iszero(only(args))
            UI.blur_window!(ed)
        elseif kind === :glfwSetKeyCallback
            key,_,action,mods = args
            shortcut = if iszero(mods)
                get(COMMAND_KEYS,key,nothing)
            elseif key == 83 && mods == (Sys.isapple() ? 8 : 2)
                :save
            end
            if isnothing(shortcut)
                UI.native_inputs!(ed.panel,window,(event,),position)
            elseif action == 1
                UI.key!(ed,shortcut)
            end
        else
            UI.native_inputs!(ed.panel,window,(event,),position)
        end
    end
    return nothing
end

end
