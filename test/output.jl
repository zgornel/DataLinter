@testset "OutputInterface" begin
    import DataLinter.LinterCore: Linter
    import DataLinter.OutputInterface as OI
    TEST_PATH = abspath(dirname(@__FILE__))
    kb = nothing
    filepath = joinpath(TEST_PATH, "data", "imbalanced_data.csv")
    codepath = joinpath(TEST_PATH, "code", "r_snippet_imbalanced.r")
    config_path = joinpath(TEST_PATH, "test_config.toml")
    config = DataLinter.LinterCore.load_config(config_path)
    ctx = DataLinter.DataInterface.build_data_context(filepath, read(codepath, String))
    out = DataLinter.lint(ctx, kb; config = config)
    @test OI.score(out; normalize = true) isa Number
    @test OI.score(out; normalize = false) isa Number
    buf = IOBuffer()
    @test OI.process_output(
        out;
        buffer = buf,
        show_stats = false,
        show_passing = false,
        show_na = false
    ) == nothing  # just run it

    # HTML output with results and with nothing to show (DL-014)
    for (lintout, show_passing) in ((out, true), (out, false), (empty(out), false))
        buf = IOBuffer()
        @test OI.process_output(
            lintout;
            output_type = :html,
            buffer = buf,
            show_passing,
        ) === nothing
        html = String(take!(buf))
        @test occursin("<table", html)
        @test occursin("Linter name", html)
    end
end

@testset "Messages with non-ASCII values (DL-088)" begin
    import DataLinter.KnowledgeBaseNative: process_for_printing
    import DataLinter.LinterCore: Linter, FailedCheck, PassedCheck
    import DataLinter.OutputInterface as OI
    # Cut points that fall inside multi-byte characters must not throw
    # (prefixes 1 and 3 put byte 50 inside an "é")
    for prefix in 0:3
        values = [repeat("a", prefix) * repeat("é", 40), "Région Sud"]
        out = process_for_printing(values)
        @test isvalid(out)
        @test endswith(out, "... (2 in total)")
        @test length(out) == 50 + length("... (2 in total)")
    end
    @test process_for_printing(["é"]) == "\"é\""

    # An error while building a message is replaced, not propagated
    linter = Linter(
        name = :bad_message,
        description = "",
        f = identity,
        failure_message = (loc, res) -> error("boom"),
        correct_message = (loc, res) -> "ok",
        warn_level = "warning",
        query = nothing,
        query_match_type = nothing,
        programming_language = nothing,
        requirements = Dict{String, Any}()
    )
    msg = OI.get_linter_message(linter, FailedCheck(), "col")
    @test msg isa String && occursin("could not be built", msg)
    @test OI.get_linter_message(linter, PassedCheck(), "col") == "ok"
end
