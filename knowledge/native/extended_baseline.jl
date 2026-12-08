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

"""
Check if any variable has high Variance Inflation Factor (VIF).
VIF measures how much the variance of a regression coefficient increases due to colinearity.
Returns true if any VIF exceeds threshold, false otherwise.
"""
function high_vif(
        dataref::Base.RefValue{<:Tables.AbstractColumns},
        linting_ctx,
        args...;
        vif_threshold = DEFAULT_VIF_THRESHOLD
    )
    try
        data_matrix = Tables.matrix(dataref[])
        good_columns = vec(sum(ismissing.(data_matrix), dims = 1)) .!= size(data_matrix, 1)
        data_clean = data_matrix[:, good_columns]
        size(data_clean, 2) < 2 && return PassedCheck(info = "less than 2 columns available")
        data_clean[ismissing.(data_clean)] .= 0
        columns_clean = Tables.columnnames(dataref[])[good_columns]
        try
            vif_values = diag(inv(cor(data_clean)))
            if any(vif_values .> vif_threshold)
                return FailedCheck(info = vif_values)
            else
                return PassedCheck(nothing)
            end
        catch
            return FailedCheck(info = "singular matrix, perfect multicolinearity")
        end
    catch e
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
        data_matrix = Tables.matrix(dataref[])
        good_columns = vec(sum(ismissing.(data_matrix), dims = 1)) .!= size(data_matrix, 1)
        data_clean = data_matrix[:, good_columns]
        size(data_clean, 2) < 2 && return PassedCheck(info = "less than 2 columns available")
        data_clean[ismissing.(data_clean)] .= 0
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
