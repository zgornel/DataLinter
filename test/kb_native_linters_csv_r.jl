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

    @testset "Missing target values and model family (DL-078)" begin
        import DataLinter.LinterCore: Linter, LintingContext, build_linting_context,
            PassedCheck, FailedCheck, NotAvailableCheck
        import DataLinter.KnowledgeBaseNative: R_BASELINE_LINTERS, extract_model_family,
            is_glmmTMB_data_correctly_modelled, check_sample_size_adequacy
        _linter(name) = Linter(; only(filter(l -> l.name == name, R_BASELINE_LINTERS))...)
        _ctx(code, name) = build_linting_context(code, _linter(name))
        _family(code) = extract_model_family(_ctx(code, :R_sample_size_adequacy).parsing_data)

        # Family extraction
        @test _family("m <- glm(y ~ x1, family = binomial, data = d)") == "binomial"
        @test _family("m <- glm(y ~ x1, family = \"binomial\", data = d)") == "binomial"
        @test _family("m <- glm(y ~ x1, family = stats::binomial(link = \"logit\"), data = d)") == "binomial"
        @test _family("m <- glm(y ~ x1, binomial, data = d)") == "binomial"
        @test _family("m <- glmmTMB(y ~ x1, data = d, family = binomial(link = \"logit\"))") == "binomial"
        @test _family("m <- glm(y ~ x1, family = gaussian, data = d)") == "gaussian"
        @test isnothing(_family("m <- lm(y ~ x1, data = d)"))

        # 200 rows, 0/1 target with 25 events and one missing value, 10 predictors: EPV = 2.5
        n = 200
        y = Union{Missing, Float64}[i <= 25 ? 1.0 : 0.0 for i in 1:n]
        y[end] = missing
        cols = Dict{Symbol, AbstractVector}(:y => y)
        for i in 1:10
            cols[Symbol("x$i")] = collect(range(0, 1; length = n)) .^ i
        end
        data = Ref(Tables.Columns(cols))
        rhs = join(["x$i" for i in 1:10], " + ")

        # glmmTMB: a 0/1 target with a missing value has 2 classes
        code = "m <- glmmTMB(y ~ $rhs, data = d, family = binomial(link = \"logit\"))"
        @test is_glmmTMB_data_correctly_modelled(data, _ctx(code, :R_glmmTMB_binomial_modelling)) isa PassedCheck

        # Sample size: the binomial family uses EPV whatever the missing values
        code = "m <- glm(y ~ $rhs, family = binomial, data = d)"
        result = check_sample_size_adequacy(data, _ctx(code, :R_sample_size_adequacy))
        @test result isa FailedCheck
        @test occursin("EPV=2.5", result.info)

        # Sample size: "yes"/"no" targets also use EPV
        cols[:y] = [ismissing(v) ? missing : (v == 1.0 ? "yes" : "no") for v in y]
        data = Ref(Tables.Columns(cols))
        result = check_sample_size_adequacy(data, _ctx(code, :R_sample_size_adequacy))
        @test result isa FailedCheck
        @test occursin("EPV=2.5", result.info)

        # Sample size: a single class has no events
        cols[:y] = Union{Missing, Float64}[i == 1 ? missing : 0.0 for i in 1:n]
        data = Ref(Tables.Columns(cols))
        result = check_sample_size_adequacy(data, _ctx(code, :R_sample_size_adequacy))
        @test result isa FailedCheck
        @test occursin("EPV=0", result.info)

        # Sample size: a 0/1 target of a linear model uses the linear rule
        code = "m <- lm(y ~ $rhs, data = d)"
        result = check_sample_size_adequacy(data, _ctx(code, :R_sample_size_adequacy))
        @test occursin("[Green, 1991]", result.info)
        @test occursin("199 samples", result.info)
    end
end
