import DataLinter.LinterCore: FailedCheck, PassedCheck

@testset "KnowledgeBase" begin

    using TOML
    import DataLinter.KnowledgeBaseInterface as KB
    import DataLinter.KnowledgeBaseNative as KBN

    @testset "KnowledgeBase" begin
        @test KBN.KnowledgeBase <: DataLinter.LinterCore.AbstractKnowledgeBase
    end

    @testset "kb_load" begin
        @testset "non-existent path" begin
            kb = KB.kb_load("")
            @test typeof(kb) <: KB.AbstractKnowledgeBase
            @test kb isa DataLinter.KnowledgeBaseNative.KnowledgeBase
            @test kb.data isa Dict
            @test isempty(kb.data)
        end

        @testset "existing path" begin
            data = Dict("a" => 1)
            mktemp() do kbpath, io
                TOML.print(io, data)
                flush(io)
                kb = kb_load(kbpath)
                @test typeof(kb) <: KB.AbstractKnowledgeBase
                @test kb isa DataLinter.KnowledgeBaseNative.KnowledgeBase
                @test kb.data isa Dict
                @test kb.data == data
            end
        end
    end

    @testset "build_linters: linter groups" begin
        kb = KB.kb_load("")
        @test "all" in KBN.linter_groups()
        @test !isempty(KBN.build_linters(kb, nothing; linters = ["all"]))
        @test !isempty(KBN.build_linters(kb, nothing; linters = Any["google", "r"]))  # e.g. from JSON
        # a string is rejected instead of being iterated by character (DL-075)
        @test_throws ArgumentError KBN.build_linters(kb, nothing; linters = "all")
        # unknown groups are rejected instead of being dropped (DL-075)
        @test_throws ArgumentError KBN.build_linters(kb, nothing; linters = ["gogle"])
        @test_throws ArgumentError KBN.build_linters(kb, nothing; linters = ["google", "data.csv"])
    end

    @testset "cli_linting_workflow: --code-path" begin
        datapath = joinpath(@__DIR__, "data", "data.csv")
        configpath = joinpath(@__DIR__, "test_config.toml")
        # a missing code file is an error, not silently empty code (DL-092)
        @test_throws ArgumentError DataLinter.cli_linting_workflow(
            datapath, joinpath(@__DIR__, "code", "missing.r"), "", configpath; buffer = IOBuffer()
        )
        _, lintout = DataLinter.cli_linting_workflow(datapath, "", "", configpath; buffer = IOBuffer())
        @test !isempty(lintout)
    end

    @testset "google baseline: long_tailed_distrib (DL-008)" begin
        f = KBN.has_long_tailed_distribution
        lint_col(x; kwargs...) = f(eltype(x), x, skipmissing(x), "x"; kwargs...)

        # Deterministic N(0,1) sample: used to fail with hundreds of "outliers"
        normal = KBN.Distributions.quantile.(KBN.Distributions.Normal(), range(0.0005, 0.9995, length = 1000))
        @test lint_col(normal) isa PassedCheck
        @test lint_col(collect(1.0:1000.0)) isa PassedCheck   # uniform
        @test lint_col(normal .^ 2) isa PassedCheck           # skewed but continuous, no placeholder

        # Placeholder values pulling the mean away
        low = vcat(normal[1:750], fill(-999.0, 250))
        res = lint_col(low)
        @test res isa FailedCheck
        @test res.info == (min = -999.0,)

        high = vcat(collect(1:700), fill(9999, 300))
        res = lint_col(high)
        @test res isa FailedCheck
        @test res.info == (max = 9999.0,)

        # Constant, binary, too few values: no tail to measure
        @test lint_col(fill(3.0, 100)) isa PassedCheck
        @test lint_col(vcat(zeros(Int, 50), ones(Int, 50))) isa PassedCheck
        @test lint_col(Bool[true, false, true]) isa PassedCheck
        @test lint_col(Float64[]) isa PassedCheck

        # Missing and non-finite values are ignored
        @test lint_col(Union{Missing, Float64}[normal..., missing, NaN, Inf]) isa PassedCheck
        @test lint_col(Union{Missing, Float64}[low..., missing, NaN]) isa FailedCheck

        # Threshold is configurable
        @test lint_col(low; zscore_threshold = 10.0) isa PassedCheck

        # Not applicable to strings
        @test lint_col(["a", "b"]) isa DataLinter.LinterCore.NotAvailableCheck
    end

    @testset "has_uncommon_signs" begin
        _check(v) = KBN.has_uncommon_signs(eltype(v), v, skipmissing(v), "x")

        # balanced signs pass
        @test _check([fill(1.0, 500); fill(-1.0, 500)]) isa PassedCheck
        # a few NaNs among many values are uncommon
        @test _check([fill(1.0, 2000); NaN]) isa FailedCheck
        @test _check(Union{Missing, Float64}[fill(1.0, 2000); NaN; missing]) isa FailedCheck
        # the threshold depends on the number of values
        @test _check([fill(1, 1000 - 3); fill(-1, 3)]) isa PassedCheck   # <= 1000 values: threshold 2
        @test _check([fill(1, 2000 - 3); fill(-1, 3)]) isa FailedCheck   # > 1000 values: threshold 5
        @test _check([fill(1, 2000 - 6); fill(-1, 6)]) isa PassedCheck
    end
end
