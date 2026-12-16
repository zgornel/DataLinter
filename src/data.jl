@reexport module DataInterface
using Reexport
using Tables

import ..LinterCore: AbstractContext, DataIterator, build_data_iterator,
    get_context_code, get_context_data, columnname, columntype

# Main data interface function that abstracts over data contexts
export build_data_context

"""
Function that returns a DataStructure ammendable for use in the data linters.
It contains a row iterator, a column iterator, metadata
"""
build_data_iterator(tbl::T) where {T <: Tables.AbstractColumns} = begin
    DataIterator{T}(
        column_iterator = Tables.columns(tbl),
        row_iterator = Tables.rows(tbl),
        dataref = Ref(tbl)
    )
end

build_data_iterator(generic_data::T) where {T <: AbstractDict} = begin
    DataIterator{T}(
        column_iterator = [],
        row_iterator = [],
        dataref = Ref(generic_data)
    )
end

build_data_iterator(data::Dict{Symbol, <:AbstractVector}) = begin
    build_data_iterator(Tables.Columns(data))
end

build_data_iterator(data::AbstractVector) = begin
    build_data_iterator(Dict(Symbol("x$i") => v for (i, v) in enumerate(data)))
end

build_data_iterator(::Nothing) = DataIterator{Nothing}(
    column_iterator = [],
    row_iterator = [],
    dataref = Ref(nothing)
)

"""
Builds a data iterator i.e. `DataIterator` from an `AbstractContext`. It is used
in the linting function only and call more specialized methods that are applied on
the `data` member of the context.
"""
build_data_iterator(ctx::AbstractContext) = build_data_iterator(get_context_data(ctx))

Base.show(io::IO, datait::DataIterator{T}) where {T} = begin
    m, n = length(datait.row_iterator), length(datait.column_iterator)
    mb_size = Base.summarysize(datait.dataref) / (1024^2)
    print(io, "DataIterator{$T} ($m samples, $n variables, $mb_size MB of data)")
end

function columnname(it::DataIterator, i::Int)
    return Tables.columnnames(it.column_iterator)[i]
end

function columntype(it::DataIterator, i::Int)
    name = columnname(it, i)
    return Tables.columntype(it.column_iterator, name)
end

# Data+code context
Base.@kwdef struct CodeAndDataContext{T, S} <: AbstractContext
    data::T = nothing
    code::S = nothing
end

Base.show(io::IO, ctx::CodeAndDataContext{T}) where {T} = begin
    mb_size = (Base.summarysize(ctx.data) + Base.summarysize(ctx.code)) / (1024^2)
    print(io, "CodeAndDataContext{$T} ($mb_size MB of code+data)")
end

# Data-only context
Base.@kwdef struct DataContext{T} <: AbstractContext
    data::T = nothing
end

Base.show(io::IO, ctx::DataContext{T}) where {T} = begin
    mb_size = Base.summarysize(ctx.data) / (1024^2)
    print(io, "DataContext{$T} ($mb_size MB of data)")
end

# Code-only context
Base.@kwdef struct CodeContext{T} <: AbstractContext
    code::T = nothing
end

Base.show(io::IO, ctx::CodeContext{T}) where {T} = begin
    mb_size = Base.summarysize(ctx.code) / (1024)
    print(io, "CodeContext{$T} ($mb_size KB of code)")
end

# Local Table Types for plugin support
abstract type AbstractTypeTable end

struct CSVTypeTable <: AbstractTypeTable end

struct ArrowTypeTable <: AbstractTypeTable end

struct ParquetTypeTable <: AbstractTypeTable end

struct IOTypeTable <: AbstractTypeTable end

struct IOTypeDict <: AbstractTypeTable end


"""
    DataPath(path)

Marks `path` as the path of a data file. The file must exist; its format is
chosen from its lowercase extension (see `DATA_FILE_EXTENSIONS`).
"""
struct DataPath
    path::String
end
DataPath(path::AbstractString) = DataPath(String(path))

"""
    DataContent(content)

Marks `content` as the data itself: a JSON object (`{...}`) for dict data,
anything else is parsed as delimited (CSV, TSV, ...) text.
"""
struct DataContent
    content::String
end
DataContent(content::AbstractString) = DataContent(String(content))

# File extensions (lowercase) and the data types they are read as
const DATA_FILE_EXTENSIONS = (
    ".csv" => CSVTypeTable,
    ".tsv" => CSVTypeTable,
    ".txt" => CSVTypeTable,
    ".csv.gz" => CSVTypeTable,
    ".tsv.gz" => CSVTypeTable,
    ".txt.gz" => CSVTypeTable,
    ".arrow" => ArrowTypeTable,
    ".feather" => ArrowTypeTable,
    ".parquet" => ParquetTypeTable,
    ".json" => IOTypeDict,          # the file content is read and parsed as JSON
)

const JSON_OBJECT_REGEX = r"^\s*\{.*\}\s*$"s

is_json_object(data::AbstractString) = occursin(JSON_OBJECT_REGEX, data)

"""
    classify_data_input(data::AbstractString)

Decides whether a string given without `DataPath`/`DataContent` is a path or
the data itself. Content is a JSON object, text with a line break, or an empty
string; anything else is taken as a file path, so a mistyped path raises an
error instead of being linted as one-line CSV.
"""
classify_data_input(data::AbstractString) =
    if isempty(strip(data)) || is_json_object(data) || occursin(r"[\r\n]", data)
        DataContent(data)
    else
        DataPath(data)
    end

# Infers the data type of an input
infer_datatype(::Nothing) = nothing

infer_datatype(data) = nothing

infer_datatype(data::AbstractString) = infer_datatype(classify_data_input(data))

infer_datatype(data::DataContent) = is_json_object(data.content) ? IOTypeDict : IOTypeTable

infer_datatype(data::DataPath) = begin
    filename = lowercase(basename(data.path))
    # longest matching extension first, so that ".csv.gz" wins over ".gz"
    for (ext, datatype) in sort(collect(DATA_FILE_EXTENSIONS), by = p -> -length(p.first))
        endswith(filename, ext) && return datatype
    end
    supported = join(first.(DATA_FILE_EXTENSIONS), ", ")
    throw(ArgumentError("Unsupported data file extension for \"$(data.path)\". Supported: $supported."))
end

"""
    resolve_data_input(data)

Returns the input to pass to a data plugin and its data type. Paths must
point to an existing file.
"""
resolve_data_input(data::AbstractString) = resolve_data_input(classify_data_input(data))

resolve_data_input(data::DataContent) = (data.content, infer_datatype(data))

resolve_data_input(data::DataPath) = begin
    datatype = infer_datatype(data)
    if !isfile(data.path)
        throw(ArgumentError("Data file not found: \"$(data.path)\"."))
    end
    if datatype === IOTypeDict
        return (read(data.path, String), datatype)  # JSON file, plugin parses content
    end
    return (data.path, datatype)
end


"""
    build_data_context(;data=nothing, code=nothing)

Builds a data context object using `data` and `code` if available. The
data context represents a context in which the linter runs: the data
it lints and optionally, the `code` associated to the `data` i.e. some
algorithm that will be applied on that data.

`data` can be a table, a dict, `nothing` (code-only linting) or a string.
Wrap a string in `DataPath` or `DataContent` to say whether it is a file
path or the data itself. A bare string is content if it is a JSON object,
contains a line break or is empty, and a file path otherwise. A path must
exist and have a supported extension (`DATA_FILE_EXTENSIONS`), or an
`ArgumentError` is thrown.

# Examples
```julia
julia> using DataLinter
       ctx = DataLinter.build_data_context("./test/data/data.arrow")
DataContext{Arrow.Table} (0.11153507232666016 MB of data)

julia> kb = DataLinter.kb_load("");
       DataLinter.LinterCore.lint(ctx, kb)  # linters disabled
Pair{Tuple{DataLinter.LinterCore.Linter, String}, DataLinter.LinterCore.AbstractCheck}[]
Pair{Tuple{DataLinter.LinterCore.Linter, String}, DataLinter.LinterCore.AbstractCheck}[]


julia> config = DataLinter.LinterCore.load_config("./test/test_config.toml");
       DataLinter.LinterCore.lint(ctx, kb; config)  # linters enabled
120-element Vector{Pair{Tuple{DataLinter.LinterCore.Linter, String}, DataLinter.LinterCore.AbstractCheck}}:
                         (Linter (name=datetime_as_string, f=is_datetime_as_string), "column: x2") => DataLinter.LinterCore.NotAvailableCheck(nothing)
                         (Linter (name=datetime_as_string, f=is_datetime_as_string), "column: x5") => DataLinter.LinterCore.NotAvailableCheck(nothing)
                         (Linter (name=datetime_as_string, f=is_datetime_as_string), "column: x6") => DataLinter.LinterCore.PassedCheck(nothing)
                         ...
```
"""
function build_data_context(; data = nothing, code = nothing, kwargs...)
    if isnothing(data)
        return build_data_context(data, code; kwargs...)  # calls code-only method
    end
    input, datatype = resolve_data_input(data)
    if isnothing(code)
        build_data_context(input, datatype; kwargs...)  # implemented in plugins
    else
        build_data_context(input, code, datatype; kwargs...)  # implemented in plugins
    end
end

# Code-only method
build_data_context(::Nothing, code; kwargs...) = CodeContext(; code)

# Generic methods, call kwarg-only `build_data_context`
const StringDataInput = Union{AbstractString, DataPath, DataContent}
build_data_context(data::StringDataInput; kwargs...) = build_data_context(; data, kwargs...)
build_data_context(data::StringDataInput, code; kwargs...) = build_data_context(; data, code, kwargs...)

# Specific methods, get called by plugin-implemented methods
build_data_context(data::T, code) where {T <: Tables.AbstractColumns} = CodeAndDataContext(; data, code)
build_data_context(data::T) where {T <: Tables.AbstractColumns} = DataContext(; data)

# Specific methods, get called by plugin-implemented methods
build_data_context(data::AbstractDict, code) = CodeAndDataContext(; data, code)
build_data_context(data::AbstractDict) = DataContext(; data)

# Access context data
get_context_data(ctx::CodeAndDataContext) = ctx.data
get_context_data(ctx::DataContext) = ctx.data
get_context_data(ctx::CodeContext) = nothing

# Access context code
get_context_code(ctx::CodeAndDataContext) = ctx.code
get_context_code(ctx::DataContext) = nothing
get_context_code(ctx::CodeContext) = ctx.code

end  # module
