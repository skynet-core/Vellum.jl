"""Optional 3MF Core single-model geometry codec."""
module Vellum3MFExt
import VellumMeshIO as M
import EzXML as X
import ZipArchives as Z

const CORE = "http://schemas.microsoft.com/3dmanufacturing/core/2015/02"
const RELS = "http://schemas.openxmlformats.org/package/2006/relationships"
const TYPES = "http://schemas.openxmlformats.org/package/2006/content-types"
const ROOT_MODEL = "http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"
const CONTENT = "application/vnd.ms-package.3dmanufacturing-3dmodel+xml"
const REL_CONTENT = "application/vnd.openxmlformats-package.relationships+xml"
const PRODUCTION = "http://schemas.microsoft.com/3dmanufacturing/production/2015/06"
const PRODUCTION_UUID = "{" * PRODUCTION * "}UUID"
const XML = "http://www.w3.org/XML/1998/namespace"

include("threemf/package.jl")
include("threemf/model.jl")
include("threemf/write.jl")
end
