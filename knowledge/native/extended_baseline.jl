const MISSING_VALUES_THRESHOLD = 0.9
function has_many_missing_values(::T, v, vm, name, args...; threshold = MISSING_VALUES_THRESHOLD) where {T}
    try
        @assert threshold >= 0 && threshold < 1.0 "Threshold must be ∈ [0,1)"
        n_missings = sum(ismissing.(v))
        n_nothings = sum(isnothing.(v))
        n = length(v)
        if (n_missings >= threshold * n) | (n_nothings >= threshold * n) | (n_missings + n_nothings >= threshold * n)
            return FailedCheck(info = (n_missings = n_missings, n_nothings = n_nothings, n = n, threshold = threshold))
        else
            return PassedCheck(info = (n_missings = n_missings, n_nothings = n_nothings, n = n, threshold = threshold))
        end
    catch e
        return NotAvailableCheck(info = string(e))
    end
end


has_negative_values(::Type{<:ListEltype}, args...; kwargs...) = NotAvailableCheck()
has_negative_values(::Type{<:StringEltype}, args...; kwargs...) = NotAvailableCheck()
has_negative_values(::Type{<:NumericEltype}, v, vm, name, args...; kwargs...) = any(<(0), vm) ? FailedCheck(nothing) : PassedCheck(nothing)

# Fraction of the uniform class share (n / n_classes) below which a class is a minority
const PERC_MINORITY_CLASS = 0.1

process_column_for_indexing(col::Number) = Int(col)
process_column_for_indexing(col::AbstractString) = Symbol(col)
process_column_for_indexing(col::Symbol) = col
process_column_for_indexing(::Nothing) = nothing


function select_dataref_column(dataref::Base.RefValue{<:Tables.AbstractColumns}, col)
    return getindex(dataref[], process_column_for_indexing(col))
end

# This is the case for multiple variables passed as JSON through HTTP, target column col is always a String
function select_dataref_column(dataref::Base.RefValue{<:AbstractDict}, col::String)
    val = dataref[][col]  # here, col is the name of a Python variable
    # Dict plugin stores each variable as a Tables.Columns (from CSV.read).
    # Extract the column vector so length/countmap see the actual values.
    if Tables.istable(val)
        names = Tables.columnnames(val)
        # Prefer a column whose name matches the key; otherwise take the first
        # (the normal case for a target variable is a single-column table).
        idx = findfirst(==(Symbol(col)), names)
        return Tables.getcolumn(val, something(idx, 1))
    end
end

# R modelling functions whose target is continuous (regression), so class balance
# does not apply to a numeric target.
const R_REGRESSION_FUNCTIONS = ("lm", "lmer", "rlm", "nls")

# Whether the linting context describes a regression: either from the configuration
# (`analysis_subtype = "regression"`) or from the modelling function matched in the code.
function is_regression_context(linting_ctx)
    subtype = hasproperty(linting_ctx, :analysis_subtype) ? linting_ctx.analysis_subtype : nothing
    subtype isa AbstractString && lowercase(subtype) == "regression" && return true
    algorithm = try
        extract_capture_value(linting_ctx.parsing_data, "algorithm")
    catch
        nothing
    end
    return !isnothing(algorithm) && algorithm in R_REGRESSION_FUNCTIONS
end

is_numeric_target(values) = all(v -> v isa Real && !(v isa Bool), values)

"""
Check whether the classes of the target variable are imbalanced.

A class fails when its count is below `threshold × n / n_classes`, i.e. below a
fraction `threshold` of the count it would have if all classes were equally frequent.
A target with a single class fails. Numeric targets of a regression
(`analysis_subtype = "regression"` or an R regression function such as `lm`) are
not checked.
"""
function is_imbalanced_target_variable(
        dataref::Base.RefValue,  # of Dict or Tables.AbstractColumns,
        linting_ctx,
        args...;
        threshold = PERC_MINORITY_CLASS,
        unique_val_threshold = 0.85
    )
    try
        @assert threshold >= 0 && threshold <= 1.0 "Threshold must be ∈ [0,1]"
        col = linting_ctx.target_variable
        tc = collect(skipmissing(select_dataref_column(dataref, col)))
        n = length(tc)
        n == 0 && return NotAvailableCheck(info = "target variable has no non-missing values")
        if is_regression_context(linting_ctx) && is_numeric_target(tc)
            return NotAvailableCheck(info = "numeric target of a regression, class balance does not apply")
        end
        cm = countmap(tc)
        n_classes = length(cm)
        if n_classes == 1
            return FailedCheck(info = "only one class, $(process_for_printing(keys(cm)))")
        end
        if n_classes / n >= unique_val_threshold
            # we have many unique values (more than the unique_val_threhsold)
            return PassedCheck("More than  $(unique_val_threshold * 100)% of values are unique.")
        end
        min_count = threshold * n / n_classes
        vals = [val for (val, cnt) in cm if cnt < min_count]
        if !isempty(vals)
            return FailedCheck(info = vals)
        else
            return PassedCheck(nothing)
        end
    catch e
        @debug "is_imbalanced_target_variable: Failed\n$e"
        return NotAvailableCheck(info = string(e))
    end
end

imbalanced_target_failure_message(name, result) =
    result.info isa AbstractString ?
    "Imbalanced target column in '$name': $(result.info)" :
    "Imbalanced target column in '$name' for value(s) $(process_for_printing(result.info))"

is_imbalanced_target_variable(::Type{<:ListEltype}, args...; kwargs...) = NotAvailableCheck()


const DEFAULT_VIF_THRESHOLD = 10.0

# Whether column `name` at position `idx` is the target variable of the linting context
# (`target_variable` is either a 1-based column index or a column name).
_is_target_column(::Nothing, idx, name) = false
_is_target_column(target::Integer, idx, name) = idx == target
_is_target_column(target::AbstractString, idx, name) = string(name) == target

"""
    numeric_predictor_matrix(table, linting_ctx)

Build a `Float64` matrix from the numeric (`<:Union{Missing, Real}`) columns of `table`,
skipping all-missing columns, constant columns (their correlations are undefined) and the
target variable from `linting_ctx` (if any). Missing values are replaced with 0.
Returns the matrix and the kept column names.
"""
function numeric_predictor_matrix(table, linting_ctx)
    target = isnothing(linting_ctx) ? nothing : linting_ctx.target_variable
    names = Symbol[]
    cols = Vector{Vector{Float64}}()
    for (idx, name) in enumerate(Tables.columnnames(table))
        col = Tables.getcolumn(table, name)
        eltype(col) <: Union{Missing, Real} || continue
        all(ismissing, col) && continue
        _is_target_column(target, idx, name) && continue
        values = Float64[coalesce(x, 0) for x in col]
        all(==(first(values)), values) && continue
        push!(names, Symbol(name))
        push!(cols, values)
    end
    mat = isempty(cols) ? Matrix{Float64}(undef, 0, 0) : reduce(hcat, cols)
    return mat, names
end

# Correlation matrices with a larger condition number are treated as numerically singular:
# their inverse (and hence the VIF values) is dominated by rounding errors.
const VIF_MAX_CONDITION_NUMBER = 1.0e10

# Returns a `NotAvailableCheck`/`PassedCheck` if `X` cannot be checked for colinearity, `nothing` otherwise.
function _colinearity_precheck(X)
    n, p = size(X)
    p < 2 && return PassedCheck(info = "less than 2 non-constant numeric columns available")
    n <= p && return NotAvailableCheck(info = "not enough rows ($n) for $p numeric columns")
    return nothing
end

"""
Check if any variable has high Variance Inflation Factor (VIF).
VIF measures how much the variance of a regression coefficient increases due to colinearity.
Only non-constant numeric columns are considered; the target variable is excluded.
A numerically singular correlation matrix, or any VIF that is non-finite or below 1
(impossible in exact arithmetic), is reported as perfect multicolinearity.
"""
function high_vif(
        dataref::Base.RefValue{<:Tables.AbstractColumns},
        linting_ctx,
        args...;
        vif_threshold = DEFAULT_VIF_THRESHOLD
    )
    try
        data_clean, _ = numeric_predictor_matrix(dataref[], linting_ctx)
        precheck = _colinearity_precheck(data_clean)
        !isnothing(precheck) && return precheck
        R = cor(data_clean)
        singular = FailedCheck(info = "singular matrix, perfect multicolinearity")
        cond(R) > VIF_MAX_CONDITION_NUMBER && return singular
        vif_values = diag(inv(R))
        any(v -> !isfinite(v) || v < 1 - 1.0e-6, vif_values) && return singular
        if any(vif_values .> vif_threshold)
            return FailedCheck(info = vif_values)
        else
            return PassedCheck(nothing)
        end
    catch e
        e isa SingularException && return FailedCheck(info = "singular matrix, perfect multicolinearity")
        return NotAvailableCheck(info = string(e))
    end
end

high_vif(dataref, linting_ctx, args...; kwargs...) = NotAvailableCheck()

const DEFAULT_CNC_THRESHOLD = 100.0

"""
Check if the condition number of the correlation matrix indicates severe colinearity.
Condition number is the ratio of the largest to smallest eigenvalue.
High condition number indicates numerical instability due to colinearity.
"""
function condition_number_check(
        dataref::Base.RefValue{<:Tables.AbstractColumns},
        linting_ctx,
        args...;
        cnc_threshold = DEFAULT_CNC_THRESHOLD
    )
    try
        data_clean, _ = numeric_predictor_matrix(dataref[], linting_ctx)
        precheck = _colinearity_precheck(data_clean)
        !isnothing(precheck) && return precheck
        eigenvalues = eigvals(cor(data_clean))
        cond_num = maximum(abs.(eigenvalues)) / minimum(abs.(eigenvalues) .+ 1.0e-10)
        if cond_num >= cnc_threshold
            return FailedCheck(info = cond_num)
        else
            return PassedCheck(nothing)
        end
    catch e
        return NotAvailableCheck(info = string(e))
    end
end

condition_number_check(dataref, linting_ctx, args...; kwargs...) = NotAvailableCheck()

const EXTENDED_BASELINE_LINTERS = [
    # No missing values in the column
    (
        name = :many_missing_values,
        description = """ Tests that few missing values exist in variable """,
        f = has_many_missing_values,
        failure_message = (name, result) -> "'$name' has more than $(result.info.threshold * 100)% missing values",
        correct_message = (name, result) -> "'$name' has less than $(result.info.threshold * 100)% missing values",
        warn_level = "info",
        query = nothing,
        programming_language = nothing,
        requirements = Dict("iterable_type" => :column),
    ),

    # No negative values in the column
    (
        name = :negative_values,
        description = """ Tests that no negative values exist in variable """,
        f = has_negative_values,
        failure_message = (name, args...) -> "found negative values in '$name'",
        correct_message = (name, args...) -> "no negative values in '$name'",
        warn_level = "info",
        query = nothing,
        programming_language = nothing,
        requirements = Dict("iterable_type" => :column),
    ),

    # Imbalanced data
    (
        name = :imbalanced_target_variable,
        description = """ Tests that data labels are balanced (no class below θ × its share under a uniform distribution)""",
        f = is_imbalanced_target_variable,
        failure_message = imbalanced_target_failure_message,
        correct_message = (name, args...) -> "Data is balanced in target column '$name'",
        warn_level = "warning",
        query = nothing,
        programming_language = nothing,
        requirements = Dict("iterable_type" => :dataset, "linting_ctx" => true),
    ),

    # Colinearity (using VIF)
    (
        name = :vif_colinearity,
        description = """ Tests if variables in the dataset exhibit high multicolinearity using VIF and correlation analysis""",
        f = high_vif,
        failure_message = (name, args...) -> "High multicolinearity detected in dataset using VIF",
        correct_message = (name, args...) -> "No high multicolinearity detected using VIF",
        warn_level = "warning",
        query = nothing,
        programming_language = nothing,
        requirements = Dict("iterable_type" => :dataset),
    ),

    # Colinearity (using critical number)
    (
        name = :cnc_colinearity,
        description = """ Tests if variables in the dataset exhibit high multicolinearity using condition number analysis""",
        f = condition_number_check,
        failure_message = (name, result) -> "High multicolinearity detected, condition number=$(result.info)",
        correct_message = (name, result) -> "No high multicolinearity detected, condition number=$(result.info)",
        warn_level = "warning",
        query = nothing,
        programming_language = nothing,
        requirements = Dict("iterable_type" => :dataset),
    ),
]
