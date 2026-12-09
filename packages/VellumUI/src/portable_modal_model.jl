"""Pure transition for the modal stack. Events are dismiss (0), role (2),
user save (3), confirm (4), reject (5), and role choice (6 or 7)."""
@inline function modal_transition(top::Int32,nested::Int32,dropdown::Int32,role::Int32,event::Int32)
    if event==0
        top==3 && return (top,nested,dropdown,role)
        dropdown!=0 && return (top,nested,Int32(0),role)
        top==2 && nested!=0 && return (Int32(1),Int32(0),Int32(0),role)
        return (Int32(0),Int32(0),Int32(0),role)
    elseif top==1
        event==2 && return (top,nested,Int32(1)-dropdown,role)
        event==3 && return (Int32(2),Int32(1),Int32(0),role)
        (event==6 || event==7) && return (top,nested,Int32(0),event-Int32(6))
        event==4 && return (Int32(0),Int32(0),Int32(0),role)
    elseif top==2
        event==4 && return (Int32(3),nested,Int32(0),role)
        event==5 && return nested!=0 ? (Int32(1),Int32(0),Int32(0),role) : (Int32(0),Int32(0),Int32(0),role)
    end
    return (top,nested,dropdown,role)
end
