using Test, VellumUI
import Vellum

@testset "Public web links" begin
    for url in ("javascript:alert(1)","file:///etc/passwd","https://user@example.test/", "https://example.test/a b", "https://example.test/\\evil", "https://example.test:99999/", "https://[:::]/", "https://[::1::]/", "https://[1:]/", "https://[:1]/", "https://[12345:0:0:0:0:0:0:0]/", "http://[192.0.2.1::]/", "https://example..test/", "https://example.123/", "https://example.0x1/")
        @test_throws ArgumentError Link(:x,"Open",url)
    end
    @test_throws ArgumentError Link(:x,"", "https://example.test/")
    @test Link(:x,"Open", "HTTPS://example.test/").url == "HTTPS://example.test/"
    @test Link(:x,"IPv6", "http://[::1]:8080/").url == "http://[::1]:8080/"
    plain = mount(Link(:x,"Open", "https://example.test/"))
    try
        @test !activate!(plain,:x)
        @test value(plain,:x)==0
    finally
        close(plain)
    end
    opened = String[]
    p = mount(Link(:docs,"Documentation","https://example.test/docs";opener=u->push!(opened,u)),
              Label(:count,(:docs,),n->string(n)))
    try
        x,y,w,h = bounds(p,:docs)
        pointer!(p,:down,x+w/2,y+h/2); pointer!(p,:cancel,0,0)
        @test isempty(opened)
        pointer!(p,:down,x+w/2,y+h/2); pointer!(p,:up,x+w/2,y+h/2)
        @test opened == ["https://example.test/docs"]
        @test value(p,:count) == "1"
        @test focused(p) == :docs
        @test key!(p,:enter)
        @test length(opened)==2 && value(p,:docs)==2
        task_local_storage(()->key!(p,:enter),VellumUI.LINK_NATIVE_EVENT,Ref(true))
        @test length(opened)==3
        VellumUI.native_inputs!(p,nothing,[(:glfwSetWindowFocusCallback,(0,)),(:glfwSetWindowFocusCallback,(0,)),(:glfwSetWindowFocusCallback,(1,))],Ref((0.0,0.0)))
        @test focused(p) == :docs
        @test p.link_return === nothing
    finally
        close(p)
    end
end

@testset "Desktop restores a link after focus returns" begin
    opened = String[]
    p = code_example(opener=u->push!(opened,u))
    d = mount_desktop(floating_window(:code,"Code",(20,40,400,500);body=p);size=(600,600))
    try
        focus!(p,:source)
        task_local_storage(()->key!(p,:enter),VellumUI.LINK_NATIVE_EVENT,Ref(true))
        @test length(opened)==1
        VellumUI.native_inputs!(d,nothing,[(:glfwSetWindowFocusCallback,(0,)),(:glfwSetWindowFocusCallback,(0,)),(:glfwSetWindowFocusCallback,(1,))],Ref((0.0,0.0)))
        @test focused(p) == :source
        @test p.link_return === nothing
        task_local_storage(()->key!(p,:enter),VellumUI.LINK_NATIVE_EVENT,Ref(true))
        focus!(p,:name)
        VellumUI.native_inputs!(d,nothing,[(:glfwSetWindowFocusCallback,(0,)),(:glfwSetWindowFocusCallback,(0,)),(:glfwSetWindowFocusCallback,(1,))],Ref((0.0,0.0)))
        @test focused(p) === nothing && p.link_return === nothing
        pointer!(d,:down,100,50); pointer!(d,:up,100,50)
        focus!(p,:source)
        task_local_storage(()->key!(p,:enter),VellumUI.LINK_NATIVE_EVENT,Ref(true))
        pointer!(d,:down,10,10); pointer!(d,:up,10,10)
        @test !d.windows[1].open
        VellumUI.native_inputs!(d,nothing,[(:glfwSetWindowFocusCallback,(0,)),(:glfwSetWindowFocusCallback,(0,)),(:glfwSetWindowFocusCallback,(1,))],Ref((0.0,0.0)))
        @test p.link_return === nothing && focused(p) === nothing
    finally
        close(d); close(p)
    end
end

@testset "Link opener reentry" begin
    ref = Ref{Union{Nothing,Panel}}(nothing)
    calls = Ref(0)
    p = mount(Link(:go,"Open","https://example.test/";opener=u->begin
        calls[] += 1
        @test !activate!(ref[],:go)
    end))
    ref[] = p
    try
        @test activate!(p,:go)
        @test calls[] == 1 && value(p,:go) == 1
        @test isempty(p.commanding)
    finally
        close(p)
    end
end

@testset "Native event authorizes only its own link" begin
    ref = Ref{Union{Nothing,Panel}}(nothing)
    nested = Bool[]
    p = mount(Link(:first,"First","https://example.test/";opener=u->push!(nested,activate!(ref[],:second))),
              Link(:second,"Second","https://example.test/"))
    ref[] = p
    try
        focus!(p,:first)
        @test task_local_storage(()->key!(p,:enter),VellumUI.LINK_NATIVE_EVENT,Ref(true))
        @test nested == [false]
        @test value(p,:second) == 0
    finally
        close(p)
    end
end
