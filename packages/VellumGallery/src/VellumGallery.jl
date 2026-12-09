"""
    VellumGallery

Export named scene galleries and standalone browser apps with pointer and
keyboard controls. Scene rendering reuses Vellum's portable replay module.
"""
module VellumGallery

import Vellum
using Vellum: InteractiveDrawing, feedback_action, savehtml, wasm_module

export InteractiveDrawing, feedback_action, savehtml, wasm_module

"""Gallery selection, browser controls and animation scheduling."""
module Engine
import ..Vellum
include("engine.jl")
end

"""
    __init__()

Select the packaged gallery host for browser exports.
"""
__init__() = Vellum._register_gallery_engine!(Engine)

end
