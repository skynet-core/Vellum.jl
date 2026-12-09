"""Prove the portable and raw effect variants execute on the owned Vulkan queue."""
function check_vulkan_effects()
    fixture = vulkan_scene_fixture()
    cpu,gpu = SceneCPU(),SceneVulkan()
    effect = SCENE_TEST_EFFECT
    a = make_surface(cpu,fixture.size;effect)
    b = make_surface(gpu,fixture.size;effect)
    try
        handle = b.native.target.pipeline
        set_effect_params!(a,(32,0,0,0)); set_effect_params!(b,(32,0,0,0))
        @test b.native.target.pipeline == handle
        @test vulkan_statistics(b).effect_compilations == 1
        x = submit!(cpu,a,fixture.scene); y = submit!(gpu,b,fixture.scene)
        @test_throws ModelError set_effect_params!(a,(1,0,0,0))
        @test_throws ModelError set_effect_params!(b,(1,0,0,0))
        wait(x); wait(y;timeout=120)
        before = vulkan_statistics(b)
        @test before.color_read_bytes==0 && before.pick_read_bytes==0
        @test detached_image(x).pixels.bytes == detached_image(y).pixels.bytes
        @test !isempty(compare_vulkan_scene_ids(x,y,fixture.size))
        @test shade_image((world,id)->rgbx(Int(id%256),0,0,255),x).data ==
              shade_image((world,id)->rgbx(Int(id%256),0,0,255),y).data
        first = detached_image(y).pixels.bytes
        set_effect_params!(a,(0,0,0,0)); set_effect_params!(b,(0,0,0,0))
        @test b.native.target.pipeline == handle && vulkan_statistics(b).effect_compilations==1
        x = wait(submit!(cpu,a,fixture.scene)); y = wait(submit!(gpu,b,fixture.scene);timeout=120)
        @test detached_image(x).pixels.bytes == detached_image(y).pixels.bytes
        @test detached_image(y).pixels.bytes != first
    finally
        close(a); close(b)
    end
    # Identifier mangling, wrapping overflow and shifts execute identically on GPU.
    edge_cpu = make_surface(cpu,fixture.size;effect=SCENE_EDGE_EFFECT)
    edge_gpu = make_surface(gpu,fixture.size;effect=SCENE_EDGE_EFFECT)
    try
        set_effect_params!(edge_cpu,(typemax(UInt32),1,0,0))
        set_effect_params!(edge_gpu,(typemax(UInt32),1,0,0))
        left = wait(submit!(cpu,edge_cpu,fixture.scene))
        right = wait(submit!(gpu,edge_gpu,fixture.scene);timeout=120)
        @test detached_image(left).pixels.bytes == detached_image(right).pixels.bytes
        @test !isempty(compare_vulkan_scene_ids(left,right,fixture.size))
    finally
        close(edge_cpu); close(edge_gpu)
    end
    # Caller shadowing and elseif execute using the same canonical operations.
    for effect in (ShadowedEffectIntrinsics.paint,SCENE_BRANCH_EFFECT)
        host = make_surface(cpu,fixture.size;effect)
        device = make_surface(gpu,fixture.size;effect)
        try
            set_effect_params!(host,(100,7,0,0)); set_effect_params!(device,(100,7,0,0))
            a = wait(submit!(cpu,host,fixture.scene))
            b = wait(submit!(gpu,device,fixture.scene);timeout=120)
            @test detached_image(a).pixels.bytes == detached_image(b).pixels.bytes
        finally
            close(host); close(device)
        end
    end
    # The effect is applied before masking and premultiplied annotations.
    mask,annotation = Image(fixture.size...),Image(fixture.size...)
    for y in 0:fixture.size[2]-1, x in 0:fixture.size[1]-1
        mask[y+1,x+1] = rgbx(0,0,0,x<9 ? 0 : x<32 ? 128 : 255)
        annotation[y+1,x+1] = rgbx(30,5,19,64)
    end
    overlay = SceneOverlay(ImageData(mask),ImageData(annotation);background=Material(6,35,97))
    ref = make_surface(cpu,fixture.size;effect)
    decorated = make_surface(gpu,fixture.size;effect,overlay)
    try
        set_effect_params!(ref,(32,0,0,0)); set_effect_params!(decorated,(32,0,0,0))
        cpu_ticket = wait(submit!(cpu,ref,fixture.scene))
        gpu_ticket = wait(submit!(gpu,decorated,fixture.scene);timeout=120)
        plain = codeunits(detached_image(cpu_ticket).pixels.bytes)
        shown = codeunits(detached_image(gpu_ticket).pixels.bytes)
        expected = similar(collect(shown))
        for y in 0:fixture.size[2]-1, x in 0:fixture.size[1]-1
            alpha = x<9 ? 0 : x<32 ? 128 : 255
            i = 4(y*fixture.size[1]+x)
            for c in 1:4
                background = (6,35,97,255)[c]
                label = (30,5,19,64)[c]
                clipped = (Int(plain[i+c])*alpha+background*(255-alpha)+127)÷255
                expected[i+c] = label+(clipped*(255-64)+127)÷255
            end
        end
        @test collect(shown)==expected
        @test isnothing(pick(gpu_ticket,1,1))
        @test !isempty(compare_vulkan_scene_ids(cpu_ticket,gpu_ticket,fixture.size;mask=(x,y)->x<9 ? 0 : x<32 ? 128 : 255))
    finally
        close(ref); close(decorated)
    end
    cpu_only = SceneEffect(;cpu=(c,id,x,y,p0,p1,p2,p3)->c)
    @test_throws r"no Vulkan implementation" make_surface(gpu,fixture.size;effect=cpu_only)
    # Explicit raw division plus a separately declared Julia fallback.
    stripe_cpu = (color,id,x,y,p0,p1,p2,p3)->effect_rgb((x÷max(p0,UInt32(1))) & UInt32(255),effect_green(color),effect_blue(color))
    stripes = SceneEffect(;cpu=stripe_cpu,vulkan_glsl="""
        uint user_effect(uint color,uint id,uint x,uint y,uint p0,uint p1,uint p2,uint p3) {
            uint stripe = (x / max(p0,1u)) & 255u;
            return effect_rgb(stripe,effect_green(color),effect_blue(color));
        }
        """,params=(5,0,0,0))
    host = make_surface(cpu,fixture.size;effect=stripes)
    device = make_surface(gpu,fixture.size;effect=stripes)
    try
        host_ticket = wait(submit!(cpu,host,fixture.scene))
        device_ticket = wait(submit!(gpu,device,fixture.scene);timeout=120)
        @test detached_image(host_ticket).pixels.bytes == detached_image(device_ticket).pixels.bytes
        @test !isempty(compare_vulkan_scene_ids(host_ticket,device_ticket,fixture.size))
    finally
        close(host); close(device)
    end
    raw = SceneEffect(;vulkan_glsl="uint user_effect(uint c,uint i,uint x,uint y,uint a,uint b,uint d,uint e) { return c; }")
    @test_throws r"no CPU implementation" make_surface(cpu,fixture.size;effect=raw)
    broken = SceneEffect(;vulkan_glsl="invalid shader text")
    surface = make_surface(gpu,fixture.size;effect=raw)
    expected = make_surface(cpu,fixture.size)
    try
        published = wait(submit!(gpu,surface,fixture.scene);timeout=120)
        before = detached_image(published).pixels.bytes
        @test before == detached_image(wait(submit!(cpu,expected,fixture.scene))).pixels.bytes
        @test_throws r"Vulkan draw shader" make_surface(gpu,fixture.size;effect=broken)
        @test detached_image(published).pixels.bytes == before
        @test detached_image(wait(submit!(gpu,surface,fixture.scene);timeout=120)).pixels.bytes == before
    finally
        close(surface); close(expected)
    end
end
