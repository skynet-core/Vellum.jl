# Link Julia leaves to the standard Emscripten Embind host. This tool generates
# LLVM ABI metadata and wrappers. emcc supplies the browser runtime.
using InteractiveUtils: code_llvm
const ui_src = joinpath(@__DIR__, "..", "packages", "VellumUI", "src")
for src in ("browser_wire","fractal_clock_kernel","paint_geometry_kernel","portable_properties","portable_widget_registry","portable_widget_properties","portable_widget_input","portable_table_input","portable_settings_caret","portable_settings_style","portable_settings_hover","portable_settings_typography","portable_gallery_choices","portable_gallery_input","portable_gallery_date","portable_gallery_viewport","portable_gallery_details","portable_gallery_layout","picker_core","portable_picker_input","portable_groups","portable_window_manager","portable_navigation","portable_settings_extra","portable_settings","portable_toolbar","portable_panels","portable_options","portable_clock_input","portable_canvas_demo","portable_text","portable_picker_paint","portable_http","portable_modal","portable_input","portable_app_driver")
    include(joinpath(ui_src,src * ".jl"))
end
const providers = Any[(:paintToolbar,PortableToolbar.paintToolbar,:int,[:handle,:handle,:double]), (:drawPalette, PortableSettingsStyle.drawPalette, :handle, [:handle]), (:drawDemo, PortableCanvasDemo.draw, :int, [:handle,:handle,:handle]), (:textPlatformEvent,PortableText.textPlatformEvent,:int,[:handle]), (:textCaretTimer,PortableText.textCaretTimer,:int,Symbol[])]
push!(providers, (:modalFinish,PortableModal.modalFinish,:int,Symbol[]))
push!(providers, (:galleryDraw, PortableGalleryLayout.galleryDraw, :int, [:handle,:handle,:handle,:int,:double,:double,:double,:double,:double]))
push!(providers, (:desktopToolbarHeight, PortablePanels.toolbar_height, :double, Symbol[]),
                 (:compactPickerContains, PortablePanels.compactPickerContains, :int, [:double,:double]))
push!(providers, (:desktopSampling,PortableOptions.desktopSampling,:double,[:handle]),
                 (:desktopTextDensity,PortableOptions.desktopTextDensity,:double,Symbol[]))
push!(providers, (:widgetHost,PortableWidgetProperties.widgetHost,:handle,[:handle,:handle]),
                 (:bindWidgets,PortableWidgetProperties.bindWidgets,:handle,[:handle]))
for (name,fn,result,args) in ((:settingsHoverTimer,PortableInput.settingsHoverTimer,:int,Symbol[]),
                              (:pickerTextCommit,PortableInput.pickerTextCommit,:int,[:handle]),
                              (:inputEvent,PortableInput.inputEvent,:int,[:handle]),
                              (:inputBounds,PortableInput.inputBounds,:handle,[:int,:int,:int]),
                              (:inputHits,PortableInput.inputHits,:handle,[:handle]),
                              (:inputFocus,PortableInput.inputFocus,:handle,Symbol[]),
                              (:inputFocusWidget,PortableInput.inputFocusWidget,:int,[:handle,:double]),
                              (:inputClose,PortableInput.inputClose,:int,[:handle]),
                              (:sceneDriver,PortableInput.sceneDriver,:handle,[:handle,:handle,:handle,:double,:double]),
                              (:bindScene,PortableInput.bindScene,:handle,[:handle]),
                              (:hostDriver,PortableInput.hostDriver,:handle,[:handle,:handle]),
                              (:bindHost,PortableInput.bindHost,:handle,[:handle]))
    push!(providers,(name,fn,result,args))
end
push!(providers,(:navClassify,PortableNavigation.classify,:int,[:handle,:handle]),
                (:navActivate,PortableNavigation.activate,:int,[:int,:int,:handle,:handle,:handle,:double,:double,:handle]))
push!(providers,(:clipboardResult,PortableSettings.clipboardResult,:handle,[:handle,:handle]),
                (:clipboardError,PortableSettings.clipboardError,:handle,[:handle,:handle]))
for (name,ret,args) in ((:navRendererResult,:handle,(:handle,:handle,:handle)),
                        (:navClockReady,:handle,(:handle,:handle,:handle,:handle)),
                        (:navClockError,:handle,(:handle,:handle,:handle)))
    push!(providers,(name,getproperty(PortableNavigation,name),ret,collect(args)))
end
for (name,args) in ((:httpError,3),(:httpText,3),(:httpBitmap,4),(:httpBlob,4),(:httpResponse,4))
    push!(providers,(name,getproperty(PortableHTTP,name),:handle,fill(:handle,args)))
end
push!(providers,(:appFrame,PortableAppDriver.appFrame,:int,[:handle,:handle,:handle,:double,:double,:double]),
                (:bindApp,PortableAppDriver.bindApp,:handle,[:handle]),
                (:demoChromeFrame,PortableAppDriver.demoChromeFrame,:int,[:handle,:handle,:handle,:handle,:double,:double,:double]),
                (:bindDemoChrome,PortableAppDriver.bindDemoChrome,:handle,[:handle]))
for (name,result,types) in (
        (:overlayFocus,:handle,(:handle,:handle)),(:overlayLastFocus,:handle,(:handle,)),
        (:overlayEventWindow,:handle,(:handle,:handle,:handle,:handle)),(:overlayEventIn,:handle,(:handle,:handle,:handle,:handle,:handle)),
        (:overlayPlace,:handle,(:handle,:handle,:handle,:handle,:handle)),
        (:wmCreate,:handle,(:handle,:handle)), (:wmNumGet,:double,(:int,:int)), (:wmNumSet,:int,(:int,:int,:double)),
        (:wmFlagGet,:handle,(:int,:int)), (:wmFlagSet,:int,(:int,:int,:double)), (:wmCompare,:double,(:handle,:handle)),
        (:wmGet,:handle,(:handle,:handle)), (:wmTop,:handle,(:handle,)), (:wmParts,:handle,(:handle,:handle)),
        (:wmHit,:handle,(:handle,:double,:double)), (:wmVisibleHeight,:double,(:handle,:handle)),
        (:wmOpen,:handle,(:handle,:handle)), (:wmClose,:handle,(:handle,:handle)), (:wmRaise,:handle,(:handle,:handle)),
        (:wmCollapse,:handle,(:handle,:handle)), (:wmResize,:handle,(:handle,:double,:double,:double)),
        (:wmPointer,:handle,(:handle,:handle,:double,:double,:double)),
        (:wmPointerRaw,:int,(:handle,:int,:double,:double,:double,:int)),
        (:wmRevision,:double,(:handle,)),
        (:wmChromeKey,:int,(:handle,:int,:int)), (:wmChromeFocus,:double,()), (:wmChromePaint,:int,(:handle,)))
    push!(providers,(name,getproperty(PortableWindowManager,name),result,collect(types)))
end
for (name,ret,args) in (
        (:readProperty,:handle,(:int,)), (:writeProperty,:int,(:int,:handle)), (:retainedText,:handle,(:int,)),
        (:initDesktop,:handle,(:handle,:handle,:handle)))
    push!(providers,(name,getproperty(PortableProperties,name),ret,collect(args)))
end
include(joinpath(ui_src,"portable_mesh_material.jl"))
push!(providers,(:presentMesh,PortableMeshMaterial.presentMesh,:handle,[:handle,:handle,:handle]))
wire_type(t) = t == :double ? "double" : "i32"
julia_type(t) = t == :double ? Float64 : Int32
const triple = "target triple = \"wasm32-unknown-emscripten\""
function leaf_object(dir,name,fn,argtypes,imports)
    llvm = sprint(io->code_llvm(io,fn,Tuple{julia_type.(argtypes)...};raw=false,debuginfo=:none,dump_module=true))
    # LLVM functions can be very large after inlining; line scanning avoids
    # PCRE's backtracking limit and preserves function boundaries exactly.
    bodies = String[]
    current = nothing
    for line in eachline(IOBuffer(llvm); keep=true)
        if current === nothing
            startswith(line, "define ") || continue
            current = IOBuffer()
        end
        write(current, line)
        if startswith(line, "}")
            push!(bodies, String(take!(current)))
            current = nothing
        end
    end
    main = match(r"@julia_\w+",first(bodies)).match
    filter!(b->!occursin(r"^define [^\n]*@jfptr_",b),bodies)
    combined = replace(join(bodies,"\n"),main*"("=>"@ui_"*String(name)*"(")
    statements=String[]
    for line in split(llvm,'\n')
        startswith(line,"declare ") || continue
        sym = only(match(r"@([^ (]+)",line).captures)
        occursin("@"*sym*"(",combined) || continue
        occursin(r"^(?:llvm\.|wire_|_emval_|emscripten_get_now$)",sym) || error("unresolved Julia/host dependency for $name: $sym")
        push!(imports,sym)
        push!(statements,replace(line,r" #\d+.*$"=>""))
    end
    # Julia lowers numeric lookups to switch tables or private constants,
    # depending on the Julia and LLVM versions. Copy only referenced literals.
    constants=String[]
    referenced=Set(m.match for m in eachmatch(r"@(?:switch\.table\.[\w.]+|_j_const\d+)\b",combined))
    for line in split(llvm,'\n')
        startswith(line,"@") || continue
        first(split(line,' ';limit=2)) in referenced || continue
        occursin(r"= private unnamed_addr constant (?:\[\d+ x (?:double|float|i\d+)\]|double|float|i\d+) ",line) ||
            error("unsupported LLVM constant in $name")
        push!(constants,line)
    end
    ir=join((triple,join(constants,"\n"),replace(combined,r" #\d+"=>""),join(statements,"\n")),"\n")
    ll=joinpath(dir,String(name)*".ll"); obj=ll*".o"
    write(ll,ir)
    run(`llc -O3 -mtriple=wasm32-unknown-emscripten -mattr=+simd128,+bulk-memory -filetype=obj $ll -o $obj`)
    return obj
end
function cstring(io,id,s;metadata=false)
    data=join(("\\"*string(b,base=16,pad=2) for b in codeunits(s)))
    suffix=metadata ? "section \"em_embind\", align 1" : "align 1"
    println(io,"@",id," = private constant [",ncodeunits(s)+1," x i8] c\"",data,"\\00\", ",suffix)
end
function invoker(io,name,kind,result,args;sym=name)
    arg_types=[result;args]
    println(io,"@sig_",name," = private constant [",length(arg_types)," x ptr] [",join(("ptr @type_"*String(t) for t in arg_types),", "),"]")
    println(io,"@caller_",name," = private global i32 0")
    cstring(io,"descriptor_"*name,"v"*string(kind)*"t"*lpad(string(length(args)),2,'0');metadata=true)
    params = kind==3 ? String[] : ["i32 %obj","i32 %key"]
    append!(params,[wire_type(t)*" %a"*string(i) for (i,t) in enumerate(args)])
    println(io,"define ",wire_type(result)," @",sym,"(",join(params,", "),") {")
    println(io,"  %frame = alloca [",max(1,length(args))," x double], align 8")
    for (i,t) in enumerate(args)
        t==:handle && println(io,"  call void @_emval_incref(i32 %a",i,")")
        println(io,"  %p",i," = getelementptr double, ptr %frame, i32 ",i-1)
        println(io,"  store ",wire_type(t)," %a",i,", ptr %p",i)
    end
    println(io,"  %inv = load i32, ptr @caller_",name)
    obj,key=kind==3 ? ("0","0") : ("%obj","%key")
    println(io,"  %r = call double @_emval_invoke(i32 %inv,i32 ",obj,",i32 ",key,",ptr null,ptr %frame)")
    if result==:double
        println(io,"  ret double %r\n}")
    else
        println(io,"  %h = fptoui double %r to i32\n  ret i32 %h\n}")
    end
    return "  %i$name = call i32 @_emval_create_invoker(i32 $(length(arg_types)),ptr @sig_$name,i32 $kind)\n  store i32 %i$name,ptr @caller_$name"
end
function binding(io,name,result,args)
    n=length(args); tag=String(name)
    cstring(io,"public_"*tag,tag)
    cstring(io,"signature_"*tag,(result==:double ? "di" : "ii")*join(t==:double ? "d" : "i" for t in args))
    cstring(io,"descriptor_"*tag,"ftf"*lpad(string(n),2,'0');metadata=true)
    println(io,"@types_",name," = private constant [",n+1," x ptr] [",join(("ptr @type_"*String(t) for t in [result;args]),", "),"]")
    println(io,"declare ",wire_type(result)," @ui_",name,"(",join(wire_type.(args),", "),")")
    params=[wire_type(t)*" %a"*string(i) for (i,t) in enumerate(args)]
    println(io,"define internal ",wire_type(result)," @invoke_",name,"(",join(["i32 %ctx";params],", "),") {")
    println(io,"  %r = call ",wire_type(result)," @ui_",name,"(",join(params,", "),")")
    for (i,t) in enumerate(args)
        t==:handle && println(io,"  call void @_emval_decref(i32 %a",i,")")
    end
    println(io,"  ret ",wire_type(result)," %r\n}")
    return "  call void @_embind_register_function(ptr @public_$name,i32 $(n+1),ptr @types_$name,ptr @signature_$name,ptr @invoke_$name,ptr @ui_$name,i32 0,i32 0)"
end
function build(output)
    mktempdir() do dir
        imports=Set{String}()
        objs=[leaf_object(dir,name,fn,args,imports) for (name,fn,_,args) in providers]
        io=IOBuffer()
        println(io,triple)
        print(io,"""
        @arena = internal global [$(PaintGeometryKernel.WORKSPACE_SIZE) x i8] zeroinitializer, align 16
        @settings_options = internal global [6 x i64] zeroinitializer, align 8
        define i32 @wire_options() { ret i32 ptrtoint (ptr @settings_options to i32) }
        @toolbar_metrics = internal global [60 x double] zeroinitializer, align 8
        define i32 @wire_toolbar_metrics() { ret i32 ptrtoint (ptr @toolbar_metrics to i32) }
        @panel_layout = internal global [28 x double] zeroinitializer, align 8
        define i32 @wire_panel_layout() { ret i32 ptrtoint (ptr @panel_layout to i32) }
        @scene_ui = internal global [128 x i8] zeroinitializer, align 8
        define i32 @wire_scene_ui() { ret i32 ptrtoint (ptr @scene_ui to i32) }
        @picker_pixels = internal global [65536 x i8] zeroinitializer, align 16
        @picker_textures = internal global [144 x i8] zeroinitializer, align 8
        define i32 @wire_picker_pixels() { ret i32 ptrtoint (ptr @picker_pixels to i32) }
        define i32 @wire_picker_textures() { ret i32 ptrtoint (ptr @picker_textures to i32) }
        @widget_registry = internal global [4 x i32] zeroinitializer, align 4
        @table_input = internal global [6 x i32] zeroinitializer, align 4
        define i32 @wire_table_input() { ret i32 ptrtoint (ptr @table_input to i32) }
        @widget_input = internal global [12 x i32] zeroinitializer, align 4
        define i32 @wire_widget_input() { ret i32 ptrtoint (ptr @widget_input to i32) }
        define i32 @wire_widget_registry() { ret i32 ptrtoint (ptr @widget_registry to i32) }
        define i32 @wire_workspace() { ret i32 ptrtoint (ptr @arena to i32) }
        declare ptr @malloc(i32)
        declare ptr @realloc(ptr,i32)
        define i32 @wire_resize_slots(i32 %address,i32 %size) {
          %p = inttoptr i32 %address to ptr
          %resized = call ptr @realloc(ptr %p,i32 %size)
          %r = ptrtoint ptr %resized to i32
          ret i32 %r
        }
        declare void @free(ptr)
        declare void @llvm.memcpy.p0.p0.i32(ptr,ptr,i32,i1)
        define void @wire_free(i32 %address) {
          %p = inttoptr i32 %address to ptr
          call void @free(ptr %p)
          ret void
        }
        define i32 @wire_copy_text(i32 %address) {
          %src = inttoptr i32 %address to ptr
          %units = load i32,ptr %src
          %bytes = shl i32 %units,1
          %size = add i32 %bytes,6
          %copy = call ptr @malloc(i32 %size)
          call void @llvm.memcpy.p0.p0.i32(ptr %copy,ptr %src,i32 %size,i1 false)
          %wire = ptrtoint ptr %copy to i32
          %h = call i32 @wire_unpack_text(i32 %wire)
          ret i32 %h
        }
        declare void @_embind_register_std_wstring(ptr,i32,ptr)
        declare void @_embind_register_emval(ptr)
        declare void @_embind_register_float(ptr,ptr,i32)
        declare void @_embind_register_integer(ptr,ptr,i32,i32,i32)
        declare void @_embind_register_function(ptr,i32,ptr,ptr,ptr,ptr,i32,i32)
        declare void @_emval_incref(i32)
        declare void @_emval_decref(i32)
        declare i32 @_emval_create_invoker(i32,ptr,i32)
        declare double @_emval_invoke(i32,i32,i32,ptr,ptr)
        """)
        for t in (:handle,:double,:int,:text)
            cstring(io,"type_"*String(t),"Vellum "*String(t))
        end
        init = ["  call void @_embind_register_std_wstring(ptr @type_text,i32 2,ptr @type_text)",
                "  call void @_embind_register_emval(ptr @type_handle)",
                "  call void @_embind_register_float(ptr @type_double,ptr @type_double,i32 8)",
                "  call void @_embind_register_integer(ptr @type_int,ptr @type_int,i32 4,i32 -2147483648,i32 2147483647)"]
        push!(init,invoker(io,"number",3,:handle,[:double];sym="wire_number"),
                   invoker(io,"value",3,:double,[:handle];sym="wire_value"))
        push!(init,invoker(io,"pack_text",3,:text,[:handle];sym="wire_pack_text"),
                   invoker(io,"unpack_text",3,:handle,[:text];sym="wire_unpack_text"))
        descriptors = ["number","value","pack_text","unpack_text"]
        for sym in sort!(collect(imports))
            if startswith(sym,"wire_wide_")
                value=String(hex2bytes(sym[11:end]))
                units=transcode(UInt16,value)
                # Embind std::u16string wire layout is a unit count followed by UTF-16.
                append!(units,UInt16[0])
                count=length(units)-1
                layout="{ i32, [$(length(units)) x i16] }"
                data=join(("i16 "*string(u) for u in units),",")
                println(io,"@",sym,"_bytes = private constant ",layout," { i32 ",count,", [",length(units)," x i16] [",data,"] }, align 4")
                println(io,"define i32 @",sym,"() { ret i32 ptrtoint (ptr @",sym,"_bytes to i32) }")
            elseif startswith(sym,"wire_string_")
                value=String(hex2bytes(sym[13:end]))
                cstring(io,sym*"_bytes",value)
                println(io,"define i32 @$sym() { ret i32 ptrtoint (ptr @",sym,"_bytes to i32) }")
            elseif sym=="wire_method_5double"
                push!(init,invoker(io,sym,1,:handle,fill(:double,5)))
                push!(descriptors,sym)
            elseif occursin(r"^wire_(?:method|invoke)_\d+$",sym)
                kind=occursin("method",sym) ? 1 : 0
                n=parse(Int,last(split(sym,'_')))
                push!(init,invoker(io,sym,kind,:handle,fill(:handle,n)))
                push!(descriptors,sym)
            end
        end
        for (name,_,ret,types) in providers
            push!(init,binding(io,name,ret,types))
            push!(descriptors,String(name))
        end
        refs=join(("ptr @descriptor_"*id for id in descriptors),", ")
        println(io,"@llvm.used = appending global [",length(descriptors)," x ptr] [",refs,"], section \"llvm.metadata\"")
        println(io,"define internal void @register_wire() {\n",join(init,"\n"),"\n  ret void\n}")
        println(io,"@llvm.global_ctors = appending global [1 x {i32,ptr,ptr}] [{i32,ptr,ptr} {i32 65535,ptr @register_wire,ptr null}]")
        path=joinpath(dir,"bindings.ll")
        write(path,take!(io))
        obj=path*".o"; run(`llc -mtriple=wasm32-unknown-emscripten -filetype=obj $path -o $obj`)
        generated=joinpath(dir,"programs.js")
        run(`emcc -O2 -fno-rtti -lembind --no-entry -sENVIRONMENT=web -sSINGLE_FILE=1 -sSINGLE_FILE_BINARY_ENCODE=0 -sWASM_ASYNC_COMPILATION=0 -sDYNAMIC_EXECUTION=0 -sFILESYSTEM=0 -sEXPORTED_RUNTIME_METHODS=HEAPF32,HEAPU8 -sINITIAL_MEMORY=16777216 -sALLOW_MEMORY_GROWTH=1 -sABORTING_MALLOC=1 -sSTACK_SIZE=65536 $objs $obj -o $generated`)
        mktemp(dirname(abspath(output))) do temp, io
            license=read(joinpath(ui_src,"..","assets","Emscripten-LICENSE.txt"),String)
            print(io,"/*\n",license,"\n*/\n")
            write(io, read(generated))
            close(io)
            chmod(temp, 0o644)
            Base.Filesystem.rename(temp, abspath(output))
        end
    end
end
build(isempty(ARGS) ? joinpath(ui_src,"..","assets","wasm","browser-programs.js") : only(ARGS))
