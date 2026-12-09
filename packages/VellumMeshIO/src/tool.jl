"""
    MeshTool(; limits=MeshLimits())
    MeshTool(renderer; camera=nothing, size=(256,192), limits=MeshLimits())

An asset document with an optional 3D viewport. The original imported asset is
available as `tool.asset` for editing or export. The zero-argument constructor
runs headless. Loading Vellum and VellumScene3D enables SceneCPU and SceneVulkan.
The host serializes document commands and calls `close(tool)` on its owner thread.
"""
mutable struct MeshTool{V}
    viewport::V
    limits::MeshLimits
    asset::Union{Nothing,AbstractMeshAsset}
    selection::Union{Nothing,NamedTuple}
    closed::Bool
end

MeshTool(; limits::MeshLimits=MeshLimits()) = MeshTool(nothing, limits, nothing, nothing, false)

function MeshTool(renderer; kwargs...)
    throw(ArgumentError("a mesh viewport requires VellumScene3D and a supported scene renderer"))
end

"""Return enabled commands for this document. An ordinary 2D canvas has no mesh commands."""
meshcommands(context) = ()
function meshcommands(tool::MeshTool)
    tool.closed && return ()
    isnothing(tool.asset) && return (:import,)
    return (:import, :export, viewport_commands(tool.viewport, tool.asset)...)
end
viewport_commands(::Nothing, asset) = ()
clear_preview!(::Nothing) = nothing

function require_command(tool, command)
    command in meshcommands(tool) || throw(ArgumentError("mesh command $command is unavailable in this document"))
end

"""Import from a path or a caller-owned stream. A failed import preserves the document and its preview."""
function importmesh!(tool::MeshTool, source; kwargs...)
    require_command(tool, :import)
    candidate = readmesh(source; kwargs..., limits=tool.limits)
    clear_preview!(tool.viewport)
    tool.selection = nothing
    tool.asset = candidate
    return candidate
end

"""Export the original asset with writemesh's format and loss policy. Path replacement is atomic."""
function exportmesh!(tool::MeshTool, path::AbstractString; kwargs...)
    require_command(tool, :export)
    return writemesh(path, tool.asset; kwargs..., limits=tool.limits)
end

"""
Encode and validate the complete document before writing to the caller's streams.
A destination I/O failure can leave a partial write. Streams remain caller-owned.
"""
function exportmesh!(tool::MeshTool, io::IO; material_io=nothing, kwargs...)
    require_command(tool, :export)
    io === material_io && throw(ArgumentError("OBJ and MTL require distinct output streams"))
    staged = IOBuffer()
    mtl = isnothing(material_io) ? nothing : IOBuffer()
    writemesh(staged, tool.asset; kwargs..., material_io=mtl, limits=tool.limits)
    function publish(destination, buffer)
        bytes = take!(buffer)
        write(destination, bytes) == length(bytes) || throw(EOFError())
    end
    isnothing(mtl) || publish(material_io, mtl)
    publish(io, staged)
    return nothing
end

"""Render the current source into a new pickable preview. Pass allow_loss=true to permit a flat geometry preview."""
previewmesh!(tool::MeshTool; kwargs...) = require_command(tool, :preview)

"""Select the visible object at a zero-based physical preview pixel. Background clears the selection."""
pickmesh!(tool::MeshTool, x::Integer, y::Integer) = require_command(tool, :pick)

"""Mount a retained desktop editor for a mesh tool. Load VellumUI and call VellumUI.run_window(editor)."""
function mount_mesh_editor end

function Base.close(tool::MeshTool)
    tool.closed && return nothing
    clear_preview!(tool.viewport)
    tool.asset = tool.selection = nothing
    tool.closed = true
    return nothing
end
