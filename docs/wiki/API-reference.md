# API reference

From the checkout root, run `julia --project=docs -e 'using Pkg; Pkg.instantiate()'`, followed by `julia --project=docs docs/make.jl`. Open `docs/build/index.html` for runnable examples of drawing a shape, capturing text, editing a retained node, exporting a frame and opening a panel. Each recipe links to its methods. Use the sidebar's source-file index or search box to look up other definitions. [Recipes in the documentation source](../src/index.md)

For the same docstrings in Julia, enter help mode with `?` and type `Vellum.rasterize`. In a Julia-enabled VS Code workspace, hover over the function name at a call site. Use a qualified name to look up an internal helper, for example `Vellum.OpenGLBackend.glx_extension`.

## Check source docstrings

From the checkout root, run these commands with Julia 1.13.

```sh
julia tools/check_docstrings_test.jl
julia tools/check_docstrings.jl
julia tools/check_docstrings.jl --check
```

The audit records each definition's path, line, column and signature in `reports/docstrings.tsv`. The adjacent summary groups rows by status, and the source index records the SHA-256 digest of each inspected file. The companion TOML records the revision, working-tree state and hashes of all three TSV files. Pass an output TSV path to write the audit and its companion files there.

Start the docstring with an indented Julia signature. Use the method's dispatch types and the names of any keywords you show. Follow the heading with the contract, including units, what is mutated, who owns the result and when errors propagate. The audit detects missing documentation, mismatched headings, unrelated signatures, empty bodies and common placeholder text. `--check` exits unsuccessfully while any of these gaps remain.

Review the corresponding headings, field invariants and callback behavior in the source and generated reference. A callback or field with an enclosing docstring points to the place where you can verify its behavior. Interpolated docstrings require inspection in Julia help. The Documenter build also runs the `jldoctest` examples.
