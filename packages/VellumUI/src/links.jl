export Link

"""Accept exactly four conventional decimal IPv4 octets."""
function link_ipv4(text)
    parts = split(text,'.';keepempty=true)
    length(parts) == 4 || return false
    return all(part -> occursin(r"\A(?:0|[1-9][0-9]{0,2})\z",part) && parse(Int,part) <= 255,parts)
end

"""Validate IPv6 hextets and optional terminal IPv4 without platform parser quirks."""
function link_ipv6(text)
    occursin(":::",text) && return false
    halves = split(text,"::";keepempty=true)
    length(halves) <= 2 || return false
    compressed = length(halves) == 2
    groups = String[]
    for half in halves
        isempty(half) && continue
        append!(groups,split(half,':';keepempty=true))
    end
    any(isempty,groups) && return false
    width = 0
    for (i,group) in pairs(groups)
        if occursin('.',group)
            i == length(groups) && !endswith(text,"::") && link_ipv4(group) || return false
            width += 2
        else
            occursin(r"\A[0-9A-Fa-f]{1,4}\z",group) || return false
            width += 1
        end
    end
    return compressed ? width < 8 : width == 8
end

"""Validate a conventional ASCII DNS name or a bracketed IPv6 literal."""
function link_host(host)
    if startswith(host,"[")
        return link_ipv6(host[2:end-1])
    end
    name = endswith(host,".") ? host[1:end-1] : host
    isempty(name) && return false
    labels = split(name,'.';keepempty=true)
    all(label -> occursin(r"\A[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\z",label),labels) || return false
    # Browsers interpret a numeric final label as an IPv4 address candidate.
    # Restrict those hosts to conventional four-octet decimal spelling.
    if occursin(r"\A(?:[0-9]+|0[xX][0-9A-Fa-f]*)\z",last(labels))
        return link_ipv4(name)
    end
    return ncodeunits(name) <= 253
end

"""
    Link(key, caption, url; opener=nothing)

A focusable web link. Only absolute HTTP(S) URLs are accepted. A native user
activation opens the URL with the platform browser; for a custom Julia host or
tests, `opener(url)` can replace that action. Standalone browser exports use an
accessible anchor and the browser's navigation service, independently of a
Julia opener. The link's `value(panel, key)` counts activations.
"""
struct Link{F} <: Widget
    key::Symbol
    caption::String
    url::String
    opener::F
    function Link(key::Symbol,caption::AbstractString,url::AbstractString;opener=nothing)
        label = single_line(caption)
        isempty(strip(label)) && throw(ArgumentError("a link requires a caption"))
        address = single_line(url)
        match_url = match(r"\A(?i:https?)://([A-Za-z0-9.-]+|\[[0-9A-Fa-f:.]+\])(?::([0-9]{1,5}))?(?:[/?#][^\s\\]*)?\z",address)
        isnothing(match_url) && throw(ArgumentError("link URL must be an absolute HTTP(S) address"))
        host = match_url[1]
        link_host(host) || throw(ArgumentError("invalid host in link URL"))
        !isnothing(match_url[2]) && parse(Int,match_url[2]) > 65535 && throw(ArgumentError("link URL port is out of range"))
        new{typeof(opener)}(key,label,address,opener)
    end
end

const LINK_NATIVE_EVENT = :vellum_native_link_user_event

"""Dispatch a validated URL without invoking a shell."""
function native_open_link(url)
    cmd = Sys.isapple() ? `open $url` : Sys.iswindows() ? `explorer.exe $url` : `xdg-open $url`
    run(pipeline(cmd;stdout=devnull,stderr=devnull);wait=false)
    return nothing
end

"""Open a link only for a host event or an explicitly supplied opener."""
function activate!(panel,widget::Link)
    event = get(task_local_storage(),LINK_NATIVE_EVENT,nothing)
    native = event isa Base.RefValue{Bool} && event[]
    isnothing(widget.opener) && !native && return false
    widget.key in panel.commanding && return false
    native && (event[] = false)
    push!(panel.commanding,widget.key)
    try
        set_input!(panel,widget.key,Base.checked_add(value(panel,widget.key),1))
        if native && focused(panel) === widget.key
            panel.link_return = widget.key
            panel.link_awaiting = false
        end
        try
            if isnothing(widget.opener)
                native_open_link(widget.url)
            else
                widget.opener(widget.url)
            end
        catch
            panel.link_return = nothing
            panel.link_awaiting = false
            rethrow()
        end
    finally
        delete!(panel.commanding,widget.key)
    end
    return true
end
