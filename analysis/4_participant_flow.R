# Participant flow by condition (CONSORT-style), USA sample used in the intervention analyses.
# Run from the analysis/ folder. Produces one figure per intervention-duration threshold.
#
# Note: the experiment assigns the condition in the browser when the page loads and only saves
# data (DataPipe) at the very end. People who did not finish therefore left no record, and their
# condition is unknown. The "started" / "did not finish" counts must come from Prolific and can
# only be given as totals, not by condition.

library(tidyverse)

outdir <- "additional_analyses"
dir.create(outdir, showWarnings = FALSE)

raw <- read.csv("../data/rawdata_participants.csv") |>
  filter(Sample == "USA") |>
  mutate(
    Condition = ifelse(Intervention == "Tetris", "Tetris", "Bad News"),
    Rest_Duration = Experiment_Duration - Intervention_Duration
  )

# Fill these from the Prolific dashboard (totals only; condition is not recorded for non-finishers)
n_started <- NA
n_not_finished <- NA

flow_counts <- function(threshold) {
  raw |>
    mutate(
      Excl_Rushed = Rest_Duration < 10, # removed in 1_cleaning.qmd (all analyses)
      Excl_Game = !Excl_Rushed & Intervention_Duration < threshold,
      Analysed = !Excl_Rushed & !Excl_Game
    ) |>
    summarise(
      Completed = n(),
      Excl_Rushed = sum(Excl_Rushed),
      Excl_Game = sum(Excl_Game),
      Analysed = sum(Analysed),
      .by = Condition
    ) |>
    arrange(Condition)
}

# Checks worth reporting alongside the figure
sink(file.path(outdir, "participant_flow_checks.txt"))
for (thr in c(10, 12)) {
  cnt <- flow_counts(thr)
  cat("\n=== Threshold:", thr, "min ===\n")
  print(as.data.frame(cnt))
  cat("\nAllocation balance among completers (binomial test vs 50/50):\n")
  print(binom.test(cnt$Completed[1], sum(cnt$Completed)))
  cat("Differential exclusion for short game play (among non-rushed completers):\n")
  tab <- cbind(Excluded = cnt$Excl_Game, Kept = cnt$Analysed)
  rownames(tab) <- cnt$Condition
  print(tab)
  print(prop.table(tab, 1))
  print(chisq.test(tab))
}
sink()

# Drawing ---------------------------------------------------------------------------------------
col_arm <- c("Bad News" = "#3F51B5", "Tetris" = "#E8710A")
ink <- "#212121"
line_col <- "#757575"

box <- function(x, y, w, h, label, fill = "white", border = line_col, linetype = "solid", fontface = "plain", size = 3.6) {
  list(
    annotate("rect", xmin = x - w / 2, xmax = x + w / 2, ymin = y - h / 2, ymax = y + h / 2,
      fill = fill, color = border, linewidth = 0.5, linetype = linetype),
    annotate("text", x = x, y = y, label = label, color = ink, size = size, lineheight = 1.05, fontface = fontface)
  )
}
arrow_seg <- function(x, y, xend, yend) {
  annotate("segment", x = x, y = y, xend = xend, yend = yend, color = line_col, linewidth = 0.5,
    arrow = arrow(length = unit(0.12, "cm"), type = "closed"))
}
plain_seg <- function(x, y, xend, yend) {
  annotate("segment", x = x, y = y, xend = xend, yend = yend, color = line_col, linewidth = 0.5)
}

make_flow <- function(threshold) {
  cnt <- flow_counts(threshold)
  get <- function(cond, what) cnt[[what]][cnt$Condition == cond]
  fmt_n <- function(n) ifelse(is.na(n), "n = [from Prolific]", paste0("n = ", n))

  xs <- c("Bad News" = 35, "Tetris" = 65) # main columns
  xe <- c("Bad News" = 11, "Tetris" = 89) # exclusion columns
  wm <- 22
  we <- 20
  y_arm <- 60
  y_ex1 <- 46
  y_ex2 <- 32
  y_an <- 16

  g <- ggplot() +
    coord_cartesian(xlim = c(0, 100), ylim = c(6, 100), expand = FALSE) +
    theme_void() +
    theme(plot.background = element_rect(fill = "white", color = NA),
          plot.caption = element_text(color = "#616161", size = 8.5, hjust = 0, lineheight = 1.1),
          plot.margin = margin(10, 10, 10, 10))

  # Enrolment
  g <- g +
    box(50, 93, 40, 9, paste0("Opened the study link (US Prolific sample)\nCondition randomised in-browser on page load\n", fmt_n(n_started)),
      linetype = "dashed") +
    arrow_seg(50, 88.5, 50, 80.5) +
    arrow_seg(50, 84.5, 71, 84.5) +
    box(85, 84.5, 28, 9, paste0("Did not finish\n(returned / timed out)\n", fmt_n(n_not_finished), "; condition not recorded"),
      linetype = "dashed", size = 3.1) +
    box(50, 76, 30, 8, paste0("Completed the study\nN = ", sum(cnt$Completed)), fontface = "bold") +
    plain_seg(50, 72, 50, 68) +
    plain_seg(xs[["Bad News"]], 68, xs[["Tetris"]], 68)

  for (cond in names(xs)) {
    x <- xs[[cond]]
    side <- ifelse(cond == "Bad News", -1, 1)
    g <- g +
      arrow_seg(x, 68, x, y_arm + 4) +
      box(x, y_arm, wm, 8, paste0(cond, "\nn = ", get(cond, "Completed")),
        fill = alpha(col_arm[[cond]], 0.12), border = col_arm[[cond]], fontface = "bold") +
      arrow_seg(x, y_arm - 4, x, y_an + 4) +
      # exclusions branch off the vertical line
      arrow_seg(x, y_ex1, xe[[cond]] - side * we / 2, y_ex1) +
      box(xe[[cond]], y_ex1, we, 9, paste0("Excluded: rushed the\nnon-game tasks (< 10 min)\nn = ", get(cond, "Excl_Rushed")), size = 3.2) +
      arrow_seg(x, y_ex2, xe[[cond]] - side * we / 2, y_ex2) +
      box(xe[[cond]], y_ex2, we, 9, paste0("Excluded: played the\ngame < ", threshold, " min\nn = ", get(cond, "Excl_Game")), size = 3.2) +
      box(x, y_an, wm, 8, paste0("Analysed\nn = ", get(cond, "Analysed")),
        fill = alpha(col_arm[[cond]], 0.12), border = col_arm[[cond]], fontface = "bold")
  }

  n_uk <- sum(read.csv("../data/rawdata_participants.csv")$Sample == "UK")
  g + labs(caption = paste0(
    "Dashed boxes: not recoverable from the experiment data (saved only on completion); totals to be taken from Prolific.\n",
    "Rushed = total duration minus game duration < 10 min; excluded from all analyses. ",
    "A separate UK sample (n = ", n_uk, " completers) is not part of these analyses."
  ))
}

for (thr in c(10, 12)) {
  p <- make_flow(thr)
  ggsave(file.path(outdir, paste0("participant_flow_", thr, "min.png")), p, width = 10, height = 7.5, dpi = 300, bg = "white")
  ggsave(file.path(outdir, paste0("participant_flow_", thr, "min.pdf")), p, width = 10, height = 7.5, bg = "white")
}
