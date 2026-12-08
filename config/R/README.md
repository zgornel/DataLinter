# DataLinter example configurations for R users

This folder contains ready-to-use DataLinter configuration files for common R data science workflows. Each file is a complete config that works **out of the box**: pick the one that matches what you are doing, point `--config-path` at it, and run. Each file has a header saying what it is for, what it needs and how to run it. Anything you may want to change is marked in the file:

| Marker | Meaning |
|---|---|
| `# EDIT ME (required)` | Change this for the results to be meaningful (only in `04_ml_classification.toml`). |
| `# EDIT ME (recommended)` | Works as is, but tune it to your data/domain. |
| `# OPTIONAL` | Sensible default; change only if you have a reason. |

All commands below are run from the **repository root**. The `examples/` subfolder holds two small R scripts used by the "Try it" commands of configs 07 and 08.

---

## 1. Pick a config in 30 seconds

```
Do you have R model code that calls lm(), glm() or glmmTMB()?
├── yes ─► which function / family?
│          ├── lm(y ~ ...)                                  ─► 06_lm_linear_regression.toml
│          ├── glm(..., family = binomial)                  ─► 07_glm_logistic_regression.toml
│          ├── glm(..., family = poisson | Gamma)           ─► 08_glm_counts_and_positive_outcomes.toml
│          ├── glmmTMB(y ~ ... + (1 | group), ...)          ─► 09_glmmTMB_mixed_models.toml
│          └── it varies / I lint from RStudio, VSCode or a server ─► 11_editor_and_server.toml
└── no  ─► what are you doing?
           ├── first look at a new dataset                  ─► 01_quickstart.toml
           ├── checking column types right after import     ─► 02_data_import_check.toml
           ├── full exploratory audit / data report         ─► 03_exploratory_data_audit.toml
           ├── ML classifier (tidymodels, caret, xgboost…)  ─► 04_ml_classification.toml
           ├── ML regression (numeric outcome)              ─► 05_ml_regression.toml
           └── automated check in CI / a data pipeline      ─► 10_ci_pipeline_gate.toml
```

| I want to… | Use |
|---|---|
| …see if a file I just received is broken | `01_quickstart.toml` |
| …know which columns R read with the wrong type | `02_data_import_check.toml` |
| …get every data-quality warning DataLinter can give | `03_exploratory_data_audit.toml` |
| …check class imbalance and leakage risks before training a classifier | `04_ml_classification.toml` |
| …check skew, outliers and collinearity before a regression model | `05_ml_regression.toml` |
| …check my `lm()` model against the data | `06_lm_linear_regression.toml` |
| …check my logistic regression (`glm`, binomial) | `07_glm_logistic_regression.toml` |
| …check my Poisson / Gamma `glm` | `08_glm_counts_and_positive_outcomes.toml` |
| …check my `glmmTMB` mixed model | `09_glmmTMB_mixed_models.toml` |
| …fail a GitHub Actions / GitLab CI job on bad data | `10_ci_pipeline_gate.toml` |
| …lint as I work in RStudio / VSCode, or run the HTTP server | `11_editor_and_server.toml` |

---

## 2. Overview

| File | Purpose | R code needed? | Target needed? | Linters on | Noise | Required edits |
|---|---|---|---|---|---|---|
| `01_quickstart.toml` | Basic sanity checks on any dataset | no | no | 6 | low | none |
| `02_data_import_check.toml` | Wrong column types and encodings after import | no | no | 10 | medium | none |
| `03_exploratory_data_audit.toml` | Every data-only check (EDA) | no | no | 17 | high | none |
| `04_ml_classification.toml` | Classification training data (any ML package) | no | **yes** | 9 | low | `target_variable` |
| `05_ml_regression.toml` | Numeric-outcome training data (any ML package) | no | no | 11 | medium | none |
| `06_lm_linear_regression.toml` | `lm()` models | **yes** | from formula | 15 | medium | none |
| `07_glm_logistic_regression.toml` | `glm(family = binomial)` models | **yes** | from formula | 14 | low | none |
| `08_glm_counts_and_positive_outcomes.toml` | `glm(family = poisson / Gamma)` models | **yes** | from formula | 17 | medium | none |
| `09_glmmTMB_mixed_models.toml` | `glmmTMB()` mixed models | **yes** | from formula | 13 | low | none |
| `10_ci_pipeline_gate.toml` | Strict data-integrity gate for CI | optional | no | 7 | very low | none |
| `11_editor_and_server.toml` | RStudio / VSCode / HTTP server, any R model | yes (sent by the integration) | from formula | 15 | low | none |

"Noise" is roughly how many findings to expect on a typical real-world dataset. Higher-noise configs include `info`-level checks that are hints, not errors.

Severity levels shown in the output: **important** (almost certainly a bug: `datetime_as_string`, `R_variables_present_in_data`), **warning** (likely to distort results), **info** (worth a look).

---

## 3. The configurations in detail

### `01_quickstart.toml`: first look at any dataset

- **Purpose & use case:** the first run on a new file, right after `read.csv()`, `readr::read_csv()`, `readxl::read_excel()` or `arrow::read_parquet()`. Only checks that are rarely false alarms.
- **What it checks:** fully empty rows, duplicated rows, mostly-missing columns, numbers or dates that were read as text, list columns with ragged lengths.
- **Specifics:** `many_missing_values.threshold = 0.5` (a column is flagged when at least half of it is `NA`). Type checks need 90% of values to look like a number/date (`match_perc = 0.9`).
- **Works out of the box?** Yes. Recommended: lower the missing-value threshold if your data should be nearly complete.
- **Limitations:** doesn't look at distributions, collinearity or model code. Use 02/03 or a modelling config for those.
- **Try it:** `./datalinter ./test/data/data.csv --config-path ./config/R/01_quickstart.toml`

### `02_data_import_check.toml`: column types and encodings

- **Purpose & use case:** decide `colClasses` / `col_types`, `factor()`, `as.Date()` and `as.integer()` conversions before cleaning or modelling.
- **What it checks:** dates and numbers stored as text, whole numbers stored as double (`int_as_float`), columns with very few distinct values that probably should be factors (`enum_detector`), free-text columns (`tokenizable_string`), periodic columns such as hour/day/angle/latitude (`circular_domain`, detected **by column name**), ragged list columns, empty and duplicated rows, mostly-missing columns.
- **Specifics:** `match_perc = 0.8` for the type checks (catches messier columns than 01). `tokenizable_string.min_tokens = 3` flags a text column once at least 3 values contain whitespace. `enum_detector` flags columns with fewer than 5 distinct values (or ≤ 0.1% of rows + 1).
- **Works out of the box?** Yes. Optional: enable `zipcodes_as_values` after putting postal codes from your data in its `zipcodes` list.
- **Limitations:** `number_as_string` recognises plain numbers only (`12`, `-3.5`, `.5`). It catches a numeric column that a few stray tokens (`"n/a"`, `"?"`, `"-"`) forced to character, but not values like `"1,5"` or `"12 kg"`. `tokenizable_string` also flags legitimate multi-word categories (e.g. `"New York"`).
- **Try it:** `./datalinter ./test/data/data.csv --config-path ./config/R/02_data_import_check.toml`

### `03_exploratory_data_audit.toml`: full EDA audit

- **Purpose & use case:** a one-shot, complete audit during exploratory analysis, next to `summary()`, `skimr::skim()` or `DataExplorer`. Also useful before handing data to a modelling team.
- **What it checks:** everything in 02, plus distributions (`large_outliers`, `long_tailed_distrib`, `uncommon_signs`, `negative_values`) and whole-dataset multicollinearity (`vif_colinearity`, `cnc_colinearity`).
- **Specifics:** `many_missing_values.threshold = 0.3`. `large_outliers.tukey_fences_k = 3` ("far out" values; 1.5 would be the classic boxplot whiskers). `long_tailed_distrib.zscore_multiplier = 5`. `vif_threshold = 10`. `cnc_threshold = 100`.
- **Works out of the box?** Yes. Recommended: replace the placeholder `zipcodes` list (or disable `zipcodes_as_values`) and set the missing-value threshold for your domain.
- **Limitations:** many `info` findings are hints, so expect to triage. `vif_colinearity` reports "High multicolinearity" **whenever the data has non-numeric columns**, because it cannot compute VIF on text/dates. Trust it only for all-numeric data. In the same situation `cnc_colinearity` reports N/A instead. Both collinearity checks use **all** numeric columns, including the target and ID columns.
- **Try it:** `./datalinter ./test/data/data.csv --config-path ./config/R/03_exploratory_data_audit.toml`

### `04_ml_classification.toml`: classification training data

- **Purpose & use case:** a classifier trained with tidymodels, caret, ranger, randomForest, xgboost, glmnet, … DataLinter does not parse those packages' code, so this config checks the data, with the label column taken from `target_variable`.
- **What it checks:** rare classes in the target (`imbalanced_target_variable`), duplicates (they leak between train and test after splitting), empty rows, mostly-missing columns, wrongly typed columns, probable factors, ragged list columns, strong multicollinearity (`cnc_colinearity`).
- **Specifics:** a class is "rare" below 10% of rows (`threshold = 0.1`). The check is skipped when ≥ 85% of target values are unique (continuous target).
- **Works out of the box?** It runs as is, with `target_variable = 4` (the bundled example). **Required:** set `target_variable` to your label column's name (`"churned"`) or 1-based position (`4`). If it is wrong, only the imbalance check is skipped (N/A, visible with `--show-na`); all other checks still run.
- **Limitations:** `NA` labels count as a class of their own, so drop them first. Outlier and distribution checks are off (tree models are robust); enable them for kNN/SVM/logistic models. VIF is off because of the false-alarm limitation described in 03.
- **Try it:** `./datalinter ./test/data/imbalanced_data.csv --config-path ./config/R/04_ml_classification.toml` (column 4 is a 98% / 2% label)

### `05_ml_regression.toml`: regression training data

- **Purpose & use case:** a model for a numeric outcome built with tidymodels, caret, ranger, xgboost, glmnet, … Use it before choosing transformations (`step_log`, `step_YeoJohnson`) and the loss/metric (RMSE vs MAE).
- **What it checks:** extreme values, heavy tails, negative and odd-signed values (they block `log()`), empty/duplicated rows, mostly-missing and wrongly typed columns, multicollinearity (`cnc_colinearity`).
- **Specifics:** `tukey_fences_k = 3`, `zscore_multiplier = 5`, missing threshold 0.5.
- **Works out of the box?** Yes. `target_variable` is informational only: no linter in this config uses it.
- **Limitations:** the distribution checks run on **every** numeric column, not just the outcome. For `lm()` / `glm()` code, use 06/08 to get formula-aware checks.
- **Try it:** `./datalinter ./test/data/data.csv --config-path ./config/R/05_ml_regression.toml`

### `06_lm_linear_regression.toml`: `lm()` models

- **Purpose & use case:** a script fitting `lm(y ~ x1 + x2, data = df)` (also `y ~ .`). DataLinter reads the formula and checks the data the model will see.
- **What it checks:** formula variables missing from the data, sample size for the number of predictors (Green, 1991: n ≥ 50 + 8p and n ≥ 104 + p), predictors almost identical to the outcome (|r| ≥ 0.9, a sign of leakage), (near-)constant predictors, predictors on very different scales, factors with too many levels for the sample size, plus data checks (empty/duplicated rows, mostly-missing columns, numbers/dates read as text, which `lm()` would silently turn into factors), outliers, heavy tails, periodic columns, multicollinearity.
- **Specifics:** `R_near_zero_variance_predictors.variance_threshold = 0.0001` (relative variance `var(x)/|mean(x)|`). Don't remove it: the built-in default (100) flags almost every predictor. `numeric_scale_threshold = 100`, `n_p_level_ratio = 10`.
- **Works out of the box?** Yes. The target comes from the formula, no `target_variable` needed.
- **Limitations:** see the R-code gotchas in [section 5](#5-gotchas-and-known-issues). When the outcome is 0/1, the sample-size check switches to events-per-variable. Integer-typed numeric predictors are treated as categorical by the cardinality check.
- **Try it:** `./datalinter ./test/data/imbalanced_data.csv --code-path ./test/code/r_snippet_lm.r --config-path ./config/R/06_lm_linear_regression.toml`

### `07_glm_logistic_regression.toml`: logistic regression

- **Purpose & use case:** `glm(y ~ ..., family = binomial, data = df)`. Use it before interpreting odds ratios or deploying a scoring model.
- **What it checks:** the outcome is really 0/1 for the binomial family (`R_glm_modelling`), class imbalance, events per variable (EPV = smaller class size / number of predictors ≥ 10, Peduzzi et al., 1996), predictors almost identical to the outcome (near-separation or leakage), high-cardinality factors, scale differences, (near-)constant predictors, plus core data checks.
- **Specifics:** imbalance threshold 10%, `epv_threshold = 10` (20 is the conservative choice).
- **Works out of the box?** Yes.
- **Limitations:** code the outcome as **0/1 or TRUE/FALSE in the data file**. A `"yes"`/`"no"` text outcome is reported as wrong even though R's `glm()` would accept it as a factor, and the EPV check then falls back to the linear rule. The outcome-value check only runs for a **bare** family (`family = binomial` or `"binomial"`). Written as `binomial(link = "logit")`, it is skipped and reported as passed.
- **Try it:** `./datalinter ./test/data/correlated_target_data.csv --code-path ./config/R/examples/glm_logistic.r --config-path ./config/R/07_glm_logistic_regression.toml`

### `08_glm_counts_and_positive_outcomes.toml`: Poisson and Gamma `glm`

- **Purpose & use case:** count models (`family = poisson`) and strictly-positive amounts (`family = Gamma`): claims, costs, durations, event counts, species counts, …
- **What it checks:** Poisson outcomes are non-negative whole numbers, Gamma outcomes are strictly positive (`R_glm_modelling`), negative values and odd signs anywhere, heavy tails (a hint of overdispersion, compare with `quasipoisson` / `MASS::glm.nb`), extreme values, sample size, plus the predictor and data checks from 06.
- **Specifics:** `R_imbalanced_target_variable` is off, because counts naturally have rare values.
- **Works out of the box?** Yes.
- **Limitations:** the value check runs only for a **bare** family name (`family = poisson`, `family = Gamma`). `Gamma(link = "log")` and `poisson(link = "log")` are skipped and reported as passed. `quasipoisson`, `MASS::glm.nb` and other families are not value-checked. `negative_values` / `uncommon_signs` look at every numeric column, so negative predictors are reported too.
- **Try it:** `./datalinter ./test/data/correlated_data.csv --code-path ./config/R/examples/glm_poisson.r --config-path ./config/R/08_glm_counts_and_positive_outcomes.toml`

### `09_glmmTMB_mixed_models.toml`: mixed models

- **Purpose & use case:** `glmmTMB(y ~ x + (1 | group), family = ..., data = df)` for repeated measures, clustered, longitudinal or multi-site data.
- **What it checks:** a binary outcome is fitted with a valid binomial link (`R_glmmTMB_binomial_modelling`), class imbalance, EPV / sample size, outcome-predictor collinearity, missing formula variables, scale differences (a common cause of convergence warnings), (near-)constant predictors, plus core data checks.
- **Specifics:** `R_high_cardinality_categoricals` is **off on purpose**: grouping factors (subject, site, …) have many levels by design. Accepted links: `logit`, `probit`, `cloglog`, `cauchit`, `log`.
- **Works out of the box?** Yes.
- **Limitations:** the link check needs an explicit `family = binomial(link = "...")`. With any other family, or a bare `binomial`, it reports N/A while the other checks still run. Random-effect grouping columns in `(1 | group)` are treated as predictors by the other formula checks.
- **Try it:** `./datalinter ./test/data/imbalanced_data.csv --code-path ./test/code/r_snippet_binomial.r --config-path ./config/R/09_glmmTMB_mixed_models.toml` (the snippet deliberately uses the invalid link `"linear"`)

### `10_ci_pipeline_gate.toml`: CI pipeline gate

- **Purpose & use case:** run on every commit, pull request or scheduled data refresh (GitHub Actions, GitLab CI, `targets` pipelines, cron jobs) and fail only on problems that are almost never false alarms.
- **What it checks:** empty rows, duplicated rows, (nearly) empty columns, numeric/date columns that turned into text (schema drift), ragged list columns, and, when you pass `--code-path`, model formulas that refer to columns that no longer exist (`R_variables_present_in_data`).
- **Specifics:** no `info`-level checks, no distribution or modelling checks.
- **Works out of the box?** Yes. Recommended: set the missing-value threshold to what your data contract allows.
- **Limitations:** **the `datalinter` CLI exits with code 0 even when it finds problems**; it is non-zero only if it cannot run. To fail a job, use JSON output and test it:
  ```bash
  ./datalinter data.csv --config-path ./config/R/10_ci_pipeline_gate.toml --output-type json > lint.json
  jq -e '[.linting_output[] | select(.status == "FAIL")] | length == 0' lint.json
  ```
  Ready-made integrations: [GitHub Action](https://github.com/OxoaResearch/datalinter-github-action), [GitLab CI](https://github.com/OxoaResearch/datalinter-gitlab-ci).
- **Try it:** `./datalinter ./test/data/data.csv --config-path ./config/R/10_ci_pipeline_gate.toml`

### `11_editor_and_server.toml`: editor integrations and the linting server

- **Purpose & use case:** one general config for interactive work, where the model code changes with every request: the [RStudio addin](https://github.com/zgornel/Rstudio-Addin-DataLinter), the [VSCode extension](https://marketplace.visualstudio.com/items?itemName=OxoaResearch.vscode-extension-datalinter-r), or your own tools talking to `datalinterserver`.
- **What it checks:** all nine R formula checks (each applies only to the matching model function) plus a small, fast set of data checks.
- **Specifics:** `R_high_cardinality_categoricals` is on, so expect it to flag grouping IDs in mixed models (use 09 for those).
- **Works out of the box?** Yes. Use it wherever the integration asks for a DataLinter configuration file (see the integration's README).
- **Limitations:** checks for other model functions show as N/A (e.g. `R_glm_modelling` on `glmmTMB` code). That is expected.
- **Try it:** `./datalinter ./test/data/imbalanced_data.csv --code-path ./test/code/r_snippet_imbalanced.r --config-path ./config/R/11_editor_and_server.toml`

---

## 4. How to run

**CLI** (the `./datalinter` script in the repository root runs the Docker image for you):
```bash
./datalinter path/to/data.csv --config-path ./config/R/01_quickstart.toml
./datalinter path/to/data.csv --code-path path/to/model.R --config-path ./config/R/06_lm_linear_regression.toml
# Windows (PowerShell / cmd):
julia --startup-file=no datalinter "C:\path\to\data.csv" --config-path .\config\R\01_quickstart.toml
```
Supported data formats: CSV, Parquet and Arrow. `--config-path` is required.

Useful flags: `--show-passing` (also list passed checks), `--show-na` (list checks that could not run, useful when a check seems "missing"), `--show-stats`, `--pretty-print`, `--output-type text|json|html`, `--linters google|extended|r|all` (run only one linter group), `--print-exceptions`.

**Docker directly:**
```bash
docker run -it --rm \
    --volume=./test/data:/_data \
    --volume=./config/R:/_config \
    ghcr.io/zgornel/datalinter-compiled:latest \
        /datalinter/bin/datalinter /_data/data.csv --config-path /_config/01_quickstart.toml
```
Docker images built from a version that includes this folder also contain these configs at `/datalinter/config/R/`.

**HTTP server** (`--config-path` is required; the server will not start without one):
```bash
./datalinterserver -p 10000 --config-path ./config/R/11_editor_and_server.toml
```
Lint requests are `POST /api/lint` with a JSON body. `data_type` says whether `data` holds the data itself (`"dataset"`) or a path (`"filepath"`):
```json
{"linter_input": {
   "context": {"data": "a,b,c\n1,2,3\n4,5,6", "data_type": "dataset",
               "data_delim": ",", "data_header": true,
               "code": "m <- lm(a ~ b + c, data = df)", "linters": ["all"]},
   "options": {"show_stats": true, "show_passing": false, "show_na": false}}}
```

**From Julia:**
```julia
using DataLinter
config = DataLinter.LinterCore.load_config("config/R/06_lm_linear_regression.toml")
ctx = DataLinter.DataInterface.build_data_context("test/data/imbalanced_data.csv", read("test/code/r_snippet_lm.r", String))
DataLinter.process_output(DataLinter.lint(ctx, nothing; config); show_stats = true)
```

---

## 5. Gotchas and known issues

**Configuration**
- Linters that are **not listed** in `[linters]` are disabled. Every file here lists all 27 linters explicitly so you only flip `true`/`false`.
- **Misspelled linter or parameter names are ignored silently.** The linter stays off, or the default value is used. Copy names exactly from these files.
- `target_variable` is either a column **name** in quotes or a **1-based** column position.
- `analysis_type` and `analysis_subtype` are informational; no linter uses them.
- `many_missing_values.threshold` must be in `[0, 1)`.

**R code (`R_*` linters)**
- `R_*` linters only run when you pass code (`--code-path`, or `code` in a server request). Without code they report N/A.
- The target and predictors are read from the model **formula**, so `target_variable` is ignored by these checks. Write the formula inline (`lm(y ~ x1 + x2, data = df)`); a formula stored in a variable (`lm(f, data = df)`) is not understood.
- **Only the first model call in the file is checked.** Best practice: lint the model call on its own (an editor selection or a small file).
- **Calls written before the model can be mistaken for it**: calls whose first argument is not a plain name **and** that have a `name = value` argument, e.g. `read.csv("data.csv", header = TRUE)`, `readr::read_csv("data.csv", show_col_types = FALSE)`, `factor(df$y, levels = c(0, 1))`, `subset(df, x > 0, select = ...)`. Symptoms: `R_variables_present_in_data` lists odd "variables" (pieces of a file path) and other `R_*` checks show `N/A (Errored)`. Fix: put the model first, lint only the model call, or use a path variable (`path <- "data.csv"; df <- read.csv(path, header = TRUE)`), which is safe. So are `library()`, `set.seed()`, `na.omit(df)`, `dplyr::filter(df, ...)` and `dplyr::mutate(df, ...)`.
- Column names in the formula must match the column names in the **data file** you lint. Variables created inside R (e.g. `log_income <- log(income)`) are reported as missing by `R_variables_present_in_data`.
- `R_glm_modelling` checks outcome values only for a **bare** family name (`family = binomial | poisson | Gamma`, quoted or not, in any argument position). With a link function (`binomial(link = "logit")`) the value check is skipped and reported as passed.
- `R_glmmTMB_binomial_modelling` needs an explicit `family = binomial(link = "...")`; otherwise it is N/A.
- Binary outcomes must be 0/1 or TRUE/FALSE in the data file. `"yes"`/`"no"` text is reported as wrong by `R_glm_modelling`.
- Keep `R_near_zero_variance_predictors.variance_threshold` small (these configs use `0.0001`). The built-in default (100) flags almost everything.
- `R_*` checks for other model functions report `N/A (Errored)` (e.g. `R_glm_modelling` on `lm()` code). That is normal.

**Data checks**
- Missing (`NA`) target values count as a class of their own in the imbalance checks. Remove rows with a missing target first.
- `vif_colinearity` reports "High multicolinearity" whenever the data contains non-numeric columns (false alarm). That's why it is off everywhere except `03`. `cnc_colinearity` safely reports N/A instead.
- `circular_domain` works on column **names** only (`hour`, `day_of_week`, `wind_direction`, `lat`, `lon`, `angle`, …).
- **Known issue:** in the current version `duplicate_examples` does not detect duplicated rows (it passes even on files with exact duplicates). It stays enabled in these configs so it starts working once that is fixed. Meanwhile, check with `sum(duplicated(df))` in R.

---

## 6. Customising

1. **Copy** the closest file (e.g. `cp config/R/06_lm_linear_regression.toml my_project.toml`) and keep it with your project.
2. **Switch checks** on or off by flipping `true`/`false` in `[linters]`.
3. **Tune parameters** in `[parameters.<linter_name>]`. Which direction is stricter:

| Parameter | Stricter (more alerts) | Looser (fewer alerts) |
|---|---|---|
| `many_missing_values.threshold` | lower (e.g. `0.1`) | higher (e.g. `0.8`) |
| `large_outliers.tukey_fences_k` | lower (e.g. `1.5`) | higher (e.g. `5`) |
| `long_tailed_distrib.zscore_multiplier` | lower | higher |
| `datetime_as_string.match_perc`, `number_as_string.match_perc` | lower | higher |
| `tokenizable_string.min_tokens` | lower | higher |
| `enum_detector.distinct_max_limit` | higher | lower |
| `imbalanced_target_variable.threshold`, `R_imbalanced_target_variable.threshold` | higher (e.g. `0.2`) | lower (e.g. `0.05`) |
| `vif_colinearity.vif_threshold` | lower (e.g. `5`) | higher (e.g. `20`) |
| `cnc_colinearity.cnc_threshold` | lower (e.g. `30`) | higher (e.g. `1000`) |
| `R_sample_size_adequacy.epv_threshold` | higher (e.g. `20`) | lower |
| `R_colinearity_with_target.threshold` | lower (e.g. `0.8`) | higher (e.g. `0.95`) |
| `R_high_cardinality_categoricals.n_p_level_ratio` | higher | lower |
| `R_numeric_scale_imbalance.numeric_scale_threshold` | lower | higher |
| `R_near_zero_variance_predictors.variance_threshold` | higher | lower |

4. **Restrict R checks to some model functions** with the `algorithms` list (e.g. `algorithms = ["glm"]`) in `R_sample_size_adequacy`, `R_colinearity_with_target` and `R_near_zero_variance_predictors`.
5. **Combine configs:** there is no include mechanism. Copy the `[linters]` lines and the matching `[parameters.*]` blocks from one file into another.

The full linter catalogue is in [`docs/src/linters_config.md`](../../docs/src/linters_config.md).
