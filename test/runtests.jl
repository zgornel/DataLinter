using Test
using Logging
using DataLinter
using Tables

global_logger(ConsoleLogger(stdout, Logging.Error))  # supress test warnings

include("config.jl")
include("data.jl")
include("linter.jl")
include("rformula.jl")
include("kb.jl")
include("output.jl")
include("version.jl")

# csv and r
include("data_csv.jl")
include("kb_native_linters_csv_r.jl")
include("kb_native_linters_csv_python.jl")

# arrow and r
include("data_arrow.jl")
include("kb_native_linters_arrow_r.jl")

# parquet and r
include("data_parquet.jl")
include("kb_native_linters_parquet_r.jl")

# Dict (multiple objects)
include("data_dict.jl")

# Behaviour: verdict per linter, output format, file format (DL-022)
include("helpers.jl")
include("linter_fixtures.jl")
include("output_golden.jl")
include("format_consistency.jl")
