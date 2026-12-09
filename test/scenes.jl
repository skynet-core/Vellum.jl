
"""
    test_typed_wire_replay()

Round-trip typed resources, name metadata and a filtered layer. Replay a
same-canvas delta against the decoded snapshot, checking that it reuses an
unchanged layer subtree and preserves the original pixels.
"""
function test_typed_wire_replay()
    canvas = Canvas(size=(32,24))
    tile = new_image(2,2)
    fill!(tile,rgbx(18,85,170,255))
    stencil = rectangle_path(1,2,3,4)
    blue = Solid(0,0,1)
    green = Solid(0,1,0)
    nested = Ref{UInt64}()
    moved = Ref{UInt64}()
    layer,image_ref,path_ref = transaction!(canvas) do edit
        image = resource!(edit,tile)
        path = resource!(edit,:stencil,stencil)
        font = resource!(edit,:font,FontData("Liberation Sans",read(fontfile)))
        layer_id = with_group(edit;opacity=0.75,effect=BoxBlur(0.5,1.25)) do child
            nested[] = with_group(child) do retained
                draw_image!(retained,image,(1,5,8,8))
            end
            moved[] = rectangle!(child,13,5,9,11;fill=blue)
        end
        clear_region!(edit,(3,6,2,2))
        face = read_font(fontfile).typeface
        glyph = only(only(shape_text(face,UInt32['A'])))
        with_group(edit) do text
            configure!(text;font,font_size=9,fill=blue)
            draw_text!(text,"A",(20,20);glyphs=((glyph.gid,0.0,0.0,0),),
                       script=:Latf,features=((:liga,0),:ss01))
        end
        (layer_id,image,path)
    end
    frame = snapshot(canvas)
    original = Wire.Snapshot(frame;metadata=((UInt16(0x8010),UInt8[0x12,0x00,0xff]),))
    encoded = Wire.encode_snapshot(original)
    state = Wire.decode_snapshot(encoded)
    @test Wire.encode_snapshot(state) == encoded
    @test Tuple(codeunits(only(state.metadata)[2].bytes)) == (0x12,0x00,0xff)
    @test only(state.metadata)[1] == 0x8010
    @test resource(state.frame,path_ref).commands == stencil.commands
    @test resource(state.frame,image_ref).pixels.bytes == ImageData(tile).pixels.bytes
    run = only(last(state.frame.nodes).operation.nodes).operation
    @test run.script === :Latf
    @test run.features == ((:liga,0),:ss01)
    before = rasterize(frame).data
    @test rasterize(state.frame).data == before
    @test rasterize(snapshot(Wire.fork_canvas(state))).data == before
    @test_throws ArgumentError Wire.encode_snapshot(state;capabilities=Wire.LEGACY_CAPABILITIES & ~Wire.TYPED)

    transaction!(canvas) do edit
        Vellum.edit_layer!(edit,layer) do child
            Vellum.update_node!(child,moved[];fill=green)
        end
    end
    next = snapshot(canvas)
    bytes,expected = Wire.encode_delta(original,next;metadata=((UInt16(0x8020),UInt8[0x04]),))
    applied = Wire.apply_delta(state,bytes)
    @test applied.nodes[nested[]] === state.nodes[nested[]]
    @test only(applied.nodes[nested[]].operation.nodes) === only(state.nodes[nested[]].operation.nodes)
    @test applied.nodes[moved[]].revision == state.nodes[moved[]].revision+1
    @test Wire.encode_snapshot(applied) == Wire.encode_snapshot(expected)
    @test rasterize(applied.frame).data == rasterize(next).data != before
    @test rasterize(state.frame).data == before
    @test only(applied.metadata)[1] == 0x8020
    @test_throws ArgumentError Wire.apply_delta(applied,bytes)
end

"""
    test_retained_spatial_queries()

Verify painter order after wire decoding, AVL persistence, and cropped blur
pixels and edit damage at two physical scales.
"""
function test_retained_spatial_queries()
    @testset "Wire painter order survives spatial pruning" begin
        frame = drawing(size=(12,12)) do edit
            rectangle!(edit,1,1,8,8;fill=Solid(1,0,0))
            rectangle!(edit,1,1,8,8;fill=Solid(0,0,1))
            with_group(edit) do child
                rectangle!(child,3,3,5,5;fill=Solid(0,1,0))
                rectangle!(child,3,3,5,5;fill=Solid(1,1,0))
            end
        end
        group = frame.nodes[3]
        operation = group.operation
        children = reverse(Tuple(operation.nodes))
        reversed_group = Vellum.SemanticNode(group.id,group.revision,
            Vellum.CompositeGroup(children,operation.opacity,operation.blend))
        ordered = (frame.nodes[2],frame.nodes[1],reversed_group)
        fixture = Frame(frame.schema_version,frame.canvas,frame.revision,frame.size,ordered,frame.resources)
        replay = Wire.decode_snapshot(Wire.encode_snapshot(fixture)).frame
        crop = (1,1,7,7)
        @test map(n -> n.id,Vellum.query_nodes(replay,crop)) == UInt64[n.id for n in ordered]
        pruned = Vellum.region_snapshot(replay,crop)
        @test map(n -> n.id,last(pruned.nodes).operation.nodes) == map(n -> n.id,children)
        expected,actual = rasterize(replay),rasterize(pruned)
        @test expected[2,2] == rgbx(255,0,0,255)
        @test expected[4,4] == rgbx(0,255,0,255)
        @test all(getColor(expected,x,y) == getColor(actual,x,y) for x in 2:8, y in 2:8)
    end
    @testset "Persistent scene tree indices and rotations" begin
        frame = drawing(size=(24,8)) do edit
            for i in 1:15
                rectangle!(edit,i,1,1,2;fill=Solid(1,0,0))
            end
        end
        nodes = frame.nodes
        for order in ((3,2,1),(3,1,2),(1,3,2),(1,2,3))
            tree = foldl((root,i) -> Vellum.put_node(root,nodes[i]),order;init=nothing)
            @test (tree.node.id,tree.height,tree.count,tree.bounds) == (nodes[2].id,2,3,(1,1,4,3))
            @test collect(Vellum.SceneNodes(tree)) == nodes[1:3]
        end
        root = nodes.root
        @test root.height == 4
        @test root.bounds == (1,1,16,3)
        replacement = Vellum.SemanticNode(nodes[3].id,2,nodes[15].operation)
        changed = Vellum.put_node(root,replacement)
        @test changed.right === root.right
        @test Vellum.find_node(changed,nodes[3].id) === replacement
        @test Vellum.try_node(root,nodes[3].id) === nodes[3]
        @test Vellum.try_node(root,UInt64(0)) === nothing
        @test_throws ModelError Vellum.find_node(root,UInt64(0))
        @test_throws ModelError Vellum.delete_node(root,UInt64(0))
        @test_throws BoundsError nodes[0]
        @test_throws BoundsError nodes[16]
        remaining = collect(nodes)
        for index in (8,15,7,1,5,2,9,4,10,11,13,12,3,6,14)
            removed = nodes[index]
            changed = Vellum.delete_node(changed,removed.id)
            filter!(n -> n.id != removed.id,remaining)
            @test map(n -> n.id,Vellum.SceneNodes(changed)) == map(n -> n.id,remaining)
        end
        @test changed === nothing
        @test length(nodes) == 15
    end
    @testset "Crop pixels include blur support and edit damage" begin
        canvas = Canvas(size=(32,16))
        moved = Ref{UInt64}()
        inner = Ref{UInt64}()
        red = Solid(1,0,0)
        layer = transaction!(canvas) do edit
            rectangle!(edit,25,11,3,2;fill=Solid(0,1,0))
            with_group(edit;effect=BoxBlur(2,1)) do child
                inner[] = with_group(child) do nested
                    moved[] = rectangle!(nested,4,4,2,2;fill=red)
                end
                rectangle!(child,22,11,2,2;fill=Solid(0,0,1))
            end
        end
        before = snapshot(canvas)
        transaction!(canvas) do edit
            Vellum.edit_layer!(edit,layer) do child
                Vellum.edit_layer!(child,inner[]) do nested
                    configure!(nested;fill=red)
                    replace_node!(nested,moved[],rectangle_path(12,4,2,2))
                end
            end
        end
        after = snapshot(canvas)
        changes = Vellum.changes(canvas)
        @test (changes.before,changes.revision) == (before.revision,after.revision)
        @test first(before.nodes) === first(after.nodes)
        crop = (6,4,2,2)
        for (factor,bounds) in ((1,(0,1,18,9)),(2,(1,2,17,8)))
            scale = (factor,factor)
            size = Int.(before.size) .* scale
            @test Vellum.damage(changes;scale) == bounds
            @test only(Vellum.query_nodes(before,crop;scale)).id == layer
            pruned = Vellum.region_snapshot(before,crop;scale)
            @test only(only(only(pruned.nodes).operation.nodes).operation.nodes).id == moved[]
            reference,actual,updated = rasterize(before;size),rasterize(pruned;size),rasterize(after;size)
            @test reference.data != updated.data
            xs,ys = (6factor+1):8factor,(4factor+1):6factor
            @test any(getColor(reference,x,y).a > 0 for x in xs, y in ys)
            @test all(getColor(reference,x,y) == getColor(actual,x,y) for x in xs, y in ys)
            x0,y0,x1,y1 = bounds .* (factor,factor,factor,factor)
            @test all(getColor(reference,x,y) == getColor(updated,x,y) || (x0 < x <= x1 && y0 < y <= y1)
                      for x in 1:size[1], y in 1:size[2])
        end
        @test isempty(Vellum.query_nodes(before,(30,14,1,1)))
        @test isempty(Vellum.region_snapshot(before,(30,14,1,1)).nodes)
        @test_throws ModelError Vellum.query_nodes(before,crop;scale=(0,1))
        @test Vellum.damage(Vellum.changes(Canvas(size=(1,1)))) === nothing
    end
    @testset "Layer state damage includes unchanged children" begin
        for edit_first in (true,false)
            canvas = Canvas(size=(18,10))
            left = Ref{UInt64}()
            layer = transaction!(canvas) do edit
                rectangle!(edit,0,0,1,1;fill=Solid(0,1,0))
                with_group(edit) do child
                    left[] = rectangle!(child,1,2,3,2;fill=Solid(1,0,0))
                    rectangle!(child,12,2,2,2;fill=Solid(0,0,1))
                end
            end
            before = snapshot(canvas)
            transaction!(canvas) do edit
                edit_first || Vellum.update_node!(edit,layer;opacity=0.5)
                Vellum.edit_layer!(edit,layer) do child
                    Vellum.update_node!(child,left[];fill=Solid(0,1,0))
                end
                edit_first && Vellum.update_node!(edit,layer;opacity=0.5)
            end
            after = snapshot(canvas)
            change = only(Vellum.changes(canvas).nodes)
            @test isempty(change.children)
            @test first(after.nodes) === first(before.nodes)
            @test last(after.nodes).operation.nodes[2] === last(before.nodes).operation.nodes[2]
            @test Vellum.damage(Vellum.changes(canvas);scale=(2,2)) == (0.5,1.5,14.5,4.5)
            original,repainted = rasterize(before),rasterize(after)
            @test getColor(original,13,3) == rgbx(0,0,255,255)
            @test getColor(repainted,13,3) == rgbx(0,0,128,128)
            @test getColor(repainted,2,3) == rgbx(0,128,0,128)
        end
    end
end

function test_scenes()
    @testset "Atomic canvas resize and layout" begin
        canvas = Canvas(size=(12,8))
        node = transaction!(canvas) do edit
            rectangle!(edit,1,1,4,4;fill=Solid(1,0,0))
        end
        original = snapshot(canvas)
        previous = Vellum.changes(canvas)
        @test_throws ModelError transaction!(_ -> error("unexpected edit"),canvas;size=(0,10))
        @test_throws ModelError transaction!(identity,canvas;size=(1,Inf))
        @test_throws ErrorException transaction!(canvas;size=(8,12)) do edit
            remove_node!(edit,node)
            error("layout did not finish")
        end
        @test snapshot(canvas) === original
        @test Vellum.changes(canvas) === previous
        added = transaction!(canvas;size=(8,12)) do edit
            rectangle!(edit,2,9,2,2;fill=Solid(0,0,1))
        end
        resized = snapshot(canvas)
        @test resized.canvas == original.canvas
        @test resized.revision == original.revision + 1
        @test resized.nodes[1] === original.nodes[1]
        @test resized.nodes[2].id == added
        @test resized.size == (8,12) && original.size == (12,8)
        @test Vellum.damage(Vellum.changes(canvas)) == (0,0,12,12)
        @test rasterize(resized)[10,3] == rgbx(0,0,255,255)
        initial = Wire.Snapshot(original)
        packet,successor = Wire.encode_delta(initial,resized)
        restored = Wire.apply_delta(initial,packet)
        @test restored.frame.size == successor.frame.size == resized.size
        @test rasterize(restored.frame).data == rasterize(resized).data
        transaction!(identity,canvas;size=resized.size)
        @test Vellum.damage(Vellum.changes(canvas)) === nothing
    end
    test_retained_spatial_queries()
    @testset "Retained edits, rendering, and wire revisions" begin
        c = Canvas(size=(24,16))
        initial = snapshot(c)
        red = Solid(1,0,0)
        id = transaction!(c) do e
            rectangle!(e,2,3,10,6;fill=red)
        end
        first = snapshot(c)
        im = rasterize(first)
        @test count(p->p.a==255,im) == 60
        @test im[4,3] == rgbx(255,0,0,255)
        @test isempty(initial.nodes)
        @test_throws ModelError transaction!(e->save(e),c)
        @test snapshot(c) === first
        state = Wire.decode_snapshot(Wire.encode_snapshot(first))
        @test rasterize(state.frame).data == im.data
        @test_throws ArgumentError Wire.decode_snapshot(UInt8[])
        gradient = LinearGradient((0,0),(12,0),(GradientStop(0,Color(0,0,0)), GradientStop(1,Color(1,1,1))))
        transaction!(c) do e
            replace_node!(e,id,rectangle_path(0,0,4,4))
            with_group(e;opacity=0.5) do child
                clip(child,rectangle_path(0,0,12,10))
                rectangle!(child,0,0,24,16;fill=gradient)
            end
        end
        second = snapshot(c)
        bytes, expected = Wire.encode_delta(state, second)
        decoded = Wire.apply_delta(state,bytes)
        @test rasterize(decoded.frame).data == rasterize(second).data
        @test decoded.frame.revision == expected.frame.revision
        @test rasterize(snapshot(Wire.fork_canvas(decoded))).data == rasterize(second).data
        @test rasterize(first).data == im.data
        mktempdir() do dir
            @test occursin("<path",writeSvg(joinpath(dir,"test.svg"),first))
            @test startswith(writePdf(joinpath(dir,"test.pdf"),first),"%PDF-")
            @test read_image(joinpath(dir,"test.svg")).data == im.data
        end
        renderer = CPUBackend.Renderer()
        try
            surface = render(second;backend=renderer)
            @test CPUBackend.pixels(surface).data == rasterize(second).data
            @test CPUBackend.scratch_usage(renderer).reserved_bytes > 0
        finally
            close(renderer)
        end
        view = Vellum.CanvasView(c)
        work = Vellum.request_work!(view,0)
        @test Vellum.complete!(view,work)
        @test Vellum.take_ready!(view) === work
        @test isnothing(Vellum.request_work!(view,1))
        Vellum.suspend!(view)
        @test isnothing(Vellum.request_work!(view,2))
        Vellum.resume!(view)
        @test !isnothing(Vellum.request_work!(view,3))
        close(view)
        @test_throws ModelError Vellum.request_work!(view,4)
    end

    @testset "Typed wire snapshots and retained layer deltas" test_typed_wire_replay()

    @testset "Camera clipping, depth, and picking" begin
        S = Scene3D
        canvas = Canvas(size=(32,32))
        camera, mesh, material = transaction!(canvas) do e
            (resource!(e,:camera,S.Camera((0,0,0),(0,0,2),(0,1,0))),
             resource!(e,:mesh,S.Mesh(((-1,-1,2),(1,-1,2),(0,1,2)),((1,2,3),))),
             resource!(e,:material,S.Material(255,0,0)))
        end
        scene = S.Scene(snapshot(canvas),camera,(S.Instance(7,mesh,material),))
        renderer = S.SceneCPU()
        surface = make_surface(renderer,(32,32))
        try
            ticket = submit!(renderer,surface,scene)
            @test !completed(ticket)
            wait(ticket)
            @test S.pick(ticket,16,16) == (id=7,depth=2.0)
            @test isnothing(S.pick(ticket,0,0))
            @test S.detached_image(ticket).width == 32
            shaded = S.shade_image(ticket) do world,id
                id == 7 && world[3] ≈ 2 || error("incorrect visible surface sample")
                rgbx(21,42,63,255)
            end
            @test shaded[17,17] == rgbx(21,42,63,255)
            @test shaded[1,1] == rgbx(0,0,0,0)
            next = submit!(renderer,surface,scene)
            @test_throws ModelError S.shade_image(identity,next)
            cancel!(next)
            @test_throws ModelError wait(next)
            @test S.pick(ticket,16,16).id == 7
        finally
            close(surface)
        end
    end
end
