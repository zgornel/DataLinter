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

    @testset "Numeric scale imbalance (DL-013)" begin
        import DataLinter.LinterCore: Linter, build_linting_context, PassedCheck, FailedCheck
        import DataLinter.KnowledgeBaseNative: R_BASELINE_LINTERS, check_numeric_scale_imbalance
        _linter = Linter(; only(filter(l -> l.name == :R_numeric_scale_imbalance, R_BASELINE_LINTERS))...)
        code = "m <- lm(y ~ x1 + x2 + x3, data = d)"
        ctx = build_linting_context(code, _linter)
        n = 200
        _check(cols) = check_numeric_scale_imbalance(Ref(Tables.Columns(cols)), ctx)

        # A constant predictor does not make the others fail
        cols = Dict{Symbol, AbstractVector}(
            :y => collect(1.0:n),
            :x1 => fill(3.0, n),
            :x2 => collect(range(0, 1; length = n)),
            :x3 => collect(range(0, 10; length = n)),
        )
        @test _check(cols) isa PassedCheck

        # A large-scale column with missing values is checked
        x3 = Union{Missing, Float64}[collect(range(0, 1.0e6; length = n))...]
        x3[1] = missing
        cols[:x3] = x3
        result = _check(cols)
        @test result isa FailedCheck
        @test occursin("x3", result.info)
        @test !occursin("x2", result.info)

        # All predictors constant
        cols[:x2] = fill(1.0, n)
        cols[:x3] = Union{Missing, Float64}[missing; fill(2.0, n - 1)]
        @test _check(cols) isa PassedCheck
    end
end
