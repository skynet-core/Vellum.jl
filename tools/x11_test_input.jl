using Xorg_libX11_jll: libX11

"""Send input only to the private X server selected by the test harness."""
function with_test_input(f)
    display = ccall((:XOpenDisplay,libX11),Ptr{Cvoid},(Cstring,),C_NULL)
    display==C_NULL && error("Cannot open the private X server")
    try
        f(display)
    finally
        ccall((:XCloseDisplay,libX11),Cint,(Ptr{Cvoid},),display)
    end
end

"""Move to a fraction of the X11 window or of the private Weston's fullscreen output."""
function move_test_pointer(display,window,position)
    H = Vellum.GLHost
    width,height = H.window_size(window)
    x,y = round.(Int,position.*(width,height))
    destination = if H.backend(window)===:x11
        ccall(H.symbol(window.library,:glfwGetX11Window),Culong,(Ptr{Cvoid},),window.handle)
    else
        ccall((:XDefaultRootWindow,libX11),Culong,(Ptr{Cvoid},),display)
    end
    ccall((:XWarpPointer,libX11),Cint,(Ptr{Cvoid},Culong,Culong,Cint,Cint,Cuint,Cuint,Cint,Cint),
          display,0,destination,0,0,0,0,x,y)
    ccall((:XSync,libX11),Cint,(Ptr{Cvoid},Cint),display,0)
    return destination
end

"""Focus an X11 window or the nested compositor under the private pointer."""
function focus_test_window(display,destination,platform)
    if platform===:wayland
        root,child = Ref{Culong}(0),Ref{Culong}(0)
        root_x,root_y,window_x,window_y = Ref{Cint}(),Ref{Cint}(),Ref{Cint}(),Ref{Cint}()
        mask = Ref{Cuint}()
        ccall((:XQueryPointer,libX11),Cint,(Ptr{Cvoid},Culong,Ref{Culong},Ref{Culong},
              Ref{Cint},Ref{Cint},Ref{Cint},Ref{Cint},Ref{Cuint}),
              display,destination,root,child,root_x,root_y,window_x,window_y,mask)
        destination = child[]
    end
    iszero(destination) && error("The private input window was not found")
    ccall((:XSetInputFocus,libX11),Cint,(Ptr{Cvoid},Culong,Cint,Culong),display,destination,2,0)
end
