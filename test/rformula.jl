@testset "R formula parser" begin
    import DataLinter.KnowledgeBaseNative.RFormulaParser as RFP

    @testset "Formula parsing" begin
        test_cases = [
            "y ~ x1 + x2" => (["y"], ["x1", "x2"]),
            "y ~ x1 * x2" => (["y"], ["x1", "x2"]),
            "y ~ x1 + x2 + x3:x4" => (["y"], ["x1", "x2", "x3", "x4"]),
            "log(y) ~ x1 + log(x2)" => (["y"], ["x1", "x2"]),
            "y ~ ." => (["y"], ["."]),
            "~ x1 + x2" => ([], ["x1", "x2"]),
            "cbind(y1, y2) ~ x1 + x2" => (["y1", "y2"], ["x1", "x2"]),
            "y ~ x1 * x2 * x3" => (["y"], ["x1", "x2", "x3"]),
            "response ~ a + b + c:d + e" => (["response"], ["a", "b", "c", "d", "e"]),
            "y ~ I(x^2) + sqrt(x) + log(z)" => (["y"], ["x", "z"]),
            "mpg ~ wt + hp * cyl + I(disp ^ 0.5) + factor(gear) + `weird name` + ." =>
                (["mpg"], ["wt", "hp", "cyl", "disp", "gear", "weird name", "."]),
            "y ~ poly(x, 2) + log(price) + I(z^2) + as.factor(region)" =>
                (["y"], ["x", "price", "z", "region"]),
            "sales ~ price + `odd name`" => (["sales"], ["price", "odd name"]),
            # Argument names, literals, constants and namespaces are not variables (DL-077)
            "y ~ poly(x, degree=2)" => (["y"], ["x"]),
            "y ~ poly(x, degree = 2)" => (["y"], ["x"]),
            "y ~ ns(x, df=3)" => (["y"], ["x"]),
            "y ~ poly(x, 2L)" => (["y"], ["x"]),
            "y ~ poly(x, 0x2L) + z*2i" => (["y"], ["x", "z"]),
            "y ~ s(x, bs=\"cs\")" => (["y"], ["x"]),
            "y ~ s(x, bs='cs', k=a)" => (["y"], ["x", "a"]),
            "y ~ s(x, bs=\"c\\\"s\") + w" => (["y"], ["x", "w"]),
            "y ~ poly(x, raw=TRUE) + I(z > NA)" => (["y"], ["x", "z"]),
            "y ~ factor(g, levels=c(\"a\", \"b\"))" => (["y"], ["g"]),
            "y ~ I(g %in% c(1, 2))" => (["y"], ["g"]),
            "y ~ splines::ns(x, 3) + stats:::poly(z, 2)" => (["y"], ["x", "z"]),
            "y ~ I(x == 1) + I(z != 0) + I(w<=3)" => (["y"], ["x", "z", "w"]),
            "y ~ x + `TRUE`" => (["y"], ["x", "TRUE"]),
        ]

        for (formula, (expected_target, expected_predictors)) in test_cases
            _target, _predictors = split(formula, "~")
            predictors = RFP.extract_identifiers(_predictors)
            target = RFP.extract_identifiers(_target)
            @test isempty(symdiff(target, expected_target))
            @test isempty(symdiff(predictors, expected_predictors))
        end
    end
end
