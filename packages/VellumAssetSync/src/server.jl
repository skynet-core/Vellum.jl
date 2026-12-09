function open_service(s::RasterAssetStore;session::Integer,namespaces)
    check(0<session<=typemax(UInt128),"invalid host asset session")
    check(0<length(namespaces)<=s.limits.revisions && all(n->0<n<=typemax(UInt128),namespaces),
          "invalid host namespace authority")
    allowed=Set(UInt128.(namespaces))
    lock(s.guard) do
        store_open(s)
        check(s.sessions<s.limits.sessions,"asset session limit")
        result=AssetService(s,UInt128(session),allowed,0,0,Dict{UInt64,AssetPublication}(),
                            0,nothing,false,false,ReentrantLock())
        s.sessions+=1
        result
    end
end
function close_service(service::AssetService)
    pins=lock(service.guard) do
        service.closed && return AssetPublication[]
        service.closed=true
        service.cancellation===nothing || (service.cancellation[]=true)
        pins=collect(values(service.leases));empty!(service.leases)
        lock(service.store.guard) do
            service.store.sessions-=1
            service.store.transfers-=length(pins)
        end
        pins
    end
    foreach(close,pins)
    drain_asset_store(service.store)
end
function service_admit(service,tag,session,request)
    lock(service.guard) do
        check(!service.closed && session==service.session,"asset session closed/mismatch")
        check(request>service.last_request,"asset request replay/order")
        check(tag in (1,3,5,8),"unexpected asset service response")
        control=tag in (5,8)
        check(control ? !service.control : service.data_request==0,"asset request busy")
        token=Threads.Atomic{Bool}(false)
        service.last_request=request
        if control
            service.control=true
        else
            service.data_request=request;service.cancellation=token
        end
        token
    end
end
function service_finish(service,tag)
    lock(service.guard) do
        if tag in (5,8)
            service.control=false
        else
            service.data_request=0;service.cancellation=nothing
        end
    end
end
function service_response(service,tag,request,body,token;cancelled=()->false)
    s=service.store;io=IOBuffer(body)
    stop=()->token[] || cancelled()
    pin=nothing;read_admitted=false
    try
        if tag==1
            b=binding_read(io);check(eof(io),"OPEN exact boundary")
            check(b.descriptor.namespace in service.namespaces,"asset namespace outside host authority")
            stop() && return (asset_error(service.session,request,5),nothing,false)
            pin=lock(s.guard) do
                store_open(s)
                rec=get(s.records,asset_key(b),nothing)
                check(rec!==nothing && rec.binding==b,"OPEN exact complete binding unavailable")
                pin_asset(s,rec)
            end
            lease=lock(service.guard) do
                check(!service.closed && !stop(),"OPEN cancelled/closed")
                check(service.next_lease<typemax(UInt64),"asset transfer counter exhausted")
                lock(s.guard) do
                    check(s.transfers<s.limits.transfers,"asset transfer lease limit")
                    s.transfers+=1
                end
                id=service.next_lease+UInt64(1)
                try
                    service.leases[id]=pin
                catch
                    lock(s.guard) do
                        s.transfers-=1
                    end
                    rethrow()
                end
                service.next_lease=id;id
            end
            manifest=canonical_manifest(pin.record.manifest.metadata,pin.record.manifest.digests)
            response=asset_envelope(2,service.session,request,asset_body() do out
                asset_put(out,lease);asset_put(out,UInt32(length(manifest)));write(out,manifest)
            end)
            pin=nothing # Session transfer ownership now outlives the response.
            return (response,nothing,false)
        elseif tag==3
            lease,index=asset_get(io,UInt64),asset_get(io,UInt32)
            check(eof(io),"GET exact boundary")
            pin=lock(service.guard) do
                publication=get(service.leases,lease,nothing)
                check(publication!==nothing && !publication.closed,"GET unknown lease")
                pin_asset(s,publication.record;admitted=true)
            end
            lock(s.guard) do
                check(s.reads<s.limits.reads,"asset active read limit")
                s.reads+=1;read_admitted=true
            end
            m=pin.record.manifest
            check(index<length(m.digests),"GET invalid index")
            pixels=read_asset_tile(s,m,Int(index);cancelled=stop)
            response=asset_envelope(4,service.session,request,asset_body() do out
                asset_put(out,lease);asset_put(out,index);write(out,collect(m.digests[index+1]))
                asset_put(out,UInt32(length(pixels)));write(out,pixels)
            end)
            return (response,pin,read_admitted)
        elseif tag==5
            lease=asset_get(io,UInt64);check(eof(io),"RELEASE exact boundary")
            old=lock(service.guard) do
                check(haskey(service.leases,lease),"RELEASE unknown lease")
                pop!(service.leases,lease)
            end
            lock(s.guard) do
                s.transfers-=1
            end
            close(old)
            return (asset_envelope(6,service.session,request,asset_body(out->asset_put(out,lease))),nothing,false)
        else
            target=asset_get(io,UInt64);check(eof(io),"CANCEL exact boundary")
            cancelled_target=lock(service.guard) do
                if service.data_request==target && target!=0
                    service.cancellation[]=true;true
                else
                    false
                end
            end
            return (cancelled_target ?
                asset_envelope(6,service.session,request,asset_body(out->asset_put(out,UInt64(0)))) :
                asset_error(service.session,request,5),nothing,false)
        end
    catch
        pin===nothing || close(pin)
        if read_admitted
            lock(s.guard) do
                s.reads-=1
            end
        end
        rethrow()
    end
end
function serve_asset!(service::AssetService,input::IO,output::IO;cancelled=()->false)
    tag,session,request,body=read_asset_message(input)
    token=service_admit(service,tag,session,request)
    pin=nothing;reading=false
    try
        response,pin,reading=try
            service_response(service,tag,request,body,token;cancelled)
        catch error
            error isa InterruptException || error isa ArgumentError || error isa EOFError || rethrow()
            (asset_error(session,request,error isa InterruptException ? 5 : 4),nothing,false)
        end
        write(output,response);flush(output)
    finally
        try
            pin===nothing || close(pin)
        finally
            if reading
                lock(service.store.guard) do
                    service.store.reads-=1
                end
                drain_asset_store(service.store)
            end
            service_finish(service,tag)
        end
    end
    nothing
end
