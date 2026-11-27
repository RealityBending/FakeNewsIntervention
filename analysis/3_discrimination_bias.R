# Discrimination change and bias change (requested for the Misinformation Studies submission)
#
# Uses the same mixed logit models as 2_analysis.qmd (m1 for MIST, m3 for MOCRI) and tests:
#   1) Discrimination change: Item Nature x Time x Condition. Does the fake-real gap in
#      logit P(judged fake) widen more from pre to post for Bad News than for Tetris?
#   2) Bias change: Time x Condition, averaged over item nature. Did Bad News shift the
#      overall log-odds of answering "fake" more than Tetris did?
#
# Naming in the code follows 2_analysis.qmd: `Condition` = Time (Pre/Post), `Intervention` =
# Bad News vs Tetris. Output tables use "Time" and "Condition" as in the paper.
#
# All estimates are on the logit (log-odds) scale, conditional on random effects at zero.
# Run from the analysis/ folder.

library(tidyverse)
library(glmmTMB)
library(emmeans)

outdir <- "additional_analyses"
dir.create(outdir, showWarnings = FALSE)

# Data (same preparation as 2_analysis.qmd) ------------------------------------------------
df <- read.csv("../data/data_participants.csv")

dfmist <- read.csv("../data/data_mist.csv") |>
  mutate(
    Condition = ifelse(Condition == "Pretest", "Pre-test", "Post-test"),
    Condition = fct_relevel(Condition, "Pre-test", "Post-test"),
    Intervention = ifelse(Intervention == "Tetris", "Tetris", "Bad News"),
    Intervention = fct_relevel(Intervention, "Bad News", "Tetris"),
    Topic = ifelse(Topic == "Covid", "Covid items", "General items"),
    Topic = fct_relevel(Topic, "General items", "Covid items"),
    Belief = ifelse(Realness > 0.5, 0, 1) # 1 = judged fake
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

# Two exclusion thresholds for the intervention (game) duration:
#   - 10 min: what 1_cleaning.qmd currently uses (Intervention_Valid = duration > 10)
#   - 12 min: the threshold used in earlier versions of the cleaning script
#   - none: sensitivity check with no game-duration exclusion. Participants who rushed the
#     non-game tasks (total minus game duration < 10 min) are still excluded, as in all analyses.
#     (data_participants.csv still contains the few who both rushed and played < 10 min.)
for (d in c("dfmist", "dfmocri")) {
  x <- get(d)
  x$Valid_10 <- x$Intervention_Valid == TRUE
  x$Valid_12 <- x$Intervention_Duration >= 12
  x$Valid_none <- (x$Experiment_Duration - x$Intervention_Duration) >= 10
  assign(d, x)
}
sample_labels <- c("10" = "10 min", "12" = "12 min", "none" = "No game-time exclusion")

# Contrast helpers ---------------------------------------------------------------------------
# Signs: Nature +1 = fake/manipulative item; Time +1 = post-test; Condition +1 = Bad News.
signs <- function(grid) {
  list(
    N = ifelse(grid$Nature %in% c("Fake", "Manipulative"), 1, -1),
    T = ifelse(grid$Condition == "Post-test", 1, -1),
    C = ifelse(grid$Intervention == "Bad News", 1, -1),
    BN = as.numeric(grid$Intervention == "Bad News"),
    TE = as.numeric(grid$Intervention == "Tetris")
  )
}

# Returns a named list of weight vectors over the emmeans grid. `sel` restricts to a subset of
# cells (e.g. one topic) and rescales so that pooling over topics is an equal-weight average.
build_weights <- function(grid, sel = rep(TRUE, nrow(grid)), scale = 1) {
  s <- signs(grid)
  w <- list(
    # 1) Discrimination change
    "Discrimination change: Bad News - Tetris" = s$N * s$T * s$C,
    "Discrimination change: Bad News" = s$N * s$T * s$BN,
    "Discrimination change: Tetris" = s$N * s$T * s$TE,
    # 2) Bias change (averaged over item nature, hence 1/2)
    "Bias change: Bad News - Tetris" = 0.5 * s$T * s$C,
    "Bias change: Bad News" = 0.5 * s$T * s$BN,
    "Bias change: Tetris" = 0.5 * s$T * s$TE
  )
  lapply(w, function(x) x * sel * scale)
}

run_contrasts <- function(model, measure_has_topic = TRUE) {
  if (measure_has_topic) {
    emm <- emmeans(model, ~ Nature * Condition * Intervention * Topic)
    grid <- emm@grid
    w <- c(
      setNames(build_weights(grid, grid$Topic == "General items"), paste0("MIST General | ", names(build_weights(grid)))),
      setNames(build_weights(grid, grid$Topic == "Covid items"), paste0("MIST COVID | ", names(build_weights(grid)))),
      setNames(build_weights(grid, scale = 0.5), paste0("MIST Pooled | ", names(build_weights(grid))))
    )
    # Does the effect differ between General and COVID items? (justifies pooling)
    s <- signs(grid)
    sT <- ifelse(grid$Topic == "General items", 1, -1)
    w[["MIST General vs COVID | Discrimination change: Bad News - Tetris"]] <- s$N * s$T * s$C * sT
    w[["MIST General vs COVID | Bias change: Bad News - Tetris"]] <- 0.5 * s$T * s$C * sT
  } else {
    emm <- emmeans(model, ~ Nature * Condition * Intervention)
    grid <- emm@grid
    w <- setNames(build_weights(grid), paste0("MOCRI | ", names(build_weights(grid))))
  }
  contrast(emm, method = w) |>
    summary(infer = TRUE, adjust = "none") |>
    as.data.frame() |>
    separate(contrast, into = c("Measure", "Effect"), sep = " \\| ") |>
    separate(Effect, into = c("Estimand", "Comparison"), sep = ": ") |>
    transmute(Measure, Estimand, Comparison,
      Log_Odds = estimate, SE, CI_low = asymp.LCL, CI_high = asymp.UCL,
      Odds_Ratio = exp(estimate), z = z.ratio, p = p.value
    )
}

# Fit models and compute contrasts for each threshold ------------------------------------------
results <- list()
for (thr in c("10", "12", "none")) {
  valid <- paste0("Valid_", thr)
  dmist <- dfmist[dfmist[[valid]] %in% TRUE, ]
  dmocri <- dfmocri[dfmocri[[valid]] %in% TRUE, ]

  cat("\n== Sample:", sample_labels[[thr]], "==\n")
  print(dmist |> distinct(Participant, Intervention) |> count(Intervention))

  # Same specifications as m1 and m3 in 2_analysis.qmd
  m_mist <- glmmTMB(
    Belief ~ Intervention * Condition * Nature * Topic + (Condition * Nature | Participant) + (1 | Item),
    data = dmist,
    family = "binomial"
  )
  m_mocri <- glmmTMB(
    Manipulative ~ Intervention * Nature * Condition + (Nature | Participant) + (1 | Item),
    data = dmocri,
    family = "binomial"
  )
  cat("MIST converged:", m_mist$sdr$pdHess, " MOCRI converged:", m_mocri$sdr$pdHess, "\n")

  n <- dmist |> distinct(Participant, Intervention) |> count(Intervention)
  results[[thr]] <- rbind(run_contrasts(m_mist, TRUE), run_contrasts(m_mocri, FALSE)) |>
    mutate(
      Threshold = sample_labels[[thr]],
      N_BadNews = n$n[n$Intervention == "Bad News"],
      N_Tetris = n$n[n$Intervention == "Tetris"],
      .before = 1
    )
}

# Holm correction --------------------------------------------------------------------------------
# Families: within each threshold x estimand x comparison type, across the four measures
# (MIST General, MIST COVID, MIST Pooled, MOCRI). The General-vs-COVID moderation tests form
# their own family. This mirrors 2_analysis.qmd, which Holm-corrects within each contrast table.
rez <- bind_rows(results) |>
  mutate(Family = ifelse(Measure == "MIST General vs COVID", "Topic moderation", "Main")) |>
  group_by(Threshold, Family, Estimand, Comparison) |>
  mutate(p_Holm = p.adjust(p, method = "holm")) |>
  ungroup() |>
  mutate(
    Measure = fct_relevel(Measure, "MIST General", "MIST COVID", "MIST Pooled", "MOCRI", "MIST General vs COVID"),
    Comparison = fct_relevel(Comparison, "Bad News - Tetris", "Bad News", "Tetris")
  ) |>
  arrange(Threshold, Estimand, Comparison, Measure) |>
  select(-Family)

write.csv(rez, file.path(outdir, "discrimination_bias_contrasts.csv"), row.names = FALSE)

# Readable table ---------------------------------------------------------------------------------
fmt_p <- function(p) ifelse(p < .001, "< .001", sub("^0", "", sprintf("%.3f", p)))
rez_fmt <- rez |>
  mutate(
    `Log-odds [95% CI]` = sprintf("%.2f [%.2f, %.2f]", Log_Odds, CI_low, CI_high),
    OR = sprintf("%.2f", Odds_Ratio),
    z = sprintf("%.2f", z),
    p = fmt_p(p),
    `p (Holm)` = fmt_p(p_Holm)
  ) |>
  select(Threshold, Estimand, Comparison, Measure, `Log-odds [95% CI]`, OR, z, p, `p (Holm)`)
write.csv(rez_fmt, file.path(outdir, "discrimination_bias_contrasts_formatted.csv"), row.names = FALSE)
print(as.data.frame(rez_fmt), right = FALSE)

# Forest plot of the between-condition (difference-in-differences) contrasts ----------------------
p <- rez |>
  filter(Comparison == "Bad News - Tetris", Measure != "MIST General vs COVID") |>
  mutate(
    Measure = fct_rev(fct_recode(Measure, "MIST (General)" = "MIST General", "MIST (COVID)" = "MIST COVID", "MIST (pooled)" = "MIST Pooled")),
    Estimand = recode(Estimand,
      "Discrimination change" = "A. Discrimination change\n(Nature × Time × Condition)",
      "Bias change" = "B. Bias change\n(Time × Condition)"
    ),
    Threshold = fct_relevel(ifelse(Threshold == sample_labels[["none"]], Threshold, paste0("Excluded if played < ", Threshold)),
      "Excluded if played < 10 min", "Excluded if played < 12 min"),
    stars = case_when(p_Holm < .001 ~ "***", p_Holm < .01 ~ "**", p_Holm < .05 ~ "*", .default = "")
  ) |>
  ggplot(aes(x = Log_Odds, y = Measure, color = Threshold)) +
  geom_vline(xintercept = 0, color = "grey60") +
  geom_pointrange(aes(xmin = CI_low, xmax = CI_high), position = position_dodge(width = 0.6)) +
  geom_text(aes(x = CI_high, label = stars), position = position_dodge(width = 0.6), hjust = -0.3, show.legend = FALSE) +
  facet_wrap(~Estimand, scales = "free_x") +
  scale_color_manual(values = c("#3F51B5", "#E8710A", "#757575")) +
  labs(
    x = "Bad News minus Tetris (log-odds, 95% CI)", y = NULL, color = NULL,
    caption = "Positive = larger pre→post increase for Bad News than Tetris. Stars: Holm-corrected p."
  ) +
  theme_minimal() +
  theme(
    legend.position = "bottom",
    strip.background = element_rect(fill = "lightgrey", color = "white"),
    strip.text = element_text(face = "bold")
  )
ggsave(file.path(outdir, "discrimination_bias_forest.png"), p, width = 9, height = 4.5, dpi = 300, bg = "white")

sessioninfo <- capture.output(sessionInfo())
writeLines(sessioninfo, file.path(outdir, "sessionInfo.txt"))
