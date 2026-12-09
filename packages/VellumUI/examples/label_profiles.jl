using VellumUI
import Vellum

"""Create the controls for one independently keyed label profile."""
function label_profile(name; text, copies, ink)
    View(name) do key
        (TextField(key(:text); text),
         NumberStepper(key, :copies, 1:99; value=copies),
         RGBPicker(key, :ink; value=ink))
    end
end

"""Mount two reusable label profiles and a live summary workspace."""
function label_profiles(; extra_pages=())
    address = label_profile(:address; text="Ada Lovelace", copies=2, ink=(32, 76, 125))
    inventory = label_profile(:inventory; text="Warehouse A", copies=5, ink=(140, 56, 36))
    function profile_page(key, title, profile)
        caption_keys = (viewkey(profile, :text), viewkey(profile, :copies, :field),
                        viewkey(profile, :copies, :increment), viewkey(profile, :ink, :red),
                        viewkey(profile, :ink, :green), viewkey(profile, :ink, :blue),
                        viewkey(profile, :ink, :swatch))
        captions = NamedTuple{caption_keys}(("Label text", "Copies", "", "Ink red", "Ink green", "Ink blue", "Ink preview"))
        Page(key, title, profile; captions)
    end
    summary = Page(:summary, "Summary",
        Label(:address_summary, (viewkey(address, :text), viewkey(address, :copies, :field)),
              (text, count) -> string(text, " · ", count, " copies")),
        Label(:inventory_summary, (viewkey(inventory, :text), viewkey(inventory, :copies, :field)),
              (text, count) -> string(text, " · ", count, " copies"));
        description="Changes on each profile page appear here.",
        captions=(address_summary="Address labels", inventory_summary="Inventory labels"))
    return mount(profile_page(:address_page, "Address", address),
                 profile_page(:inventory_page, "Inventory", inventory), summary, extra_pages...;
                 title="Label profiles", size=(900, 840))
end

if abspath(PROGRAM_FILE) == @__FILE__
    length(ARGS) <= 2 || error("Usage: label_profiles.jl [output.html] [renderer]")
    panel = label_profiles()
    try
        if isempty(ARGS)
            run_window(panel)
        else
            target = length(ARGS) == 2 ? Symbol(ARGS[2]) : :webgl2
            Vellum.savehtml(ARGS[1], panel; target)
        end
    finally
        close(panel)
    end
end
