# Helpers shared by the behaviour tests (linter fixtures, output golden files,
# format consistency).
import DataLinter.LinterCore as LC
import DataLinter.DataInterface as DI
import DataLinter.OutputInterface as OI

const TESTDIR = abspath(dirname(@__FILE__))

"""
    lint_statuses(ctx; config, linters = ["all"])

Lint `ctx` and return a `Dict` mapping `(linter_name::String, location::String)`
to the status string the output plugins print (`"PASS"`, `"FAIL"`, `"N/A"`,
`"N/A (Errored)"`).
"""
function lint_statuses(ctx; config, linters = ["all"])
    out = DataLinter.lint(ctx, nothing; config, linters)
    statuses = Dict{Tuple{String, String}, String}()
    for ((linter, loc), result) in out
        key = (string(linter.name), loc)
        @assert !haskey(statuses, key) "duplicate result for $key"
        statuses[key] = OI.get_status_string(result)
    end
    return statuses
end

"""
    lint_one(linter, data; code = nothing, params = Dict(), experiment = Dict())

Run the single linter `linter` (a `Symbol`) on the in-memory table `data` (a
`NamedTuple` of columns), with optional `code`, linter parameters `params` and
`[experiment]` section `experiment`. Returns a `Dict` mapping each location
(`"column='x'"`, `"row=2"`, `"dataset"`, ...) to its status string.
"""
function lint_one(linter::Symbol, data; code = nothing, params = Dict(), experiment = Dict())
    name = string(linter)
    config = Dict(
        "linters" => Dict(name => true),
        "parameters" => Dict(name => params),
        "experiment" => experiment,
    )
    tbl = Tables.Columns(data)
    ctx = isnothing(code) ? DI.build_data_context(tbl) : DI.build_data_context(tbl, code)
    return Dict(loc => status for ((_, loc), status) in lint_statuses(ctx; config))
end

# Golden files: set DATALINTER_UPDATE_GOLDEN=true to (re)write them instead of
# comparing. Review the diff before committing regenerated files.
const GOLDEN_PATH = joinpath(TESTDIR, "golden")
const UPDATE_GOLDEN = lowercase(get(ENV, "DATALINTER_UPDATE_GOLDEN", "false")) in ("1", "true", "yes")

# Line endings are normalised so that a checkout with `core.autocrlf` still matches.
read_golden(name) = replace(read(joinpath(GOLDEN_PATH, name), String), "\r\n" => "\n")

"""
    matches_golden(name, actual; normalize = identity)

Compare `actual` with the golden file `test/golden/<name>` after applying
`normalize` to both. With `DATALINTER_UPDATE_GOLDEN=true`, write `actual` to
the file and return `true`.
"""
function matches_golden(name, actual::AbstractString; normalize = identity)
    if UPDATE_GOLDEN
        mkpath(GOLDEN_PATH)
        write(joinpath(GOLDEN_PATH, name), actual)
        @info "Updated golden file $name"
        return true
    end
    expected = read_golden(name)
    ok = normalize(expected) == normalize(actual)
    ok || @error "Output differs from golden file $name" expected actual
    return ok
end
