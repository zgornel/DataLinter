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
