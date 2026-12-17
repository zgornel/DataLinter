@reexport module LinterCore
using Dates
using Tables
using REPL
using ProgressMeter
using ParSitter
export AbstractContext, lint, process_output


# Data Interface
abstract type AbstractContext end

function build_data_iterator end  # returns an iterables over data

function get_context_code end
function get_context_data end

@Base.kwdef struct DataIterator{T}
    column_iterator     # iterate over columns with elements `((name, eltype), [values,...])`
    row_iterator        # iterate over rows with elements `[name => value, name=>value, ...]`
    dataref::Ref{T}      # reference to the input data
end

function columnname end # Returns the name of a 'column' element of the `DataIterator`

function columntype end # Returns the type of a 'column' element of the `DataIterator`


# KB Interface
abstract type AbstractKnowledgeBase end

function build_linters end

@Base.kwdef struct Linter
    name::Symbol
    description::String
    f::Function
    failure_message::Function
    correct_message::Function
    warn_level::String
    query::Union{Nothing, Tuple, String}
    query_match_type::Union{Nothing, Symbol}
    programming_language::Union{Nothing, String}
    requirements::Dict{String}
end

Base.show(io::IO, linter::Linter) = begin
    func = last(split(string(linter.f), "."))
    print(io, "Linter (name=$(linter.name), f=$func)")
end

abstract type AbstractCheck end

@Base.kwdef struct PassedCheck <: AbstractCheck
    info = nothing
end

@Base.kwdef struct FailedCheck <: AbstractCheck
    info = nothing
end

@Base.kwdef struct NotAvailableCheck <: AbstractCheck
    info = nothing
end


# Output Interface
function process_output end


# Config Interface
function load_config end
function linter_is_enabled end
function get_linter_kwargs end
function get_experiment_parameters end


# Progress spinner
const SPINNER = "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏"


# Linting context
@Base.kwdef mutable struct LintingContext
    name::String = ""
    analysis_type::Union{Nothing, String} = nothing
    analysis_subtype::Union{Nothing, String} = nothing
    target_variable::Union{Nothing, Int, String} = nothing
    data_variables::Union{Nothing, Vector{Int}, Vector{String}} = nothing
    programming_language::Union{Nothing, String} = nothing
    parsing_data = nothing  #::Any
end


const QUERY_HELPER_FUNCTIONS = Dict(
    ("r", ParSitter.TreeQueryExpr{String}) => (
        target_tree_nodevalue = n -> string.(strip(replace(n.content, r"[\s]" => ""))),
        query_tree_nodevalue = n -> ifelse(ParSitter.is_capture_node(n).is_match, string(split(n.head, "@")[1]), n.head),
        capture_function = n -> (v = string(strip(replace(n.content, r"[\s]" => ""))), srow = n["srow"], erow = n["erow"], scol = n["scol"], ecol = n["ecol"]),
        node_comparison_yields_true = (tn, qn) -> ParSitter.is_capture_node(qn; capture_sym = "@").is_match || qn.head == "*",
        node_equality_function = Base.isequal,
    ),
    ("r", ParSitter.TreeQueryExpr{ParSitter.TreeQueryNode}) => (
        target_tree_nodevalue = n -> (string.(strip(replace(n.content, r"[\s]" => ""))), n.name),
        query_tree_nodevalue = n -> (ifelse(ParSitter.is_capture_node(n).is_match, string(split(n.head.value, "@")[1]), n.head.value), n.head.type),
        capture_function = n -> (v = string(strip(replace(n.content, r"[\s]" => ""))), srow = n["srow"], erow = n["erow"], scol = n["scol"], ecol = n["ecol"]),
        node_comparison_yields_true = (tn, qn) -> begin
            _query_nodevalue(n) = (ifelse(ParSitter.is_capture_node(n).is_match, string(split(n.head.value, "@")[1]), n.head.value), n.head.type)
            return (ParSitter.is_capture_node(qn; capture_sym = "@").is_match && isempty(first(_query_nodevalue(qn)))) || first(_query_nodevalue(qn)) == "*"
        end,
        node_equality_function = (tv, qv) -> begin
            if qv[2] in ("string", "identifier")  # check query capturable types
                return tv[2] == qv[2] && tv[1] == qv[1] # type and value equality
            else
                return tv[1] == qv[1]  # value equality
            end
        end,
    ),
    ("python", ParSitter.TreeQueryExpr{ParSitter.TreeQueryNode}) => (
        target_tree_nodevalue = n -> (string.(strip(replace(n.content, r"[\s]" => ""))), n.name),
        query_tree_nodevalue = n -> (ifelse(ParSitter.is_capture_node(n).is_match, string(split(n.head.value, "@")[1]), n.head.value), n.head.type),
        capture_function = n -> (v = string(strip(replace(n.content, r"[\s]" => ""))), srow = n["srow"], erow = n["erow"], scol = n["scol"], ecol = n["ecol"]),
        node_comparison_yields_true = (tn, qn) -> begin
            _target_nodevalue(n) = (string.(strip(replace(n.content, r"[\s]" => ""))), n.name)
            _query_nodevalue(n) = (ifelse(ParSitter.is_capture_node(n).is_match, string(split(n.head.value, "@")[1]), n.head.value), n.head.type)
            return (
                (
                    ParSitter.is_capture_node(qn; capture_sym = "@").is_match &&
                        isempty(first(_query_nodevalue(qn)))
                ) || first(_query_nodevalue(qn)) == "*"
            ) && _target_nodevalue(tn)[2] == _query_nodevalue(qn)[2]
        end,
        node_equality_function = (tv, qv) -> tv[2] == qv[2] && tv[1] == qv[1],
    )

)

# Function to get query helper functions based on language and query tree type
_build_helper_functions(query_tree::T, language) where {T} = QUERY_HELPER_FUNCTIONS[language, T]

# Function that handles different forms of queries (`Tuples` or `Strings`)
_build_query_tree(query::Tuple, ::String) = ParSitter.build_tq_tree(query)

_build_query_tree(query_code_snippet::String, language::String) = first(ParSitter.parse_code_snippet_to_query(query_code_snippet, language))

"Function that builds a `LintingContext` from code and code query"
function build_linting_context(code::String, linter::Linter)
    # Start parsing and query matching
    language = linter.programming_language
    if linter.query !== nothing && language !== nothing
        try
            query_tree = _build_query_tree(linter.query, language)
            code_tree = ParSitter.build_xml_tree(ParSitter.parse(ParSitter.Code(code), language))
            helper_functions = _build_helper_functions(query_tree, language)
            # Run query
            query_results = ParSitter.query(
                code_tree.root,
                query_tree;
                match_type = linter.query_match_type,
                target_tree_nodevalue = helper_functions.target_tree_nodevalue,
                query_tree_nodevalue = helper_functions.query_tree_nodevalue,
                capture_function = helper_functions.capture_function,
                node_comparison_yields_true = helper_functions.node_comparison_yields_true,
                node_equality_function = helper_functions.node_equality_function
            )
            filter!(first, query_results) # keep only matches
            if length(query_results) == 0
                return nothing
            elseif length(query_results) > 1
                @debug "Multiple query matches, query is not specific enough"
                return nothing
            else
                _parsed_data = only(query_results) # of the form (match::Bool, captured::MultiDict, node::EzXML.Node)
                code_ctx = LintingContext(name = "Online Context [$(now())]")
                for (k, _captures) in _parsed_data[2]  # iterate over the MultiDict
                    @assert length(_captures) == 1 "Multiple captures, query is not specific enough"
                    symb_key = Symbol(k)
                    if symb_key in fieldnames(typeof(code_ctx))
                        setfield!(code_ctx, symb_key, (first(_captures)).v)
                    end
                end
                isnothing(code_ctx.parsing_data) && setfield!(code_ctx, :parsing_data, _parsed_data)
                return code_ctx
            end
        catch e
            @debug "Could not create linting context\n$e"
            nothing
        end
    end
    return nothing
end

"Function that builds a `LintingContext` from a linter configuration"
function build_linting_context(config)
    try
        return LintingContext(get_experiment_parameters(config)..., nothing)
    catch e
        @debug "Could not create linting context\n$e"
        return nothing
    end
end

build_linting_context(::Nothing, linter::Linter) = nothing
build_linting_context(::Nothing) = nothing

"""
    reconcile_contexts(code_ctx, config_ctx)

Function that reconciles contexts obtained from code and configuration `.toml` file.
The basic approach is to take all available data from `code_ctx` and when not available
fill in from `config_ctx`.
"""
function reconcile_contexts(code_ctx::LintingContext, config_ctx::LintingContext)
    r_ctx = LintingContext(name = "")
    for field_key in fieldnames(typeof(r_ctx))
        _code_val = getfield(code_ctx, field_key)
        _config_val = getfield(config_ctx, field_key)
        if !isnothing(_code_val)
            setfield!(r_ctx, field_key, _code_val)
        elseif !isnothing(_config_val)
            setfield!(r_ctx, field_key, _config_val)
        else
            # do nothing
        end
    end
    return r_ctx
end

reconcile_contexts(code_ctx, ::Nothing) = code_ctx
reconcile_contexts(::Nothing, config_ctx) = config_ctx
reconcile_contexts(::Nothing, ::Nothing) = nothing


"""
    lint(data_ctx::AbstractContext, kb::Union{Nothing, AbstractKnowledgeBase}; config=nothing, debug=false, linters=["all"])

Main linting function. Lints the data provided by `data_ctx` using
knowledge from `kb`. A configuration for the available linters
can be provided in `config`. If `debug=true`, performance information
for each linter are shown. By default, all available linters will be used.

The linter loop runs on the default thread pool (`Threads.nthreads()` threads,
set at startup with `-t` or `JULIA_NUM_THREADS`). Results stay in linter order.
"""
function lint(
        data_ctx::AbstractContext,
        kb::Union{Nothing, AbstractKnowledgeBase};
        config = nothing,
        debug = false,
        progress = false,
        linters = ["all"]
    )
    lintout = Vector{Pair{Tuple{Linter, String}, AbstractCheck}}()
    _lock = ReentrantLock();
    linters = build_linters(kb, data_ctx; linters)
    datait = build_data_iterator(data_ctx)
    _progress = ProgressUnknown(desc = "Linting...", spinner = true, color = :white, showspeed = true)
    _terminal = REPL.Terminals.TTYTerminal("", stdin, stdout, stderr)
    Threads.@threads for li in eachindex(linters)
        linter = linters[li]
        if linter_is_enabled(config, linter)
            linter_kwargs = get_linter_kwargs(config, linter)  # this injects configuration parameters into linter functions
            # Build linting context:
            #  - from the context code (online workflow type)
            #  - from config (cli workflow type)
            code = get_context_code(data_ctx)
            linting_ctx = reconcile_contexts(
                build_linting_context(code, linter),
                build_linting_context(config)
            )
            data = get_context_data(data_ctx)
            _t = @timed begin
                # Code-only linting: runs once against the code, whether or not data is present
                if !isnothing(code) && applicable(linter, linting_ctx, :code_only)
                    result = try
                        linter.f(code, linting_ctx; linter_kwargs...)
                    catch ex
                        NotAvailableCheck("Linter '$(linter.name)' failed for code with a $(typeof(ex))")
                    end
                    #Note: location of issue in code has to be added here
                    @lock _lock push!(lintout, (linter, "code") => result)
                    progress && next!(_progress, spinner = SPINNER)
                end
                if !isnothing(data)
                    # 1. Apply over column
                    if applicable(linter, linting_ctx, :column)
                        for (i, col) in enumerate(datait.column_iterator)
                            _name = columnname(datait, i)
                            _type = columntype(datait, i)
                            result = try
                                linter.f(_type, col, skipmissing(col), _name, linting_ctx; linter_kwargs...)
                            catch ex
                                NotAvailableCheck("Linter '$(linter.name)' failed for column='$_name' with a $(typeof(ex))")
                            end
                            @lock _lock push!(lintout, (linter, "column='$_name'") => result)
                            progress && next!(_progress, spinner = SPINNER)
                        end
                    end
                    # 2. Apply over rows
                    if applicable(linter, linting_ctx, :row)
                        irow = 1
                        no_problem_rows = true
                        for row in datait.row_iterator
                            result = try
                                linter.f(row, linting_ctx; linter_kwargs...)
                            catch
                                NotAvailableCheck()  # no need to investigate failures, only failed checks recorded
                            end
                            if !isa(result, PassedCheck) && !isa(result, NotAvailableCheck)  # skip passed, N/A checks as there may be too many
                                @lock _lock push!(lintout, (linter, "row=$irow") => result)
                                no_problem_rows = false
                                progress && next!(_progress, spinner = SPINNER)
                            end
                            irow += 1
                        end
                        # if there are no empty rows add a single entry for all, mark the linter as
                        # N/A if there are no rows (data is not a table) or passed (data is a table)
                        no_problem_rows && begin
                            @lock _lock push!(lintout, (linter, "row='all'") =>
                                        ifelse(length(datait.row_iterator) == 0, NotAvailableCheck(), PassedCheck()))
                        end
                    end
                    # 3. Apply over whole dataset
                    if applicable(linter, linting_ctx, :dataset)
                        result = try
                            linter.f(datait.dataref, linting_ctx; linter_kwargs...)
                        catch ex
                            NotAvailableCheck("Linter '$(linter.name)' failed for dataset with a $(typeof(ex))")
                        end
                        @lock _lock push!(lintout, (linter, "dataset") => result)
                        progress && next!(_progress, spinner = SPINNER)
                    end
                end
            end
            _, _time, _bytes, _gctime, _ = _t
            debug && @show linter.name, _time, _bytes, _gctime
        end
    end
    progress && REPL.Terminals.clear_line(_terminal)
    return lintout
end


"""
Function that checks whether a linter is applicable or not. The logic is that
the iterable type must match and if `linter.linting_ctx==true` then a linting
context must exist, either specified in the config, through the presence of code
or both. For code-only linters, the linting context is ignored as code queries
are allowed to fail or be missing.
"""
function applicable(linter, linting_ctx, iterable_type)
    # Code-only linter applicability
    if get(linter.requirements, "iterable_type", nothing) == :code_only
        return iterable_type == :code_only
        # Data / Data+code linter applicability
    elseif get(linter.requirements, "iterable_type", nothing) == iterable_type &&
            (
            (get(linter.requirements, "linting_ctx", nothing) == true && linting_ctx != nothing) ||
                (get(linter.requirements, "linting_ctx", nothing) == nothing)
        )

        return true
    else
        return false
    end
end

end  # module
