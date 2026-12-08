# Example R script for config/R/07_glm_logistic_regression.toml
# Data: test/data/correlated_target_data.csv (col4 is a 0/1 outcome)
data_path <- "test/data/correlated_target_data.csv"
df <- read.csv(data_path, header = TRUE)
model <- glm(col4 ~ col1 + col2 + col3, family = binomial, data = df)
summary(model)
