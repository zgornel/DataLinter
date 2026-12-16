#!/bin/julia
#
module datalinter

using Pkg
project_root_path = abspath(joinpath(splitpath(@__FILE__)[1:(end - 4)]...))
Base.set_active_project(abspath(joinpath(project_root_path, "Project.toml")))

using Logging
using ArgParse
using DataLinter

# HTTP server (submodule), built as the `datalinterserver` executable
include("server.jl")
julia_main_server()::Cint = datalinterserver.julia_main()

# Exit codes
const EXIT_OK = 0        # no errors, no findings at or above the `--fail-on` level
const EXIT_FINDINGS = 1  # lint findings at or above the `--fail-on` level
const EXIT_ERROR = 2     # bad arguments, unreadable input(s) or linting errors

# Values accepted by `--fail-on`, mapped to the minimum `WARN_LEVEL_TO_NUM` value that fails
const FAIL_ON_LEVELS = Dict(
    "none" => nothing,
    "any" => typemin(Int),
    (k => v for (k, v) in DataLinter.OutputInterface.WARN_LEVEL_TO_NUM)...
)

function get_arguments(args::Vector{String})
    # ArgParse exits with code 1 on parse errors by default; use EXIT_ERROR instead
    s = ArgParseSettings(exc_handler = (settings, err) -> ArgParse.default_handler(settings, err, EXIT_ERROR))
    @add_arg_table! s begin
        "input(s)"
        help = "input(s): data file(s) to be linted (.csv, .tsv, .txt, optionally .gz; .arrow, .feather, .parquet, .json)"
        nargs = '*'  # any number of data inputs
        arg_type = String
        action = :store_arg
        "--code-path"
        help = "path to code file"
        default = ""
        arg_type = String
        "--kb-path"
        help = "path to knowledge base file"
        default = ""
        arg_type = String
        "--config-path"
        help = "path to linter configuration '.toml' file"
        default = ""
        arg_type = String
        "--output-type"
        help = "output type \"text\", \"json\" or \"html\""
        default = "text"
        arg_type = String
        "--log-level"
        help = "logging level"
        default = "error"
        "--linters"
        help = "comma-separated linter groups to use, e.g. \"google,r\"; can be repeated. " *
            "Available: \"google\", \"extended\", \"r\", \"python\", \"all\" (default: \"all\")"
        arg_type = String
        action = :append_arg
        "--show-stats"
        help = "shows statistics"
        action = :store_true
        "--show-passing"
        help = "shows linters that passed"
        action = :store_true
        "--show-na"
        help = "shows linters that were not applicable"
        action = :store_true
        "--progress"
        help = "shows progress"
        action = :store_true
        "--timed", "-t"
        help = "prints timings"
        action = :store_true
        "--fail-on"
        help = "exit with code $EXIT_FINDINGS if any check fails with this warning level or higher. " *
            "Levels (lowest to highest): \"any\", \"experimental\", \"info\", \"warning\", \"important\"; " *
            "\"none\" never fails on findings. Exit code $EXIT_ERROR always signals errors."
        default = "none"
        arg_type = String
        "--print-exceptions"
        help = "print encountered exceptions while linting"
        action = :store_true
        "--pretty-print"
        help = "print pretty"
        action = :store_true
        "--version", "-v"
        help = "prints version"
        action = :store_true
    end
    return parse_args(args, s)
end


########################
# Main module function #
########################
function julia_main()::Cint  # for compilation to executable
    try
        return Cint(real_main())  # actual main function; its return value is the exit status
    catch
        Base.invokelatest(Base.display_error, Base.catch_stack())
        return EXIT_ERROR
    end
end


"""
    parse_linter_groups(values)

Split the values given to `--linters` on commas. Returns `["all"]` if
the option was not given. Empty entries (e.g. from a trailing comma) are dropped.
"""
function parse_linter_groups(values)
    isempty(values) && return ["all"]
    return unique!([String(strip(g)) for v in values for g in split(v, ',') if !isempty(strip(g))])
end

"""  
    has_findings(lintout, fail_on_level)

Return `true` if `lintout` has a failed check whose warning level is at least
`fail_on_level` (a `WARN_LEVEL_TO_NUM` value, or `nothing` to never fail).
"""
function has_findings(lintout, fail_on_level)
    isnothing(fail_on_level) && return false
    return any(
        result isa DataLinter.LinterCore.FailedCheck &&
            get(DataLinter.OutputInterface.WARN_LEVEL_TO_NUM, linter.warn_level, 0) >= fail_on_level
            for ((linter, _), result) in lintout
    )
end


function real_main()
    # Parse command line arguments
    args = get_arguments(ARGS)
    # If version present, print and exit
    ask_version = args["version"]
    if ask_version
        println(DataLinter.printable_version())
        return EXIT_OK
    end
    progress = args["progress"]
    print_exceptions = args["print-exceptions"]
    _timed = args["timed"]
    # Logging
    log_levels = Dict(
        "debug" => Logging.Debug,
        "info" => Logging.Info,
        "warning" => Logging.Warn,
        "error" => Logging.Error
    )

    log_level = get(log_levels, lowercase(args["log-level"]), Logging.Warn)
    logger = ConsoleLogger(stdout, log_level)
    global_logger(logger)
    ### Lint input(s)
    codepath = args["code-path"]
    if !isempty(codepath) && !isfile(codepath)
        @error "Code file not found (--code-path \"$codepath\"), will exit."
        return 2
    end
    configpath = args["config-path"]
    if isempty(configpath) || !isfile(configpath)
        @error "Config file not correctly specified (--config-path), will exit."
        return EXIT_ERROR
    end
    fail_on = lowercase(args["fail-on"])
    if !haskey(FAIL_ON_LEVELS, fail_on)
        @error "Unknown --fail-on level '$(args["fail-on"])'. Use one of: $(join(sort(collect(keys(FAIL_ON_LEVELS))), ", "))."
        return EXIT_ERROR
    end
    linters = parse_linter_groups(args["linters"])
    try
        isempty(linters) && throw(ArgumentError("no linter groups given"))
        DataLinter.KnowledgeBaseNative.check_linter_groups(linters)
    catch e
        e isa ArgumentError || rethrow()
        @error "Invalid --linters value: $(e.msg). Will exit."
        return 2
    end
    fail_on_level = FAIL_ON_LEVELS[fail_on]
    kbpath = args["kb-path"]
    if isempty(kbpath) || !isfile(kbpath)
        @debug "KB file not correctly specified (--kb-path), using native knowledge."
    end
    output_type = Symbol(args["output-type"])
    filepaths = unique!(args["input(s)"])
    show_stats = args["show-stats"]
    show_passing = args["show-passing"]
    show_na = args["show-na"]
    pretty_print = args["pretty-print"]

    filepaths = if isempty(filepaths)
        @debug "No data files provide, code-only linting assumed."
        # filepaths is nothing, provided to build_data_context to create a CodeContext
        [nothing]
    else
        filepaths
    end
    buffer = ifelse(output_type == :text, stdout, IOBuffer())  # for nice styling with pretty printing
    had_errors = false
    had_findings = false
    for filepath in filepaths
        if !isnothing(filepath) && !isfile(filepath)
            @error "Input file '$filepath' does not exist or is not a file, skipping."
            had_errors = true
            continue
        end
        try
            _t = @timed begin
                # lintout is raw output, not used
                # can be potantially used as 'raw' output
                _filepath = if !isnothing(filepath)
                    abspath(filepath)
                else
                    filepath
                end
                _, lintout = DataLinter.cli_linting_workflow(
                    _filepath,
                    codepath,
                    kbpath,
                    configpath;
                    linters,
                    buffer,
                    output_type,
                    show_stats,
                    show_passing,
                    show_na,
                    pretty_print,
                    progress
                )
            end
            lintout = _t.value[2]
            had_findings |= has_findings(lintout, fail_on_level)
            if output_type !== :text
                print(stdout, read(seekstart(buffer), String))
            end
            if _timed
                _, _time, _bytes, _gctime, _ = _t
                println("  Completed in $_time seconds, $((_bytes / 1024^2)) MB allocated, $(100 * _gctime)% gc time")
            end
        catch e
            if print_exceptions
                @error "Linting failed for '$filepath':\n$(repeat("-", 10))\n$e"
            else
                @error "Linting failed for '$filepath'. Use '--print-exceptions' for more info."
            end
            had_errors = true  # continue with the remaining files
        end
    end
    ###

    had_errors && return EXIT_ERROR
    had_findings && return EXIT_FINDINGS
    return EXIT_OK
end


##############
# Run client #
##############
Base.exit_on_sigint(false)

main_script_file = abspath(PROGRAM_FILE)

if occursin("debugger", main_script_file) || main_script_file == @__FILE__
    exit_code = julia_main()
    # Do not kill the debugger session; in script mode, propagate the exit code
    main_script_file == (@__FILE__) && exit(exit_code)
end

end  # module
