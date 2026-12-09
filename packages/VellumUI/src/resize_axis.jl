"""The single scalar expression used for both native and browser window resizing."""
const RESIZE_AXIS_EXPRESSIONS = (
    (:min,(:max,(:+, :lo,(:*, :delta,:leading)),:lower),(:-, :hi,:minimum)),
    (:max,(:min,(:+, :hi,(:*, :delta,:trailing)),:upper),(:+, :lo,:minimum)))
const RESIZE_AXIS_PARAMETERS = (:lo,:hi,:delta,:minimum,:lower,:upper,:leading,:trailing)

resize_axis_julia(x::Symbol) = x
resize_axis_julia(x::Tuple) = Expr(:call,x[1],map(resize_axis_julia,x[2:end])...)
@eval function resize_axis(lo,hi,delta,minimum,lower,upper,leading,trailing)
    return ($(resize_axis_julia(RESIZE_AXIS_EXPRESSIONS[1])), $(resize_axis_julia(RESIZE_AXIS_EXPRESSIONS[2])))
end

resize_axis_js(x::Symbol) = String(x)
function resize_axis_js(x::Tuple)
    op,a,b = x
    left,right = resize_axis_js(a),resize_axis_js(b)
    return op in (:min,:max) ? "Math.$op($left,$right)" : "($left$op$right)"
end
const RESIZE_AXIS_JS = "(("*join(string.(RESIZE_AXIS_PARAMETERS),",")*")=>[" *
    join(resize_axis_js.(RESIZE_AXIS_EXPRESSIONS),",") * "])"

resize_axis_wat(x::Symbol) = "(local.get \$" * String(x) * ")"
function resize_axis_wat(x::Tuple)
    op,a,b = x
    name = op === :+ ? "add" : op === :- ? "sub" : op === :* ? "mul" : String(op)
    return "(f64.$name " * resize_axis_wat(a) * " " * resize_axis_wat(b) * ")"
end
"""Compile the same resize-axis expression into a standalone, DOM-free Wasm function."""
function resize_axis_wasm()
    params = join(("(param \$" * String(p) * " f64)" for p in RESIZE_AXIS_PARAMETERS)," ")
    wat = "(module (func (export \"resize_axis\") " * params * " (result f64 f64) " *
          join(resize_axis_wat.(RESIZE_AXIS_EXPRESSIONS)," ") * "))"
    return Vellum._wat2wasm(wat)
end
