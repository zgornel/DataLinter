# The same data must give the same linting results whatever the file format,
# and the shipped data files must trigger the linters they were made for.

const FORMAT_CODES = [nothing, "r_snippet_binomial.r", "r_snippet_lm.r"]

# Files whose .csv, .arrow and .parquet versions hold the same values.
# `data.parquet` is not compared: it is a different dataset (802 rows, no date
# column) from `data.csv`/`data.arrow` (1000 rows).
const FORMAT_FILES = [
    ("correlated_data", ["arrow", "parquet"]),
    ("correlated_target_data", ["arrow", "parquet"]),
    ("imbalanced_data", ["arrow", "parquet"]),
    ("data", ["arrow"]),
]

# Known differences between formats: (file, format, linter, location) => issue
const KNOWN_FORMAT_DIFFERENCES = Dict(
    ("correlated_data", "parquet", "vif_colinearity", "dataset") => "DL-073",
)

# (file, code, linter, location) => expected status in every format, or
# expected status => issue when a known bug gives another status.
const FILE_VERDICTS = [
    ("correlated_data", nothing, "vif_colinearity", "dataset") => "FAIL",
    ("correlated_data", nothing, "cnc_colinearity", "dataset") => "FAIL",
    ("correlated_target_data", "r_snippet_lm.r", "R_colinearity_with_target", "dataset") => "FAIL",
    ("imbalanced_data", "r_snippet_imbalanced.r", "imbalanced_target_variable", "dataset") => "FAIL",
    ("imbalanced_data", "r_snippet_imbalanced.r", "R_imbalanced_target_variable", "dataset") => "FAIL",
    ("imbalanced_data", "r_snippet_imbalanced.r", "R_glmmTMB_binomial_modelling", "dataset") => "PASS",
    ("imbalanced_data", "r_snippet_binomial.r", "R_glmmTMB_binomial_modelling", "dataset") => "FAIL",
    ("data", nothing, "empty_example", "row=10") => "FAIL",
    ("data", nothing, "empty_example", "row=11") => "FAIL",
    ("data", nothing, "negative_values", "column='x1'") => "FAIL",
    ("data", nothing, "int_as_float", "column='x4'") => "FAIL",
    ("data", nothing, "duplicate_examples", "dataset") => ("FAIL" => "DL-003"),  # rows 12 and 13 are equal
    ("data", nothing, "vif_colinearity", "dataset") => ("PASS" => "DL-004"),
]

format_ctx(base, ext, code) = begin
    file = joinpath(TESTDIR, "data", "$base.$ext")
    isnothing(code) ? DI.build_data_context(file) : DI.build_data_context(file, read(joinpath(TESTDIR, "code", code), String))
end

# Values of every column, as strings so that e.g. `String7` and `String` compare equal.
column_values(ctx) = begin
    tbl = DI.get_context_data(ctx)
    Dict(n => string.(collect(Tables.getcolumn(tbl, n))) for n in Tables.columnnames(tbl))
end

@testset "Format consistency" begin
    config = LC.load_config(joinpath(TESTDIR, "test_config.toml"))
    formats_of(base) = ["csv"; last(only(filter(f -> first(f) == base, FORMAT_FILES)))]
    cache = Dict{Tuple{String, String, Any}, Dict{Tuple{String, String}, String}}()
    statuses(base, ext, code) = get!(() -> lint_statuses(format_ctx(base, ext, code); config), cache, (base, ext, code))

    @testset "$base.$ext matches $base.csv" for (base, exts) in FORMAT_FILES, ext in exts
        # Premise: the files hold the same values.
        @test column_values(format_ctx(base, ext, nothing)) == column_values(format_ctx(base, "csv", nothing))
        for code in FORMAT_CODES
            expected, actual = statuses(base, "csv", code), statuses(base, ext, code)
            differing = sort!([k for k in union(keys(expected), keys(actual)) if get(expected, k, "-") != get(actual, k, "-")])
            known = filter(k -> haskey(KNOWN_FORMAT_DIFFERENCES, (base, ext, k...)), differing)
            # The code file is part of both sides so that a failure names it.
            @test (code, [(k, get(expected, k, "-"), get(actual, k, "-")) for k in setdiff(differing, known)]) == (code, [])
            for k in keys(expected)
                issue = get(KNOWN_FORMAT_DIFFERENCES, (base, ext, k...), nothing)
                isnothing(issue) && continue
                @testset "$(k[1]) at $(k[2]) (known bug $issue)" begin
                    @test_broken get(actual, k, "-") == expected[k]
                end
            end
        end
    end

    @testset "$base: $linter at $loc" for ((base, code, linter, loc), verdict) in FILE_VERDICTS
        expected, issue = verdict isa Pair ? (first(verdict), last(verdict)) : (verdict, nothing)
        for ext in formats_of(base)
            status = get(statuses(base, ext, code), (linter, loc), "-")
            known_format_issue = get(KNOWN_FORMAT_DIFFERENCES, (base, ext, linter, loc), nothing)
            if isnothing(issue) && isnothing(known_format_issue)
                @test (ext, status) == (ext, expected)
            else
                @testset "$ext (known bug $(something(issue, known_format_issue)))" begin
                    @test_broken (ext, status) == (ext, expected)
                end
            end
        end
    end
end
