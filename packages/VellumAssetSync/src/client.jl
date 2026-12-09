function open_client(input::IO,output::IO;session::Integer)
    check(0<session<=typemax(UInt128),"invalid client session")
    AssetClient(UInt128(session),input,output,0,Dict{UInt64,AssetClientRequest}(),
                false,ReentrantLock(),ReentrantLock())
end
function start_asset_request!(client::AssetClient,tag,body)
    lock(client.guard) do
        check(!client.closed && client.next_request<typemax(UInt64),"asset client closed/exhausted")
        check(tag in (1,3,5,8),"asset client request type")
        control=tag in (5,8)
        check(!any(r->(r.tag in (5,8))==control,values(client.pending)),"asset client request busy")
        request=client.next_request+UInt64(1);client.next_request=request
        client.pending[request]=AssetClientRequest(tag,nothing)
        try
            write(client.output,asset_envelope(tag,client.session,request,body));flush(client.output)
        catch
            client.closed=true # No retry/replay after uncertain transport completion.
            rethrow()
        end
        request
    end
end
function complete_asset_request!(client::AssetClient,request)
    while true
        result=lock(client.guard) do
            check(!client.closed && haskey(client.pending,request),"asset client closed/unknown request")
            rec=client.pending[request]
            if rec.response!==nothing
                delete!(client.pending,request)
                rec.response
            else
                nothing
            end
        end
        if result!==nothing
            if result[1]==7
                io=IOBuffer(result[2]);code=asset_get(io,UInt16)
                check(eof(io) && code in 1:7,"asset ERROR malformed")
                throw(ArgumentError("wire: asset service error code $code"))
            end
            return result
        end
        lock(client.input_guard) do
            ready=lock(client.guard) do
                client.closed || !haskey(client.pending,request) || client.pending[request].response!==nothing
            end
            ready && return
            try
                tag,session,id,bytes=read_asset_message(client.input)
                lock(client.guard) do
                    check(!client.closed && session==client.session && haskey(client.pending,id),
                          "unsolicited asset response identity")
                    rec=client.pending[id]
                    check(rec.response===nothing,"duplicate asset response")
                    check(tag==7 || tag==(rec.tag==1 ? 2 : rec.tag==3 ? 4 : 6),"unexpected asset response type")
                    rec.response=(tag,bytes)
                end
            catch
                lock(client.guard) do
                    client.closed=true
                end
                rethrow()
            end
        end
    end
end
function asset_request!(client::AssetClient,tag,body)
    complete_asset_request!(client,start_asset_request!(client,tag,body))
end
function close_client(client::AssetClient)
    lock(client.guard) do
        client.closed=true
    end
    nothing
end
function import_asset!(s::RasterAssetStore,client::AssetClient,b::AssetBinding;cancelled=()->false)
    lease=UInt64(0)
    try
        _,response=asset_request!(client,1,asset_body(io->binding_write(io,b)))
        io=IOBuffer(response);lease=asset_get(io,UInt64)
        check(lease>0,"invalid OPEN transfer lease")
        n=asset_get(io,UInt32);manifest=asset_bytes(io,n,2*1024^2+64)
        check(eof(io),"MANIFEST exact boundary")
        fetch=function(index,digest,length)
            cancelled() && throw(InterruptException())
            _,response=asset_request!(client,3,asset_body() do out
                asset_put(out,lease);asset_put(out,UInt32(index))
            end)
            io=IOBuffer(response)
            check(asset_get(io,UInt64)==lease && asset_get(io,UInt32)==index &&
                  asset_digest(io)==digest && asset_get(io,UInt32)==length,"TILE response binding")
            pixels=asset_bytes(io,length,262144);check(eof(io),"TILE exact boundary")
            pixels
        end
        import_asset_tiles!(s,b,manifest,fetch;cancelled)
    finally
        if lease>0 && !client.closed
            _,response=asset_request!(client,5,asset_body(io->asset_put(io,lease)))
            io=IOBuffer(response)
            check(asset_get(io,UInt64)==lease && eof(io),"RELEASED lease/boundary")
        end
    end
end
