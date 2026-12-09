using Markdown, SHA, TOML
include("method_inventory.jl")

"""
    DocstringEvidence

An attached docstring. `line` is its one-based source line. `text` is the
decoded literal, or `nothing` when the text requires evaluation.
"""
struct DocstringEvidence
    line::Int
    text::Union{Nothing,String}
end

"""
    DocumentationSource

Source documentation collected for one file. `attached` maps one-based line
and column pairs to docstrings, `explicit` carries the scope, target and text
of each separate `@doc` declaration, and `declarations` holds authored globals,
modules and fields for joining with the method inventory.
"""
struct DocumentationSource
    attached::Dict{Tuple{Int,Int},DocstringEvidence}
    explicit::Vector{Tuple{String,String,DocstringEvidence}}
    declarations::Vector{MethodDefinition}
end

"""
    DOC_REVIEW_STATES

Audit outcomes that require reading the prose or evaluating generated docs.
"""
const DOC_REVIEW_STATES = (:callback_review,:field_review,:dynamic_review)

"""
    DOCSTRING_TABLES

Filename suffixes for the audit, source digest index and status totals.
"""
const DOCSTRING_TABLES = (;audit=".tsv",sources="-sources.tsv",summary="-summary.tsv")

"""
    docstring_evidence(node)

Decode the literal text and retain the JuliaSyntax node's one-based line.
Keep the text unresolved when the string uses interpolation.
"""
function docstring_evidence(node)
    parsed = Meta.parse(method_text(node);raise=false)
    line,_ = MethodSyntax.source_location(node)
    return DocstringEvidence(line,parsed isa String ? parsed : nothing)
end

"""
    documentation_bindings(node)

Return each identifier assigned by a binding or destructuring declaration.
Recurse through type annotations, assignments, splats and tuples.
"""
function documentation_bindings(node)
    kind = method_kind(node)
    kids = method_children(node)
    kind == "Identifier" && return [method_text(node)]
    kind in ("::","=","...") && return documentation_bindings(first(kids))
    kind == "tuple" && return reduce(vcat,documentation_bindings.(kids);init=String[])
    return String[]
end

"""
    scan_documentation!(docs, node, file, scope=(), placement=:module, attached=nothing)

Add attachments, explicit docs and declarations to `docs` for the given file.
Use the enclosing scope and placement to distinguish globals, struct fields
and local assignments. Forward the wrapper's attachment to its definition.
"""
function scan_documentation!(docs,node,file,scope=(),placement=:module,attached=nothing)
    kind = method_kind(node)
    args = method_children(node)
    if kind == "doc"
        return scan_documentation!(docs,last(args),file,scope,placement,docstring_evidence(first(args)))
    end
    if attached !== nothing
        docs.attached[MethodSyntax.source_location(node)] = attached
    end
    if kind == "macrocall"
        name = method_binding(first(args))
        if name == "doc" && length(args) == 3
            evidence = docstring_evidence(args[2])
            target = last(args)
            if method_kind(target) in ("function","macro","struct","abstract","primitive","const","global") || wrapped_method(target)
                scan_documentation!(docs,target,file,scope,placement,evidence)
            else
                push!(docs.explicit,(join(scope,'.'),method_text(target),evidence))
            end
            return docs
        elseif name == "enum" && placement == :module
            for value in args[3:end]
                members = method_kind(value) == "block" ? method_children(value) : (value,)
                for member in members, binding in documentation_bindings(member)
                    record_definition!(docs.declarations,file,member,scope,:global,binding,binding,-1,:enum)
                end
            end
            return docs
        elseif name in ("inline","noinline","generated","kwdef","static","eval","draw_kernel","browser") ||
               attached !== nothing && wrapped_method(node)
            for child in args[2:end]
                scan_documentation!(docs,child,file,scope,placement,child === last(args) ? attached : nothing)
            end
            return docs
        end
    elseif kind in ("module","baremodule")
        name = method_text(first(args))
        record_definition!(docs.declarations,file,node,scope,:module,name,name,-1,:julia)
        return scan_documentation!(docs,last(args),file,(scope...,name),:module)
    elseif kind in ("struct","abstract","primitive")
        name = method_binding(first(args))
        kind == "struct" && scan_documentation!(docs,last(args),file,(scope...,name),:field)
        return docs
    elseif kind in ("const","global")
        for declaration in args
            scan_documentation!(docs,declaration,file,scope,kind == "const" && placement == :field ? :field : :binding,attached)
        end
        return docs
    elseif kind in ("function","macro") || short_method(node)
        binding = signature_call(first(args))
        name = method_kind(binding) == "call" ? method_binding(first(method_children(binding))) : method_binding(binding)
        scoped = (scope...,kind == "macro" ? "@"*name : name)
        for child in args[2:end]
            scan_documentation!(docs,child,file,scoped,:local)
        end
        return docs
    end
    declaration = placement == :binding || placement == :module && kind == "=" ||
                  placement == :field && kind in ("Identifier","::","=")
    if declaration
        category = placement == :field ? :field : :global
        for name in documentation_bindings(node)
            record_definition!(docs.declarations,file,node,scope,category,name,name,-1,:julia)
        end
    end
    child_placement = kind in ("toplevel","block","if","elseif","else","try","catch","finally","quote") ? placement : :local
    for child in args
        scan_documentation!(docs,child,file,scope,child_placement)
    end
    return docs
end

"""
    documentation_qualifier(ex)

Return the written module path of a qualified binding, using an empty string
for an unqualified spelling. Descend into a parametrized binding's base.
"""
function documentation_qualifier(ex)
    ex isa Expr || return ""
    ex.head == :curly && return documentation_qualifier(first(ex.args))
    ex.head == :. || return ""
    parent = first(ex.args)
    ancestor = documentation_qualifier(parent)
    return isempty(ancestor) ? documentation_name(parent) : ancestor*"."*documentation_name(parent)
end

"""
    documentation_name(ex)

Return the written name of the Julia binding, or an empty string when the
expression has no named binding.
"""
function documentation_name(ex)
    ex isa Symbol && return string(ex)
    ex isa QuoteNode && return documentation_name(ex.value)
    ex isa Expr || return ""
    ex.head == :. && return documentation_name(last(ex.args))
    ex.head in (:curly,:where,:(::),:<:) && return documentation_name(first(ex.args))
    return ""
end

"""
    documentation_argument(argument)

Return an argument's dispatch type and flags for an optional position and
variadic arity. Use `Any` for an untyped argument.
"""
function documentation_argument(argument)
    optional = argument isa Expr && argument.head == :kw
    arg = optional ? first(argument.args) : argument
    vararg = arg isa Expr && arg.head == :...
    arg = vararg ? first(arg.args) : arg
    type = arg isa Expr && arg.head == :(::) ? last(arg.args) : :Any
    return (;type,vararg,optional)
end

"""
    documentation_signature(expression; namespace="")

Extract the binding, written qualifier, positional dispatch and keyword names
from a parsed signature. `namespace` is the enclosing module path for a
source definition. The input expression is left intact.
"""
function documentation_signature(expression;namespace="")
    ex = deepcopy(expression)
    ex isa Expr && Base.remove_linenums!(ex)
    if ex isa Expr && ex.head == :->
        ex = first(ex.args)
    elseif ex isa Expr && ex.head == :call && first(ex.args) == :→
        ex = ex.args[2]
    end
    parameters = Any[]
    while ex isa Expr && ex.head in (:where, :(::))
        ex.head == :where && append!(parameters,ex.args[2:end])
        ex = first(ex.args)
    end
    if ex isa Expr && ex.head in (:call,:macrocall)
        receiver = first(ex.args)
        callable = receiver isa Expr && receiver.head == :(::) ? last(receiver.args) : nothing
        name = callable === nothing ? documentation_name(receiver) : ""
        if ex.head == :macrocall
            name = chopprefix(name,"@")
        end
        qualifier = documentation_qualifier(receiver)
        positional = NamedTuple[]
        keywords = String[]
        for arg in ex.args[2:end]
            arg isa LineNumberNode && continue
            if arg isa Expr && arg.head == :parameters
                for kw in arg.args
                    keyword = kw isa Expr && kw.head in (:kw,:...) ? first(kw.args) : kw
                    push!(keywords,documentation_name(keyword))
                end
            else
                push!(positional,documentation_argument(arg))
            end
        end
        return (;name,qualifier,namespace,dispatch=(;callable,positional,parameters),keywords)
    end
    return (;name=documentation_name(ex),qualifier=documentation_qualifier(ex),namespace,
        dispatch=nothing,keywords=String[])
end

"""
    documentation_heading(code)

Parse each expression in a Markdown code block as a signature heading. Keep
an unrecognized entry so the caller can flag the block for correction.
"""
function documentation_heading(code)
    values = Meta.parseall(code)
    return [documentation_signature(ex) for ex in values.args if !(ex isa LineNumberNode)]
end

"""
    matches_documentation(wanted, candidate)

Check that the heading matches the source binding and typed dispatch. Check
the candidate's qualifier and keywords when the heading includes them.
"""
function matches_documentation(wanted,candidate)
    isempty(wanted.name) && (wanted.dispatch === nothing || wanted.dispatch.callable === nothing) && return false
    candidate.name == wanted.name && candidate.dispatch == wanted.dispatch || return false
    issubset(candidate.keywords,wanted.keywords) || return false
    prefix = candidate.qualifier
    isempty(prefix) && return true
    isempty(wanted.qualifier) || return prefix == wanted.qualifier
    return prefix == wanted.namespace || endswith(wanted.namespace,"."*prefix)
end

"""
    documentation_namespace(definition)

Return the definition's written scope with the Vellum root added for included
source files. Use the written scope directly in other repository directories.
"""
function documentation_namespace(definition)
    scope = definition.scope
    if startswith(definition.file,"src/") && scope != "Vellum" && !startswith(scope,"Vellum.")
        return isempty(scope) ? "Vellum" : "Vellum."*scope
    end
    return scope
end

"""
    checked_docstring(evidence, wanted, known)

Return the audit status and the literal heading when available. Compare
headings with the target and its known overloads before checking the body.
"""
function checked_docstring(evidence,wanted,known)
    evidence === nothing && return (:missing,"")
    evidence.text === nothing && return (:dynamic_review,"")
    markdown = Markdown.parse(evidence.text)
    isempty(markdown.content) && return (:empty_body,"")
    head = first(markdown.content)
    head isa Markdown.Code || return (:missing_signature,"")
    candidate = documentation_heading(head.code)
    any(heading -> matches_documentation(wanted,heading),candidate) ||
        return (:signature_mismatch,head.code)
    all(heading -> any(signature -> matches_documentation(signature,heading),known),candidate) ||
        return (:unrelated_signature,head.code)
    body = strip(sprint(show,MIME"text/plain"(),Markdown.MD(markdown.content[2:end])))
    isempty(body) && return (:empty_body,head.code)
    occursin(r"(?im)^\s*(TODO\b|TBD\b|FIXME\b|undocumented\b|to be documented\b|add docs here\b)",body) &&
        return (:placeholder,head.code)
    return (:matched,head.code)
end

"""
    enclosing_evidence(definition, attached)

Return the closest attachment that encloses a callback or field in the same
scope, or `nothing`. Select the owner with the latest starting position.
"""
function enclosing_evidence(definition,attached)
    owners = filter(attached) do (owner,doc)
        owner.kind in (:closure,:generator,:field,:module) && return false
        starts = (owner.line,owner.column) < (definition.line,definition.column)
        scope = isempty(owner.scope) || definition.scope == owner.scope || startswith(definition.scope,owner.scope*".")
        starts && scope && definition.line <= owner.last_line
    end
    isempty(owners) && return nothing
    _,doc = last(sort!(owners;by=pair->(first(pair).line,first(pair).column)))
    return doc
end

"""
    audit_documentation(source, file)

Return source-ordered audit rows for one Julia file. Attach literal docs by
line and column, and match separate `@doc` expressions by scope and signature.
Inspect enclosing definitions when checking callbacks and field invariants.
"""
function audit_documentation(source,file)
    tree = MethodSyntax.parseall(MethodSyntax.SyntaxNode,source;filename=file)
    docs = DocumentationSource(Dict(),Tuple{String,String,DocstringEvidence}[],MethodDefinition[])
    scan_documentation!(docs,tree,file)
    definitions = scan_methods!(docs.declarations,tree,file)
    sort!(definitions;by=d->(d.line,d.column,d.kind))
    signature = Dict(d=>documentation_signature(Meta.parse(d.signature;raise=false);namespace=documentation_namespace(d))
        for d in definitions if d.kind ∉ (:closure,:generator))
    related = Dict{Tuple{String,String,Bool},Vector{NamedTuple}}()
    for (definition,heading) in signature
        key = (definition.scope,heading.name,heading.dispatch === nothing)
        push!(get!(() -> NamedTuple[],related,key),heading)
    end
    matched = Tuple{MethodDefinition,DocstringEvidence}[]
    direct = Dict{MethodDefinition,DocstringEvidence}()
    for d in definitions
        doc = get(docs.attached,(d.line,d.column),nothing)
        if doc === nothing && haskey(signature,d)
            for (scope,target,evidence) in docs.explicit
                scope == d.scope || continue
                matches_documentation(signature[d],documentation_signature(Meta.parse(target;raise=false))) || continue
                doc = evidence
                break
            end
        end
        doc === nothing && continue
        direct[d] = doc
        push!(matched,(d,doc))
    end
    return map(definitions) do d
        doc = get(direct,d,nothing)
        state,heading = if d.kind in (:closure,:generator) || d.kind == :field && doc === nothing
            doc = enclosing_evidence(d,matched)
            status = doc === nothing ? :missing_enclosing_doc : d.kind == :field ? :field_review : :callback_review
            status,""
        else
            wanted = signature[d]
            candidates = related[(d.scope,wanted.name,wanted.dispatch === nothing)]
            checked_docstring(doc,wanted,candidates)
        end
        return (file=d.file,line=d.line,column=d.column,scope=d.scope,kind=d.kind,name=d.name,
            signature=d.signature,status=state,doc_line=doc === nothing ? 0 : doc.line,heading)
    end
end

"""
    docstring_checkout(root)

Return the revision and working-tree status when the source is a Git checkout.
An installed source tree has no recorded checkout information.
"""
function docstring_checkout(root)
    ispath(joinpath(root,".git")) || return Dict{String,Any}()
    revision = strip(read(`git -C $root rev-parse HEAD`,String))
    working_tree = !isempty(strip(read(`git -C $root status --porcelain`,String)))
    return Dict{String,Any}("revision"=>revision,"working_tree"=>working_tree)
end

"""
    check_docstrings(root, output; check=false, files=inventory_source_files(root))

Write the source digest, audit rows and status counts to three TSV files.
The companion TOML records their hashes and source revision. Return the
counts and escape tabs, newlines and backslashes in the emitted rows.
With `check=true`, raise an error after writing the reports if there are any
definite gaps. File and parse errors propagate.
"""
function check_docstrings(root,output;check=false,files=inventory_source_files(root))
    mkpath(dirname(output))
    checkout = docstring_checkout(root)
    counts = Dict{Symbol,Int}()
    escape(value) = replace(string(value),'\\'=>"\\\\",'\t'=>"\\t",'\n'=>"\\n",'\r'=>"\\r")
    stem = splitext(output)[1]
    source_index = stem*DOCSTRING_TABLES.sources
    open(output,"w") do io
        println(io,"file\tline\tcolumn\tscope\tkind\tname\tsignature\tstatus\tdoc_line\theading")
        open(source_index,"w") do manifest
            println(manifest,"file\tsha256")
            for file in files
                source = read(joinpath(root,file),String)
                println(manifest,file,'\t',bytes2hex(sha256(source)))
                for row in audit_documentation(source,file)
                    println(io,join(escape.(values(row)),'\t'))
                    counts[row.status] = get(counts,row.status,0)+1
                end
            end
        end
    end
    summary = stem*DOCSTRING_TABLES.summary
    open(summary,"w") do io
        println(io,"status\tdefinitions")
        for (state,total) in sort!(collect(counts);by=first)
            println(io,state,'\t',total)
        end
    end
    if !isempty(checkout)
        after = docstring_checkout(root)
        checkout["revision"] == get(after,"revision",nothing) || error("Checkout revision changed during the docstring audit")
        checkout["working_tree"] |= after["working_tree"]
    end
    outputs = (;audit=output,sources=source_index,summary)
    hashes = Dict(String(kind)=>bytes2hex(sha256(read(path))) for (kind,path) in pairs(outputs))
    metadata = merge(checkout,Dict("schema"=>1,"julia"=>string(VERSION),"artifact_sha256"=>hashes))
    open(io->TOML.print(io,metadata;sorted=true),stem*".metadata.toml","w")
    println("Audited ",sum(values(counts);init=0)," authored definitions. Wrote ",output)
    review = sum((get(counts,state,0) for state in DOC_REVIEW_STATES);init=0)
    pending = sum(values(counts);init=0)-get(counts,:matched,0)-review
    println("Found ",pending," definite gaps and ",review," manual review candidates.")
    check && pending > 0 && error("$pending definite documentation gaps remain")
    return counts
end

if abspath(PROGRAM_FILE) == @__FILE__
    verify = !isempty(ARGS) && first(ARGS) == "--check"
    arguments = verify ? ARGS[2:end] : ARGS
    root = dirname(@__DIR__)
    output = isempty(arguments) ? joinpath(root,"reports","docstrings.tsv") : abspath(only(arguments))
    check_docstrings(root,output;check=verify)
end
