# Table-driven pass/fail fixtures: every linter is run through `lint` on small
# in-memory tables (and code, for the R/Python linters) and its verdict is
# checked. Each linter must have at least one passing and one failing case
# (a known-bug case counts, e.g. `duplicate_examples` cannot fail until DL-003
# is fixed).
#
# Cases with `broken = "DL-xxx"` state the *correct* verdict for a known bug
# and are run with `@test_broken`. When the bug is fixed the case reports an
# "Unexpected Pass": remove the `broken` field so it becomes a regular test.

import DataLinter.KnowledgeBaseNative as KBN

# Deterministic N(0,1) sample: the n quantiles at (1:n)/(n+1).
normq(n) = KBN.Distributions.quantile.(KBN.Distributions.Normal(), (1:n) ./ (n + 1))

const FX_A = normq(100)
const FX_B = FX_A[[mod(7i, 100) + 1 for i in 0:99]]  # a permutation of FX_A, nearly uncorrelated with it

const R_GLM_BINOMIAL = "m <- glm(y ~ x, family=binomial, data=d)"
const R_LM = "m <- lm(y ~ x, data=d)"
const R_LM2 = "m <- lm(y ~ x + g, data=d)"
r_glm(family) = "m <- glm(y ~ x, family=$family, data=d)"
r_glmmtmb(link) = "m <- glmmTMB(y ~ x, data=d, family=binomial(link=\"$link\"))"
const PY_FIT = "model = LogisticRegression()\nmodel.fit(X, y)"

const TARGET_Y = Dict("target_variable" => "y")
const NZV_PARAMS = Dict("variance_threshold" => 0.0001)  # value shipped in config/*.toml

# `expect` is either a status string, meaning "exactly one result, with this
# status", or a `Dict` mapping every location to its status.
fx(linter, label, data, expect; broken = nothing, kwargs...) =
    (; linter, label, data, expect, broken, kwargs = (; kwargs...))

const LINTER_FIXTURES = [
    # Google baseline
    fx(:datetime_as_string, "ISO dates", (x = ["2024-01-01", "2024-02-03", "2023-12-31"],), "FAIL"),
    fx(:datetime_as_string, "words", (x = ["apple", "banana", "cherry"],), "PASS"),
    fx(:datetime_as_string, "numeric column", (x = [1, 2, 3],), "N/A"),
    fx(:datetime_as_string, "IP addresses", (x = ["10.1.10.12", "10.1.10.13", "10.1.10.14"],), "PASS"; broken = "DL-082"),
    fx(:datetime_as_string, "4-digit codes", (x = ["1030", "1040", "1050"],), "PASS"; broken = "DL-082"),

    fx(:tokenizable_string, "multi-word values", (x = ["hello big world", "a b c", "x y z"],), "FAIL"),
    fx(:tokenizable_string, "single words", (x = ["abc", "def", "ghi"],), "PASS"),
    fx(:tokenizable_string, "numeric column", (x = [1, 2, 3],), "N/A"),
    fx(:tokenizable_string, "two tokens, min_tokens=3", (x = ["one two", "three four", "five six"],), "PASS";
       params = Dict("min_tokens" => 3), broken = "DL-010"),

    fx(:number_as_string, "numbers", (x = ["1", "2.5", "-3"],), "FAIL"),
    fx(:number_as_string, "words", (x = ["a", "b", "c"],), "PASS"),
    fx(:number_as_string, "numeric column", (x = [1, 2, 3],), "N/A"),
    fx(:number_as_string, "scientific notation", (x = ["1e5", "2.5e-3", "3E2"],), "FAIL"; broken = "DL-085"),

    fx(:zipcodes_as_values, "known zipcodes", (x = [1000, 1010, 1020],), "FAIL"),
    fx(:zipcodes_as_values, "small integers", (x = [1, 2, 3],), "PASS"),
    fx(:zipcodes_as_values, "float column", (x = [1.0, 2.0],), "N/A"),

    fx(:large_outliers, "one huge value", (x = [collect(1.0:20.0); 1000.0],), "FAIL"),
    fx(:large_outliers, "uniform values", (x = collect(1.0:20.0),), "PASS"),
    fx(:large_outliers, "string column", (x = ["a", "b"],), "N/A"),
    fx(:large_outliers, "binary column (IQR = 0)", (x = [zeros(90); ones(10)],), "N/A"; broken = "DL-080"),
    fx(:large_outliers, "one NaN", (x = [collect(1.0:20.0); NaN],), "PASS"; broken = "DL-083"),

    fx(:int_as_float, "integral floats", (x = [1.0, 2.0, 3.0],), "FAIL"),
    fx(:int_as_float, "fractional floats", (x = [1.5, 2.0, 3.0],), "PASS"),
    fx(:int_as_float, "integer column", (x = [1, 2, 3],), "N/A"),

    fx(:enum_detector, "two levels", (x = repeat(["a", "b"], 50),), "FAIL"),
    fx(:enum_detector, "all distinct", (x = collect(1:100),), "PASS"),
    fx(:enum_detector, "3-row column", (x = [1, 2, 3],), "N/A"; broken = "DL-053"),

    fx(:uncommon_list_lengths, "lists of length 2 and 1", (x = [[1, 2], [3, 4], [5]],), "FAIL"),
    fx(:uncommon_list_lengths, "lists of length 2", (x = [[1, 2], [3, 4], [5, 6]],), "PASS"),
    fx(:uncommon_list_lengths, "numeric column", (x = [1, 2],), "N/A"),
    fx(:uncommon_list_lengths, "mixed types, no lists", (x = Any["abc", 1, "de"],), "PASS"; broken = "DL-026"),

    fx(:duplicate_examples, "distinct rows", (a = [1, 2, 3], b = ["x", "y", "x"]), "PASS"),
    fx(:duplicate_examples, "rows 1 and 3 equal", (a = [1, 2, 1], b = ["x", "y", "x"]), "FAIL"; broken = "DL-003"),

    fx(:empty_example, "row 2 empty", (a = [1, missing, 3], b = ["x", missing, "z"]), Dict("row=2" => "FAIL")),
    fx(:empty_example, "no empty row", (a = [1, 2, 3], b = ["x", missing, "z"]), Dict("row='all'" => "PASS")),

    fx(:uncommon_signs, "one negative in 101", (x = [collect(1:100); -1],), "FAIL"),
    fx(:uncommon_signs, "all positive", (x = collect(1:100),), "PASS"),
    fx(:uncommon_signs, "one NaN in 101", (x = [collect(1.0:100.0); NaN],), "FAIL"; broken = "DL-009"),
    fx(:uncommon_signs, "4 negatives in 50,004", (x = [collect(1:50_000); -1; -2; -3; -4],), "FAIL"; broken = "DL-009"),
    fx(:uncommon_signs, "2-row column", (x = [1, 2],), "N/A"; broken = "DL-053"),

    # A placeholder value (1000) in 30% of the rows; default parameters.
    fx(:long_tailed_distrib, "placeholder value", (x = [fill(1.0, 35); fill(2.0, 35); fill(1000.0, 30)],), "FAIL"),
    # `zscore_multiplier` is needed until DL-008 is fixed (the default 1.0 fails
    # almost any column); the fixed linter ignores it.
    fx(:long_tailed_distrib, "uniform values", (x = collect(1.0:100.0),), "PASS"; params = Dict("zscore_multiplier" => 5.0)),
    fx(:long_tailed_distrib, "string column", (x = ["a", "b"],), "N/A"),
    fx(:long_tailed_distrib, "normal, n=1000, defaults", (x = normq(1000),), "PASS"; broken = "DL-008"),
    fx(:long_tailed_distrib, "normal, n=100000, multiplier 5", (x = normq(100_000),), "PASS";
       params = Dict("zscore_multiplier" => 5.0), broken = "DL-008"),

    fx(:circular_domain, "wind_direction", (wind_direction = [1, 2],), "FAIL"),
    fx(:circular_domain, "hour", (hour = [1, 2],), "FAIL"),
    fx(:circular_domain, "price", (price = [1, 2],), "PASS"),
    fx(:circular_domain, "Hour", (Hour = [1, 2],), "FAIL"; broken = "DL-025"),
    fx(:circular_domain, "director", (director = [1, 2],), "PASS"; broken = "DL-025"),

    # Extended baseline
    fx(:many_missing_values, "9 of 10 missing", (x = [fill(missing, 9); 1],), "FAIL"),
    fx(:many_missing_values, "1 of 4 missing", (x = [1, 2, 3, missing],), "PASS"),

    fx(:negative_values, "one negative", (x = [1, -1],), "FAIL"),
    fx(:negative_values, "positive", (x = [1, 2],), "PASS"),
    fx(:negative_values, "string column", (x = ["a"],), "N/A"),
    fx(:negative_values, "all missing", (x = [missing, missing],), "N/A"; broken = "DL-081"),

    fx(:imbalanced_target_variable, "98/2 split", (x = collect(1:100), y = [zeros(98); ones(2)]), "FAIL";
       experiment = TARGET_Y, params = Dict("threshold" => 0.1)),
    fx(:imbalanced_target_variable, "98/2 split, target by index", (x = collect(1:100), y = [zeros(98); ones(2)]), "FAIL";
       experiment = Dict("target_variable" => 2), params = Dict("threshold" => 0.1)),
    fx(:imbalanced_target_variable, "50/50 split", (x = collect(1:100), y = [zeros(50); ones(50)]), "PASS";
       experiment = TARGET_Y, params = Dict("threshold" => 0.1)),
    fx(:imbalanced_target_variable, "50 equal classes", (x = collect(1:200), y = repeat(1:50, 4)), "PASS";
       experiment = TARGET_Y, params = Dict("threshold" => 0.1), broken = "DL-076"),
    fx(:imbalanced_target_variable, "single class", (x = collect(1:100), y = zeros(100)), "FAIL";
       experiment = TARGET_Y, params = Dict("threshold" => 0.1), broken = "DL-076"),

    fx(:vif_colinearity, "c = a + b", (a = FX_A, b = FX_B, c = FX_A .+ FX_B), "FAIL"),
    fx(:vif_colinearity, "independent columns", (a = FX_A, b = FX_B), "PASS"),
    fx(:vif_colinearity, "independent + string column", (a = FX_A, b = FX_B, s = string.(1:100)), "PASS"; broken = "DL-004"),
    fx(:vif_colinearity, "independent + constant column", (a = FX_A, b = FX_B, k = ones(100)), "PASS"; broken = "DL-004"),

    fx(:cnc_colinearity, "c = a + b", (a = FX_A, b = FX_B, c = FX_A .+ FX_B), "FAIL"),
    fx(:cnc_colinearity, "independent columns", (a = FX_A, b = FX_B), "PASS"),

    # R
    fx(:R_imbalanced_target_variable, "98/2 split", (x = collect(1.0:100.0), y = [zeros(98); ones(2)]), "FAIL";
       code = R_GLM_BINOMIAL, params = Dict("threshold" => 0.1)),
    fx(:R_imbalanced_target_variable, "50/50 split", (x = collect(1.0:100.0), y = [zeros(50); ones(50)]), "PASS";
       code = R_GLM_BINOMIAL, params = Dict("threshold" => 0.1)),

    fx(:R_glmmTMB_binomial_modelling, "0/1 target, logit", (x = collect(1.0:100.0), y = repeat([0.0, 1.0], 50)), "PASS";
       code = r_glmmtmb("logit")),
    fx(:R_glmmTMB_binomial_modelling, "0/1 target, linear link", (x = collect(1.0:100.0), y = repeat([0.0, 1.0], 50)), "FAIL";
       code = r_glmmtmb("linear")),
    fx(:R_glmmTMB_binomial_modelling, "3-class target", (x = collect(1.0:99.0), y = repeat([0.0, 1.0, 2.0], 33)), "FAIL";
       code = r_glmmtmb("logit")),
    fx(:R_glmmTMB_binomial_modelling, "0/1 target with a missing value", (x = collect(1.0:101.0), y = [repeat([0.0, 1.0], 50); missing]), "PASS";
       code = r_glmmtmb("logit"), broken = "DL-078"),

    fx(:R_glm_modelling, "binomial, 0/1 target", (x = collect(1.0:100.0), y = repeat([0.0, 1.0], 50)), "PASS"; code = R_GLM_BINOMIAL),
    fx(:R_glm_modelling, "binomial, 3-class target", (x = collect(1.0:99.0), y = repeat([0.0, 1.0, 2.0], 33)), "FAIL"; code = R_GLM_BINOMIAL),
    fx(:R_glm_modelling, "poisson, counts", (x = collect(1.0:100.0), y = repeat([0.0, 1.0, 3.0, 7.0], 25)), "PASS"; code = r_glm("poisson")),
    fx(:R_glm_modelling, "poisson, negative/fractional", (x = collect(1.0:100.0), y = repeat([0.0, -1.0, 3.5, 7.0], 25)), "FAIL"; code = r_glm("poisson")),
    fx(:R_glm_modelling, "Gamma, positive", (x = collect(1.0:100.0), y = collect(1.0:100.0)), "PASS"; code = r_glm("Gamma")),
    fx(:R_glm_modelling, "Gamma, with zero", (x = collect(1.0:100.0), y = collect(0.0:99.0)), "FAIL"; code = r_glm("Gamma")),
    fx(:R_glm_modelling, "binomial(), 3-class target", (x = collect(1.0:99.0), y = repeat([0.0, 1.0, 2.0], 33)), "FAIL";
       code = r_glm("binomial()"), broken = "DL-074"),
    fx(:R_glm_modelling, "binomial, yes/no target", (x = collect(1.0:100.0), y = repeat(["yes", "no"], 50)), "PASS";
       code = R_GLM_BINOMIAL, broken = "DL-027"),

    fx(:R_colinearity_with_target, "x = y / 2", (x = collect(1.0:100.0), y = 2 .* collect(1.0:100.0)), "FAIL"; code = R_LM),
    fx(:R_colinearity_with_target, "independent", (x = FX_A, y = FX_B), "PASS"; code = R_LM),
    fx(:R_colinearity_with_target, "unknown model function", (x = FX_A, y = FX_B), "N/A (Errored)"; code = "m <- foo(y ~ x, data=d)"),

    fx(:R_sample_size_adequacy, "lm, n=200, 1 predictor", (x = normq(200), y = reverse(normq(200))), "PASS"; code = R_LM),
    fx(:R_sample_size_adequacy, "lm, n=20, 1 predictor", (x = normq(20), y = reverse(normq(20))), "FAIL"; code = R_LM),
    fx(:R_sample_size_adequacy, "binomial, EPV 100", (x = normq(200), y = repeat([0.0, 1.0], 100)), "PASS"; code = R_GLM_BINOMIAL),
    fx(:R_sample_size_adequacy, "binomial, EPV 5", (x = normq(200), y = [zeros(195); ones(5)]), "FAIL"; code = R_GLM_BINOMIAL),
    fx(:R_sample_size_adequacy, "binomial, EPV 5, one missing", (x = normq(201), y = [zeros(195); ones(5); missing]), "FAIL";
       code = R_GLM_BINOMIAL, broken = "DL-078"),

    fx(:R_variables_present_in_data, "all present", (x = FX_A, y = FX_B), "PASS"; code = R_LM),
    fx(:R_variables_present_in_data, "z missing", (x = FX_A, y = FX_B), "FAIL"; code = "m <- lm(y ~ x + z, data=d)"),
    fx(:R_variables_present_in_data, "poly(x, degree=2)", (x = FX_A, y = FX_B), "PASS";
       code = "m <- lm(y ~ poly(x, degree=2), data=d)", broken = "DL-077"),

    fx(:R_high_cardinality_categoricals, "string, one level per row", (x = FX_A, g = string.(1:100), y = FX_B), "FAIL"; code = R_LM2),
    fx(:R_high_cardinality_categoricals, "string, 2 levels", (x = FX_A, g = repeat(["u", "v"], 50), y = FX_B), "PASS"; code = R_LM2),
    fx(:R_high_cardinality_categoricals, "integer predictor 1:100", (x = FX_A, g = collect(1:100), y = FX_B), "PASS";
       code = R_LM2, broken = "DL-012"),
    fx(:R_high_cardinality_categoricals, "string with missing, one level per row",
       (x = FX_A, g = Union{Missing, String}[string.(1:99); missing], y = FX_B), "FAIL"; code = R_LM2, broken = "DL-012"),

    fx(:R_numeric_scale_imbalance, "scales 1 and 1e6", (x = FX_A, g = 1.0e6 .* FX_B, y = FX_B), "FAIL"; code = R_LM2),
    fx(:R_numeric_scale_imbalance, "scales 1 and 2", (x = FX_A, g = 2 .* FX_B, y = FX_B), "PASS"; code = R_LM2),
    fx(:R_numeric_scale_imbalance, "constant predictor", (x = FX_A, g = ones(100), y = FX_B), "PASS"; code = R_LM2, broken = "DL-013"),
    fx(:R_numeric_scale_imbalance, "1e6 scale with a missing value",
       (x = FX_A, g = Union{Missing, Float64}[1.0e6 .* FX_B[1:99]; missing], y = FX_B), "FAIL"; code = R_LM2, broken = "DL-013"),

    fx(:R_near_zero_variance_predictors, "constant 5.0", (x = FX_A, g = fill(5.0, 100), y = FX_B), "FAIL";
       code = R_LM2, params = NZV_PARAMS),
    fx(:R_near_zero_variance_predictors, "1:100 and squares", (x = collect(1.0:100.0), g = collect(1.0:100.0) .^ 2, y = FX_B), "PASS";
       code = R_LM2, params = NZV_PARAMS),
    fx(:R_near_zero_variance_predictors, "all zeros", (x = collect(1.0:100.0), g = zeros(100), y = FX_B), "FAIL";
       code = R_LM2, params = NZV_PARAMS, broken = "DL-011"),
    fx(:R_near_zero_variance_predictors, "199 zeros and one 1", (x = collect(1.0:200.0), g = [zeros(199); 1.0], y = normq(200)), "FAIL";
       code = R_LM2, params = NZV_PARAMS, broken = "DL-011"),
    fx(:R_near_zero_variance_predictors, "N(1e6, 5)", (x = collect(1.0:100.0), g = 1.0e6 .+ 5 .* FX_A, y = FX_B), "PASS";
       code = R_LM2, params = NZV_PARAMS, broken = "DL-011"),

    # Python
    fx(:Python_imbalanced_target_variable, "98/2 split", (x = collect(1:100), y = [zeros(98); ones(2)]), "FAIL";
       code = PY_FIT, params = Dict("threshold" => 0.1)),
    fx(:Python_imbalanced_target_variable, "50/50 split", (x = collect(1:100), y = [zeros(50); ones(50)]), "PASS";
       code = PY_FIT, params = Dict("threshold" => 0.1)),
]

# Linters that do not look at data and so have no pass/fail fixture.
const FIXTURE_EXEMPT_LINTERS = [:R_code_only_dummy_linter]

@testset "Linter fixtures" begin
    @testset "every linter has a PASS and a FAIL case" begin
        all_linters = [l.name for l in KBN.build_linters(nothing, nothing)]
        for name in setdiff(all_linters, FIXTURE_EXEMPT_LINTERS)
            verdicts = Set(
                v for c in LINTER_FIXTURES if c.linter == name  # known-bug cases count too
                    for v in (c.expect isa String ? [c.expect] : values(c.expect))
            )
            @test (name, "PASS" in verdicts) == (name, true)
            @test (name, "FAIL" in verdicts) == (name, true)
        end
        # and every fixture names an existing linter
        @test setdiff(unique(c.linter for c in LINTER_FIXTURES), all_linters) == Symbol[]
    end

    for name in unique(c.linter for c in LINTER_FIXTURES)
        @testset "$name" begin
            for c in filter(c -> c.linter == name, LINTER_FIXTURES)
                got = lint_one(c.linter, c.data; c.kwargs...)
                # The label is part of both sides so that a failure names the case.
                actual, expected = if c.expect isa String
                    (c.label, sort!(collect(values(got)))), (c.label, [c.expect])
                else
                    (c.label, got), (c.label, c.expect)
                end
                if isnothing(c.broken)
                    @test actual == expected
                else
                    # Own testset, so that an "Unexpected Pass" names the case and the issue.
                    @testset "$(c.label) (known bug $(c.broken))" begin
                        @test_broken actual == expected
                    end
                end
            end
        end
    end
end
