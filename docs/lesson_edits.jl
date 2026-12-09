"""One source parameter to change in each lesson's notebook and playground acceptance checks."""
const lesson_edits = Dict(
    "candlesticks" => ("symbol = \"BTCUSDT\"" => "symbol = \"ETHUSDT\""),
    "glass_controls" => ("initial = (1,0,:idle,0)" => "initial = (3,0,:idle,0)"),
    "glass_market" => ("label!(g,f,\"64,284\"" => "label!(g,f,\"65,284\""),
    "liquid_glass" => ("defaults = (spatial=true,volume=3)" => "defaults = (spatial=true,volume=4)"),
    "mesh_interchange" => ("separation = 0.75" => "separation = 1.0"),
    "mesh_paint" => ("palette = :lagoon" => "palette = :ember"),
    "mesh_print" => ("stand_width = 64.0" => "stand_width = 42.0"),
    "route" => ("route_y = 32" => "route_y = 64"),
    "signal_desk" => ("(23,42,35,63,52,81,73)" => "(23,42,35,63,52,81,79)"),
    "surface_plot" => ("angles = [20," => "angles = [25,"),
    "touch_controls" => ("for level in (3,1,2,4,5)" => "for level in (5,1,2,3,4)"),
    "ui_demo" => ("entered_name = \"Mira\"" => "entered_name = \"Zoë\""),
    "vellum_foundations" => ("beacon_height = 56" => "beacon_height = 104"),
)

"""Apply the lesson's parameter edit once and fail if the fixture no longer identifies one parameter."""
function edit_lesson(name, source)
    edit = lesson_edits[name]
    length(findall(first(edit),source)) == 1 || error("Expected one occurrence of $(first(edit)) in $name")
    return replace(source,edit)
end
