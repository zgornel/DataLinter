@testset "KB native linters (.csv + R)" begin
    @testset "test_config.toml linters" begin
        import DataLinter.LinterCore: Linter
        TEST_PATH = abspath(dirname(@__FILE__))
        kb = nothing

        DATA_PATHS = [
            # .csv
            joinpath(TEST_PATH, "data", "correlated_data.csv"),
            joinpath(TEST_PATH, "data", "correlated_target_data.csv"),
            joinpath(TEST_PATH, "data", "imbalanced_data.csv"),
            joinpath(TEST_PATH, "data", "data.csv"),
        ]
        CODE_PATHS = [
            joinpath(TEST_PATH, "code", "r_snippet_binomial.r"),
            joinpath(TEST_PATH, "code", "r_snippet_imbalanced.r"),
            joinpath(TEST_PATH, "code", "r_snippet_lm.r"),
        ]

        for filepath in DATA_PATHS
            for codepath in CODE_PATHS
                config_path = joinpath(TEST_PATH, "test_config.toml")
                config = DataLinter.LinterCore.load_config(config_path)
                ctx = DataLinter.DataInterface.build_data_context(filepath, read(codepath, String))
                out = DataLinter.lint(ctx, kb; config = config)
                # Basic functionality test: output works and type assertion
                @test !isempty(out)
                @test out isa Vector{Pair{Tuple{Linter, String}, DataLinter.LinterCore.AbstractCheck}}
            end
        end
    end

    @testset "process_formula_variables" begin
        import DataLinter.KnowledgeBaseNative: process_formula_variables
        data = Tables.table([1;2;3;;10;20;30;;30;40;50;;60;70;80]; header = [:y, :x1, :x2, :x3])

        formula = "y~."; target_variable, rhs = String.(split(formula, "~"))
        @test process_formula_variables(target_variable, rhs, data) == (:y, setdiff(Tables.columnnames(data), [:y]))
        @test process_formula_variables(Tables.columnindex(data, Symbol(target_variable)), rhs, data) == (:y, setdiff(Tables.columnnames(data), [:y]))

        formula = "x1~x2+x3"; target_variable, rhs = String.(split(formula, "~"))
        @test process_formula_variables(target_variable, rhs, data) == (:x1, [:x2, :x3])
        @test process_formula_variables(Tables.columnindex(data, Symbol(target_variable)), rhs, data) == (:x1, [:x2, :x3])
    end

    @testset "has_duplicates (DL-003)" begin
        import DataLinter.KnowledgeBaseNative: has_duplicates
        import DataLinter.LinterCore: PassedCheck, FailedCheck, NotAvailableCheck

        _tbl(; kw...) = Ref(Tables.Columns(NamedTuple(kw)))
        # In-memory columns
        @test has_duplicates(_tbl(a = [1, 2, 1], b = ["x", "y", "x"])) isa FailedCheck
        @test has_duplicates(_tbl(a = [1, 2, 1], b = ["x", "y", "z"])) isa PassedCheck
        @test has_duplicates(_tbl(a = [1, 2, 3])) isa PassedCheck
        # `missing` and `NaN` values compare equal to themselves
        @test has_duplicates(_tbl(a = [missing, 1, missing], b = [NaN, 2.0, NaN])) isa FailedCheck
        # Matrix-backed table
        @test has_duplicates(Ref(Tables.table([1 2; 3 4; 1 2]))) isa FailedCheck
        @test has_duplicates(Ref(Tables.table([1 2; 3 4; 5 6]))) isa PassedCheck
        # Non-table input
        @test has_duplicates(Ref([1, 1])) isa NotAvailableCheck

        # From a .csv file, through the data context
        mktempdir() do dir
            path = joinpath(dir, "dups.csv")
            write(path, "a,b\n1,x\n2,y\n1,x\n")
            datait = DataLinter.LinterCore.build_data_iterator(DataLinter.DataInterface.build_data_context(path))
            @test has_duplicates(datait.dataref) isa FailedCheck
            write(path, "a,b\n1,x\n2,y\n1,z\n")
            datait = DataLinter.LinterCore.build_data_iterator(DataLinter.DataInterface.build_data_context(path))
            @test has_duplicates(datait.dataref) isa PassedCheck
        end
    end
end
