"""Return a complete VTRA record with the supplied bounded body bytes."""
function asset_envelope(tag,session,request,body)
    io=IOBuffer()
    write_asset_header(io,tag,session,request,length(body))
    write(io,body)
    take!(io)
end

"""Read one bounded VTRA message, validating its envelope before the body."""
function read_asset_message(io;offline=false)
    tag,session,request,n=read_asset_header(io;offline)
    (tag,session,request,asset_bytes(io,n,asset_message_cap(tag)-VTRA_HEADER))
end
asset_error(session,request,code)=asset_envelope(7,session,request,asset_body(io->asset_put(io,UInt16(code))))
