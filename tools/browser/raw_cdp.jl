"""Send one command on a Chrome DevTools Protocol session and return its result."""
function cdp(ws,method,params=(;))
    HTTP.WebSockets.send(ws,JSON.json((id=1,method,params)))
    while true
        r=JSON.parse(String(HTTP.WebSockets.receive(ws)))
        get(r,"id",0)==1 || continue
        haskey(r,"error") && error(r["error"])
        return r["result"]
    end
end
function node(ws,selector)
    root=cdp(ws,"DOM.getDocument",(depth=0,))["root"]["nodeId"]
    cdp(ws,"DOM.querySelector",(nodeId=root,selector=selector))["nodeId"]
end
