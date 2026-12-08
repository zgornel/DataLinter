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
    end

    @testset "cnc_colinearity with non-numeric columns" begin
        @test condition_number_check(ref(x1 = x1, label = labels, x2 = x2, x3 = x3), nothing) isa PassedCheck
        @test condition_number_check(ref(x1 = x1, label = labels, y = near_x1), nothing) isa FailedCheck
    end
end
