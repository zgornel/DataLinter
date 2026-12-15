# DataLinter HTTP server. Included as a submodule of the `datalinter` app so
# that the `datalinter` and `datalinterserver` executables share one bundle
# (see apps/datalinter/executables.toml). Can also be run as a script:
#   julia apps/datalinter/src/server.jl --help
module datalinterserver

project_root_path = abspath(joinpath(splitpath(@__FILE__)[1:(end - 4)]...))
Base.set_active_project(abspath(joinpath(project_root_path, "Project.toml")))

using Logging
using Sockets
using HTTP
using JSON
using ArgParse
using DataLinter
using CSV

const DEFAULT_LOG_LEVEL = Logging.Info
const SERVER_HTTP_PORT = 10000
const LOCALHOST_IP = "127.0.0.1"
const SUPPORTED_OUTPUT_TYPES = (:text, :json)
const MAX_ERROR_DETAIL_LENGTH = 300

# Linting request values
const DEFAULT_LINTERS = ["all"]
const DEFAULT_OUTPUT_TYPE = :text
const DEFAULT_DATA_HEADER = false
const DEFAULT_DATA_DELIM = ','
const DEFAULT_SHOW_NA = false
const DEFAULT_SHOW_STATS = true
const DEFAULT_SHOW_PASSING = false
const DEFAULT_PRETTY_PRINT = true

function get_server_commandline_arguments(args::Vector{String})
    s = ArgParseSettings()
    @add_arg_table! s begin
        "--http-port", "-p"
        help = "HTTP port"
        arg_type = Int
        default = SERVER_HTTP_PORT
        "--http-ip", "-i"
        help = "HTTP IP address"
        default = LOCALHOST_IP
        "--config-path"
        help = "path to linter configuration '.toml' file"
        arg_type = String
        default = ""
        "--kb-path"
        help = "path to knowledge base file"
        arg_type = String
        default = ""
        "--priming-data-path"
        help = "priming data file path"
        default = ""
        arg_type = String
        "--priming-code-path"
        help = "priming code file path"
        default = ""
        arg_type = String
        "--max-concurrent-lints"
        help = "maximum number of lint requests processed at once; 0 means one per thread of the default pool (start with `-t auto` or JULIA_NUM_THREADS=auto for more than one)"
        arg_type = Int
        default = 0
        "--log-level"
        help = "logging level"
        default = "error"
        "--version", "-v"
        help = "prints version"
        action = :store_true
    end
    return parse_args(args, s)
end


########################
# Main module function #
########################
function julia_main()::Cint
    try
        return Cint(real_main())  # its return value is the exit status
    catch
        Base.invokelatest(Base.display_error, Base.catch_stack())
        return 1
    end
end


function real_main()
    # Parse command line arguments
    args = get_server_commandline_arguments(ARGS)
    # If version present, print and exit
    ask_version = args["version"]
    if ask_version
        println(DataLinter.printable_version())
        return 0
    end
    # Logging
    log_levels = Dict(
        "debug" => Logging.Debug,
        "info" => Logging.Info,
        "warning" => Logging.Warn,
        "error" => Logging.Error
    )
    logger = ConsoleLogger(stdout, get(log_levels, lowercase(args["log-level"]), DEFAULT_LOG_LEVEL))
    global_logger(logger)

    # Get IP, port, directory
    http_ip = args["http-ip"]
    http_port = args["http-port"]

    # Configuration loading
    configpath = args["config-path"]
    if isempty(configpath) || !isfile(configpath)
        @error "Config file not correctly specified (--config-path), will exit."
        return 2
    end
    config = try
        _config = DataLinter.Configuration.load_config(configpath)
        @debug "Config loaded @$configpath"
        _config
    catch e
        @error "Error loading the config @$configpath\n$e"
        return 2
    end

    # Knowledge base loading
    kbpath = args["kb-path"]
    kb = if isempty(kbpath) || !isfile(kbpath)
        @debug "KB file not correctly specified (--kb-path), using native knowledge."
        nothing
    else
        try
            DataLinter.kb_load(kbpath)
            @debug "KB loaded @$kbpath"
        catch e
            @debug "Error loading the KB @$kbpath\n$e"
            nothing
        end
    end

    # Priming
    priming_datapath = args["priming-data-path"]
    priming_codepath = args["priming-code-path"]
    if !isempty(priming_codepath) && !isfile(priming_codepath)
        @error "Priming code file not found (--priming-code-path \"$priming_codepath\"), will exit."
        return 2
    end
    if isempty(priming_datapath) || !isfile(priming_datapath)
        @debug "Priming data file missing or incorrectly specified. Will not perform priming."
    else
        @debug "Priming ...\n\t• data @$priming_datapath\n\t• code @$priming_codepath"
        DataLinter.cli_linting_workflow(
            priming_datapath,
            priming_codepath,
            kbpath,
            configpath;
            linters = DEFAULT_LINTERS,
            buffer = IOBuffer(),
            output_type = DEFAULT_OUTPUT_TYPE,
            show_stats = DEFAULT_SHOW_STATS,
            show_passing = DEFAULT_SHOW_PASSING,
            show_na = DEFAULT_SHOW_NA,
            pretty_print = false,
            progress = false
        )
        @debug "Priming done."
    end

    #######################
    # Start I/O server(s) #
    # ################### #
    linting_server(http_ip, http_port; config, kb, max_concurrent_lints = args["max-concurrent-lints"])
    return 0
end


function linting_server(addr = LOCALHOST_IP, port = SERVER_HTTP_PORT; config = nothing, kb = nothing, max_concurrent_lints = 0)
    #Checks
    if port <= 0
        @error "HTTP port $(repr(port)) is not valid. Exiting..."
        return 2
    end
    if max_concurrent_lints < 0
        @error "Maximum concurrent lints $(repr(max_concurrent_lints)) is not valid. Exiting..."
        return 2
    end

    # Linting is CPU-bound and runs in the :default thread pool. With one thread
    # there, requests are processed one after the other.
    nthreads = Threads.nthreads(:default)
    nthreads == 1 && @warn "One thread in the default pool: lint requests will run one at a time. Start with `-t auto` or JULIA_NUM_THREADS=auto."
    max_concurrent_lints = ifelse(max_concurrent_lints == 0, nthreads, max_concurrent_lints)
    lint_slots = Base.Semaphore(max_concurrent_lints)

    # Define REST endpoints to dispatch to "service" functions
    ROUTER = HTTP.Router()
    HTTP.register!(ROUTER, "GET", "/**", make_http_response ∘ noop_req_handler)
    HTTP.register!(ROUTER, "GET", "/api/kill", make_http_response ∘ kill_req_handler)
    HTTP.register!(ROUTER, "POST", "/**", make_http_response ∘ noop_req_handler)
    HTTP.register!(ROUTER, "POST", "/api/lint", make_http_response ∘ linting_handler_wrapper(config, kb, lint_slots))

    # Start serving requests
    @info "• Data linting server online @$addr:$port ($nthreads default threads, at most $max_concurrent_lints concurrent lints)..."
    return HTTP.serve(ROUTER, addr, port; read_timeout = 60)
end


# An unsupported endpoint was called
make_http_response(::Nothing, args...) = HTTP.Response(501, ["Access-Control-Allow-Origin" => "*", "Status" => "OK"], body = "")

# All OK, send request to search server and get response
make_http_response(output::String, args...) = HTTP.Response(200, ["Access-Control-Allow-Origin" => "*", "Status" => "OK"], body = output)

# Server was killed
make_http_response(output::Int, args...) = HTTP.Response(200, ["Access-Control-Allow-Origin" => "*", "Status" => "OK"], body = "")

# Something went wrong: the client sent a bad request (4xx) or the server failed (5xx)
struct ErrorResult
    status::Int
    message::String
end

make_http_response(err::ErrorResult, args...) = begin
    error_name = err.status < 500 ? "Bad request" : "Internal server error"
    body = JSON.json(Dict("error" => error_name, "message" => err.message))
    HTTP.Response(
        err.status,
        ["Access-Control-Allow-Origin" => "*", "Content-Type" => "application/json", "Status" => "ERROR"],
        body = body
    )
end

# Failsafe (should not ever arrive here)
make_http_response(output, args...) = make_http_response(ErrorResult(500, "Unexpected handler result."))


# Raised for problems with the request content; becomes an HTTP 400
struct RequestError <: Exception
    message::String
end

Base.showerror(io::IO, e::RequestError) = print(io, "RequestError: ", e.message)

# First line of an exception's message, shortened, to report to the client
function short_error_message(e)
    msg = first(split(sprint(showerror, e), '\n'))
    return length(msg) > MAX_ERROR_DETAIL_LENGTH ? first(msg, MAX_ERROR_DETAIL_LENGTH) * "…" : msg
end

# Returns `obj[key]`, or `default` if the key is absent or null. Throws a
# `RequestError` if the value is not of type `T`; `what` describes the field.
function get_typed(obj::AbstractDict, key, ::Type{T}, default, what) where {T}
    value = get(obj, key, nothing)
    isnothing(value) && return default
    value isa T || throw(RequestError("$what must be $(json_type_name(T)), got $(json_type_name(typeof(value)))."))
    return value
end

json_type_name(::Type{<:AbstractDict}) = "an object"
json_type_name(::Type{<:AbstractVector}) = "an array"
json_type_name(::Type{<:AbstractString}) = "a string"
json_type_name(::Type{Bool}) = "a boolean"
json_type_name(::Type{<:Number}) = "a number"
json_type_name(::Type{Nothing}) = "null"
json_type_name(::Type{Integer}) = "a boolean or an integer"  # Bool <: Integer
json_type_name(::Type) = "of a different type"

function get_required_object(obj::AbstractDict, key, what)
    haskey(obj, key) || throw(RequestError("Missing \"$key\" key in $what."))
    value = obj[key]
    value isa AbstractDict || throw(RequestError("\"$key\" must be an object, got $(json_type_name(typeof(value)))."))
    return value
end

# Parses and validates the request body; throws `RequestError` on any problem
function parse_linting_request(body::AbstractString)
    request = try
        JSON.parse(body)
    catch e
        throw(RequestError("Request body is not valid JSON: $(short_error_message(e))"))
    end
    request isa AbstractDict ||
        throw(RequestError("Request body must be a JSON object, got $(json_type_name(typeof(request)))."))
    linter_input = get_required_object(request, "linter_input", "request")
    ctx = get_required_object(linter_input, "context", "\"linter_input\"")
    opts = get_required_object(linter_input, "options", "\"linter_input\"")

    # Context
    data = get_typed(ctx, "data", AbstractString, "", "\"context.data\"")
    code = get_typed(ctx, "code", AbstractString, "", "\"context.code\"")
    delim = get_typed(ctx, "data_delim", AbstractString, DEFAULT_DATA_DELIM, "\"context.data_delim\"")
    delim isa AbstractString && isempty(delim) && throw(RequestError("\"context.data_delim\" must not be empty."))
    header = get_typed(ctx, "data_header", Integer, DEFAULT_DATA_HEADER, "\"context.data_header\"")
    header isa Bool || header >= 0 || throw(RequestError("\"context.data_header\" must not be negative."))
    linters = get_typed(ctx, "linters", AbstractVector, DEFAULT_LINTERS, "\"context.linters\"")
    all(l -> l isa AbstractString, linters) || throw(RequestError("\"context.linters\" must be an array of strings."))
    linters = String.(linters)

    # Options
    output_type_str = get_typed(opts, "output_type", AbstractString, string(DEFAULT_OUTPUT_TYPE), "\"options.output_type\"")
    output_type = Symbol(output_type_str)
    output_type in SUPPORTED_OUTPUT_TYPES ||
        throw(RequestError("Unsupported \"options.output_type\" $(repr(output_type_str)); use one of: $(join(repr.(string.(SUPPORTED_OUTPUT_TYPES)), ", "))."))
    show_passing = get_typed(opts, "show_passing", Bool, DEFAULT_SHOW_PASSING, "\"options.show_passing\"")
    show_stats = get_typed(opts, "show_stats", Bool, DEFAULT_SHOW_STATS, "\"options.show_stats\"")
    show_na = get_typed(opts, "show_na", Bool, DEFAULT_SHOW_NA, "\"options.show_na\"")
    pretty_print = get_typed(opts, "pretty_print", Bool, DEFAULT_PRETTY_PRINT, "\"options.pretty_print\"")

    return (; data, code, delim, header, linters, output_type, show_passing, show_stats, show_na, pretty_print)
end

# Builds the data context; failures caused by the request data become a `RequestError`
function build_request_data_context(data, code; delim, header)
    datatype = DataLinter.DataInterface.infer_datatype(data)
    is_file_type = datatype in (
        DataLinter.DataInterface.CSVTypeTable,
        DataLinter.DataInterface.ArrowTypeTable,
        DataLinter.DataInterface.ParquetTypeTable,
    )
    if is_file_type && !isfile(data)
        throw(RequestError("Data file $(repr(data)) not found."))
    end
    @debug "Building $(ifelse(isempty(code), "data", "data+code")) context ..."
    return try
        DataLinter.DataInterface.build_data_context(data, code; delim, header)
    catch e
        hint = datatype === DataLinter.DataInterface.IOTypeDict ?
            " (expected a JSON object mapping each name to [csv_text, header, delim])" : ""
        throw(RequestError("Could not load \"context.data\"$hint: $(short_error_message(e))"))
    end
end


# Actual request handlers
noop_req_handler(req::HTTP.Request) = nothing

kill_req_handler(req::HTTP.Request) = begin
    @info "Kill request received. Exiting in 1s..."
    Threads.@spawn begin
        sleep(1)  # some time to send back HTTP response
        exit()
    end
    return 0
end

# HTTP.jl runs every connection handler in the :interactive thread pool, so CPU-bound
# work there delays all other requests. Parsing, linting and formatting all run in a
# task in the :default pool instead; `lint_slots` bounds how many run at once (DL-090).
linting_handler_wrapper(config, kb, lint_slots::Base.Semaphore) = (req::HTTP.Request) -> begin
    @debug "HTTP request $(req.target) received."
    try
        return Base.acquire(lint_slots) do
            fetch(Threads.@spawn :default handle_linting_request(req, config, kb))
        end       
    catch err
        e = err isa TaskFailedException ? err.task.exception : err  # linting runs in a task
        if e isa RequestError
            @info "Bad linting request: $(e.message)"
            return ErrorResult(400, e.message)
        else
            @error "Linting error: $(short_error_message(e))"
            return ErrorResult(500, "Linting failed: $(short_error_message(e))")
        end

    end
end

function handle_linting_request(req::HTTP.Request, config, kb)
    r = parse_linting_request(String(req.body))
    data_ctx = build_request_data_context(r.data, r.code; r.delim, r.header)
    @debug "Data context loaded succesfully:\n$data_ctx"
    lintout = DataLinter.lint(data_ctx, kb; config, r.linters)
    buffer = IOBuffer()
    process_output(lintout; r.output_type, buffer, r.show_passing, r.show_stats, r.show_na, r.pretty_print)
    string_buf = read(seekstart(buffer), String)
    # If HTML output type support is to be added, add it to
    # SUPPORTED_OUTPUT_TYPES and handle it here
    if r.output_type == :text
        return JSON.json(Dict("linting_output" => string_buf))
    else  # :json
        return string_buf
    end
end


##############
# Run server #
##############
Base.exit_on_sigint(false)
if abspath(PROGRAM_FILE) == @__FILE__
    try
        real_main()
    catch e
        @error "Exception $e caught, exiting..."
        return 1
    end
end

end  # module
