# Pure Julia geometry used by Organize, operating on the window reducer buffer.
@inline function nav_default!(p::Ptr{Float64},id::Int32,width::Float64,height::Float64,base::Float64)
    x=id==1 ? 327.0 : id==2 ? 695.0 : id==3 ? 1089.0 : id==4 ? 1381.0 : id==5 ? 895.0 : id==6 ? 644.0 : 692.0
    y=id==1 ? 84.0 : id==2 ? 65.0 : id==3 ? 88.0 : id==4 ? 154.0 : id==5 ? 207.0 : id==6 ? 160.0 : 197.0
    w=id==1 ? 319.0 : id==2 ? 360.0 : id==3 ? 279.0 : id==4 ? 371.0 : id==5 ? 310.0 : id==6 ? 364.0 : 340.0
    h=id==1 ? 543.0 : id==2 ? 596.0 : id==3 ? 601.0 : id==4 ? 420.0 : id==5 ? 245.0 : id==6 ? 240.0 : 260.0
    s=max(1.0,min(1.35,width/1920.0))*base;narrow=width<840.0
    ww=narrow ? min(width-16.0,w+24.0) : w*s
    hh=max(110.0,min(narrow && id==4 ? height-92.0 : h*s,height-(narrow ? 80.0 : y*s)-12.0))
    b=WM.pw_base(id)
    WM.pw_store!(p,b+2,narrow ? 8.0 : x*width/1920.0)
    WM.pw_store!(p,b+3,narrow ? 66.0 : min(y*s,height*.22))
    WM.pw_store!(p,b+4,ww);WM.pw_store!(p,b+5,hh);WM.pw_store!(p,b+6,Float64(id))
    WM.pw_store!(p,b+8,34.0*s);WM.pw_store!(p,b+9,14.0*s)
    WM.pw_store!(p,b+10,min(174.0*s,ww));WM.pw_store!(p,b+11,84.0*s)
    WM.pw_fit!(p,b);return nothing
end
