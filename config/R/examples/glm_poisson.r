# Example R script for config/R/08_glm_counts_and_positive_outcomes.toml
# Data: test/data/correlated_data.csv (col4 holds small whole-number counts)
data_path <- "test/data/correlated_data.csv"
df <- read.csv(data_path, header = TRUE)
model <- glm(col4 ~ col1 + col2 + col3, family = poisson, data = df)
summary(model)
