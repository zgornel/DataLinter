@testset "KB native extended linters" begin
    import DataLinter.KnowledgeBaseNative: high_vif, condition_number_check
    import DataLinter.LinterCore: LintingContext, PassedCheck, FailedCheck, NotAvailableCheck

    n = 50
    x1 = [sin(i) for i in 1:n]
    x2 = [cos(3i) for i in 1:n]
    x3 = [mod(7i, 11) / 11 for i in 1:n]
    near_x1 = x1 .+ 1.0e-3 .* x2          # almost collinear with x1
    labels = [isodd(i) ? "a" : "b" for i in 1:n]
    ref(; kw...) = Ref(Tables.Columns((; kw...)))

    @testset "vif_colinearity (DL-004)" begin
        # Non-numeric columns are ignored instead of producing a false 'singular matrix' failure
        @test high_vif(ref(x1 = x1, label = labels, x2 = x2, x3 = x3), nothing) isa PassedCheck
        @test high_vif(ref(x1 = x1, x2 = Union{Missing, Float64}[missing; x2[2:end]], label = labels), nothing) isa PassedCheck
        @test high_vif(ref(x1 = x1, label = labels), nothing) isa PassedCheck  # < 2 numeric columns
        @test high_vif(ref(x1 = x1, x2 = x2, empty = fill(missing, n)), nothing) isa PassedCheck

        # Real colinearity is still detected
        @test high_vif(ref(x1 = x1, label = labels, x2 = x2, y = near_x1), nothing) isa FailedCheck
        r = high_vif(ref(x1 = x1, x2 = x2, y = copy(x1)), nothing)  # perfect colinearity
        @test r isa FailedCheck

        # The target variable is excluded (by name and by column index)
        data = ref(x1 = x1, label = labels, x2 = x2, y = near_x1)
        @test high_vif(data, LintingContext(target_variable = "y")) isa PassedCheck
        @test high_vif(data, LintingContext(target_variable = 4)) isa PassedCheck
        @test high_vif(data, LintingContext(target_variable = "x2")) isa FailedCheck
        @test high_vif(data, LintingContext()) isa FailedCheck

        # Constant columns are ignored; tables with no more rows than columns are not checked
        @test high_vif(ref(x1 = x1, k = fill(3.0, n), x2 = x2, x3 = x3), nothing) isa PassedCheck
        @test high_vif(ref(x1 = x1[1:2], x2 = x2[1:2]), nothing) isa NotAvailableCheck
    end

    @testset "vif_colinearity detects all perfect colinearity (DL-073)" begin
        # deterministic pseudo-random values in [-0.5, 0.5)
        noise(seed) = [mod(sin(i * seed * 12.9898) * 43758.5453, 1.0) - 0.5 for i in 1:n]
        missed = 0
        for seed in 1:200
            x, y = noise(seed), noise(seed + 1000)
            for c in (x .+ y, 2 .* x .+ 3, x .- 0.5 .* y)
                missed += !(high_vif(ref(x = x, y = y, c = c), nothing) isa FailedCheck)
            end
            missed += !(high_vif(ref(x = x, y = y), nothing) isa PassedCheck)
        end
        @test missed == 0

        # The same values give the same result whatever the file format
        data_path = joinpath(dirname(@__FILE__), "data")
        results = map(["correlated_data.csv", "correlated_data.arrow", "correlated_data.parquet"]) do file
            data = DataLinter.DataInterface.get_context_data(DataLinter.DataInterface.build_data_context(joinpath(data_path, file)))
            high_vif(Ref(data), nothing)
        end
        @test all(r -> r isa FailedCheck, results)
        @test allequal(map(r -> r.info, results))
    end

    @testset "cnc_colinearity with non-numeric columns" begin
        @test condition_number_check(ref(x1 = x1, label = labels, x2 = x2, x3 = x3), nothing) isa PassedCheck
        @test condition_number_check(ref(x1 = x1, label = labels, y = near_x1), nothing) isa FailedCheck
    end
end
