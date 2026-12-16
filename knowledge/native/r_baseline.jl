has_only_these_values(thesevalues) = valstocheck -> isempty(symdiff(thesevalues, unique(valstocheck)))

"""
    check_binomial_target(tc_vals, family)

Check that the unique, non-missing target values `tc_vals` are a valid response
for R's `glm(..., family = binomial)`. Accepted are:
  • numeric (including `Bool`) values in [0, 1], i.e. 0/1 outcomes or proportions;
  • at most two distinct values of any other type (factors, strings).
A target with a single class is reported separately. Returns `(check::Bool, fail_msg::String)`.
"""
function check_binomial_target(tc_vals, family)
    nvals = length(tc_vals)
    if nvals == 0
        return false, "\'$family\' family with no non-missing target values"
    elseif all(v -> v isa Real, tc_vals)
        if !all(v -> 0 <= v <= 1, tc_vals)
            return false, "\'$family\' family with numeric target values outside [0, 1]"
        end
    elseif nvals > 2
        return false, "\'$family\' family with $nvals unique target values"
    end
    if nvals == 1
        return false, "\'$family\' family with a single target class ($(only(tc_vals)))"
    end
    return true, ""
end

const ACCEPTABLE_LINK_VALUES = ["logit", "probit", "log-log", "cloglog", "cauchit"]

# Returns target and predictor variables from a R formula
function process_formula_variables(target_variable, rhs, tbl)
    # Extract target variable
    target_variable_symbol(tbl, tv::Int) = Tables.columnnames(tbl)[tv]
    target_variable_symbol(tbl, tv::Symbol) = tv
    target_variable_symbol(tbl, tv::String) = Symbol(tv)
    _target_variable = target_variable_symbol(tbl, target_variable)
    # Extract predictor variables
    rhs_symbols = Symbol.(RFormulaParser.extract_identifiers(rhs))
    predictor_variables = setdiff(rhs_symbols, [_target_variable])
    # Handle "."
    if length(predictor_variables) == 1 && first(predictor_variables) == :.
        predictor_variables = setdiff(Tables.columnnames(tbl), [_target_variable])
    end
    return _target_variable::Symbol, predictor_variables::Vector{Symbol}
end

# Extract the value of a captured symbol from query results (single match),
# of the form: (match::Bool, captured::MultiDict, node::EzXML.Node)
function extract_capture_value(query_results, capture_symbol)
    try
        return string(getproperty(ParSitter.get_capture(query_results, capture_symbol), :v))
    catch
        throw(ErrorException("'extract_capture_value': Could not find '$capture_symbol' in query results"))
    end
end

function is_glmmTMB_data_correctly_modelled(
        dataref::Base.RefValue{<:Tables.AbstractColumns},
        linting_ctx,
        args...;
        acceptable_link_values = ACCEPTABLE_LINK_VALUES
    )
    try
        rhs = extract_capture_value(linting_ctx.parsing_data, "predictor_variables")
        target_variable, predictor_variables = process_formula_variables(linting_ctx.target_variable, rhs, dataref[])
        link_type = extract_capture_value(linting_ctx.parsing_data, "link_type")
        tc = skipmissing(getindex(dataref[], target_variable))  # R drops rows with missing values
        nvars = length(unique(tc))
        if nvars == 2
            acceptable_link_values_strings = ["\"$v\"" for v in acceptable_link_values]
            if link_type ∈ acceptable_link_values || link_type in acceptable_link_values_strings
                return PassedCheck()
            else
                return FailedCheck(info = "link type is \'$link_type\'")
            end
        else  # nvars != 2
            return FailedCheck(info = "target has $nvars values")
        end
    catch e
        @debug "is_glmmTMB_data_correctly_modelled: Failed\n$e"
        return NotAvailableCheck(info = string(e))
    end
end

is_glmmTMB_data_correctly_modelled(dataref, args...; kwargs...) = NotAvailableCheck()

const PVALUE_THRESHOLD = 0.2

function is_normally_distributed(u::AbstractVector, pvalue_threshold = PVALUE_THRESHOLD)
    ux = collect(skipmissing(u))
    x = (ux .- mean(ux)) ./ std(ux)
    p1 = pvalue(ExactOneSampleKSTest(x, Distributions.Normal(0, 1.0)), tail = :both)
    p2 = pvalue(ShapiroWilkTest(x))
    return p1 >= pvalue_threshold || p2 >= pvalue_threshold
end


"""
    normalize_r_family(family)

Return the bare family name from the text of an R `family` argument, so that
`binomial`, `"binomial"`, `'binomial'`, `binomial()`, `binomial(link = "logit")`
and `stats::binomial()` all give `"binomial"`. Any other text is returned stripped.
"""
function normalize_r_family(family::AbstractString)
    f = strip(family)
    # Quoted family name: "binomial" or 'binomial'
    m = match(r"^([\"'])\s*(.*?)\s*\1$"s, f)
    m !== nothing && return String(m.captures[2])
    # Namespace prefix: stats::binomial, stats:::binomial
    f = replace(f, r"^stats\s*:::?\s*" => "")
    # Function call: binomial(), binomial(link = "logit")
    m = match(r"^([A-Za-z.][A-Za-z0-9._]*)\s*(\(.*\))?$"s, f)
    return m === nothing ? String(f) : String(m.captures[1])
end

function is_glm_data_correctly_modelled(
        dataref::Base.RefValue{<:Tables.AbstractColumns},
        linting_ctx,
        args...;
        kwargs...
    )
    try
        rhs = extract_capture_value(linting_ctx.parsing_data, "predictor_variables")
        target_variable, _ = process_formula_variables(linting_ctx.target_variable, rhs, dataref[])
        family_code = extract_capture_value(linting_ctx.parsing_data, "family")
        family = normalize_r_family(family_code)
        tc = filter(!ismissing, getindex(dataref[], target_variable))
        tc_vals = unique(tc)
        if family == "binomial"
            check, fail_msg = check_binomial_target(tc_vals, family)
        elseif family == "quasibinomial"
            check = all(v -> 0 <= v <= 1, tc_vals)
            fail_msg = "\'$family\' family with target values outside [0, 1]"
        elseif family == "poisson"
            check = all(>=(0), tc_vals) && all(isinteger, tc_vals)
            fail_msg = "\'$family\' family with negative/non-integer target values"
        elseif family == "quasipoisson"
            check = all(>=(0), tc_vals)
            fail_msg = "\'$family\' family with negative target values"
        elseif family == "Gamma" || family == "inverse.gaussian"
            check = all(>(0), tc_vals)
            fail_msg = "\'$family\' family with non-positive target values"
        elseif family == "gaussian"
            check = true  # no constraint on the target values
            fail_msg = ""
        else
            return NotAvailableCheck(info = "unknown family \'$family_code\'")
        end
        return check ? PassedCheck() : FailedCheck(info = fail_msg)
    catch e
        @debug "is_glm_data_correctly_modelled: Failed\n$e"
        return NotAvailableCheck(info = string(e))
    end
end

is_glm_data_correctly_modelled(dataref, args...; kwargs...) = NotAvailableCheck()

const PAIRWISE_COLINEARITY_THRESHOLD = 0.9

"""
    check_pairwise_colinearity(v1, v2; threshold=0.9)

Check if two numeric vectors have high pairwise correlation (colinearity).
Returns false if correlation exceeds threshold, true otherwise.
Handles missing values by filtering them out.
"""
function check_pairwise_colinearity(v1, v2; threshold = PAIRWISE_COLINEARITY_THRESHOLD)
    # Filter out missing values
    mask = .!ismissing.(v1) .& .!ismissing.(v2)
    if sum(mask) < 3  # Need at least 3 points for meaningful correlation
        return nothing
    end
    v1_clean = v1[mask]
    v2_clean = v2[mask]
    # Calculate Pearson correlation coefficient
    try
        corr = abs(cor(v1_clean, v2_clean))
        return corr < threshold
    catch
        return nothing
    end
end

const PAIRWISE_COLINEARITY_ALGORITHMS = ["lm", "glm", "glmmTMB"]

function check_colinearity_with_target(
        dataref::Base.RefValue{<:Tables.AbstractColumns},
        linting_ctx,
        args...;
        threshold = PAIRWISE_COLINEARITY_THRESHOLD,
        algorithms = PAIRWISE_COLINEARITY_ALGORITHMS
    )
    try

        rhs = extract_capture_value(linting_ctx.parsing_data, "predictor_variables")
        target_variable, predictor_variables = process_formula_variables(linting_ctx.target_variable, rhs, dataref[])
        tc = getindex(dataref[], target_variable)
        alg = extract_capture_value(linting_ctx.parsing_data, "algorithm")
        if alg ∉ algorithms
            return NotAvailableCheck(info = "unknown algorithm '$alg'")
        end
        check = true
        colinears = Symbol[]
        for pv in predictor_variables
            _vals = getindex(dataref[], process_column_for_indexing(pv))
            _corr = check_pairwise_colinearity(tc, _vals; threshold)
            if !isnothing(_corr)
                check &= _corr
                !_corr && push!(colinears, pv)
            end
        end
        return check ? PassedCheck(info = (colinears = colinears, alg = alg)) : FailedCheck(info = (colinears = colinears, alg = alg))
    catch e
        @debug "check_colinearity_with_target: Failed\n$e"
        return NotAvailableCheck(info = string(e))
    end
end

check_colinearity_with_target(dataref, args...; kwargs...) = NotAvailableCheck()

const SAMPLE_SIZE_ALGORITHMS = ["lm", "glm", "glmmTMB"]
const EPV_THRESHOLD = 10
const BINARY_FAMILIES = ["binomial", "quasibinomial"]

# Events per variable (EPV) rule for binary targets; `tc` holds the non-missing target values
function _sample_size_epv(tc, n_predictors, family, epv_threshold)
    classes = unique(tc)
    if length(classes) > 2
        return NotAvailableCheck(info = "'$family' family with $(length(classes)) unique target values, EPV not computed")
    end
    # A single class has no events
    n_events = length(classes) == 2 ? minimum(count(isequal(c), tc) for c in classes) : 0
    epv = n_events / n_predictors
    if epv > epv_threshold
        return PassedCheck(info = "EPV=$(repr(epv, context = :compact => true)), higher than $epv_threshold")
    else
        return FailedCheck(info = "EPV=$(repr(epv, context = :compact => true)), lower than $epv_threshold")
    end
end

# Rule of thumb for linear models [Green, 1991]
function _sample_size_green(n_rows, n_predictors)
    min_n_liberal = 50 + 8 * n_predictors
    min_n_conservative = 104 + n_predictors
    if n_rows >= min_n_liberal && n_rows >= min_n_conservative
        return PassedCheck(info = "$n_rows samples pass [Green, 1991] rule of thumb")
    else
        return FailedCheck(info = "$n_rows samples did not pass [Green, 1991] rule of thumb")
    end
end

# Sample size check for models with a `family` argument: EPV for binary families, Green rule otherwise
function check_sample_size_adequacy(
        dataref::Base.RefValue{<:Tables.AbstractColumns},
        linting_ctx,
        args...;
        epv_threshold = EPV_THRESHOLD,
        algorithms = SAMPLE_SIZE_ALGORITHMS
    )
    try
        rhs = extract_capture_value(linting_ctx.parsing_data, "predictor_variables")
        target_variable, predictor_variables = process_formula_variables(linting_ctx.target_variable, rhs, dataref[])
        tc = collect(skipmissing(getindex(dataref[], target_variable)))  # R drops rows with missing values
        alg = extract_capture_value(linting_ctx.parsing_data, "algorithm")
        if alg ∉ algorithms
            return NotAvailableCheck(info = "unknown algorithm '$alg'")
        end
        family = normalize_r_family(extract_capture_value(linting_ctx.parsing_data, "family"))
        n_predictors = length(predictor_variables)
        if family ∈ BINARY_FAMILIES
            return _sample_size_epv(tc, n_predictors, family, epv_threshold)
        else
            return _sample_size_green(length(tc), n_predictors)
        end
    catch e
        @debug "check_sample_size_adequacy: Failed\n$e"
        return NotAvailableCheck(info = string(e))
    end
end

check_sample_size_adequacy(dataref, args...; kwargs...) = NotAvailableCheck()

# Sample size check for linear models (`lm`), Green rule
function check_lm_sample_size_adequacy(
        dataref::Base.RefValue{<:Tables.AbstractColumns},
        linting_ctx,
        args...;
        kwargs...
    )
    try
        rhs = extract_capture_value(linting_ctx.parsing_data, "predictor_variables")
        target_variable, predictor_variables = process_formula_variables(linting_ctx.target_variable, rhs, dataref[])
        n_rows = count(!ismissing, getindex(dataref[], target_variable))  # R drops rows with missing values
        return _sample_size_green(n_rows, length(predictor_variables))
    catch e
        @debug "check_lm_sample_size_adequacy: Failed\n$e"
        return NotAvailableCheck(info = string(e))
    end
end

check_lm_sample_size_adequacy(dataref, args...; kwargs...) = NotAvailableCheck()

function check_variables_present_in_data(
        dataref::Base.RefValue{<:Tables.AbstractColumns},
        linting_ctx,
        args...;
        kwargs...
    )
    try
        rhs = extract_capture_value(linting_ctx.parsing_data, "predictor_variables")
        target_variable, predictor_variables = process_formula_variables(linting_ctx.target_variable, rhs, dataref[])
        missing_vars = []
        data_columns = Tables.columnnames(dataref[])
        for v in process_column_for_indexing.([target_variable, predictor_variables...])
            if v ∉ data_columns
                push!(missing_vars, v)
            end
        end
        if isempty(missing_vars)
            return PassedCheck()
        else
            return FailedCheck(info = process_for_printing(missing_vars))
        end
    catch e
        @debug "check_variables_present_in_data: Failed\n$e"
        return NotAvailableCheck(info = string(e))
    end
end

check_variables_present_in_data(dataref, args...; kwargs...) = NotAvailableCheck()

const DEFAULT_NP_LEVEL_RATIO = 10
function check_high_cardinality_categoricals(
        dataref::Base.RefValue{<:Tables.AbstractColumns},
        linting_ctx,
        args...;
        n_p_level_ratio = DEFAULT_NP_LEVEL_RATIO
    )
    try
        tbl = dataref[]
        rhs = extract_capture_value(linting_ctx.parsing_data, "predictor_variables")
        target_variable, predictor_variables = process_formula_variables(linting_ctx.target_variable, rhs, tbl)
        n_rows = Tables.rowcount(tbl)
        high_cardinalities = []
        for pv in process_column_for_indexing.(predictor_variables)
            for categorical_type in [Integer, AbstractString, Symbol]
                if Tables.columntype(tbl, pv) <: categorical_type
                    _vals = getindex(tbl, pv)
                    if n_rows / length(unique(_vals)) < n_p_level_ratio
                        push!(high_cardinalities, pv)
                    end
                end
            end
        end
        if isempty(high_cardinalities)
            return PassedCheck()
        else
            return FailedCheck(info = process_for_printing(high_cardinalities))
        end
    catch e
        @debug "check_high_cardinality_categoricals: Failed\n$e"
        return NotAvailableCheck(info = string(e))
    end
end

check_high_cardinality_categoricals(dataref, args...; kwargs...) = NotAvailableCheck()

const DEFAULT_NUMERIC_SCALE_THRESHOLD = 100
function check_numeric_scale_imbalance(
        dataref::Base.RefValue{<:Tables.AbstractColumns},
        linting_ctx,
        args...;
        numeric_scale_threshold = DEFAULT_NUMERIC_SCALE_THRESHOLD
    )
    try
        tbl = dataref[]
        rhs = extract_capture_value(linting_ctx.parsing_data, "predictor_variables")
        target_variable, predictor_variables = process_formula_variables(linting_ctx.target_variable, rhs, tbl)
        scales = Dict()
        for pv in process_column_for_indexing.(predictor_variables)
            if nonmissingtype(Tables.columntype(tbl, pv)) <: Real
                _vals = collect(skipmissing(getindex(tbl, pv)))
                isempty(_vals) && continue
                push!(scales, pv => float(abs(maximum(_vals) - minimum(_vals))))
            end
        end
        # Zero-range (constant) columns are excluded from the reference scale,
        # otherwise every other predictor would get an infinite ratio
        nonzero_scales = filter(>(0), collect(values(scales)))
        if isempty(nonzero_scales)
            return PassedCheck()
        end
        min_scale = minimum(nonzero_scales)
        high_scales = [k for (k, v) in scales if v / min_scale > numeric_scale_threshold]
        if isempty(high_scales)
            return PassedCheck()
        else
            return FailedCheck(info = process_for_printing(high_scales))
        end
    catch e
        @debug "check_numeric_scale_imbalance: Failed\n$e"
        return NotAvailableCheck(info = string(e))
    end
end

check_numeric_scale_imbalance(dataref, args...; kwargs...) = NotAvailableCheck()

const NEAR_ZERO_VARIANCE_ALGORITHMS = ["lm", "glm", "glmmTMB"]
const DEFAULT_NZV_FREQ_CUT = 95 / 5     # caret::nearZeroVar default `freqCut`
const DEFAULT_NZV_UNIQUE_CUT = 10       # caret::nearZeroVar default `uniqueCut` (percent)

"""
    is_near_zero_variance(v; freq_cut=95/5, unique_cut=10)

Return `true` if the vector `v` is a zero- or near-zero-variance predictor,
following the `caret::nearZeroVar` criteria. Missing values are ignored when
counting values, but count towards the length used for the percentage of
unique values (as in caret). A predictor is flagged when:
  - it has at most one distinct non-missing value (zero variance), or
  - the ratio between the frequencies of the most common and second most
    common values is larger than `freq_cut` AND the percentage of distinct
    values out of the number of samples is at most `unique_cut`.
"""
function is_near_zero_variance(v; freq_cut = DEFAULT_NZV_FREQ_CUT, unique_cut = DEFAULT_NZV_UNIQUE_CUT)
    n = length(v)
    counts = countmap(collect(skipmissing(v)))
    n_unique = length(counts)
    n_unique <= 1 && return true  # zero variance (constant or all missing)
    freqs = sort!(collect(values(counts)); rev = true)
    freq_ratio = freqs[1] / freqs[2]
    percent_unique = 100 * n_unique / n
    return freq_ratio > freq_cut && percent_unique <= unique_cut
end

function check_near_zero_variance_predictors(
        dataref::Base.RefValue{<:Tables.AbstractColumns},
        linting_ctx,
        args...;
        algorithms = NEAR_ZERO_VARIANCE_ALGORITHMS,
        freq_cut = DEFAULT_NZV_FREQ_CUT,
        unique_cut = DEFAULT_NZV_UNIQUE_CUT
    )
    try
        tbl = dataref[]
        rhs = extract_capture_value(linting_ctx.parsing_data, "predictor_variables")
        target_variable, predictor_variables = process_formula_variables(linting_ctx.target_variable, rhs, tbl)
        alg = extract_capture_value(linting_ctx.parsing_data, "algorithm")
        if alg ∉ algorithms
            return NotAvailableCheck(info = "unknown algorithm '$alg'")
        end
        data_columns = Tables.columnnames(tbl)
        nzv_predictors = Symbol[]
        for pv in process_column_for_indexing.(predictor_variables)
            # Predictors absent from the data are reported by `R_variables_present_in_data`
            pv ∈ data_columns || continue
            if is_near_zero_variance(getindex(tbl, pv); freq_cut, unique_cut)
                push!(nzv_predictors, pv)
            end
        end
        if isempty(nzv_predictors)
            return PassedCheck()
        else
            return FailedCheck(info = process_for_printing(nzv_predictors))
        end
    catch e
        @debug "check_near_zero_variance_predictors: Failed\n$e"
        return NotAvailableCheck(info = string(e))
    end
end

check_near_zero_variance_predictors(dataref, args...; kwargs...) = NotAvailableCheck()

const R_BASELINE_LINTERS = [
    # Imbalanced target variable in data (R code version)
    (
        name = :R_imbalanced_target_variable,
        description = """Tests that target variable values are balanced (no class below θ × its share under a uniform distribution)""",
        f = is_imbalanced_target_variable,
        failure_message = imbalanced_target_failure_message,
        correct_message = (name, args...) -> "Target variable values are balanced",
        warn_level = "warning",
        query = "{{algorithm::IDENTIFIER}}({{target_variable::IDENTIFIER}}~{{::IDENTIFIER}}, {{::IDENTIFIER}}={{::IDENTIFIER}})",
        query_match_type = :speculative,
        programming_language = "r",
        requirements = Dict("iterable_type" => :dataset, "linting_ctx" => true),
    ),

    # Binary target data modelled by binomial family modelling with correct link type
    (
        name = :R_glmmTMB_binomial_modelling,
        description = """ Ensures that binary varianles are modelled with correct family and link values""",
        f = is_glmmTMB_data_correctly_modelled,
        failure_message = (name, args...) -> "Incorrect binomial data modelling (glmmTMB)",
        correct_message = (name, args...) -> "Correct binomial data modelling (glmmTMB)",
        warn_level = "warning",
        query = "glmmTMB({{target_variable::IDENTIFIER}}~{{predictor_variables::IDENTIFIER}}, family=binomial(link={{link_type::IDENTIFIER}}))",
        query_match_type = :speculative,
        programming_language = "r",
        requirements = Dict("iterable_type" => :dataset, "linting_ctx" => true),
    ),

    # Binary target data modelled by binomial family modelling
    (
        name = :R_glm_modelling,
        description = """ Ensures that in 'glm' modelling the target values agree with the family parameter""",
        f = is_glm_data_correctly_modelled,
        failure_message = (name, result) -> "Incorrect modelling for (glm), $(result.info)",
        correct_message = (name, result) -> "Correct modelling for (glm)",
        warn_level = "warning",
        query = "glm({{target_variable::IDENTIFIER}}~{{predictor_variables::IDENTIFIER}}, family={{family::IDENTIFIER}})",
        query_match_type = :speculative,
        programming_language = "r",
        requirements = Dict("iterable_type" => :dataset, "linting_ctx" => true),
    ),

    # Check colinearity between target variable and predictor variables for specific algorithms
    (
        name = :R_colinearity_with_target,
        description = """ Checks colinearities between target variable and its target variables""",
        f = check_colinearity_with_target,
        failure_message = (name, result) -> "Found highly colinear variables with target ($(result.info.alg)), colinears $(process_for_printing(result.info.colinears))",
        correct_message = (name, result) -> "No colinearities between target and predictor variables ($(result.info.alg))",
        warn_level = "warning",
        query = "{{algorithm::IDENTIFIER}}({{target_variable::IDENTIFIER}}~{{predictor_variables::IDENTIFIER}}, {{::IDENTIFIER}}={{::IDENTIFIER}})",
        query_match_type = :speculative,
        programming_language = "r",
        requirements = Dict("iterable_type" => :dataset, "linting_ctx" => true),
    ),

    # Checks that the number of observations and predictors have stable ratios
    (
        name = :R_sample_size_adequacy,
        description = """Checks that the number of observations and predictors have stable ratios (models with a 'family' argument)""",
        f = check_sample_size_adequacy,
        failure_message = (name, result) -> "Sample size and power check failed, $(result.info)",
        correct_message = (name, result) -> "Sample size and power check OK, $(result.info)",
        warn_level = "warning",
        query = "{{algorithm::IDENTIFIER}}({{target_variable::IDENTIFIER}}~{{predictor_variables::IDENTIFIER}}, family={{family::IDENTIFIER}})",
        query_match_type = :speculative,
        programming_language = "r",
        requirements = Dict("iterable_type" => :dataset, "linting_ctx" => true),
    ),

    # Checks that the number of observations and predictors have stable ratios (linear models)
    (
        name = :R_lm_sample_size_adequacy,
        description = """Checks that the number of observations and predictors have stable ratios (lm)""",
        f = check_lm_sample_size_adequacy,
        failure_message = (name, result) -> "Sample size and power check failed (lm), $(result.info)",
        correct_message = (name, result) -> "Sample size and power check OK (lm), $(result.info)",
        warn_level = "warning",
        query = "lm({{target_variable::IDENTIFIER}}~{{predictor_variables::IDENTIFIER}}, {{::IDENTIFIER}}={{::IDENTIFIER}})",
        query_match_type = :speculative,
        programming_language = "r",
        requirements = Dict("iterable_type" => :dataset, "linting_ctx" => true),
    ),

    # Checks that variables present in the formula are also present in the data as columns
    (
        name = :R_variables_present_in_data,
        description = """Checks that the formula variables are present in the data""",
        f = check_variables_present_in_data,
        failure_message = (name, result) -> "Found formula variables $(result.info) not present in data",
        correct_message = (name, args...) -> "All formula variables present in data",
        warn_level = "important",
        query = "{{::IDENTIFIER}}({{target_variable::IDENTIFIER}}~{{predictor_variables::IDENTIFIER}}, {{::IDENTIFIER}}={{::IDENTIFIER}})",
        query_match_type = :speculative,
        programming_language = "r",
        requirements = Dict("iterable_type" => :dataset, "linting_ctx" => true),
    ),

    # Checks for categorical predictors with too many unique levels relative to sample size
    (
        name = :R_high_cardinality_categoricals,
        description = """Checks for categorical predictors with too many unique levels relative to sample size""",
        f = check_high_cardinality_categoricals,
        failure_message = (name, result) -> "Found too many unique levels for categorical predictors $(result.info)",
        correct_message = (name, args...) -> "Found no categorical predictors with too many unique levels",
        warn_level = "warning",
        query = "{{::IDENTIFIER}}({{target_variable::IDENTIFIER}}~{{predictor_variables::IDENTIFIER}}, {{::IDENTIFIER}}={{::IDENTIFIER}})",
        query_match_type = :speculative,
        programming_language = "r",
        requirements = Dict("iterable_type" => :dataset, "linting_ctx" => true),
    ),

    # Detects numeric predictors with vastly different magnitudes/scales
    (
        name = :R_numeric_scale_imbalance,
        description = """Detects numeric predictors with vastly different magnitudes/scales""",
        f = check_numeric_scale_imbalance,
        failure_message = (name, result) -> "Found numerical predictors $(result.info) with magnitude/scale imbalance",
        correct_message = (name, args...) -> "No numerical predictors with magnitude/scale imbalance found",
        warn_level = "warning",
        query = "{{::IDENTIFIER}}({{target_variable::IDENTIFIER}}~{{predictor_variables::IDENTIFIER}}, {{::IDENTIFIER}}={{::IDENTIFIER}})",
        query_match_type = :speculative,
        programming_language = "r",
        requirements = Dict("iterable_type" => :dataset, "linting_ctx" => true),
    ),

    # Flags predictors with zero or near-zero variance (caret::nearZeroVar criteria)
    (
        name = :R_near_zero_variance_predictors,
        description = """Flags predictors with zero or near-zero variance (caret::nearZeroVar frequency ratio and percent unique criteria)""",
        f = check_near_zero_variance_predictors,
        failure_message = (name, result) -> "Found predictors $(result.info) with zero or near-zero variance",
        correct_message = (name, args...) -> "No predictors with zero or near-zero variance found",
        warn_level = "warning",
        query = "{{algorithm::IDENTIFIER}}({{target_variable::IDENTIFIER}}~{{predictor_variables::IDENTIFIER}}, {{::IDENTIFIER}}={{::IDENTIFIER}})",
        query_match_type = :speculative,
        programming_language = "r",
        requirements = Dict("iterable_type" => :dataset, "linting_ctx" => true),
    ),

    # Code-only dummy linter
    (
        name = :R_code_only_dummy_linter,
        description = """Dummy linter""",
        f = (args...; kwargs...) -> PassedCheck(),
        failure_message = (name, result) -> "This never fails",
        correct_message = (name, args...) -> "Dummy check passed",
        warn_level = "experimental",
        query = "{{::IDENTIFIER}}",
        query_match_type = :speculative,
        programming_language = "r",
        requirements = Dict("iterable_type" => :code_only, "linting_ctx" => true),
    ),
]
