"""Locate X11 Compose data before opening a native keyboard connection."""
function _configure_x11_locale!()
    (Sys.islinux() || Sys.isfreebsd()) || return
    isempty(get(ENV, "XLOCALEDIR", "")) || return

    # Relocated libxkbcommon builds can retain their build-time locale path.
    # Prefer installed desktop data, then try the loaded libX11's own prefix.
    desktop_dirs = split(get(ENV, "XDG_DATA_DIRS", ""), ':'; keepempty=false)
    lib_dirs = (joinpath(dirname(dirname(lib)), "share") for lib in Libdl.dllist()
                if startswith(basename(lib), "libX11.so"))
    for share in Iterators.flatten((desktop_dirs, ("/usr/local/share", "/usr/share"), lib_dirs))
        isabspath(share) || continue
        dir = joinpath(share, "X11", "locale")
        if isfile(joinpath(dir, "compose.dir")) && isfile(joinpath(dir, "en_US.UTF-8", "Compose"))
            # Seats may create their compose table after the window is open.
            ENV["XLOCALEDIR"] = dir
            return
        end
    end
    return
end
