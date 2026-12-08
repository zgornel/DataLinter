"""
Basic flow for running the linter in a command line interface environment
such as a Unix shell.
"""
function cli_linting_workflow(
        filepath,
        codepath,
        kbpath,
        configpath;
        buffer = stdout,
        output_type = :text,
        show_stats = true,
        show_passing = false,
        show_na = false,
        pretty_print = false,
        progress = false,
        linters = ["all"]
    )
    kb = DataLinter.kb_load(kbpath)
    code = try
        if !isempty(codepath)
            read(codepath, String)
        else
            ""
        end
    catch e
        @debug "Could not read code file @$codepath. Code-based linters will not work."
        ""
    end
    # Inputs are always file paths here, never inline data
    data = isnothing(filepath) ? nothing : DataLinter.DataInterface.DataPath(filepath)
    ctx = DataLinter.DataInterface.build_data_context(data, code)
    config = DataLinter.Configuration.load_config(configpath)
    lintout = lint(ctx, kb; config, progress, linters)
    return process_output(
            lintout;
            output_type,
            buffer,
            show_passing,
            show_stats,
            show_na,
            pretty_print
        ),
        lintout
end
