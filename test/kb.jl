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

    @testset "has_uncommon_signs" begin
        import DataLinter.LinterCore: FailedCheck, PassedCheck
        _check(v) = KBN.has_uncommon_signs(eltype(v), v, skipmissing(v), "x")

        # balanced signs pass
        @test _check([fill(1.0, 500); fill(-1.0, 500)]) isa PassedCheck
        # a few NaNs among many values are uncommon (DL-009: NaNs were never counted)
        @test _check([fill(1.0, 2000); NaN]) isa FailedCheck
        @test _check(Union{Missing, Float64}[fill(1.0, 2000); NaN; missing]) isa FailedCheck
        # the threshold depends on the number of values (DL-009: it was always 2)
        @test _check([fill(1, 1000 - 3); fill(-1, 3)]) isa PassedCheck   # <= 1000 values: threshold 2
        @test _check([fill(1, 2000 - 3); fill(-1, 3)]) isa FailedCheck   # > 1000 values: threshold 5
        @test _check([fill(1, 2000 - 6); fill(-1, 6)]) isa PassedCheck
    end
end
