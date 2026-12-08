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
        
    @testset "normalize_r_family" begin
        import DataLinter.KnowledgeBaseNative: normalize_r_family
        for f in ["binomial", "\"binomial\"", "'binomial'", "binomial()", "binomial(link=\"logit\")",
                  "binomial(link = 'probit')", "stats::binomial", "stats::binomial()", " binomial ( ) "]
            @test normalize_r_family(f) == "binomial"
        end
        @test normalize_r_family("poisson(link=\"log\")") == "poisson"
        @test normalize_r_family("Gamma(link=\"inverse\")") == "Gamma"
        @test normalize_r_family("inverse.gaussian()") == "inverse.gaussian"
        @test normalize_r_family("myfam") == "myfam"
    end

    @testset "R_glm_modelling family forms" begin
        import DataLinter.LinterCore: PassedCheck, FailedCheck, NotAvailableCheck
        TEST_PATH = abspath(dirname(@__FILE__))
        config = DataLinter.LinterCore.load_config(joinpath(TEST_PATH, "test_config.toml"))
        function glm_result(y, family)
            tbl = Tables.table(hcat(y, collect(1.0:length(y))); header = [:y, :x1])
            code = "m <- glm(y ~ x1, data = d, family = $family)"
            ctx = DataLinter.DataInterface.build_data_context(tbl, code)
            out = DataLinter.lint(ctx, nothing; config = config)
            return only(r for ((l, _), r) in out if l.name == :R_glm_modelling)
        end
        three_class = [0.0, 1.0, 2.0, 1.0, 0.0, 2.0]
        binary = [0.0, 1.0, 1.0, 0.0, 1.0, 0.0]
        for family in ["binomial", "\"binomial\"", "'binomial'", "binomial()",
                       "binomial(link = \"logit\")", "stats::binomial()"]
            @test glm_result(three_class, family) isa FailedCheck
            @test glm_result(binary, family) isa PassedCheck
        end
        @test glm_result(three_class, "quasibinomial()") isa FailedCheck
        @test glm_result(-three_class, "poisson(link = \"log\")") isa FailedCheck
        @test glm_result(three_class, "poisson(link = \"log\")") isa PassedCheck
        @test glm_result(three_class, "Gamma(link = \"inverse\")") isa FailedCheck
        @test glm_result(three_class .+ 1, "Gamma(link = \"inverse\")") isa PassedCheck
        @test glm_result(three_class, "gaussian()") isa PassedCheck
        @test glm_result(three_class, "my_family") isa NotAvailableCheck
    end
  
    @testset "is_near_zero_variance (caret::nearZeroVar criteria)" begin
        import DataLinter.KnowledgeBaseNative: is_near_zero_variance
        noise = sin.(1:200)  # deterministic, all distinct, in [-1, 1]
        # Zero variance
        @test is_near_zero_variance(zeros(200))
        @test is_near_zero_variance(fill(3, 200))
        @test is_near_zero_variance(Union{Missing, Float64}[missing; fill(1.0, 199)])
        @test is_near_zero_variance(Union{Missing, Float64}[missing, missing])
        @test is_near_zero_variance(fill("a", 50))
        # Near-zero variance: freq ratio 199 > 19, 1% unique <= 10%
        @test is_near_zero_variance([zeros(199); 1.0])
        @test is_near_zero_variance([fill("a", 199); "b"])
        # Not near-zero variance, regardless of location/scale
        @test !is_near_zero_variance(1.0e6 .+ 5 .* noise)
        @test !is_near_zero_variance(50 .+ 10 .* noise)
        @test !is_near_zero_variance(1.0e-8 .* noise)
        @test !is_near_zero_variance(repeat([0, 1], 100))
        # Frequent dominant value but many unique values: not flagged (percent unique > 10%)
        @test !is_near_zero_variance([zeros(150); 1.0:50.0])
        # Thresholds are configurable
        @test !is_near_zero_variance([zeros(199); 1.0]; freq_cut = 200)
        @test !is_near_zero_variance([zeros(199); 1.0]; unique_cut = 0.5)
    end
    
    @testset "check_binomial_target" begin
        import DataLinter.KnowledgeBaseNative: check_binomial_target
        fam = "binomial"
        # Valid targets
        @test first(check_binomial_target([0.0, 1.0], fam))
        @test first(check_binomial_target([1, 0], fam))
        @test first(check_binomial_target([true, false], fam))
        @test first(check_binomial_target([0.0, 0.25, 0.5, 1.0], fam))  # proportions
        @test first(check_binomial_target(["yes", "no"], fam))
        @test first(check_binomial_target([:a, :b], fam))
        # Invalid targets
        @test !first(check_binomial_target([1, 2], fam))
        @test !first(check_binomial_target([-0.5, 0.5], fam))
        @test !first(check_binomial_target(["a", "b", "c"], fam))
        @test !first(check_binomial_target([], fam))
        # Single class is reported separately
        check, msg = check_binomial_target([1.0], fam)
        @test !check && occursin("single target class", msg)
        check, msg = check_binomial_target(["yes"], fam)
        @test !check && occursin("single target class", msg)
    end

    @testset "R_glm_modelling (binomial)" begin
        import DataLinter.LinterCore: PassedCheck, FailedCheck
        TEST_PATH = abspath(dirname(@__FILE__))
        config = DataLinter.LinterCore.load_config(joinpath(TEST_PATH, "test_config.toml"))
        code = "m <- glm(y ~ x, data = df, family = binomial)"
        function glm_result(ycol)
            mktempdir() do dir
                path = joinpath(dir, "data.csv")
                write(path, "y,x\n" * join(["$y,$i" for (i, y) in enumerate(ycol)], "\n") * "\n")
                ctx = DataLinter.DataInterface.build_data_context(path, code)
                out = DataLinter.lint(ctx, nothing; config = config)
                results = [r for ((l, _), r) in out if l.name == :R_glm_modelling]
                return only(results)
            end
        end
        @test glm_result(["yes", "no", "no", "yes", "", "no"]) isa PassedCheck
        @test glm_result([0, 1, 1, 0, 1, 0]) isa PassedCheck
        @test glm_result([0.1, 0.5, 0.9, 1.0, 0.0, 0.3]) isa PassedCheck
        @test glm_result([1, 1, 1, 1, 1, 1]) isa FailedCheck
        @test glm_result([1, 2, 1, 2, 1, 2]) isa FailedCheck
        @test glm_result(["a", "b", "c", "a", "b", "c"]) isa FailedCheck
    end

    @testset "has_duplicates (regression fix)" begin
        import DataLinter.KnowledgeBaseNative: has_duplicates
        import DataLinter.LinterCore: PassedCheck, FailedCheck, NotAvailableCheck

        _tbl(; kw...) = Ref(Tables.Columns(NamedTuple(kw)))
        # In-memory columns
        @test has_duplicates(_tbl(a = [1, 2, 1], b = ["x", "y", "x"])) isa FailedCheck
        @test has_duplicates(_tbl(a = [1, 2, 1], b = ["x", "y", "z"])) isa PassedCheck
        @test has_duplicates(_tbl(a = [1, 2, 3])) isa PassedCheck
        # `missing` and `NaN` values compare equal to themselves
        @test has_duplicates(_tbl(a = [missing, 1, missing], b = [NaN, 2.0, NaN])) isa FailedCheck
        # Matrix-backed table
        @test has_duplicates(Ref(Tables.table([1 2; 3 4; 1 2]))) isa FailedCheck
        @test has_duplicates(Ref(Tables.table([1 2; 3 4; 5 6]))) isa PassedCheck
        # Non-table input
        @test has_duplicates(Ref([1, 1])) isa NotAvailableCheck
    end

    @testset "Missing target values and model family (DL-078)" begin
        import DataLinter.LinterCore: Linter, build_linting_context,
            PassedCheck, FailedCheck, NotAvailableCheck
        import DataLinter.KnowledgeBaseNative: R_BASELINE_LINTERS, extract_capture_value, normalize_r_family,
            is_glmmTMB_data_correctly_modelled, check_sample_size_adequacy, check_lm_sample_size_adequacy
        _linter(name) = Linter(; only(filter(l -> l.name == name, R_BASELINE_LINTERS))...)
        _ctx(code, name) = build_linting_context(code, _linter(name))
        _family(code) = normalize_r_family(extract_capture_value(_ctx(code, :R_sample_size_adequacy).parsing_data, "family"))

        # The `family` argument is captured by the R_sample_size_adequacy query
        @test _family("m <- glm(y ~ x1, family = binomial, data = d)") == "binomial"
        @test _family("m <- glm(y ~ x1, family = \"binomial\", data = d)") == "binomial"
        @test _family("m <- glm(y ~ x1, family = stats::binomial(link = \"logit\"), data = d)") == "binomial"
        @test _family("m <- glm(y ~ x1, data = d, family = quasibinomial)") == "quasibinomial"
        @test _family("m <- glmmTMB(y ~ x1, data = d, family = binomial(link = \"logit\"))") == "binomial"
        @test _family("m <- glm(y ~ x1, family = gaussian, data = d)") == "gaussian"
        # `lm` is matched only by R_lm_sample_size_adequacy, `glm` only by R_sample_size_adequacy
        @test isnothing(_ctx("m <- lm(y ~ x1, data = d)", :R_sample_size_adequacy))
        @test !isnothing(_ctx("m <- lm(y ~ x1, data = d)", :R_lm_sample_size_adequacy))
        @test isnothing(_ctx("m <- glm(y ~ x1, family = binomial, data = d)", :R_lm_sample_size_adequacy))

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

        # Sample size: a non-binary family uses the Green rule on the non-missing rows
        code_gaussian = "m <- glm(y ~ $rhs, family = gaussian, data = d)"
        result = check_sample_size_adequacy(data, _ctx(code_gaussian, :R_sample_size_adequacy))
        @test result isa PassedCheck
        @test occursin("199 samples", result.info)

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

        # Sample size: proportions with a binomial family, EPV not computed
        cols[:y] = Union{Missing, Float64}[i == 1 ? missing : mod(i, 4) / 4 for i in 1:n]
        data = Ref(Tables.Columns(cols))
        @test check_sample_size_adequacy(data, _ctx(code, :R_sample_size_adequacy)) isa NotAvailableCheck

        # Sample size: `lm` uses the Green rule on the non-missing rows
        code = "m <- lm(y ~ $rhs, data = d)"
        result = check_lm_sample_size_adequacy(data, _ctx(code, :R_lm_sample_size_adequacy))
        @test result isa PassedCheck
        @test occursin("199 samples", result.info)
        result = check_lm_sample_size_adequacy(Ref(Tables.Columns(Dict(k => v[1:100] for (k, v) in cols))),
                                               _ctx(code, :R_lm_sample_size_adequacy))
        @test result isa FailedCheck
        @test occursin("99 samples", result.info)
    end
end
