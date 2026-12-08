@testset "KB native linters (.csv + R)" begin
    @testset "test_config.toml linters" begin
        import DataLinter.LinterCore: Linter
        TEST_PATH = abspath(dirname(@__FILE__))
        kb = nothing

        DATA_PATHS = [
            # .csv
            joinpath(TEST_PATH, "data", "correlated_data.csv"),
            joinpath(TEST_PATH, "data", "correlated_target_data.csv"),
            joinpath(TEST_PATH, "data", "imbalanced_data.csv"),
            joinpath(TEST_PATH, "data", "data.csv"),
        ]
        CODE_PATHS = [
            joinpath(TEST_PATH, "code", "r_snippet_binomial.r"),
            joinpath(TEST_PATH, "code", "r_snippet_imbalanced.r"),
            joinpath(TEST_PATH, "code", "r_snippet_lm.r"),
        ]

        for filepath in DATA_PATHS
            for codepath in CODE_PATHS
                config_path = joinpath(TEST_PATH, "test_config.toml")
                config = DataLinter.LinterCore.load_config(config_path)
                ctx = DataLinter.DataInterface.build_data_context(filepath, read(codepath, String))
                out = DataLinter.lint(ctx, kb; config = config)
                # Basic functionality test: output works and type assertion
                @test !isempty(out)
                @test out isa Vector{Pair{Tuple{Linter, String}, DataLinter.LinterCore.AbstractCheck}}
            end
        end
    end

    @testset "is_imbalanced_target_variable" begin
        import DataLinter.LinterCore: LintingContext, Linter, PassedCheck, FailedCheck, NotAvailableCheck
        import DataLinter.KnowledgeBaseNative: is_imbalanced_target_variable
        mkref(y) = Ref(CSV.read(IOBuffer("y\n" * join(string.(y), "\n")), Tables.Columns))
        ctx = LintingContext(target_variable = "y")
        check(y; c = ctx) = is_imbalanced_target_variable(mkref(y), c; threshold = 0.1)

        # Balanced targets with many classes pass
        @test check(repeat(1:50, 20)) isa PassedCheck
        @test check(repeat(["a", "b", "c"], 10)) isa PassedCheck
        @test check(repeat(1:30, 3)) isa PassedCheck
        # Minority classes are compared with their share under a uniform distribution
        @test check(vcat(fill(1, 90), fill(0, 10))) isa PassedCheck
        result = check(vcat(fill(1, 98), [0, 0]))
        @test result isa FailedCheck && result.info == [0]
        # A single class fails
        @test check(fill(1, 100)) isa FailedCheck
        # Numeric targets of a regression are not checked
        reg_ctx = LintingContext(target_variable = "y", analysis_subtype = "regression")
        @test check(vcat(fill(1, 98), [0, 0]); c = reg_ctx) isa NotAvailableCheck
        @test check(vcat(fill("a", 98), ["b", "b"]); c = reg_ctx) isa FailedCheck

        # R code: `lm` is a regression, `glmmTMB` is not
        TEST_PATH = abspath(dirname(@__FILE__))
        config = DataLinter.LinterCore.load_config(joinpath(TEST_PATH, "test_config.toml"))
        datapath = joinpath(TEST_PATH, "data", "imbalanced_data.csv")
        r_result(snippet) = begin
            ctx = DataLinter.DataInterface.build_data_context(datapath, read(joinpath(TEST_PATH, "code", snippet), String))
            out = DataLinter.lint(ctx, nothing; config = config, linters = ["r"])
            only(r for ((l, _), r) in out if l.name == :R_imbalanced_target_variable)
        end
        @test r_result("r_snippet_lm.r") isa NotAvailableCheck
        @test r_result("r_snippet_imbalanced.r") isa FailedCheck
    end

    @testset "process_formula_variables" begin
        import DataLinter.KnowledgeBaseNative: process_formula_variables
        data = Tables.table([1;2;3;;10;20;30;;30;40;50;;60;70;80]; header = [:y, :x1, :x2, :x3])

        formula = "y~."; target_variable, rhs = String.(split(formula, "~"))
        @test process_formula_variables(target_variable, rhs, data) == (:y, setdiff(Tables.columnnames(data), [:y]))
        @test process_formula_variables(Tables.columnindex(data, Symbol(target_variable)), rhs, data) == (:y, setdiff(Tables.columnnames(data), [:y]))

        formula = "x1~x2+x3"; target_variable, rhs = String.(split(formula, "~"))
        @test process_formula_variables(target_variable, rhs, data) == (:x1, [:x2, :x3])
        @test process_formula_variables(Tables.columnindex(data, Symbol(target_variable)), rhs, data) == (:x1, [:x2, :x3])
    end
end
