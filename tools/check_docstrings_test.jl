using Test
include("check_docstrings.jl")

@testset "Source docstring audit" begin
    source = replace(raw"""
        module Example

        '''
            Example.answer(x::Int; limit=1)::Int

        Return the bounded integer answer.
        '''
        @inline answer(x::Int; limit=1) = min(x, limit)

        '''
            answer(x::String)

        An incorrect dispatch heading.
        '''
        answer(x::Float64) = x
        answer(x::Bool) = x

        '''
            Wrong.qualified(x::Int)

        A heading for a different module.
        '''
        qualified(x::Int) = x

        '''
            Base.getindex(x::Options, index::Int)

        Get the value at the given index.
        '''
        Base.getindex(x::Options, index::Int) = x.value

        '''
            unrelated(x::Int)
            another_function(x::Int)

        An unrelated heading in the same block.
        '''
        unrelated(x::Int) = x

        '''
            placeholder(x::Int)

        TODO write this description.
        '''
        placeholder(x::Int) = x

        '''
            empty_body(x::Int)
        '''
        empty_body(x::Int) = x

        typed(x::Int) = x
        @doc "    typed(::Int)\n\nReturn the argument." typed(::Int)

        '''
            (::Options)(index::Int)

        Read the default value by index.
        '''
        (opts::Options)(index::Int) = opts.value

        '''
            Options

        Keep a nonnegative default value.
        '''
        struct Options
            value::Int
        end

        '''
            run_jobs(values)

        Double the value supplied to the mapping callback.
        '''
        run_jobs(values) = map(x -> 2x, values)
        missing_owner(values) = map(x -> 2x, values)

        '''
            DEFAULT_LIMIT

        Default option value.
        '''
        const DEFAULT_LIMIT = 2

        low, high = (1, 3)
        @enum State begin
            pending=1
            running
        end
        end
        """, "'''" => "\"\"\"")
    rows = audit_documentation(source,"src/example.jl")
    status(signature) = only(row.status for row in rows if row.signature == signature)
    @test status("answer(x::Int; limit=1)") === :matched
    @test status("answer(x::Float64)") === :signature_mismatch
    @test status("answer(x::Bool)") === :missing
    @test status("qualified(x::Int)") === :signature_mismatch
    @test status("Base.getindex(x::Options, index::Int)") === :matched
    @test status("unrelated(x::Int)") === :unrelated_signature
    @test status("placeholder(x::Int)") === :placeholder
    @test status("empty_body(x::Int)") === :empty_body
    @test status("typed(x::Int)") === :matched
    @test status("(opts::Options)(index::Int)") === :matched
    @test status("value") === :field_review
    @test status("DEFAULT_LIMIT") === :matched
    @test all(status(name) === :missing for name in ("low","high","pending","running"))
    callbacks = Dict(row.scope => row.status for row in rows if row.kind === :closure)
    @test callbacks["Example.run_jobs"] === :callback_review
    @test callbacks["Example.missing_owner"] === :missing_enclosing_doc

    mktempdir() do root
        input = joinpath(root,"example.jl")
        output = joinpath(root,"report.tsv")
        write(input,"\"    f(values)\\n\\nIncrement each value.\"\nf(values) = map(x -> x + 1, values)\n")
        @test check_docstrings(root,output;check=true,files=["example.jl"])[:callback_review] == 1
        write(input,source)
        @test_throws ErrorException check_docstrings(root,output;check=true,files=["example.jl"])
    end
end

@testset "Short methods across JuliaSyntax versions" begin
    source = raw"""
        module ShortFixture
        "    answer()\n\nReturn the answer."
        answer() = 1
        "    Base.getindex(x::Box, i::Int)\n\nRead an element."
        Base.getindex(x::Box, i::Int)::Int = i
        "    (x::Box)(i::Int)\n\nCall the box."
        (x::Box)(i::Int) = i
        "    generic(x::T) where T\n\nReturn the input."
        generic(x::T) where T = x
        "    nested(x=1; y=2)\n\nReturn the input."
        @custom @inline nested(x=1; y=2) = x
        @doc "    explicit(x::Int)\n\nReturn the input." @custom @inline explicit(x::Int) = x
        f = x -> x
        values[1] = 2
        reinterpret(Int, values) .= 3
        reinterpret(Int, values) .+= 1
        reinterpret(Int, values) += 1
        thing.field = 3
        (low, high) = (1,2)
        end
        """
    tree = MethodSyntax.parseall(MethodSyntax.SyntaxNode,source)
    methods = scan_methods!(MethodDefinition[],tree,"src/short.jl")
    functions = filter(d -> d.kind in (:method,:callable),methods)
    @test Set(d.name for d in functions) == Set(["answer","getindex","x::Box","generic","nested","explicit"])
    @test length(functions) == 6
    @test only(d for d in functions if d.name == "nested").positional == 1
    @test only(d for d in functions if d.kind == :callable).signature == "(x::Box)(i::Int)"
    rows = audit_documentation(source,"src/short.jl")
    status(signature) = only(row.status for row in rows if row.signature == signature)
    @test status("answer()") === :matched
    @test status("Base.getindex(x::Box, i::Int)::Int") === :matched
    @test status("(x::Box)(i::Int)") === :matched
    @test status("generic(x::T) where T") === :matched
    @test status("nested(x=1; y=2)") === :matched
    @test status("explicit(x::Int)") === :matched
    @test all(row -> row.name ∉ ("values","thing"),rows)
end
