# Sensitivity check: does the game-duration exclusion change the main intervention results?
#
# Refits the main models of 2_analysis.qmd (m1: MIST beliefs; m3: MOCRI) in three samples and
# recomputes the same contrasts as display_contrasts() there (pre->post change within each cell,
# and the Bad News vs Tetris difference at pre-test), Holm-corrected within each table:
#   - 10 min: current exclusion (Intervention_Valid, game played > 10 min)
#   - 12 min: earlier exclusion threshold
#   - No game-time exclusion: everyone who did not rush the non-game tasks
# Participants who rushed the non-game tasks (total minus game duration < 10 min) are excluded in
# all three, as in 1_cleaning.qmd. Run from the analysis/ folder.

library(tidyverse)
library(glmmTMB)
library(modelbased)

outdir <- "additional_analyses"
dir.create(outdir, showWarnings = FALSE)

df <- read.csv("../data/data_participants.csv")

dfmist <- read.csv("../data/data_mist.csv") |>
  mutate(
    Condition = ifelse(Condition == "Pretest", "Pre-test", "Post-test"),
    Condition = fct_relevel(Condition, "Pre-test", "Post-test"),
    Intervention = ifelse(Intervention == "Tetris", "Tetris", "Bad News"),
    Intervention = fct_relevel(Intervention, "Bad News", "Tetris"),
    Topic = ifelse(Topic == "Covid", "Covid items", "General items"),
    Topic = fct_relevel(Topic, "General items", "Covid items"),
    Belief = ifelse(Realness > 0.5, 0, 1)
  ) |>
  full_join(select(df, Participant, Sample, Experiment_Duration, Intervention_Duration, Intervention_Valid), by = "Participant") |>
  filter(Sample == "USA")

dfmocri <- read.csv("../data/data_mocri.csv") |>
  full_join(select(df, Participant, Sample, Intervention, Experiment_Duration, Intervention_Duration, Intervention_Valid), by = "Participant") |>
  mutate(
    Condition = fct_relevel(Condition, "Pre-test", "Post-test"),
    Intervention = ifelse(Intervention == "Tetris", "Tetris", "Bad News"),
    Intervention = fct_relevel(Intervention, "Bad News", "Tetris")
  ) |>
  filter(Sample == "USA")

samples <- list(
  "10 min" = function(d) d$Intervention_Valid %in% TRUE,
  "12 min" = function(d) (d$Intervention_Duration >= 12 & (d$Experiment_Duration - d$Intervention_Duration) >= 10) %in% TRUE,
  "No game-time exclusion" = function(d) ((d$Experiment_Duration - d$Intervention_Duration) >= 10) %in% TRUE
)

tidy_contrasts <- function(x, sample, measure, type, n) {
  as.data.frame(x) |>
    mutate(Sample = sample, Measure = measure, Contrast = type, N_BadNews = n[1], N_Tetris = n[2], .before = 1)
}

all <- list()
for (s in names(samples)) {
  dmist <- dfmist[samples[[s]](dfmist), ]
  dmocri <- dfmocri[samples[[s]](dfmocri), ]
  n <- dmist |> distinct(Participant, Intervention) |> count(Intervention) |> pull(n)
  cat("\n== Sample:", s, "| Bad News =", n[1], "| Tetris =", n[2], "==\n")

  m1 <- glmmTMB(
    Belief ~ Intervention * Condition * Nature * Topic + (Condition * Nature | Participant) + (1 | Item),
    data = dmist, family = "binomial"
  )
  m3 <- glmmTMB(
    Manipulative ~ Intervention * Nature * Condition + (Nature | Participant) + (1 | Item),
    data = dmocri, family = "binomial"
  )
  cat("MIST converged:", m1$sdr$pdHess, " MOCRI converged:", m3$sdr$pdHess, "\n")

  # Same calls as display_contrasts() in 2_analysis.qmd (differences in probability, Holm per table)
  all[[length(all) + 1]] <- estimate_contrasts(m1, contrast = "Condition", by = c("Topic", "Nature", "Intervention"), p_adjust = "holm") |>
    tidy_contrasts(s, "MIST", "Pre-to-post change", n)
  all[[length(all) + 1]] <- estimate_contrasts(m1, contrast = "Intervention", by = c("Topic", "Nature", "Condition='Pre-test'"), p_adjust = "holm") |>
    tidy_contrasts(s, "MIST", "Bad News vs Tetris at pre-test", n)
  all[[length(all) + 1]] <- estimate_contrasts(m3, contrast = "Condition", by = c("Nature", "Intervention"), p_adjust = "holm") |>
    tidy_contrasts(s, "MOCRI", "Pre-to-post change", n)
  all[[length(all) + 1]] <- estimate_contrasts(m3, contrast = "Intervention", by = c("Nature", "Condition='Pre-test'"), p_adjust = "holm") |>
    tidy_contrasts(s, "MOCRI", "Bad News vs Tetris at pre-test", n)
}

rez <- bind_rows(all) |>
  # modelbased returns Level1 - Level2 = Tetris - Bad News for the Intervention contrast;
  # flip it so that every between-group contrast reads Bad News - Tetris.
  mutate(
    flip = Level1 == "Tetris",
    Difference = ifelse(flip, -Difference, Difference),
    tmp = CI_low,
    CI_low = ifelse(flip, -CI_high, CI_low),
    CI_high = ifelse(flip, -tmp, CI_high),
    z = ifelse(flip, -z, z),
    Level1 = ifelse(flip, "Bad News", Level1),
    Level2 = ifelse(flip, "Tetris", Level2)
  ) |>
  select(-flip, -tmp) |>
  mutate(
    Topic = ifelse(Measure == "MOCRI", "MOCRI", paste0("MIST (", Topic, ")")),
    Nature = recode(Nature, "Manipulative" = "Fake", "NonManipulative" = "Real"),
    Intervention = ifelse(is.na(Intervention), "Bad News - Tetris", as.character(Intervention))
  ) |>
  select(Sample, N_BadNews, N_Tetris, Contrast, Topic, Nature, Intervention, Level1, Level2, Difference, SE, CI_low, CI_high, z, p)
write.csv(rez, file.path(outdir, "sensitivity_exclusion_main_contrasts.csv"), row.names = FALSE)

# Side-by-side view: one row per contrast, one column block per sample
wide <- rez |>
  mutate(
    Est = sprintf("%.3f [%.3f, %.3f]", Difference, CI_low, CI_high),
    p = ifelse(p < .001, "< .001", sprintf("%.3f", p))
  ) |>
  select(Contrast, Topic, Nature, Intervention, Sample, Est, p) |>
  pivot_wider(names_from = Sample, values_from = c(Est, p), names_vary = "slowest")
write.csv(wide, file.path(outdir, "sensitivity_exclusion_main_contrasts_wide.csv"), row.names = FALSE)
print(as.data.frame(wide), right = FALSE)

# Figure: pre-to-post change in P(judged fake) per cell, by sample
p <- rez |>
  filter(Contrast == "Pre-to-post change") |>
  mutate(
    Topic = fct_relevel(Topic, "MIST (General items)", "MIST (Covid items)", "MOCRI"),
    Cell = fct_rev(factor(paste0(Intervention, " · ", Nature, " items"),
      levels = c("Bad News · Fake items", "Bad News · Real items", "Tetris · Fake items", "Tetris · Real items"))),
    Sample = fct_relevel(ifelse(Sample == "No game-time exclusion", Sample, paste0("Excluded if played < ", Sample)),
      "Excluded if played < 10 min", "Excluded if played < 12 min"),
    stars = case_when(p < .001 ~ "***", p < .01 ~ "**", p < .05 ~ "*", .default = "")
  ) |>
  ggplot(aes(x = Difference, y = Cell, color = Sample)) +
  geom_vline(xintercept = 0, color = "grey60") +
  geom_pointrange(aes(xmin = CI_low, xmax = CI_high), position = position_dodge(width = 0.6)) +
  geom_text(aes(x = CI_high, label = stars), position = position_dodge(width = 0.6), hjust = -0.3, show.legend = FALSE) +
  facet_wrap(~Topic) +
  scale_color_manual(values = c("#3F51B5", "#E8710A", "#757575")) +
  scale_x_continuous(labels = function(x) paste0(ifelse(x > 0, "+", ""), x * 100, " pp")) +
  labs(
    x = "Pre-to-post change in P(judged fake / manipulative), 95% CI", y = NULL, color = NULL,
    caption = "Same contrasts as the main analysis (2_analysis.qmd), Holm-corrected within each model. Rushed participants excluded in all samples."
  ) +
  theme_minimal() +
  theme(
    legend.position = "bottom",
    strip.background = element_rect(fill = "lightgrey", color = "white"),
    strip.text = element_text(face = "bold")
  )
ggsave(file.path(outdir, "sensitivity_exclusion_forest.png"), p, width = 11, height = 4.8, dpi = 300, bg = "white")
