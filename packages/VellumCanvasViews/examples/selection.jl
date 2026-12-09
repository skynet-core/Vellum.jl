module SelectionExample
using Vellum

"""Host-owned selection for a canvas of top-level shapes."""
mutable struct Editor
    canvas::Canvas
    selection::Union{Nothing,UInt64}
end

"""Create a canvas and return its editor and the two selectable node IDs."""
function example_editor()
    canvas = Canvas(size=(22,12))
    nodes = transaction!(canvas) do edit
        left = rectangle!(edit,2,2,8,8;fill=Solid(1,1,1))
        right = rectangle!(edit,12,2,8,8;fill=Solid(1,0,0))
        (left,right)
    end
    return Editor(canvas,nothing),nodes
end

"""Select a visible node by its stable ID. Clear selection for a missing ID."""
function select_node!(editor::Editor,id::Integer)
    found = any(node -> node.id==id,snapshot(editor.canvas).nodes)
    editor.selection = found ? UInt64(id) : nothing
end

"""Apply a color to the selected node in the current transaction."""
function recolor_selected!(edit,editor::Editor,color)
    isnothing(editor.selection) && return nothing
    Vellum.update_node!(edit,editor.selection;fill=color)
end

"""Select the right shape, recolor it through a view ticket, and export the result."""
function run_editor(views,path)
    editor,nodes = example_editor()
    select_node!(editor,last(nodes))
    view = views.CanvasView(editor.canvas)
    try
        work = views.request_work!(view,0;
            animate=(edit,time)->recolor_selected!(edit,editor,Solid(0,0,1)))
        views.complete!(view,work)
        savepng(path,views.take_ready!(view).frame)
    finally
        close(view)
    end
end

end

if abspath(PROGRAM_FILE)==@__FILE__
    import VellumCanvasViews
    SelectionExample.run_editor(VellumCanvasViews,only(ARGS))
end
