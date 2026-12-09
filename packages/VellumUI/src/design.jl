"""A reusable, palette-independent recipe for UI surfaces."""
abstract type AbstractDesign end
"""The original rectangular control design."""
struct ClassicDesign <: AbstractDesign end
"""Rounded, highlighted surfaces inspired by glass."""
struct LiquidGlassDesign <: AbstractDesign end

"""Return `(radius, inset, highlight, fill_opacity)` for a surface role (`:window`, `:panel`, or `:control`).
Applications can implement this method for their own `AbstractDesign` subtype."""
surface_recipe(::ClassicDesign, role::Symbol) = (radius=0.0, inset=0.0, highlight=0.0, fill_opacity=1.0)
surface_recipe(::LiquidGlassDesign, role::Symbol) = (radius=role === :window ? 14.0 : role === :panel ? 10.0 : 8.0, inset=1.0, highlight=role === :window ? 0.07 : role === :panel ? 0.12 : 0.22, fill_opacity=0.84)

function design_surface!(edit, design::AbstractDesign, rect, fill; role=:control)
    x,y,w,h = rect
    r = surface_recipe(design,role)
    if r.radius == 0 && r.inset == 0 && r.highlight == 0 && r.fill_opacity == 1
        return Vellum.rectangle!(edit,x,y,w,h;fill)
    end
    inset = clamp(r.inset,0,min(w,h)/2)
    x,y,w,h = x+inset,y+inset,max(0,w-2inset),max(0,h-2inset)
    radius = clamp(r.radius,0,min(w,h)/2)
    color = fill.color
    red,green,blue,alpha = color.channels
    base_alpha = alpha * clamp(r.fill_opacity,0,1)
    glossy = r.highlight > 0 && w > 2 && h > 2
    if glossy
        shine = clamp(r.highlight,0,1)
        function combined(tr,tg,tb,ta)
            out = ta + base_alpha*(1-ta)
            out == 0 && return Vellum.Color(0,0,0,0;space=color.space)
            weight = base_alpha*(1-ta)
            Vellum.Color((tr*ta+red*weight)/out,(tg*ta+green*weight)/out,
                         (tb*ta+blue*weight)/out,out;space=color.space)
        end
        fill = Vellum.LinearGradient((x,y),(x+w*0.25,y+h),(
            Vellum.GradientStop(0,combined(1,1,1,min(1,shine*3))),
            Vellum.GradientStop(0.42,combined(0.83,0.92,1,shine*0.20)),
            Vellum.GradientStop(1,combined(0.16,0.32,0.48,min(1,shine*1.35)))))
    else
        fill = Vellum.Solid(Vellum.Color(red,green,blue,base_alpha;space=color.space))
    end
    if radius == 0
        Vellum.rectangle!(edit,x,y,w,h;fill)
    else
        Vellum.rounded_rect!(edit,x,y,w,h,radius;fill)
    end
    if glossy
        rim = Vellum.Solid(1,1,1,min(1,shine*2.5))
        Vellum.with_state(edit;stroke=rim,stroke_style=Vellum.StrokeStyle(width=1)) do e
            Vellum.lower!(e,Vellum.rounded_rect_path(x+0.5,y+0.5,w-1,h-1,max(0,radius-0.5));mode=:stroke)
        end
    end
end

export AbstractDesign, ClassicDesign, LiquidGlassDesign, surface_recipe, design!

"""Flatten the three surface recipes in window, panel, control order for portable hosts."""
function design_recipe_values(design::AbstractDesign)
    recipes = map(role -> surface_recipe(design,role), (:window,:panel,:control))
    values = Tuple(v for r in recipes for v in (r.radius,r.inset,r.highlight,r.fill_opacity))
    all(isfinite,values) && all(r -> r.radius >= 0 && r.inset >= 0 && 0 <= r.highlight <= 1 && 0 <= r.fill_opacity <= 1,recipes) || throw(ArgumentError("invalid surface recipe"))
    return values
end
