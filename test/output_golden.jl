# Golden-file tests for the text, JSON and HTML output plugins.
#
# The input is a fixed, hand-built linting result, so these files change only
# when the output format changes, not when a linter's verdict changes (that is
# covered by `linter_fixtures.jl`). To regenerate after an intended format
# change:
#
#     DATALINTER_UPDATE_GOLDEN=true julia --project -e 'using Pkg; Pkg.test()'
#
# then review `git diff test/golden`.

import DataLinter.KnowledgeBaseNative as KBN
const OUTPUT_JSON = DataLinter.OutputJSON.JSON

const LintOut = Vector{Pair{Tuple{LC.Linter, String}, LC.AbstractCheck}}

golden_linter(name, warn_level; description = "Checks $name") = LC.Linter(
    name = name,
    description = description,
    f = (args...; kwargs...) -> nothing,
    failure_message = (loc, result) -> "$name failed at $loc" * (isnothing(result.info) ? "" : " ($(result.info))"),
    correct_message = (loc, result) -> "$name passed at $loc",
    warn_level = warn_level,
    query = nothing,
    query_match_type = nothing,
    programming_language = nothing,
    requirements = Dict("iterable_type" => :column),
)

# One result of each kind, at every warning level, out of severity order so
# that the sorting is exercised; non-ASCII text checks the encoding.
const GOLDEN_LINTOUT = LintOut([
    (golden_linter(:info_linter, "info"), "column='x1'") => LC.PassedCheck(),
    (golden_linter(:info_linter, "info"), "column='x2'") => LC.FailedCheck(info = 3),
    (golden_linter(:warning_linter, "warning"), "dataset") => LC.FailedCheck(),
    (golden_linter(:important_linter, "important"), "row=7") => LC.FailedCheck(info = "naïve ≥ 2"),
    (golden_linter(:experimental_linter, "experimental"), "code") => LC.PassedCheck(),
    (golden_linter(:na_linter, "warning"), "column='x1'") => LC.NotAvailableCheck(),
    (golden_linter(:errored_linter, "important"), "dataset") => LC.NotAvailableCheck(info = "MethodError"),
])

function render(lintout; kwargs...)
    buf = IOBuffer()
    OI.process_output(lintout; buffer = buf, kwargs...)
    return String(take!(buf))
end

# SummaryTables names the HTML table `st-<hash>`; the hash is not part of the format.
normalize_html(s) = replace(s, r"st-[0-9a-f]+" => "st-ID")

@testset "Output golden files" begin
    all_results = (show_passing = true, show_na = true)

    @testset "text" begin
        @test matches_golden("text_failures.txt", render(GOLDEN_LINTOUT; output_type = :text))
        @test matches_golden("text_all.txt", render(GOLDEN_LINTOUT; output_type = :text, all_results...))
        @test matches_golden(
            "text_pretty.txt",
            render(GOLDEN_LINTOUT; output_type = :text, pretty_print = true, show_stats = true, all_results...)
        )
    end

    @testset "JSON" begin
        failures = render(GOLDEN_LINTOUT; output_type = :json)
        everything = render(GOLDEN_LINTOUT; output_type = :json, all_results...)
        # Compared as data: key order inside an object is not part of the format.
        @test matches_golden("json_failures.json", failures; normalize = OUTPUT_JSON.parse)
        @test matches_golden("json_all.json", everything; normalize = OUTPUT_JSON.parse)
        # Structure, independent of the golden files.
        entries = OUTPUT_JSON.parse(everything)["linting_output"]
        @test length(entries) == length(GOLDEN_LINTOUT)
        @test all(Set(keys(e)) == Set(["name", "warn_level", "location", "description", "message", "status"]) for e in entries)
        @test [e["status"] for e in OUTPUT_JSON.parse(failures)["linting_output"]] == ["FAIL", "FAIL", "FAIL"]
    end

    @testset "HTML" begin
        @test matches_golden(
            "html_all.html",
            render(GOLDEN_LINTOUT; output_type = :html, all_results...);
            normalize = normalize_html
        )
    end

    @testset "score" begin
        # FAIL results only: important (10), warning (5), info (3)
        @test OI.score(GOLDEN_LINTOUT; normalize = false) == 18
        @test OI.score(GOLDEN_LINTOUT; normalize = true) == 6
        @test OI.score(LintOut()) == 0
    end

    @testset "unknown output type" begin
        @test_throws ErrorException render(GOLDEN_LINTOUT; output_type = :xml)
    end

    @testset "known bugs" begin
        passing_only = LintOut([first(GOLDEN_LINTOUT)])
        @testset "HTML with nothing to show (DL-014)" begin
            @test_broken render(passing_only; output_type = :html) isa String
        end
        @testset "reused buffer keeps stale bytes (DL-015)" begin
            buf = IOBuffer()
            OI.process_output(GOLDEN_LINTOUT; output_type = :json, buffer = buf, all_results...)
            OI.process_output(passing_only; output_type = :json, buffer = buf)
            @test_broken OUTPUT_JSON.parse(String(take!(buf))) == Dict("linting_output" => [])
        end
        @testset "JSON to the default stdout buffer (DL-015)" begin
            @test_broken redirect_stdout(devnull) do
                OI.process_output(GOLDEN_LINTOUT; output_type = :json) === nothing
            end
        end
        @testset "non-ASCII value lists (DL-088)" begin
            # The 50-byte cut falls inside 'é'.
            @test_broken KBN.process_for_printing(["a"^47 * "é" * "bcd"]) isa String
        end
    end
end
